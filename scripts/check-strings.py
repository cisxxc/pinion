#!/usr/bin/env python3
"""Lists text in the app that has no translation, going by what the compiler found in it.

usage: scripts/check-strings.py <derived data folder>
"""
import json, os, sys

catalogue = json.load(open(os.path.join(os.path.dirname(__file__), "..", "App", "Shared", "Localizable.xcstrings")))["strings"]
found = set()
for folder, _, names in os.walk(sys.argv[1]):
    # The packages only speak English, and the app translates what they say.
    if "PinionKit" in folder: continue
    for name in names:
        if not name.endswith(".stringsdata"): continue
        tables = json.load(open(os.path.join(folder, name))).get("tables", {})
        found |= {entry["key"] for entry in tables.get("Localizable", [])}
missing = sorted(key for key in found if key not in catalogue and any(c.isalpha() for c in key.replace("%lld", "").replace("%@", "")))
print(f"{len(found)} pieces of text, {len(missing)} without a translation")
for key in missing: print("  untranslated:", key)
