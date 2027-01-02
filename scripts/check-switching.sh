#!/bin/bash
# Goes from the stable version to this one and back in a simulator, and checks that what was saved is still understood.
# Needs a Mac with Xcode, and origin/stable.
set -euo pipefail
cd "$(dirname "$0")/.."
id=io.github.cisxxc.pinion
build() { # <folder> <where to>
    (cd "$1" && scripts/get-core.sh iphonesimulator && xcodebuild -project App/Pinion.xcodeproj -scheme Pinion -configuration Debug -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "$2" ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO build > "$2.log" 2>&1) || { grep -E 'error:|BUILD' "$2.log" | sort -u; exit 1; }
}
work=$(mktemp -d)
device=
trap '[ -z "$device" ] || { xcrun simctl shutdown "$device"; xcrun simctl delete "$device"; } 2>/dev/null; git worktree remove --force "$work/stable" 2>/dev/null; rm -rf "$work"' EXIT
git worktree add -q --detach "$work/stable" origin/stable
if ! grep -q -- --saved-read "$work/stable/App/Pinion/SelfCheck.swift"; then
    echo "::warning::The stable version is from before this check, so going back to it has to be tried by hand. This version is checked against itself."
    git -C "$work/stable" checkout -q --detach "$(git rev-parse HEAD)"
fi
build "$work/stable" "$work/old"
build "$PWD" "$work/new"

read -r kind runtime <<< "$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
print(*max((d["deviceTypeIdentifier"], r) for r, l in devices.items() if "iOS-27" in r for d in l if re.fullmatch(r"iPhone \d+( Pro)?", d["name"])))')"
device=$(xcrun simctl create "Pinion Switching" "$kind" "$runtime")
xcrun simctl boot "$device" && xcrun simctl bootstatus "$device" -b > /dev/null
run() { # <old or new> <argument>
    xcrun simctl terminate "$device" $id 2>/dev/null || true
    xcrun simctl install "$device" "$work/$1/Build/Products/Debug-iphonesimulator/Pinion.app"
    local result; result="$(xcrun simctl get_app_container "$device" $id data)/Documents/result.txt"
    rm -f "$result"
    xcrun simctl launch --console-pty "$device" $id "$2" > /dev/null 2>&1 || true
    cat "$result" 2>/dev/null || echo "it never finished"
}
same() { # <what> <expected> <found>
    echo "$1: $3"
    [[ "$2" == *"SAVED fine"* && "$2" = "$3" ]] || { echo "::error::$1: expected $2"; exit 1; }
}
wrote=$(run old --saved-write); same "stable saved" "$wrote" "$wrote"
same "this version opens that" "$wrote" "$(run new --saved-read)"
wrote=$(run new --saved-write); same "this version saved" "$wrote" "$wrote"
same "stable opens that" "$wrote" "$(run old --saved-read)"
same "and this version again" "$wrote" "$(run new --saved-read)"
