#!/usr/bin/env python3
"""Checks that people with a beta can always go back to the stable version, which Pinion only offers if that's the lower one.

usage: scripts/check-version.py stable|beta      needs origin/stable and origin/beta
"""
import json, re, subprocess, sys

project = "App/Pinion.xcodeproj/project.pbxproj"
def git(*arguments): return subprocess.run(["git", *arguments], check=True, capture_output=True, text=True).stdout
def number(text): return [int(part) for part in text.split(".")]
def version(place):
    found = set(re.findall(r"MARKETING_VERSION = ([0-9.]+)", git("show", f"{place}:{project}")))
    if len(found) != 1: fail(f"{place} has more than one version: {', '.join(sorted(found))}. All targets need the same.")
    return found.pop()
def fail(message):
    print(f"::error::{message}")
    sys.exit(1)

branch, mine, beta = sys.argv[1], version("HEAD"), version("origin/beta")
out = json.loads(git("show", "origin/stable:source.json"))["apps"][0]["versions"][0]["version"]
if number(mine) <= number(out): fail(f"{mine} isn't newer than {out}, which is the stable version now. Raise MARKETING_VERSION first.")
if branch == "stable":
    if number(mine) > number(beta): fail(f"{mine} is higher than beta's {beta}, so nobody could go back to it from there. Give it a number below that.")
    same = subprocess.run(["git", "diff", "--quiet", "HEAD", "origin/beta", "--", "App", "Sources", "Core"]).returncode == 0
    if number(mine) == number(beta) and not same: fail(f"Beta is {beta} as well, and isn't the same. Run Promote first, or give a fix a number below that.")
print(f"{mine} fits: stable is {out}, and beta {beta}")
