#!/usr/bin/env bash
# Build a Release iOS app with signing disabled, then ad-hoc sign it so the
# App Group entitlement is visible to Sideloadly, Feather, ESign, and Flarestore.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "XcodeGen is not installed. On the Mac runner this script expects the pinned XcodeGen 2.49.1 install first."
  exit 1
fi

mkdir -p "$ROOT/build"
echo "==> TinyASR"
bash scripts/get-tinyasr.sh
echo "==> Generate the Xcode project"
xcodegen generate --spec project.yml
# XcodeGen rewrites Info.plist files when targets declare `info:`. Keep the
# hand-written keyboard keys, especially NSExtension, after generation.
python3 - << 'PY'
import pathlib, plistlib, sys
keyboard = plistlib.loads(pathlib.Path("FlowVoiceKeyboard/Supporting/Info.plist").read_bytes())
extension = keyboard.get("NSExtension") or {}
if extension.get("NSExtensionPointIdentifier") != "com.apple.keyboard-service":
    sys.exit("FlowVoiceKeyboard Info.plist lost NSExtension after xcodegen generate")
app = plistlib.loads(pathlib.Path("FlowVoice/Supporting/Info.plist").read_bytes())
if "flowvoice" not in str(app.get("CFBundleURLTypes")):
    sys.exit("FlowVoice Info.plist lost the flowvoice URL scheme after xcodegen generate")
print("Info.plists still contain the keyboard extension point and URL scheme.")
PY

echo "==> Toolchain"
xcodebuild -version
xcode-select -p

echo "==> Unit tests"
# FlowVoiceCore supports macOS, so the shared package tests run on the Mac runner.
(
  cd "$ROOT/Packages/FlowVoiceCore"
  swift test
)

echo "==> Release build (no Apple signing)"
xcodebuild \
  -project FlowVoice.xcodeproj \
  -scheme FlowVoice \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$ROOT/build/release" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build

APP="$(find "$ROOT/build/release/Build/Products" -maxdepth 2 -type d -name "FlowVoice.app" | head -n 1)"
if [[ -z "${APP}" || ! -d "${APP}" ]]; then
  echo "Couldn't find FlowVoice.app"
  find "$ROOT/build/release/Build/Products" -maxdepth 3 -type d | head -n 50
  exit 1
fi
echo "App bundle: ${APP}"

KEYBOARD="${APP}/PlugIns/FlowVoiceKeyboard.appex"
test -d "${KEYBOARD}"
test -f "${APP}/FlowVoice"
test -f "${KEYBOARD}/FlowVoiceKeyboard"

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
mkdir -p "${STAGE}/Payload"
cp -R "${APP}" "${STAGE}/Payload/FlowVoice.app"
PACKAGED="${STAGE}/Payload/FlowVoice.app"

echo "==> Drop Shortcuts training data that is pinned to the build-time bundle ID"
# root.ssu.yaml records bundleIdentifier com.jugaltaneja.flowvoice. A sideloader
# replaces the bundle ID, and linkd then does not attach those shortcuts to the
# install. extract.actionsdata has no bundle ID. The app donates the shortcut at launch.
rm -rf "${PACKAGED}/Metadata.appintents/nlu"
rm -f "${PACKAGED}/Metadata.appintents/root.ssu.yaml"

echo "==> Ad-hoc sign so re-signers can see the App Group"
# Inside out: the keyboard first, then the app. This is not an Apple Developer signature.
xattr -cr "${PACKAGED}" || true
codesign -f -s - --entitlements "$ROOT/FlowVoiceKeyboard/Supporting/FlowVoiceKeyboard.entitlements" "${PACKAGED}/PlugIns/FlowVoiceKeyboard.appex"
codesign -f -s - --entitlements "$ROOT/FlowVoice/Supporting/FlowVoice.entitlements" "${PACKAGED}"

echo "==> Check the package"
python3 - "$PACKAGED" << 'PY'
import pathlib, plistlib, subprocess, sys

app = pathlib.Path(sys.argv[1])
keyboard = app / "PlugIns" / "FlowVoiceKeyboard.appex"
settings = dict(line.strip().split(": ", 1) for line in pathlib.Path("project.yml").read_text().splitlines()
                if line.strip().startswith(("MARKETING_VERSION: ", "CURRENT_PROJECT_VERSION: ")))
expected = tuple(settings[key].strip('"') for key in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"))
bundles = [app, keyboard]
expected_group = "group.com.jugaltaneja.flowvoice"

for bundle in bundles:
    # Both read the word list from here. Without it they stop as soon as Hindi is converted.
    words = bundle / "FlowVoiceCore_FlowVoiceCore.bundle" / "Words.tsv"
    if not words.is_file() or words.stat().st_size < 3_000_000:
        raise SystemExit(f"{bundle.name} is missing its word list")
    subprocess.run(["codesign", "--verify", "--strict", str(bundle)], check=True)
    result = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)],
        check=True,
        capture_output=True,
    )
    entitlements = plistlib.loads(result.stdout) if result.stdout.strip() else {}
    groups = entitlements.get("com.apple.security.application-groups", [])
    if expected_group not in groups:
        raise SystemExit(f"{bundle.name} is missing the App Group entitlement: {groups!r}")
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    actual = (info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"))
    if actual != expected:
        raise SystemExit(f"{bundle.name} version {actual} differs from project {expected}")
    print(f"Verified {bundle.name} version {actual[0]} build {actual[1]}")
    minimum = str(info.get("MinimumOSVersion", ""))
    if not minimum.startswith("17"):
        raise SystemExit(f"{bundle.name} MinimumOSVersion is {minimum!r}")

keyboard_info = plistlib.loads((keyboard / "Info.plist").read_bytes())
extension = keyboard_info.get("NSExtension", {})
if extension.get("NSExtensionPointIdentifier") != "com.apple.keyboard-service":
    raise SystemExit(f"Keyboard extension point is wrong: {extension!r}")

actions_path = app / "Metadata.appintents" / "extract.actionsdata"
if not actions_path.is_file() or actions_path.stat().st_size == 0:
    raise SystemExit("Metadata.appintents/extract.actionsdata is missing or empty")

print("Keyboard, App Group entitlement, iOS 17, and App Intents metadata are present.")
PY

IPA="${ROOT}/FlowVoice.ipa"
rm -f "${IPA}"
(cd "${STAGE}" && zip -qry "${IPA}" Payload)
unzip -t "${IPA}" >/dev/null
echo "Wrote ${IPA}"
