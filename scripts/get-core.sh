#!/bin/bash
# Gets the Rust part of Pinion, which is built separately as it takes a while and rarely changes. See Core and core.yml.
# usage: scripts/get-core.sh [iphoneos|iphonesimulator]
set -euo pipefail
version=8
platform=${1:-iphoneos}
case $platform in
    iphoneos) sum=f8bd3fbbc36e81ac3210ea8415f137a96c2d57956ac96a27cfca81de78b02701;;
    iphonesimulator) sum=887a5d3507ea139e4ffe9de848243b26f9230c8ad20f7083d8cfa629290722ff;;
esac
folder="$(cd "$(dirname "$0")/.." && pwd)/App/PinionCore"
[ "$(cat "$folder/$platform/version" 2>/dev/null)" = "$version" ] && exit
zip=$(mktemp)
trap 'rm -f "$zip"' EXIT
curl -fsSL --retry 3 -o "$zip" "https://github.com/cisxxc/pinion/releases/download/core-$version/PinionCore-$platform.zip" || {
    echo "::error::Couldn't get core $version. Its release, core-$version, has to stay on GitHub, or nothing can be built."; exit 1; }
echo "$sum  $zip" | shasum -a 256 -c - > /dev/null || { echo "The core isn't what it should be"; exit 1; }
rm -rf "$folder/$platform"
mkdir -p "$folder"
unzip -q "$zip" -d "$folder"
echo $version > "$folder/$platform/version"
