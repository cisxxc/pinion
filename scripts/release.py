#!/usr/bin/env python3
"""Adds a version of Pinion to source.json, the AltStore source that Pinion and other apps update it from.

usage: scripts/release.py <Pinion.ipa> <notes>      prints the version
"""
import datetime, json, os, plistlib, re, sys, zipfile

repository = "cisxxc/pinion"
raw = f"https://raw.githubusercontent.com/{repository}/main"
path = os.path.join(os.path.dirname(__file__), "..", "source.json")
ipa, notes = sys.argv[1:3]

with zipfile.ZipFile(ipa) as archive:
    name = next(n for n in archive.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(archive.read(name))
version = info["CFBundleShortVersionString"]

new = {
    "version": version,
    "buildVersion": info["CFBundleVersion"],
    "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": notes,
    "downloadURL": f"https://github.com/{repository}/releases/download/v{version}/Pinion.ipa",
    "size": os.path.getsize(ipa),
    "minOSVersion": info["MinimumOSVersion"],
}
versions = []
if os.path.exists(path):
    with open(path) as file: versions = json.load(file)["apps"][0]["versions"]
icon = f"{raw}/App/Pinion/Assets.xcassets/AppIcon.appiconset/light.png"
source = {
    "name": "Pinion",
    "identifier": info["CFBundleIdentifier"] + ".source",
    "subtitle": "Signs and installs apps on your iPhone",
    "website": f"https://github.com/{repository}",
    "iconURL": icon,
    "tintColor": "B496DC",
    "apps": [{
        "name": "Pinion",
        "bundleIdentifier": info["CFBundleIdentifier"],
        "developerName": "cisxxc",
        "subtitle": "Signs and installs apps on your iPhone",
        "localizedDescription": "Signs apps with your own developer certificate and installs them, without a computer. Follows sources and GitHub projects for updates, and adds mods. For iOS 27 and later.",
        "iconURL": icon,
        "tintColor": "B496DC",
        "category": "utilities",
        "versions": [new] + [v for v in versions if v["version"] != version],
        "appPermissions": {
            "entitlements": [],
            "privacy": {key: value for key, value in info.items() if key.endswith("UsageDescription")},
        },
    }],
    "news": [],
}
with open(path, "w") as file:
    json.dump(source, file, indent=2, ensure_ascii=False)
    file.write("\n")
print(version)
