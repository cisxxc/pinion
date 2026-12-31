#!/bin/bash
# Gets the Rust part of Pinion, which is built separately as it takes a while and rarely changes. See Core and core.yml.
# usage: scripts/get-core.sh [iphoneos|iphonesimulator]
set -euo pipefail
version=5
platform=${1:-iphoneos}
case $platform in
    iphoneos) sum=bee0f16a69b6651788868d06861d34de0a42ded515f2f146c99d4d8f43538ad1;;
    iphonesimulator) sum=2bb4fe17a31549fee8e74abf820314c1fa4b657306a6407ac7f6c3fbeba66f19;;
esac
folder="$(cd "$(dirname "$0")/.." && pwd)/App/PinionCore"
[ "$(cat "$folder/$platform/version" 2>/dev/null)" = "$version" ] && exit
zip=$(mktemp)
trap 'rm -f "$zip"' EXIT
curl -fsSL --retry 3 -o "$zip" "https://github.com/cisxxc/pinion/releases/download/core-$version/PinionCore-$platform.zip"
echo "$sum  $zip" | shasum -a 256 -c - > /dev/null || { echo "The core isn't what it should be"; exit 1; }
rm -rf "$folder/$platform"
mkdir -p "$folder"
unzip -q "$zip" -d "$folder"
echo $version > "$folder/$platform/version"
