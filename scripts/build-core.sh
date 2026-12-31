#!/bin/bash
# Builds Core for iPhone and packs it with its header. Needs a Mac with Xcode and Rust.
set -euo pipefail
cd "$(dirname "$0")/../Core"
out=${1:-$PWD/../PinionCore.zip}
target=aarch64-apple-ios
export IPHONEOS_DEPLOYMENT_TARGET=27.0
cargo build --release --locked --target $target --target-dir target
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/PinionCore"
cp target/$target/release/libpinion_core.a include/* "$work/PinionCore"
rm -f "$out"
(cd "$work" && zip -qrX "$out" PinionCore)
ls -l "$out" "$work/PinionCore"
# It can't read every part of the library, which is fine.
symbols=$(nm -gU "$work/PinionCore/libpinion_core.a" 2>/dev/null || true)
for name in $(grep -oE 'pinion_[a-z_]+\(' include/pinion_core.h | tr -d '('); do
    grep -q "_$name\$" <<< "$symbols" || { echo "$name is missing"; exit 1; }
done
shasum -a 256 "$out"
