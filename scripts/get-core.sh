#!/bin/bash
# Gets the Rust part of Pinion, which is built separately as it takes a while and rarely changes. See Core and core.yml.
# usage: scripts/get-core.sh [iphoneos|iphonesimulator]
set -euo pipefail
version=3
platform=${1:-iphoneos}
case $platform in
    iphoneos) sum=59e8724f30a2984e3a4abb5a5e5b2d8f9557b4c0488d39ed1cf1218e488b6984;;
    iphonesimulator) sum=81fff73b32765b266927ae8d30ac51500ac2fe593044c3a595f90212bd1dbd14;;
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
