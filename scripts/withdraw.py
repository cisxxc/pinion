#!/usr/bin/env python3
"""Takes a version off Pinion's sources.

usage: scripts/withdraw.py <tag>      such as v0.22.0 or v0.22.0-beta.2
"""
import json, os, re, sys

folder, tag = os.path.join(os.path.dirname(__file__), ".."), sys.argv[1]
def fail(message):
    print(f"::error::{message}")
    sys.exit(1)

if not re.fullmatch(r"v[0-9]+(\.[0-9]+)+(-beta\.[0-9]+)?", tag): fail(f"{tag} isn't a version, such as v0.22.0 or v0.22.0-beta.2.")
changed = {}
for name in ("source.json", "beta.json"):
    with open(os.path.join(folder, name)) as file: source = json.load(file)
    app = source["apps"][0]
    left = [v for v in app["versions"] if v["downloadURL"].split("/")[-2] != tag]
    if len(left) == len(app["versions"]): continue
    if not left: fail(f"{tag} is the only version in {name}. Publish another one first.")
    app["versions"], changed[name] = left, source
if not changed: fail(f"Neither source has {tag}.")
# Both or neither, so this only happens once nothing can go wrong any more.
for name, source in changed.items():
    with open(os.path.join(folder, name), "w") as file:
        json.dump(source, file, indent=2, ensure_ascii=False)
        file.write("\n")
    print(f"{name} now offers {source['apps'][0]['versions'][0]['downloadURL'].split('/')[-2]}")
