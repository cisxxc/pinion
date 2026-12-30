#!/bin/bash
# Runs the app in a simulator, where it signs an app and serves it to itself over its own local
# certificate. Only the last step is missing: simulators can't install apps from a link.
#
# usage: scripts/check-app.sh <folder from check-signature.sh, made with KEEP>
set -euo pipefail
cd "$(dirname "$0")/.."
files=$1
id=io.github.cisxxc.pinion

# A simulator of its own, so that a test certificate is never trusted by one you use.
read -r kind runtime <<< "$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
phones = [(r, d["deviceTypeIdentifier"]) for r, l in devices.items() if "iOS-27" in r for d in l if re.fullmatch(r"iPhone \d+( Pro)?", d["name"])]
runtime, kind = max(phones)
print(kind, runtime)')"
device=$(xcrun simctl create "Pinion Check" "$kind" "$runtime")
server=
trap '[ -z "$server" ] || kill $server 2>/dev/null; xcrun simctl shutdown "$device" 2>/dev/null; xcrun simctl delete "$device"' EXIT
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b > /dev/null

xcodebuild -project App/Pinion.xcodeproj -scheme Pinion -configuration Debug -destination "id=$device" -derivedDataPath .build/app build > .build/app.log 2>&1 || { grep error: .build/app.log; exit 1; }
xcrun simctl install "$device" .build/app/Build/Products/Debug-iphonesimulator/Pinion.app
# The icons that Settings offers have to be in the app under the same names.
for icon in Turbine Letter; do
    plutil -extract "CFBundleIcons.CFBundleAlternateIcons.$icon" xml1 -o /dev/null .build/app/Build/Products/Debug-iphonesimulator/Pinion.app/Info.plist
done
# Each of the three has to come in dark and tinted as well.
xcrun assetutil --info .build/app/Build/Products/Debug-iphonesimulator/Pinion.app/Assets.car | python3 -c '
import json, sys
found = {(i.get("Name"), i.get("Appearance")) for i in json.load(sys.stdin) if "Icon" in i.get("AssetType", "")}
print("icons:", sorted(f"{n} {a}" for n, a in found))
for name in ("AppIcon", "Turbine", "Letter"):
    looks = " ".join(str(a) for n, a in found if n == name).lower()
    assert "dark" in looks and "tint" in looks, name + " has only: " + looks'
documents=$(xcrun simctl get_app_container "$device" $id data)/Documents
mkdir -p "$documents"
cp "$files"/* "$documents"

launch() { xcrun simctl launch --console-pty --terminate-running-process "$device" $id --self-check | tr -d '\r' | grep self-check; }
echo "== before the certificate is trusted"
launch | tee /dev/stderr | grep -q "NOT TRUSTED YET"
xcrun simctl keychain "$device" add-root-cert "$documents/authority.cer"
echo "== after"
launch | tee /dev/stderr | grep -q PASSED

rm -rf .build/served && mkdir -p .build/served
unzip -q "$documents/served.ipa" -d .build/served
# It still objects to who issued the certificate, as check-signature.sh explains.
said=$(codesign --verify --strict --deep --verbose=2 .build/served/Payload/Check.app 2>&1 || true)
grep "Check.app: valid on disk" <<< "$said"

echo "== a source, from adding it to updating an app"
web=.build/source && rm -rf $web && mkdir -p $web && cp "$files/in.ipa" $web/
python3 - $web <<'END'
import json, sys
def app(name, about, versions):
    listed = [{"version": v, "date": d, "localizedDescription": n, "size": 4096, "downloadURL": "http://127.0.0.1:8177/in.ipa"} for v, d, n in versions]
    return {"name": name, "bundleIdentifier": "com.example." + name.lower(), "developerName": "Example", "subtitle": about, "localizedDescription": about + ". It exists to test Pinion.", "versions": listed}
history = [("2.0", "2026-12-28", "Opens faster, and remembers your place."), ("1.0", "2026-11-02", "The first version.")]
apps = [app("Reader", "Books and articles", history), app("Podcasts", "Shows you follow", history), app("Weather", "Rain, mostly", history[:1])]
json.dump({"name": "Example Apps", "apps": apps}, open(sys.argv[1] + "/apps.json", "w"))
json.dump({"name": "More Examples", "apps": apps[2:]}, open(sys.argv[1] + "/more.json", "w"))
END
python3 -m http.server 8177 --bind 127.0.0.1 --directory $web > /dev/null 2>&1 &
server=$!
curl -s --retry 30 --retry-delay 1 --retry-connrefused -o /dev/null http://127.0.0.1:8177/apps.json
xcrun simctl launch --console-pty --terminate-running-process "$device" $id --sources-check | tr -d '\r' | grep self-check | tee /dev/stderr | grep -q "SOURCES PASSED"

# Set PICTURES to a folder to see what the app looks like. Nothing depends on these working.
picture() {
    xcrun simctl launch --terminate-running-process "$device" $id --demo "$2" || return 0
    sleep 8
    xcrun simctl io "$device" screenshot "$PICTURES/$1.png" ||
        xcrun simctl io "$device" screenshot --type=png - > "$PICTURES/$1.png" || rm -f "$PICTURES/$1.png"
}
if [ -n "${PICTURES:-}" ]; then
    mkdir -p "$PICTURES"
    for screen in library sign source-apps certificates appearance custom; do picture $screen $screen; done
    xcrun simctl ui "$device" appearance dark || true
    picture library-dark library
    picture appearance-dark appearance
    # Leaves the Home Screen, with the icon on it.
    xcrun simctl terminate "$device" $id || true
    sleep 4
    xcrun simctl io "$device" screenshot "$PICTURES/home.png" || true
fi
