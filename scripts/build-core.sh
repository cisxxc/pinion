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
nm -gU "$work/PinionCore/libpinion_core.a" 2>/dev/null | grep ' T _pinion_' | sort
shasum -a 256 "$out"
