#!/bin/bash
# Takes the pictures for the website: every screen that it shows, in dark mode, with sample apps in Pinion.
# The certificates are made up on the spot and thrown away. Needs a Mac with Xcode. Actions › Check runs it as well.
#
# usage: scripts/pictures.sh <folder to put them in>
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1"; out=$(cd "$1" && pwd)
id=io.github.cisxxc.pinion
work=$(mktemp -d); device=; server=
trap '[ -z "$server" ] || kill $server 2>/dev/null; [ -z "$device" ] || { xcrun simctl shutdown "$device"; xcrun simctl delete "$device"; } 2>/dev/null; rm -rf "$work"' EXIT
openssl=/usr/bin/openssl
# Simulators sometimes never answer, and one picture less is better than none.
limit() { perl -e 'alarm shift; exec @ARGV or exit 1' "$@"; }

certificate() { # name, common name
    printf '[req]\ndistinguished_name = n\nprompt = no\n[n]\nCN = %s\nOU = TESTTEAM01\n[authority]\nbasicConstraints = critical,CA:TRUE\nkeyUsage = critical,keyCertSign\n[leaf]\nkeyUsage = critical,digitalSignature\nextendedKeyUsage = critical,codeSigning\n' "$2" > "$work/ids.cnf"
    $openssl req -x509 -newkey rsa:2048 -nodes -days 400 -config "$work/ids.cnf" -extensions authority -subj "/CN=Sample Authority" -keyout "$work/ca.key" -out "$work/ca.pem" 2>/dev/null
    $openssl req -newkey rsa:2048 -nodes -config "$work/ids.cnf" -keyout "$work/key.pem" -out "$work/leaf.csr" 2>/dev/null
    $openssl x509 -req -in "$work/leaf.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -set_serial $RANDOM -days 365 -extfile "$work/ids.cnf" -extensions leaf -out "$work/cert.pem" 2>/dev/null
    $openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -certfile "$work/ca.pem" -out "$work/$1.p12" -passout pass:wings
    $openssl x509 -in "$work/cert.pem" -outform DER -out "$work/$1.der"
}
certificate Certificate "Apple Development: Robin Finch"
certificate Free "Apple Development: robin@example.com"
echo 'int main(void) { return 0; }' | xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=27.0 -x c - -o "$work/app"
echo 'int night(void) { return 1; }' | xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=27.0 -dynamiclib -x c - -install_name @rpath/NightReader.dylib -o "$work/NightReader.dylib"
python3 - "$work" design/samples <<'END'
import datetime, json, os, plistlib, shutil, sys, zipfile
work, icons = sys.argv[1:3]
now = datetime.datetime.now()
for file, name, days in ("Certificate", "Robin’s iPhone Apps", 330), ("Free", "iOS Team Provisioning Profile", 7):
    plistlib.dump({
        "Name": name, "TeamIdentifier": ["TESTTEAM01"], "CreationDate": now, "ExpirationDate": now + datetime.timedelta(days=days), "ProvisionedDevices": ["1"],
        "DeveloperCertificates": [open(f"{work}/{file}.der", "rb").read()],
        "Entitlements": {"application-identifier": "TESTTEAM01.*", "get-task-allow": True},
    }, open(f"{work}/{'Profile' if file == 'Certificate' else file}.mobileprovision", "wb"))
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
def listing(name):
    about, old, new, size = apps[name]
    versions = [(old, "2026-11-20", "Smaller fixes.")]
    if new != old: versions.insert(0, (new, "2026-12-30", "Highlights sync between your devices, and pages turn faster."))
    return {
        "name": name, "bundleIdentifier": "com.example." + name.lower(), "developerName": "Example Apps", "subtitle": about, "localizedDescription": about + ".",
        "iconURL": f"http://127.0.0.1:8177/{name}.png",
        "versions": [{"version": v, "date": d, "localizedDescription": n, "size": size << 20, "downloadURL": f"http://127.0.0.1:8177/{name}-{v}.ipa"} for v, d, n in versions],
    }
for name, (_, old, new, size) in apps.items():
    ipa(f"{work}/{name}.ipa", name, old, size)
    shutil.copy(f"{icons}/{name}.png", work + "/web")
ipa(work + "/web/Reader-2.5.ipa", "Reader", "2.5", 33)
for file, name, icon, names in ("apps", "Example Apps", "Sketchpad", list(apps)), ("more", "Tiny Tools", "Timer", ["Timer", "Weather"]):
    json.dump({"name": name, "iconURL": f"http://127.0.0.1:8177/{icon}.png", "apps": [listing(n) for n in names]}, open(f"{work}/web/{file}.json", "w"))
with zipfile.ZipFile(work + "/Night Reader.zip", "w") as archive: archive.write(work + "/NightReader.dylib", "NightReader.dylib")
END

built=.build/app/Build/Products/Debug-iphonesimulator/Pinion.app
[ -d $built ] || { scripts/get-core.sh iphonesimulator; xcodebuild -project App/Pinion.xcodeproj -scheme Pinion -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/app ARCHS=arm64 build > .build/app.log 2>&1 || { grep error: .build/app.log | sort -u; exit 1; }; }
read -r kind runtime <<< "$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
runtime, kind = max((r, d["deviceTypeIdentifier"]) for r, l in devices.items() if "iOS-27" in r for d in l if re.fullmatch(r"iPhone \d+ Pro", d["name"]))
print(kind, runtime)')"
device=$(xcrun simctl create "Pinion Pictures" "$kind" "$runtime")
xcrun simctl boot "$device"; limit 300 xcrun simctl bootstatus "$device" -b > /dev/null; echo "booted after $SECONDS s"
xcrun simctl install "$device" $built
documents=$(xcrun simctl get_app_container "$device" $id data)/Documents
echo "installed after $SECONDS s"; mkdir -p "$documents"; cp "$work"/{*.ipa,*.zip,*.p12,*.mobileprovision} "$documents"
python3 -m http.server 8177 --bind 127.0.0.1 --directory "$work/web" > /dev/null 2>&1 &
server=$!
xcrun simctl ui "$device" appearance dark
# Skips what the keyboard says the first time.
for key in DidShowContinuousPathIntroduction DidShowGestureKeyboardIntroduction; do
    for domain in com.apple.keyboard.preferences com.apple.Preferences; do limit 20 xcrun simctl spawn "$device" defaults write $domain $key -bool true || true; done
done
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4

picture() { # file, screen, scroll, guide step, seconds
    SIMCTL_CHILD_PINION_PICTURE=$2 SIMCTL_CHILD_PINION_SCROLL=${3:-} SIMCTL_CHILD_PINION_STEP=${4:-} SIMCTL_CHILD_PINION_ACCOUNT=${account:-} \
        limit 40 xcrun simctl launch --terminate-running-process "$device" $id > /dev/null || { echo "didn't open for $1, $SECONDS s"; return 0; }
    sleep "${5:-7}"
    limit 30 xcrun simctl io "$device" screenshot "$out/$1.png" 2> /dev/null || { echo "no $1, $SECONDS s"; return 0; }
    # On GitHub, the log is the only way out that needs no account.
    [ -z "${IN_LOG:-}" ] || { sips -Z 1500 -s format jpeg -s formatOptions 72 "$out/$1.png" --out "$work/$1.jpg" > /dev/null; base64 < "$work/$1.jpg" | fold -w 3000 | sed "s/^/website $1 /"; echo "took $1, $SECONDS s"; }
}
picture start start "" "" 12
picture prepare library "" "" 25
picture local-before local
limit 60 xcrun simctl keychain "$device" add-root-cert "$documents/authority.cer" || echo "error: there's no local certificate to trust"
for screen in library sources source source-app source-library new-source sign sign-new compare resign mods mod certificates certificate new-certificate \
    settings about installing local updates storage appearance notifications shortcuts automatic-vpn connection backup export automatic-backups help defaults expiry privacy history wifi; do picture $screen $screen; done
picture github github "" "" 12
picture sign-2 sign 420; picture sign-3 sign 900
picture settings-2 settings 600; picture export-2 export 400; picture defaults-2 defaults 500; picture automatic-vpn-2 automatic-vpn 500
picture sign-go sign-go "" "" 9
for step in 0 1 3 4; do picture guide-$step guide "" $step; done
picture guide-code code "" 1
picture sign-in sign-in "" "" 7
account=1
for screen in library account container ids expiry sign; do picture free-$screen $screen; done
picture free-account-2 account 560; picture free-account-3 account 1150; picture free-sign-2 sign 420
for step in 2 5; do picture guide-$step guide "" $step; done
ls "$out" | wc -l
