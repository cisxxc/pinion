#!/bin/bash
# Builds ElleKit from its own source and packs it as App/Pinion/ElleKit.zip, which is what mods use to
# change how an app works. It's kept in the repository, so this only has to run for a new version.
# Needs a Mac with Xcode.
set -euo pipefail
version=v1.1.3
commit=24033cc3cfa78cfd64908fc9f4b63f1880adeb93
out=${1:-$(cd "$(dirname "$0")/.." && pwd)/App/Pinion/ElleKit.zip}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

git clone -q --depth 1 --branch $version https://github.com/tealbathingsuit/ellekit.git "$work/source"
cd "$work/source"
# A tag can be moved, but not to the same commit.
[ "$(git rev-parse HEAD)" = $commit ] || { echo "$version isn't the commit it was"; exit 1; }
xcodebuild -scheme ellekit -configuration Release -destination 'generic/platform=iOS' BUILD_DIR="$work/build" \
    ARCHS=arm64 IPHONEOS_DEPLOYMENT_TARGET=15.0 CODE_SIGNING_ALLOWED=NO > "$work/log" 2>&1 || { grep -E 'error|BUILD' "$work/log" | sort -u | head -40; exit 1; }

# Mods look for it under the name of what it replaces.
name=CydiaSubstrate
folder="$work/$name.framework"
mkdir "$folder"
lipo "$work/build/Release-iphoneos/libellekit.dylib" -thin arm64 -output "$folder/$name" 2>/dev/null || cp "$work/build/Release-iphoneos/libellekit.dylib" "$folder/$name"
strip -x "$folder/$name"
install_name_tool -id "@rpath/$name.framework/$name" "$folder/$name"
codesign --remove-signature "$folder/$name" 2>/dev/null || true
cp LICENSE "$folder/LICENSE"
plutil -create binary1 "$folder/Info.plist"
for pair in CFBundleIdentifier=io.github.cisxxc.pinion.ellekit CFBundleExecutable=$name CFBundleName=ElleKit CFBundlePackageType=FMWK \
    CFBundleShortVersionString=${version#v} CFBundleVersion=${version#v} MinimumOSVersion=15.0 CFBundleInfoDictionaryVersion=6.0; do
    plutil -insert "${pair%%=*}" -string "${pair#*=}" "$folder/Info.plist"
done
otool -L "$folder/$name"
nm -gU "$folder/$name" | grep -E '_(MSHook|LHHook|MSGetImage|MSFindSymbol)'
rm -f "$out"
(cd "$work" && zip -qrX "$out" $name.framework)
ls -l "$out"; shasum -a 256 "$out"
