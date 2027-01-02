#!/usr/bin/env bash
# Publishes the Android build that was tested on a phone, byte for byte, in a release of its own. Android/tested.txt names it.
# The release is never marked as the latest one, because that is where people find the iPhone and Windows apps.
# Needs GH_TOKEN, GH_REPO and GITHUB_SHA, and the whole history. With ONLY_CHECK=true it stops before publishing.
set -euo pipefail
value() { sed -n "s/^$1=//p" Android/tested.txt; }
version="$(sed -n 's/^ *versionName = "\([0-9.]*\)".*/\1/p' Android/app/build.gradle.kts)"
tag="android-v${version}"
test -n "${version}"
if gh release view "${tag}" > /dev/null 2>&1; then
  echo "Release ${tag} already exists, so nothing new is published."
  exit 0
fi
commit="$(value commit)"
if [ "$(value version)" != "${version}" ] || ! git diff --quiet "${commit}" HEAD -- Android/app Android/build.gradle.kts Android/settings.gradle.kts Android/gradle.properties Android/get-tinyasr.sh Android/paragraphs.rs; then
  echo "::notice::The app has changed since the build in Android/tested.txt, so nothing is published. Test a new build on a phone and name it there."
  exit 0
fi

notes="${PWD}/.github/android-release-notes.md"
test -s "${notes}"
apk="FlowVoice-Android-${version}.apk"
folder="$(mktemp -d)"
gh run download "$(value run)" -n FlowVoice-Android-test -D "${folder}"
mv "${folder}/FlowVoice-Android-test.apk" "${folder}/${apk}"
echo "$(value sha256)  ${folder}/${apk}" | sha256sum -c -
tools="$(ls -d "${ANDROID_HOME}"/build-tools/* | sort -V | tail -n 1)"
"${tools}/aapt2" dump badging "${folder}/${apk}" | grep -F "versionName='${version}'"
"${tools}/apksigner" verify --print-certs "${folder}/${apk}" | grep -F "$(value certificate)"
cd "${folder}"
sha256sum "${apk}" > SHA256SUMS.txt
if [ "${ONLY_CHECK:-false}" = true ]; then
  echo "${apk} is the tested build and ready to publish as ${tag}. Only main publishes it."
  exit 0
fi

latest() { gh api "repos/${GH_REPO}/releases/latest" --jq .tag_name; }
before="$(latest)"
gh release create "${tag}" "${apk}" SHA256SUMS.txt --target "${GITHUB_SHA}" --title "FlowVoice Android ${version}" --notes-file "${notes}" --latest=false
mkdir verify
gh release download "${tag}" -D verify
(cd verify && sha256sum -c SHA256SUMS.txt)
test "$(latest)" = "${before}"
echo "Published ${apk} on ${tag}. The latest release is still ${before}."
