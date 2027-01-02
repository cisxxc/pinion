#!/bin/bash
# What the checks that use a simulator have in common. Needs a Mac with Xcode.
#
# usage: scripts/simulator.sh app <folder of the project> <derived data>   builds Pinion for a simulator
#        scripts/simulator.sh prepare                                      makes the simulator that the others are copies of
#        scripts/simulator.sh new <name>                                   gives the ID of a new one, which has started and has nothing on it
set -euo pipefail
base="Pinion Fresh"
find_base() { xcrun simctl list devices -j | python3 -c 'import json, sys; print(next((d["udid"] for l in json.load(sys.stdin)["devices"].values() for d in l if d["name"] == sys.argv[1] and d.get("isAvailable")), ""))' "$base"; }
prepare() {
    [ -z "$(find_base)" ] || return 0
    read -r kind runtime <<< "$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
runtime, kind = max((r, d["deviceTypeIdentifier"]) for r, l in devices.items() if "iOS-27" in r for d in l if re.fullmatch(r"iPhone \d+( Pro)?", d["name"]))
print(kind, runtime)')"
    # The first start is the slow one, and copies don't have to go through it again. It only gets its name once it's ready.
    device=$(xcrun simctl create "$base, not ready" "$kind" "$runtime")
    xcrun simctl boot "$device"
    xcrun simctl bootstatus "$device" -b > /dev/null
    xcrun simctl shutdown "$device"
    xcrun simctl rename "$device" "$base"
}
case ${1:-} in
    app)
        out=$(mkdir -p "$3" && cd "$3" && pwd)
        cd "$2"
        scripts/get-core.sh iphonesimulator
        xcodebuild -project App/Pinion.xcodeproj -scheme Pinion -configuration Debug -destination 'generic/platform=iOS Simulator' \
            -derivedDataPath "$out" ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO build > "$out.log" 2>&1 || { grep -E 'error:|BUILD' "$out.log" | sort -u; exit 1; }
        ;;
    prepare) prepare;;
    new)
        prepare >&2
        device=$(xcrun simctl clone "$(find_base)" "$2")
        xcrun simctl boot "$device" >&2
        xcrun simctl bootstatus "$device" -b > /dev/null
        echo "$device"
        ;;
    *) echo "See the top of this file for how to use it."; exit 1;;
esac
