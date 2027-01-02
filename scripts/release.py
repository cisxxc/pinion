#!/usr/bin/env python3
"""Adds a version of Pinion to its AltStore sources, which Pinion and other apps update it from. A beta only goes into beta.json,
and a stable version into source.json as well, so that people with betas get it too.

usage: scripts/release.py <Pinion.ipa> <notes>      prints the tag

RELEASED can have the tags of all releases that are still on GitHub, one on each line. Versions without one are left out then.
"""
import datetime, json, os, plistlib, re, sys, zipfile

repository = "cisxxc/pinion"
raw = f"https://raw.githubusercontent.com/{repository}/stable"
folder = os.path.join(os.path.dirname(__file__), "..")
ipa, notes = sys.argv[1:3]
released = os.environ.get("RELEASED", "").split()

with zipfile.ZipFile(ipa) as archive:
    name = next(n for n in archive.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(archive.read(name))
version = info["CFBundleShortVersionString"]
beta = info.get("PinionBeta")
tag = f"v{version}-beta.{beta}" if beta else f"v{version}"

new = {
    "version": version,
    "buildVersion": info["CFBundleVersion"],
    "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": notes,
    "downloadURL": f"https://github.com/{repository}/releases/download/{tag}/Pinion.ipa",
    "size": os.path.getsize(ipa),
    "minOSVersion": info["MinimumOSVersion"],
}
# AltStore wants the version to be what's in the app, where iOS only takes numbers.
if beta: new["marketingVersion"] = f"{version} beta {beta}"
icon = f"{raw}/App/Pinion/Assets.xcassets/AppIcon.appiconset/light.png"

def order(entry): return [int(part) for part in entry["version"].split(".")] + [int(entry["buildVersion"])]

def add(name, title, identifier, subtitle, most):
    path = os.path.join(folder, name)
    with open(path) as file: versions = json.load(file)["apps"][0]["versions"]
    versions = [new] + [v for v in versions if v["downloadURL"] != new["downloadURL"]]
    # Nobody can get one whose release was deleted.
    if released: versions = [v for v in versions if v is new or v["downloadURL"].split("/")[-2] in released]
    # Whatever comes first is the newest to everyone, and a fix for the stable version can be older than a beta.
    versions = sorted(versions, key=order, reverse=True)[:most]
    source = {
        "name": title,
        "identifier": info["CFBundleIdentifier"] + identifier,
        "subtitle": subtitle,
        "website": "https://cisxxc.github.io/pinion/",
        "iconURL": icon,
        "tintColor": "B496DC",
        "apps": [{
            "name": "Pinion",
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": "cisxxc",
            "subtitle": "Signs and installs apps on your iPhone",
            "localizedDescription": "Signs apps and installs them on your iPhone, with your own certificate or a free Apple Account. Follows sources and GitHub projects for updates, and adds mods. For iOS 27 and later.",
            "iconURL": icon,
            "tintColor": "B496DC",
            "category": "utilities",
            "versions": versions,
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

if not beta: add("source.json", "Pinion", ".source", "Signs and installs apps on your iPhone", None)
add("beta.json", "Pinion Beta", ".source.beta", "New versions of Pinion, before everyone gets them", 20)
print(tag)
