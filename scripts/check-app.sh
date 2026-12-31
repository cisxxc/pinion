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

scripts/get-core.sh iphonesimulator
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

echo "== a mod changes how an app works"
mods=.build/mods && rm -rf $mods && mkdir -p $mods/Payload/Host.app $mods/deb/var/jb/usr/lib/TweakInject $mods/control
cat > $mods/host.m <<'END'
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <dlfcn.h>
@interface Greeter : NSObject
@end
@implementation Greeter
+ (NSString *)text { return @"plain"; }
@end
int main(void) {
    @autoreleasepool {
        NSString *text = [Greeter performSelector:@selector(text)];
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeItem]];
        // 0 gives the app copies, and 1 the files themselves.
        printf("host says %s, picker mode %d\n", text.UTF8String, (int)picker.documentPickerMode);
        // Mods are optional to an app, so one that doesn't load says nothing by itself.
        for (NSString *name in @[@"CydiaSubstrate.framework/CydiaSubstrate", @"Tweak.dylib", @"FilePickerFix.dylib"]) {
            NSString *path = [NSString stringWithFormat:@"%@/Frameworks/%@", NSBundle.mainBundle.bundlePath, name];
            if ([NSFileManager.defaultManager fileExistsAtPath:path] && !dlopen(path.UTF8String, RTLD_NOW)) printf("host can't load %s\n", dlerror());
        }
        fflush(stdout);
    }
    return 0;
}
END
cat > $mods/tweak.m <<'END'
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
void MSHookMessageEx(Class type, SEL name, IMP hook, IMP *original);
static NSString *(*original)(id, SEL);
static NSString *changed(id self, SEL name) { return [@"modded " stringByAppendingString:original(self, name)]; }
__attribute__((constructor)) static void start(void) {
    MSHookMessageEx(object_getClass(objc_getClass("Greeter")), @selector(text), (IMP)changed, (IMP *)&original);
}
END
sim() { xcrun -sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=16.0 -fobjc-arc -fmodules -Wno-deprecated-declarations "$@"; }
sim $mods/host.m -framework UIKit -framework UniformTypeIdentifiers -Wl,-headerpad,0x1000 -o $mods/Payload/Host.app/Host
echo 'void MSHookMessageEx(void) {}' > $mods/stub.c
# The name it goes by on a jailbroken phone, which is what mods are made with.
sim -dynamiclib -Wl,-not_for_dyld_shared_cache $mods/stub.c -install_name /Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate -o $mods/stub.dylib
sim -dynamiclib -Wl,-not_for_dyld_shared_cache $mods/tweak.m $mods/stub.dylib -framework Foundation -install_name /usr/lib/TweakInject/Tweak.dylib -o $mods/deb/var/jb/usr/lib/TweakInject/Tweak.dylib
python3 - $mods <<'END'
import io, plistlib, sys, tarfile
mods = sys.argv[1]
info = {"CFBundleIdentifier": "test.host", "CFBundleExecutable": "Host", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1", "UILaunchScreen": {}, "MinimumOSVersion": "16.0", "UIDeviceFamily": [1], "CFBundleSupportedPlatforms": ["iPhoneSimulator"]}
plistlib.dump(info, open(mods + "/Payload/Host.app/Info.plist", "wb"))
plistlib.dump({"Filter": {"Bundles": ["test.check"]}}, open(mods + "/deb/var/jb/usr/lib/TweakInject/Tweak.plist", "wb"))
open(mods + "/control/control", "w").write("Package: com.example.greeting\nName: Friendlier Greeting\nVersion: 1.4\nAuthor: Example <me@example.com>\nDescription: Changes what the app says when it starts.\n")
def tar(folder, kind):
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w:" + kind) as archive: archive.add(folder, ".")
    return out.getvalue()
with open(mods + "/mod.deb", "wb") as deb:
    deb.write(b"!<arch>\n")
    for name, data in ("debian-binary", b"2.0\n"), ("control.tar.gz", tar(mods + "/control", "gz")), ("data.tar.xz", tar(mods + "/deb", "xz")):
        deb.write(f"{name:<16}{0:<12}{0:<6}{0:<6}{100644:<8}{len(data):<10}`\n".encode() + data + b"\n" * (len(data) % 2))
END
# The same ElleKit, marked as made for the simulator.
unzip -q App/Pinion/ElleKit.zip -d $mods/ellekit
(cd $mods/ellekit && binary=CydiaSubstrate.framework/CydiaSubstrate && xcrun vtool -set-build-version iossim 16.0 18.0 -replace -output $binary.new $binary && mv $binary.new $binary && zip -qr ../ellekit.zip .)
cp .build/app/Build/Products/Debug-iphonesimulator/Pinion.app/FilePickerFix.bin $mods/FilePickerFix.dylib
(cd $mods && zip -qr host.ipa Payload)
run_host() {
    # Without the made-up certificate, as a Mac won't run anything that's signed with one.
    for code in $1/Frameworks/*; do [ ! -e "$code" ] || codesign -f -s - "$code"; done
    codesign -f -s - $1
    xcrun simctl install "$device" $1
    xcrun simctl launch --console-pty --terminate-running-process "$device" test.host | tr -d '\r' || true
}
run_host $mods/Payload/Host.app | tee /dev/stderr | grep -q "host says plain, picker mode 1"
PINION_PASSWORD=test .build/release/pinion sign --ipa $mods/host.ipa --p12 "$files/id.p12" --profile "$files/profile.plist" --out $mods/out.ipa \
    --mods $mods/mod.deb,$mods/FilePickerFix.dylib --hooks $mods/ellekit.zip
unzip -q $mods/out.ipa -d $mods/out
said=$(codesign --verify --strict --deep --verbose=2 $mods/out/Payload/Host.app 2>&1 || true)
grep "Host.app: valid on disk" <<< "$said"
run_host $mods/out/Payload/Host.app | tee /dev/stderr | grep -q "host says modded plain, picker mode 0"
cp $mods/mod.deb "$documents"

# Runs one of the app's own checks, and gives what it came to.
launch() {
    rm -f "$documents/result.txt"
    xcrun simctl launch --console-pty --terminate-running-process "$device" $id "$1" 2>&1 | tr -d '\r' > .build/said || true
    grep self-check .build/said >&2 || true
    cat "$documents/result.txt" 2>/dev/null || echo "self-check never finished"
}
echo "== before the certificate is trusted"
launch --self-check | tee /dev/stderr | grep "NOT TRUSTED YET" > /dev/null
xcrun simctl keychain "$device" add-root-cert "$documents/authority.cer"
echo "== after"
launch --self-check | tee /dev/stderr | grep PASSED > /dev/null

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
# More than once, as what goes wrong with downloads and sheets doesn't go wrong every time.
for round in $(seq ${ROUNDS:-4}); do
    if ! launch --sources-check | tee /dev/stderr | grep "SOURCES PASSED" > /dev/null; then
        tail -40 .build/said
        sleep 15
        xcrun simctl spawn "$device" log show --last 1m --style compact --predicate 'eventMessage CONTAINS "io.github.cisxxc.pinion" AND (eventMessage CONTAINS "exit" OR eventMessage CONTAINS "terminat")' | tail -15 || true
        report=$(ls -t ~/Library/Logs/DiagnosticReports/Pinion*.ips 2>/dev/null | head -1)
        [ -z "$report" ] || python3 - "$report" <<'END'
import json, sys
body = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
print("crash:", body.get("exception"), body.get("termination"), body.get("asi"))
thread = next(t for t in body["threads"] if t.get("triggered"))
print("on", thread.get("queue") or thread.get("name"))
for frame in thread["frames"][:45]:
    print("  ", body["usedImages"][frame["imageIndex"]].get("name"), frame.get("symbol"), frame.get("sourceFile", ""), frame.get("sourceLine", ""))
END
        exit 1
    fi
done

# Set PICTURES to a folder to see what the app looks like. Nothing depends on these working.
picture() {
    xcrun simctl launch --terminate-running-process "$device" $id --demo "$2" || return 0
    sleep 8
    xcrun simctl io "$device" screenshot "$PICTURES/$1.png" ||
        xcrun simctl io "$device" screenshot --type=png - > "$PICTURES/$1.png" || rm -f "$PICTURES/$1.png"
}
if [ -n "${PICTURES:-}" ]; then
    mkdir -p "$PICTURES"
    for screen in new-source certificates export own; do picture $screen $screen; done
    xcrun simctl ui "$device" appearance dark || true
    # The biggest text that people can choose, short of the last few steps.
    xcrun simctl ui "$device" content_size accessibility-large || true
    for screen in library sign mods; do picture $screen-large $screen; done
    xcrun simctl ui "$device" content_size medium || true
    # Leaves the Home Screen, with the icon on it.
    xcrun simctl terminate "$device" $id || true
    sleep 4
    xcrun simctl io "$device" screenshot "$PICTURES/home.png" || true
fi
