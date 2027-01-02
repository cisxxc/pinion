#!/bin/bash
# Opens some screens in a simulator, and checks that Pinion stays open and that its file pickers take what they should.
#
# usage: [APP=<Pinion.app for a simulator>] scripts/check-screens.sh [folder for pictures]
set -euo pipefail
cd "$(dirname "$0")/.."
id=io.github.cisxxc.pinion
shots=${1:-.build/shots}; mkdir -p "$shots"
[ -n "${APP:-}" ] || { scripts/simulator.sh app . .build/app; APP=.build/app/Build/Products/Debug-iphonesimulator/Pinion.app; }
device=$(scripts/simulator.sh new "Pinion Screens")
trap 'xcrun simctl shutdown "$device" 2>/dev/null; xcrun simctl delete "$device"' EXIT
xcrun simctl ui "$device" appearance dark
xcrun simctl install "$device" "$APP"
pickers="$(xcrun simctl get_app_container "$device" $id data)/Documents/pickers.txt"
for page in about help settings guide; do
    rm -f "$pickers"
    process=$(SIMCTL_CHILD_PINION_PAGE=$page xcrun simctl launch --terminate-running-process "$device" $id | grep -oE '[0-9]+$')
    # It writes this once it has started.
    for _ in $(seq 60); do [ ! -s "$pickers" ] || break; sleep 0.5; done
    # Long enough to draw the screen, and to close if something on it is wrong.
    sleep 5
    ps -p "$process" > /dev/null || { echo "::error::Pinion closed by itself on the $page screen"; cat ~/Library/Logs/DiagnosticReports/Pinion* 2>/dev/null | head -80 || true; exit 1; }
    [ -s "$pickers" ] || { echo "::error::Pinion never got ready on the $page screen"; exit 1; }
    xcrun simctl io "$device" screenshot "$shots/$page.png" 2> /dev/null
    echo "$page: fine"
done
cat "$pickers"; echo
if grep -q error: "$pickers"; then echo "::error::A file picker doesn't take what it should"; exit 1; fi
