#!/bin/bash
# Gets the Rust part of Pinion, which is built separately as it takes a while and rarely changes. See Core and core.yml.
# usage: scripts/get-core.sh [iphoneos|iphonesimulator]
set -euo pipefail
version=4
platform=${1:-iphoneos}
case $platform in
    iphoneos) sum=ceb31a1c1d4276fa5106af1ae1802aff916abb9eeb9fb17e81253aba8cc6636c;;
    iphonesimulator) sum=a28b150c72e50cb7e9212faeb89491934ce8f59f8537ac6a6b115a50ab6ef0e7;;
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
