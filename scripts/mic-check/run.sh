#!/usr/bin/env bash
# Usage: run.sh <output folder> <iPhone|iPad> <test name>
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
xcodebuild build -project "${root}/FlowVoice.xcodeproj" -scheme FlowVoice -configuration Release -destination "id=${device}" -derivedDataPath flow -quiet \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES -skipMacroValidation -skipPackagePluginValidation || exit 1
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
xcodebuild test-without-building -only-testing:"MicCheckTests/MicTests/${test}" -project MicCheck.xcodeproj -scheme MicCheck -destination "id=${device}" -derivedDataPath build -resultBundlePath "${out}/result.xcresult" > "${out}/test.log" 2>&1
status=$?
grep -E "MIC [0-9bs]|MIC alert|error:|passed|failed" "${out}/test.log"
xcrun xcresulttool export attachments --path "${out}/result.xcresult" --output-path "${out}/pictures"
sqlite3 "${db}" "select service,client,client_type,auth_value from access where client like '%flowvoice%'"
xcrun simctl spawn "${device}" log show --last 4m --style compact --predicate 'process CONTAINS "FlowVoice" OR (eventMessage CONTAINS[c] "flowvoice" AND messageType >= 16)' > "${out}/device.log" 2>&1
xcrun simctl spawn "${device}" log show --last 20m --style compact --predicate 'subsystem == "com.jugaltaneja.flowvoice"' | tee "${out}/return.log" | cut -c1-200
cp "${HOME}"/Library/Logs/DiagnosticReports/*FlowVoice* "${out}/" 2>/dev/null && echo "A crash report was written"
rm -rf "${out}/result.xcresult"
exit "${status}"
