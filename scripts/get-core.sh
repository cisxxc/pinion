#!/bin/bash
# Gets the Rust part of Pinion, which is built separately as it takes a while and rarely changes. See Core and core.yml.
# usage: scripts/get-core.sh [iphoneos|iphonesimulator]
set -euo pipefail
version=7
platform=${1:-iphoneos}
case $platform in
    iphoneos) sum=f1a7686660d2ff53e11ef1fec1a993ffe1a80382af858f20aa0a93ff32c35fa4;;
    iphonesimulator) sum=429d954e775c404bc45fd6ffd9e36c952b0ccfda2af5a4db65d4c2fd93eb1e72;;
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
