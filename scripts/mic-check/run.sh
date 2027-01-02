#!/usr/bin/env bash
# Usage: run.sh <output folder> <iPhone|iPad> <test name>
# testTinyASR also needs SAMPLES, a folder of .wav recordings for the app to read.
# testDictationArrives and testScratchThat "speak" sentences made with the Mac's own voice; BOXES names the text boxes to try.
# One test for each simulator: it becomes very slow after a while of recording.
set -uo pipefail
kind="${2:-iPad}"
test="${3:-testMicrophoneButton}"
out="$(mkdir -p "$1" && cd "$1" && pwd)"
cd "$(dirname "$0")"
root="$(cd ../.. && pwd)"
keyboard=com.jugaltaneja.flowvoice.keyboard
app=com.jugaltaneja.flowvoice
device="$(xcrun simctl list devices available -j | KIND="${kind}" python3 -c '
import json, os, sys
f=[(r,d["name"],d["udid"]) for r,ds in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in ds if d["name"].startswith(os.environ["KIND"])]
f=[x for x in f if x[1]=="iPhone 17" or "iPad Air 11" in x[1] or "iPad Pro 11" in x[1]] or f
print(sorted(f)[-1][2])')"
xcrun simctl list devices | grep "${device}"
bash "${root}/scripts/get-tinyasr.sh" || exit 1
xcodegen generate --spec project.yml
(cd "${root}" && xcodegen generate)
xcodebuild build-for-testing -project MicCheck.xcodeproj -scheme MicCheck -destination "id=${device}" -derivedDataPath build -quiet CODE_SIGN_IDENTITY=- &
one=$!
flags=()
[[ "${test}" = testDictationArrives || "${test}" = testScratchThat ]] && flags=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) MICCHECK')
xcodebuild build -project "${root}/FlowVoice.xcodeproj" -scheme FlowVoice -configuration Release -destination "id=${device}" -derivedDataPath flow -quiet \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES -skipMacroValidation -skipPackagePluginValidation ${flags[@]+"${flags[@]}"} || exit 1
wait "${one}" || exit 1
flow="$(find flow/Build/Products -name FlowVoice.app -type d | head -n 1)"
codesign -d --entitlements - "${flow}/PlugIns/FlowVoiceKeyboard.appex" 2>&1 | tail -5
xcrun simctl boot "${device}"; xcrun simctl bootstatus "${device}" -b > /dev/null
xcrun simctl install "${device}" "${flow}"
xcrun simctl privacy "${device}" grant microphone "${app}"
xcrun simctl spawn "${device}" defaults write -g AppleKeyboards -array "${keyboard}" "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl spawn "${device}" defaults write -g AppleKeyboardsExpanded -int 1
xcrun simctl spawn "${device}" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
sleep 3
xcrun simctl shutdown "${device}"
db="${HOME}/Library/Developer/CoreSimulator/Devices/${device}/data/Library/TCC/TCC.db"
for entry in "kTCCServiceSpeechRecognition ${app}" "kTCCServiceSpeechRecognition ${keyboard}"; do
  set -- ${entry}
  sqlite3 "${db}" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,flags) values ('$1','$2',0,2,2,1,0)"
done
xcrun simctl boot "${device}"; xcrun simctl bootstatus "${device}" -b > /dev/null
# The colours are only wrong in the dark.
xcrun simctl ui "${device}" appearance dark
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
group="$(xcrun simctl get_app_container "${device}" "${app}" group.com.jugaltaneja.flowvoice)"
speak() {
  say -o "${out}/spoken.wav" --file-format=WAVE --data-format=LEI16@16000 "$2"
  python3 -I -c 'import sys,wave; w=wave.open(sys.argv[1]); open(sys.argv[2],"wb").write(w.readframes(w.getnframes())); print("Spoken:", w.getnframes()/w.getframerate(), "s")' "${out}/spoken.wav" "${group}/$1"
}
case "${test}" in
  testDictationArrives) speak mic-check.pcm "Please send the invoice to the office tomorrow morning." ;;
  testScratchThat) speak sentence.pcm "Please send the invoice to the office tomorrow morning."; speak scratch.pcm "Scratch that." ;;
esac
export TEST_RUNNER_FLOW_BOXES="${BOXES:-plain view refocus renew web}"
export TEST_RUNNER_FLOW_GROUP="${group}" TEST_RUNNER_FLOW_SAMPLES="${SAMPLES:-}"
# What iOS would count against the app and the keyboard.
(while sleep 1; do for p in $(pgrep -f "FlowVoice(Keyboard)?.app(ex)?/FlowVoice"); do
  echo "$(ps -o comm= -p "$p" | xargs basename) $(footprint -p "$p" 2>/dev/null | grep -m 1 -i 'footprint:')"; done; done > "${out}/memory.txt" 2>/dev/null) &
watch=$!
xcodebuild test-without-building -only-testing:"MicCheckTests/MicTests/${test}" -project MicCheck.xcodeproj -scheme MicCheck -destination "id=${device}" -derivedDataPath build -resultBundlePath "${out}/result.xcresult" > "${out}/test.log" 2>&1
status=$?
kill "${watch}"; echo "Most memory:"; for name in FlowVoice FlowVoiceKeyboard; do grep "^${name} " "${out}/memory.txt" | sort -t: -k2 -h | uniq | tail -2; done
grep -E "MIC [0-9bdst]|MIC alert|error:|passed|failed" "${out}/test.log"
xcrun xcresulttool export attachments --path "${out}/result.xcresult" --output-path "${out}/pictures"
sqlite3 "${db}" "select service,client,client_type,auth_value from access where client like '%flowvoice%'"
xcrun simctl spawn "${device}" log show --last 4m --style compact --predicate 'process CONTAINS "FlowVoice" OR (eventMessage CONTAINS[c] "flowvoice" AND messageType >= 16)' > "${out}/device.log" 2>&1
xcrun simctl spawn "${device}" log show --last 40m --style compact --predicate 'subsystem == "com.jugaltaneja.flowvoice"' | tee "${out}/return.log" | cut -c1-260
cp "${HOME}"/Library/Logs/DiagnosticReports/*FlowVoice* "${out}/" 2>/dev/null && echo "A crash report was written"
python3 -I - "${out}" <<'PY'
import glob, json, sys
for path in sorted(glob.glob(sys.argv[1] + "/*.ips"))[:2]:
    try:
        d = json.loads(open(path).read().split("\n", 1)[1])
        print("CRASH", d.get("procName"), d.get("exception"), d.get("asi"))
        for f in d["threads"][d["faultingThread"]]["frames"][:14]: print("  ", d["usedImages"][f["imageIndex"]].get("name"), f.get("symbol"), f.get("sourceFile"), f.get("sourceLine"))
    except Exception as error: print("CRASH unreadable", error)
PY
# Small copies for reading in the log, when asked for.
if [ -n "${SHOW:-}" ]; then
  python3 -I - "${out}/pictures" "${SHOW}" <<'PY'
import base64, json, pathlib, re, subprocess, sys
folder = pathlib.Path(sys.argv[1])
for test in json.loads((folder / "manifest.json").read_text()):
    for item in test["attachments"]:
        name = item["suggestedHumanReadableName"]
        if not re.match(sys.argv[2], name) or not item["exportedFileName"].endswith(".png"): continue
        subprocess.run(["sips", "-Z", "620", "-s", "format", "jpeg", "-s", "formatOptions", "35", str(folder / item["exportedFileName"]), "--out", "/tmp/small.jpg"], capture_output=True)
        print("PICTURE", name.split("_")[0].replace(" ", "-"), base64.b64encode(pathlib.Path("/tmp/small.jpg").read_bytes()).decode())
PY
fi
rm -rf "${out}/result.xcresult"
exit "${status}"
