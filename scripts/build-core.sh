#!/bin/bash
# Builds Core and packs it with its header. Needs a Mac with Xcode and Rust.
# usage: scripts/build-core.sh iphoneos|iphonesimulator <zip>
set -euo pipefail
platform=$1 out=$2
cd "$(dirname "$0")/../Core"
export IPHONEOS_DEPLOYMENT_TARGET=27.0
case $platform in
    iphoneos) target=aarch64-apple-ios triple=arm64-apple-ios27.0;;
    iphonesimulator) target=aarch64-apple-ios-sim triple=arm64-apple-ios27.0-simulator;;
esac
rustup target add $target
cargo build --release --locked --target $target --target-dir target
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/$platform"
cp target/$target/release/libpinion_core.a include/* "$work/$platform"
rm -f "$out"
(cd "$work" && zip -qrX "$out" $platform)

# A small program that uses all of it shows that it can be linked, and with what.
{ echo '#include "pinion_core.h"'; echo 'void *all[] = {'; grep -oE 'pinion_[a-z_]+\(' include/pinion_core.h | sed 's/(/,/'; echo '};'; echo 'int main(void) { return all[0] == 0; }'; } > "$work/test.c"
xcrun --sdk $platform clang -target $triple -Iinclude "$work/test.c" "$work/$platform/libpinion_core.a" \
    -framework Security -framework CoreFoundation -framework SystemConfiguration -Wl,-dead_strip -o "$work/test"
ls -l "$work/test" "$out"
shasum -a 256 "$out"
