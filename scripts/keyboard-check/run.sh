#!/usr/bin/env bash
# Types with the keyboard in a simulator and takes pictures of it.
# Pictures go to the given folder. The second argument is iPhone or iPad.
set -euo pipefail
kind="${2:-iPhone}"
out="$(mkdir -p "$1" && cd "$1" && pwd)"
cd "$(dirname "$0")"
xcodegen generate --spec project.yml
device="$(xcrun simctl list devices available -j | KIND="${kind}" python3 -c '
import json, os, sys
found = [(r, d["name"], d["udid"]) for r, ds in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in ds]
kind = os.environ["KIND"]
wanted = [f for f in found if f[1] in ("iPhone 17", "iPhone 17 Pro", "iPhone 16") or "iPad mini" in f[1]]
found = [f for f in wanted if kind in f[1]] or [f for f in found if kind in f[1]]
print(sorted(found)[-1][2])')"
xcodebuild build -project KeyboardCheck.xcodeproj -scheme KeyboardCheck -destination "id=${device}" -derivedDataPath build -quiet
app="$(find build/Build/Products -name KeyboardCheck.app -type d | head -n 1)"
xcrun simctl boot "${device}" || true
xcrun simctl bootstatus "${device}" -b > /dev/null
xcrun simctl spawn "${device}" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
xcrun simctl install "${device}" "${app}"
id=com.jugaltaneja.keyboardcheck
scenes="apple apple-amount keys typing swipe swiped press press-top accents undo numbers amount whole amount-wide search apple-search listening listening-paused emoji emoji-flags emoji-search"
if [ "${kind}" = iPad ]; then scenes="apple keys typing swipe pull press accents undo numbers amount whole amount-wide email search listening wide emoji emoji-search"; fi
for look in light dark; do
  xcrun simctl ui "${device}" appearance "${look}"
  for scene in ${scenes}; do
    xcrun simctl launch --terminate-running-process "${device}" "${id}" -scene "${scene}" > /dev/null
    sleep 5
    xcrun simctl io "${device}" screenshot "${out}/${look}-${scene}.png" > /dev/null 2>&1
  done
done
xcrun simctl launch --terminate-running-process "${device}" "${id}" -scene test > /dev/null
sleep 18
cat "$(xcrun simctl get_app_container "${device}" "${id}" data)/Documents/result.txt" | tee "${out}/result.txt"
grep -q '^PASS' "${out}/result.txt"
