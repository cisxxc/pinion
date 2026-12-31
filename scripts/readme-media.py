#!/usr/bin/env python3
"""Turns what scripts/tour.sh recorded into the GIFs and pictures in the readme. Needs ffmpeg and Pillow.

usage: scripts/readme-media.py <folder from tour.sh> docs      (from the top of the repository)
"""
import os, subprocess, sys
from PIL import Image, ImageDraw

source, target = sys.argv[1:3]
os.makedirs(target, exist_ok=True)

def rounded(image, radius):
    """A screen with the corners of the phone it's from, and nothing around it."""
    big = Image.new("L", (image.width * 4, image.height * 4), 0)
    ImageDraw.Draw(big).rounded_rectangle((0, 0, big.width - 1, big.height - 1), radius * 4, fill=255)
    result = image.convert("RGBA")
    result.putalpha(big.resize(image.size, Image.LANCZOS))
    return result

def screens(names, look, width=420, gap=36):
    shown = []
    for name in names:
        image = Image.open(f"{source}/{name}-{look}.png")
        image = image.resize((width, round(image.height * width / image.width)), Image.LANCZOS)
        image = rounded(image, 58)
        # Without an edge, a white screen disappears into a white page.
        ImageDraw.Draw(image).rounded_rectangle((0, 0, image.width - 1, image.height - 1), 58, outline=(128, 128, 140, 110), width=2)
        shown.append(image)
    sheet = Image.new("RGBA", (len(shown) * (width + gap) - gap, shown[0].height), (0, 0, 0, 0))
    for index, image in enumerate(shown): sheet.paste(image, (index * (width + gap), 0), image)
    return sheet

for look in ("light", "dark"):
    icon = Image.open(f"App/Pinion/Assets.xcassets/AppIcon.appiconset/{look}.png").resize((256, 256), Image.LANCZOS)
    rounded(icon, 58).save(f"{target}/icon-{look}.png", optimize=True)
    screens(["library", "signing", "source", "mods"], look).quantize(255, method=Image.Quantize.FASTOCTREE).save(f"{target}/screens-{look}.png", optimize=True)
for name in ("onboarding", "update", "appearance"):
    if not os.path.exists(f"{source}/{name}.txt"): continue
    start, end = map(float, open(f"{source}/{name}.txt").read().split())
    colours = "split[a][b];[a]palettegen=max_colors=160:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle"
    subprocess.run([
        "ffmpeg", "-v", "error", "-y", "-ss", str(start), "-to", str(end), "-i", f"{source}/{name}.mp4",
        "-vf", f"setpts=PTS/1.6,fps=15,scale=300:-1:flags=lanczos,{colours}", "-loop", "0", f"{target}/{name}.gif",
    ], check=True)
for name in sorted(os.listdir(target)): print(f"{os.path.getsize(os.path.join(target, name)) // 1024:6} KB  {name}")
