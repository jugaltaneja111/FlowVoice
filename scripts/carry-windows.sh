#!/usr/bin/env bash
# Adds the current Windows installer to a new iPhone release when Windows itself has not changed,
# so every release has both apps. Needs GH_TOKEN, GH_REPO and VERSION (the iPhone version).
set -euo pipefail
windows="$(sed -n 's:.*<Version>\([0-9.]*\)</Version>.*:\1:p' Windows/FlowVoice.csproj | head -n 1)"
exe="FlowVoice-Setup-${windows}-x64.exe"
tag="v${VERSION}"
test -n "${windows}"
if gh release view "${tag}" --json assets --jq '.assets[].name' | grep -q '^FlowVoice-Setup-'; then
  echo "${tag} already has a Windows installer."
  exit 0
fi
source="$(gh api --paginate "repos/${GH_REPO}/releases" \
  --jq ".[] | select(.draft | not) | select(any(.assets[]; .name == \"${exe}\")) | .tag_name")"
source="${source%%$'\n'*}"
if [ -z "${source}" ]; then
  echo "${exe} is new, so the Windows build publishes it."
  exit 0
fi
folder="$(mktemp -d)"
cd "${folder}"
gh release download "${source}" -p "${exe}" -p SHA256SUMS.txt
grep -F " ${exe}" SHA256SUMS.txt | sha256sum -c -
gh release download "${tag}" -p FlowVoice.ipa
sha256sum "${exe}" FlowVoice.ipa > SHA256SUMS.txt
gh release upload "${tag}" "${exe}" SHA256SUMS.txt
echo "Added ${exe} from ${source} to ${tag}"
