#!/usr/bin/env bash
# Trial only. Installs 2.10.0, lets it download TinyASR, then installs this version over it, as an update does.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"; old=/tmp/old; out=/tmp/update; mkdir -p "$out"
git -C "$root" worktree add -f "$old" v2.10.0 > /dev/null 2>&1 || exit 1
python3 - "$root/scripts/mic-check/MicTests.swift" <<'P'
import sys
p = sys.argv[1]; s = open(p).read(); i = s.rindex("}")
open(p, "w").write(s[:i] + '''
    func testBeforeUpdate() { useTinyASR(XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")) }
    func testAfterUpdate() {
        let flow = XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")
        flow.launch()
        XCTAssertTrue(flow.buttons["Settings"].firstMatch.waitForExistence(timeout: 30))
        flow.buttons["Settings"].firstMatch.tap(); sleep(2)
        let page = flow.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Transcription'")).firstMatch
        XCTAssertTrue(page.label.contains("TinyASR"), page.label)
        page.tap(); sleep(2)
        picture("u1 after update")
        XCTAssertEqual(flow.switches["Use TinyASR"].firstMatch.value as? String, "1")
        let row = flow.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Languages,'")).firstMatch
        print("MIC update: \\\\(row.label)")
        XCTAssertTrue(row.label.contains("English, Hindi"), row.label)
        row.tap(); sleep(2)
        picture("u2 languages")
        XCTAssertEqual(flow.buttons["English"].firstMatch.value as? String, "On")
        XCTAssertEqual(flow.buttons["Hindi"].firstMatch.value as? String, "On")
    }
}
''')
P
cd "$root"
bash scripts/get-tinyasr.sh || exit 1
mkdir -p "$old/Packages/OfflineSpeech"; cp -R Packages/OfflineSpeech/TinyASR.xcframework "$old/Packages/OfflineSpeech/"
xcodegen generate > /dev/null; (cd "$old" && xcodegen generate > /dev/null); (cd scripts/mic-check && xcodegen generate --spec project.yml > /dev/null)
device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print([d["udid"] for r,ds in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if d["name"]=="iPhone 17"][-1])')"
for v in "$old" "$root"; do
  xcodebuild build -project "$v/FlowVoice.xcodeproj" -scheme FlowVoice -configuration Release -destination "id=$device" -derivedDataPath "$v/flow" -quiet \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES -skipMacroValidation -skipPackagePluginValidation 2>&1 | grep error: ; done
xcodebuild build-for-testing -project scripts/mic-check/MicCheck.xcodeproj -scheme MicCheck -destination "id=$device" -derivedDataPath "$out/tests" -quiet CODE_SIGN_IDENTITY=- 2>&1 | grep error:
xcrun simctl boot "$device"; xcrun simctl bootstatus "$device" -b > /dev/null
status=0
for step in "$old testBeforeUpdate" "$root testAfterUpdate"; do
  set -- $step
  app="$(find "$1/flow/Build/Products" -name FlowVoice.app -type d | head -1)"; plutil -extract CFBundleShortVersionString raw "$app/Info.plist"
  xcrun simctl install "$device" "$app"
  xcodebuild test-without-building -only-testing:"MicCheckTests/MicTests/$2" -project scripts/mic-check/MicCheck.xcodeproj -scheme MicCheck -destination "id=$device" -derivedDataPath "$out/tests" -resultBundlePath "$out/$2.xcresult" > "$out/$2.log" 2>&1 || status=1
  grep -E "MIC update|error:|Test Case.*(passed|failed)" "$out/$2.log"
done
data="$(xcrun simctl get_app_container "$device" com.jugaltaneja.flowvoice data)"; ls -lR "$data/Library/Application Support/TinyASR" | grep -E 'tzf|onnx|bin'
xcrun xcresulttool export attachments --path "$out/testAfterUpdate.xcresult" --output-path "$out/pictures"
for f in "$out"/pictures/*.png; do sips -Z 620 -s format jpeg -s formatOptions 35 "$f" --out /tmp/s.jpg > /dev/null; echo "PICTURE $(basename "$f" .png | cut -c1-8) $(base64 -i /tmp/s.jpg)"; done
exit $status
