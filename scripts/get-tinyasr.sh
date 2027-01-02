#!/usr/bin/env bash
# Builds TinyASR (Apache 2.0) from a fixed commit into Packages/OfflineSpeech/TinyASR.xcframework, for iPhone, iPad,
# the simulator and Mac checks. Run it once on a Mac before opening the project. It installs nothing outside the
# temporary folder: when Rust isn't there, a fixed version is downloaded from rust-lang.org and checked.
set -euo pipefail
commit=82df8aaa266baacd80f54f80459028dd24e55b31 # the same as Android/get-tinyasr.sh
rust=1.100.1
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/Packages/OfflineSpeech/TinyASR.xcframework"
# FlowVoice adds one function, for paragraphs in a finished text (scripts/tinyasr), and the small model it uses.
ours="$root/scripts/tinyasr"
built="$commit $(cat "$ours"/breaks.* | shasum -a 256 | cut -d' ' -f1)"
if [ -f "$out/commit" ] && [ "$(cat "$out/commit")" = "$built" ]; then echo "TinyASR is already built"; exit 0; fi
work="${TMPDIR:-/tmp}/flowvoice-tinyasr"
mkdir -p "$work"
source="$work/source-$commit"
if [ ! -d "$source" ]; then
  # The repository also holds 1.3 GB of models for other languages, which are not needed here.
  git clone --quiet --no-checkout --filter=blob:none https://github.com/dkaraush/tinyasr "$source"
  git -C "$source" sparse-checkout set --no-cone /Cargo.toml /src/ /include/ /LICENSE /models/tinypar.tpar.gz
  git -C "$source" checkout --quiet "$commit"
fi
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
cp "$ours/breaks.rs" "$source/src/"
gunzip -c "$source/models/tinypar.tpar.gz" > "$source/src/tinypar.tpar"
echo "0a1d94dd4580a67ba3a38946ff66681e2640bf02e411604410a12b6103896ac9  $source/src/tinypar.tpar" | shasum -a 256 -c -
grep -q '^mod breaks;' "$source/src/lib.rs" || echo 'mod breaks;' >> "$source/src/lib.rs"
if ! command -v rustup > /dev/null; then
  export RUSTUP_HOME="$work/rustup" CARGO_HOME="$work/cargo"
  if [ ! -x "$CARGO_HOME/bin/rustup" ]; then
    curl -fsSL --retry 3 https://static.rust-lang.org/rustup/archive/1.29.4/aarch64-apple-darwin/rustup-init -o "$work/rustup-init"
    echo "217d1f3386b158fa54c14e234bf59b060abfb955d511e2603e94ace0467796f8  $work/rustup-init" | shasum -a 256 -c -
    chmod +x "$work/rustup-init"
    "$work/rustup-init" -y --quiet --no-modify-path --profile minimal --default-toolchain none
  fi
  PATH="$CARGO_HOME/bin:$PATH"
fi
rustup toolchain install "$rust" --profile minimal --target aarch64-apple-ios,aarch64-apple-ios-sim,aarch64-apple-darwin > /dev/null
headers="$work/headers"
mkdir -p "$headers"
cp "$source"/include/tinyasr.h "$source"/include/tinylid.h "$ours/breaks.h" "$headers/"
printf 'module TinyASR {\n  header "tinyasr.h"\n  header "tinylid.h"\n  header "breaks.h"\n  export *\n}\n' > "$headers/module.modulemap"
libraries=()
for target in aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin; do
  IPHONEOS_DEPLOYMENT_TARGET=17.0 MACOSX_DEPLOYMENT_TARGET=14.0 cargo "+$rust" build --quiet --release --features c-api \
    --manifest-path "$source/Cargo.toml" --target "$target"
  libraries+=(-library "$source/target/$target/release/libtinyasr.a" -headers "$headers")
done
rm -rf "$root/Packages/OfflineSpeech/TinyASR.xcframework"
xcodebuild -create-xcframework "${libraries[@]}" -output "$out"
echo "$built" > "$out/commit"
