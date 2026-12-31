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
# A small program that uses all of it shows that it can be linked, and with what.
{ echo '#include "pinion_core.h"'; echo 'void *all[] = {'; grep -oE 'pinion_[a-z_]+\(' include/pinion_core.h | sed 's/(/,/'; echo '};'; echo 'int main(void) { return all[0] == 0; }'; } > "$work/test.c"
xcrun --sdk iphoneos clang -target arm64-apple-ios27.0 -Iinclude "$work/test.c" "$work/PinionCore/libpinion_core.a" \
    -framework Security -framework CoreFoundation -framework SystemConfiguration -Wl,-dead_strip -o "$work/test"
ls -l "$work/test"
shasum -a 256 "$out"
