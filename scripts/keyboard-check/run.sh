#!/usr/bin/env bash
# Types with the keyboard in a simulator and takes pictures of it. Pictures go to the given folder.
set -euo pipefail
out="$(mkdir -p "$1" && cd "$1" && pwd)"
cd "$(dirname "$0")"
xcodegen generate --spec project.yml
device="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [(r, d["name"], d["udid"]) for r, ds in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in ds]
phones = [f for f in found if f[1] in ("iPhone 17", "iPhone 17 Pro", "iPhone 16")] or [f for f in found if "iPhone" in f[1]]
print(sorted(phones)[-1][2])')"
xcodebuild build -project KeyboardCheck.xcodeproj -scheme KeyboardCheck -destination "id=${device}" -derivedDataPath build -quiet
app="$(find build/Build/Products -name KeyboardCheck.app -type d | head -n 1)"
xcrun simctl boot "${device}" || true
xcrun simctl bootstatus "${device}" -b > /dev/null
xcrun simctl spawn "${device}" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
xcrun simctl install "${device}" "${app}"
id=com.jugaltaneja.keyboardcheck
for look in light dark; do
  xcrun simctl ui "${device}" appearance "${look}"
  for scene in apple keys typing press press-top accents numbers search apple-search listening listening-paused; do
    xcrun simctl launch --terminate-running-process "${device}" "${id}" -scene "${scene}" > /dev/null
    sleep 5
    xcrun simctl io "${device}" screenshot "${out}/${look}-${scene}.png" > /dev/null 2>&1
  done
done
xcrun simctl launch --terminate-running-process "${device}" "${id}" -scene test > /dev/null
sleep 12
cat "$(xcrun simctl get_app_container "${device}" "${id}" data)/Documents/result.txt" | tee "${out}/result.txt"
grep -q '^PASS' "${out}/result.txt"
