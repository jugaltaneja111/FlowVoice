#!/usr/bin/env bash
# Publishes the Windows installer found in the given folder. Needs GH_TOKEN, GH_REPO and GITHUB_SHA.
set -euo pipefail
folder="$1"
windows="$(sed -n 's:.*<Version>\([0-9.]*\)</Version>.*:\1:p' Windows/FlowVoice.csproj | head -n 1)"
iphone="$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([0-9.]*\)"\{0,1\} *$/\1/p' project.yml | head -n 1)"
exe="FlowVoice-Setup-${windows}-x64.exe"
test -n "${windows}" && test -n "${iphone}" && test -s "${folder}/${exe}"

published="$(gh api --paginate "repos/${GH_REPO}/releases" --jq '.[] | select(.draft | not) | .assets[].name')"
if grep -qxF "${exe}" <<< "${published}"; then
  echo "${exe} is already published. Raise the version in Windows/FlowVoice.csproj and Windows/Setup.iss for a new one."
  exit 0
fi

# The iPhone build creates this release and can finish later than this one.
tag="v${iphone}"
for attempt in $(seq 60); do
  gh release view "${tag}" > /dev/null 2>&1 && break
  if [ "${attempt}" = 60 ]; then
    echo "::error::Release ${tag} did not appear. Check the iPhone build, then run this workflow again."
    exit 1
  fi
  sleep 60
done

cd "${folder}"
gh release download "${tag}" -p FlowVoice.ipa
sha256sum "${exe}" FlowVoice.ipa > SHA256SUMS.txt
if gh release view "${tag}" --json assets --jq '.assets[].name' | grep -q '^FlowVoice-Setup-'; then
  tag="windows-v${windows}"
  notes="${GITHUB_WORKSPACE:-$OLDPWD}/.github/windows-release-notes.md"
  test -s "${notes}" || { notes=notes.md; echo "FlowVoice for Windows ${windows}. The iPhone app is unchanged." > "${notes}"; }
  gh release create "${tag}" "${exe}" FlowVoice.ipa SHA256SUMS.txt --target "${GITHUB_SHA}" \
    --title "FlowVoice Windows ${windows} · iPhone ${iphone}" --notes-file "${notes}"
else
  gh release upload "${tag}" "${exe}" SHA256SUMS.txt
fi

mkdir verify
gh release download "${tag}" -D verify
(cd verify && sha256sum -c SHA256SUMS.txt)
echo "Published ${exe} on ${tag}"
