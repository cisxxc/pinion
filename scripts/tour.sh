#!/bin/bash
# Makes what the readme shows: recordings and pictures of Pinion with made-up apps, and timings with real ones.
# Needs a Mac with Xcode. The recordings still have to be turned into GIFs, which scripts/readme-media.py does.
#
# usage: scripts/tour.sh <folder to put them in>       (with ONLY=1, just the update)
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1"; out=$(cd "$1" && pwd)
id=io.github.cisxxc.pinion
work=$(mktemp -d); device=; server=
trap '[ -z "$server" ] || kill $server 2>/dev/null; [ -z "$device" ] || { xcrun simctl shutdown "$device"; xcrun simctl delete "$device"; } 2>/dev/null; rm -rf "$work"' EXIT

echo "== made-up apps, and a certificate for them"
openssl=/usr/bin/openssl
cat > "$work/ids.cnf" <<'CNF'
[req]
distinguished_name = name
prompt = no
[name]
CN = Apple Development: Robin Finch
OU = TESTTEAM01
[authority]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign
[leaf]
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
$openssl req -x509 -newkey rsa:2048 -nodes -days 400 -config "$work/ids.cnf" -extensions authority -subj "/CN=Tour Authority" -keyout "$work/ca.key" -out "$work/ca.pem" 2>/dev/null
$openssl req -newkey rsa:2048 -nodes -config "$work/ids.cnf" -keyout "$work/key.pem" -out "$work/leaf.csr" 2>/dev/null
$openssl x509 -req -in "$work/leaf.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -set_serial 7 -days 365 -extfile "$work/ids.cnf" -extensions leaf -out "$work/cert.pem" 2>/dev/null
$openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -certfile "$work/ca.pem" -out "$work/Certificate.p12" -passout pass:wings
$openssl x509 -in "$work/cert.pem" -outform DER -out "$work/cert.der"
echo 'int main(void) { return 0; }' | xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=27.0 -x c - -o "$work/app"
echo 'int night(void) { return 1; }' | xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=27.0 -dynamiclib -x c - -install_name @rpath/NightReader.dylib -o "$work/NightReader.dylib"
python3 - "$work" App/Tour/Icons <<'END'
import datetime, json, os, plistlib, shutil, sys, zipfile
work, icons = sys.argv[1:3]
soon = datetime.datetime.now() + datetime.timedelta(days=330)
plistlib.dump({
    "Name": "Robin’s iPhone Apps", "TeamIdentifier": ["TESTTEAM01"], "ExpirationDate": soon, "ProvisionedDevices": ["1"],
    "DeveloperCertificates": [open(work + "/cert.der", "rb").read()],
    "Entitlements": {"application-identifier": "TESTTEAM01.*", "get-task-allow": True},
}, open(work + "/Profile.mobileprovision", "wb"))
os.makedirs(work + "/web")
apps = {
    "Reader": ("Books and articles, without the clutter", "2.4", "2.5", 31), "Podcasts": ("Every show you follow", "5.1", "5.1", 48),
    "Weather": ("Rain, mostly", "1.9", "1.9", 12), "Arcade": ("Forty tiny games", "3.0", "3.0", 90),
    "Sketchpad": ("A pencil and some paper", "1.2", "1.2", 9), "Timer": ("It counts down", "1.0", "1.0", 4),
}
def ipa(path, name, version, megabytes):
    info = {
        "CFBundleIdentifier": "com.example." + name.lower(), "CFBundleExecutable": name, "CFBundleDisplayName": name, "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": version, "MinimumOSVersion": "17.0", "UIDeviceFamily": [1], "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": ["Icon60x60"]}},
    }
    with zipfile.ZipFile(path, "w") as archive:
        base = f"Payload/{name}.app/"
        archive.writestr(base + "Info.plist", plistlib.dumps(info))
        archive.write(work + "/app", base + name)
        archive.write(f"{icons}/{name}.png", base + "Icon60x60@3x.png")
        archive.writestr(base + "content.bin", os.urandom(megabytes << 20))
def listing(name, newest):
    about, old, new, size = apps[name]
    versions = [(old, "2026-11-20", "Smaller fixes.")]
    if newest and new != old: versions.insert(0, (new, "2026-12-30", "Highlights sync between your devices, and pages turn faster."))
    return {
        "name": name, "bundleIdentifier": "com.example." + name.lower(), "developerName": "Example Apps", "subtitle": about, "localizedDescription": about + ".",
        "iconURL": f"http://127.0.0.1:8177/{name}.png",
        "versions": [{"version": v, "date": d, "localizedDescription": n, "size": size << 20, "downloadURL": f"http://127.0.0.1:8177/{name}-{v}.ipa"} for v, d, n in versions],
    }
for name, (_, old, new, size) in apps.items():
    ipa(f"{work}/{name}.ipa", name, old, size)
    shutil.copy(f"{icons}/{name}.png", work + "/web")
ipa(work + "/web/Reader-2.5.ipa", "Reader", "2.5", 33)
feed = lambda name, icon, names, newest: {"name": name, "iconURL": f"http://127.0.0.1:8177/{icon}.png", "apps": [listing(n, newest) for n in names]}
for file, newest in ("apps", False), ("later", True): json.dump(feed("Example Apps", "Sketchpad", list(apps), newest), open(f"{work}/web/{file}.json", "w"))
json.dump(feed("Tiny Tools", "Timer", ["Timer", "Weather"], False), open(work + "/web/more.json", "w"))
with zipfile.ZipFile(work + "/Night Reader.zip", "w") as archive: archive.write(work + "/NightReader.dylib", "NightReader.dylib")
END

echo "== the app, built the way it's released but with the tour in it"
mkdir -p .build
read -r kind runtime <<< "$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
runtime, kind = max((r, d["deviceTypeIdentifier"]) for r, l in devices.items() if "iOS-27" in r for d in l if re.fullmatch(r"iPhone \d+ Pro", d["name"]))
print(kind, runtime)')"
device=$(xcrun simctl create "Pinion Tour" "$kind" "$runtime")
xcrun simctl boot "$device"; xcrun simctl bootstatus "$device" -b > /dev/null
xcodebuild -project App/Pinion.xcodeproj -scheme Pinion -configuration Release -destination "id=$device" -derivedDataPath .build/tour \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG build > .build/tour.log 2>&1 || { grep error: .build/tour.log | sort -u; exit 1; }
xcodebuild -project App/Tour/Tour.xcodeproj -scheme Tour -destination "id=$device" -derivedDataPath .build/tour-tests build-for-testing > .build/tour.log 2>&1 || { grep error: .build/tour.log | sort -u; exit 1; }
xcrun simctl install "$device" .build/tour/Build/Products/Release-iphonesimulator/Pinion.app
documents=$(xcrun simctl get_app_container "$device" $id data)/Documents
mkdir -p "$documents"; cp "$work"/{*.ipa,*.zip,Certificate.p12,Profile.mobileprovision} "$documents"; cp -R "$work/web" "$documents"
python3 -m http.server 8177 --bind 127.0.0.1 --directory "$documents/web" > /dev/null 2>&1 &
server=$!
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
# Skips what the keyboard says the first time.
for key in DidShowContinuousPathIntroduction DidShowGestureKeyboardIntroduction; do
    for domain in com.apple.keyboard.preferences com.apple.Preferences; do xcrun simctl spawn "$device" defaults write $domain $key -bool true; done
done
# Has it make its local certificate, and trusts that.
xcrun simctl launch --console-pty --terminate-running-process "$device" $id --self-check > /dev/null || true
xcrun simctl keychain "$device" add-root-cert "$documents/authority.cer"

if [ -z "${ONLY:-}" ]; then
echo "== timings"
mkdir -p "$documents/bench"
for app in khcrysalis/Feather/2.10.1/Feather.ipa ${BENCH:-}; do
    IFS=/ read -r owner project tag file <<< "$app"
    for name in "v$tag" "$tag"; do
        curl -sfL "https://github.com/$owner/$project/releases/download/$name/$file" -o "$documents/bench/$project.ipa" && break
    done
    [ -f "$documents/bench/$project.ipa" ] || echo "no $project to time"
done
xcrun simctl launch --console-pty --terminate-running-process "$device" $id --bench > /dev/null || true
{ sysctl -n machdep.cpu.brand_string hw.ncpu; cat "$documents/bench.txt"; echo; } | tee "$out/bench.txt"
rm -rf "$documents/bench"
fi

record() {
    xcrun simctl io "$device" recordVideo --codec h264 --force "$out/$1.mp4" 2> "$work/recorder" &
    local recorder=$!
    until grep -q "Recording started" "$work/recorder"; do sleep 0.05; done
    local began; began=$(python3 -c 'import time; print(time.time())')
    run_test "$2" || { kill -INT $recorder; wait $recorder || true; return 1; }
    kill -INT $recorder; wait $recorder || true
    python3 - "$began" "$work/test" > "$out/$1.txt" <<'END'
import re, sys
times = dict(re.findall(r"tour (start|end) ([0-9.]+)", open(sys.argv[2]).read()))
print(*(round(float(times[k]) - float(sys.argv[1]), 2) for k in ("start", "end")))
END
    echo "$1: $(cat "$out/$1.txt")"
}
run_test() {
    xcodebuild -project App/Tour/Tour.xcodeproj -scheme Tour -destination "id=$device" -derivedDataPath .build/tour-tests -only-testing:"Tour/Tour/$1" test-without-building > "$work/test" 2>&1 ||
        { grep -E 'error:|failed' "$work/test" | head; xcrun simctl io "$device" screenshot "$out/failed-$1.png"; return 1; }
}
echo "== recordings"
failed=0
[ -n "${ONLY:-}" ] || record onboarding testOnboarding || failed=1
run_test testAllowNotifications || failed=1
record update testUpdate || failed=1
cat "$documents/update.txt" || true; echo
ls -t ~/Library/Logs/DiagnosticReports 2>/dev/null | head -5
[ -z "${ONLY:-}" ] || { grep -iE "notif|banner|available" "$work/test" | head -20; exit $failed; }
record appearance testAppearance || failed=1

echo "== pictures"
for look in light dark; do
    xcrun simctl ui "$device" appearance $look
    for screen in library source signing mods appearance about; do
        xcrun simctl launch --terminate-running-process "$device" $id --tour --filled $screen > /dev/null
        sleep 6
        xcrun simctl io "$device" screenshot "$out/$screen-$look.png" 2> /dev/null
    done
done
exit $failed
