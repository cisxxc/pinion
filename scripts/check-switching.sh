#!/bin/bash
# Goes from the stable version to this one and back in a simulator, and checks that what was saved is still understood.
# Needs a Mac with Xcode, and origin/stable.
#
# usage: [APP=<this version's Pinion.app>] [STABLE_APP=<the stable one's>] scripts/check-switching.sh
#        scripts/check-switching.sh --build-stable <where to put its Pinion.app>
set -euo pipefail
cd "$(dirname "$0")/.."
id=io.github.cisxxc.pinion
products=Build/Products/Debug-iphonesimulator/Pinion.app
work=$(mktemp -d)
device=
trap '[ -z "$device" ] || { xcrun simctl shutdown "$device"; xcrun simctl delete "$device"; } 2>/dev/null; git worktree remove --force "$work/stable" 2>/dev/null; rm -rf "$work"' EXIT
build_stable() { # <where to>
    git worktree add -q --detach "$work/stable" origin/stable
    scripts/simulator.sh app "$work/stable" "$work/old"
    mkdir -p "$(dirname "$1")" && rm -rf "$1" && cp -R "$work/old/$products" "$1"
}
if [ "${1:-}" = --build-stable ]; then build_stable "$2"; exit; fi
[ -n "${STABLE_APP:-}" ] || { STABLE_APP=$work/Pinion.app; build_stable "$STABLE_APP"; }
[ -n "${APP:-}" ] || { scripts/simulator.sh app . .build/app; APP=.build/app/$products; }
number() { plutil -extract CFBundleShortVersionString raw "$1/Info.plist"; }
echo "stable is $(number "$STABLE_APP"), and this is $(number "$APP")"

device=$(scripts/simulator.sh new "Pinion Switching")
run() { # <app> <argument>
    xcrun simctl terminate "$device" $id 2>/dev/null || true
    xcrun simctl install "$device" "$1"
    local result; result="$(xcrun simctl get_app_container "$device" $id data)/Documents/result.txt"
    rm -f "$result"
    xcrun simctl launch --console-pty "$device" $id "$2" > /dev/null 2>&1 || true
    cat "$result" 2>/dev/null || echo "it never finished"
}
same() { # <what> <expected> <found>
    echo "$1: $3"
    [[ "$2" == *"SAVED fine"* && "$2" = "$3" ]] || { echo "::error::$1: expected $2"; exit 1; }
}
wrote=$(run "$STABLE_APP" --saved-write); same "stable saved" "$wrote" "$wrote"
same "this version opens that" "$wrote" "$(run "$APP" --saved-read)"
wrote=$(run "$APP" --saved-write); same "this version saved" "$wrote" "$wrote"
same "stable opens that" "$wrote" "$(run "$STABLE_APP" --saved-read)"
same "and this version again" "$wrote" "$(run "$APP" --saved-read)"
