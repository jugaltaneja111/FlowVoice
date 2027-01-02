#!/bin/bash
# Builds TinyASR (Apache 2.0) from a fixed commit for the Android app. Needs Rust and ANDROID_NDK_HOME.
# Usage: get-tinyasr.sh arm64-v8a [x86_64]
set -euo pipefail
commit=82df8aaa266baacd80f54f80459028dd24e55b31
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/app/libs/tinyasr"
source="${TMPDIR:-/tmp}/tinyasr-$commit"
if [ ! -d "$source" ]; then
  git clone --quiet https://github.com/dkaraush/tinyasr "$source"
  git -C "$source" checkout --quiet "$commit"
fi
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
# FlowVoice adds one thing to it: paragraphs in a text that is already written.
git -C "$source" checkout --quiet -- src/ffi.rs
cat "$here/paragraphs.rs" >> "$source/src/ffi.rs"
# The small model for that (0.8 MB) comes from the same commit and goes into the app.
mkdir -p "$out/include" "$out/assets"
gunzip -c "$source/models/tinypar.tpar.gz" > "$out/assets/tinypar.tpar"
echo "0a1d94dd4580a67ba3a38946ff66681e2640bf02e411604410a12b6103896ac9  $out/assets/tinypar.tpar" | sha256sum -c --quiet
cp "$source"/include/*.h "$out/include/"
bin="$(ls -d "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/bin)"
for abi in "$@"; do
  case "$abi" in
    arm64-v8a) target=aarch64-linux-android ;;
    x86_64) target=x86_64-linux-android ;;
    *) echo "Unknown kind of phone: $abi" >&2; exit 1 ;;
  esac
  rustup target add "$target" > /dev/null
  name="CARGO_TARGET_$(echo "$target" | tr 'a-z-' 'A-Z_')_LINKER"
  env "$name=$bin/${target}30-clang" cargo build --quiet --manifest-path "$source/Cargo.toml" --release --features c-api --target "$target"
  mkdir -p "$out/$abi"
  cp "$source/target/$target/release/libtinyasr.a" "$out/$abi/"
  ls -l "$out/$abi/libtinyasr.a"
done
