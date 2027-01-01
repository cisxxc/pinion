#!/usr/bin/env python3
"""Builds the website from what's in this folder. It needs nothing but Python.

usage: website/build.py [folder to put it in, or website/out]

guides/*.md are the guides. Each starts with its title and so on, and "1. Title" begins a step that has the lines below it.
![what it shows](picture x y) puts in pictures/picture.webp, with a mark at x% and y% for where to tap.
pages/*.html are the other pages. {phone picture x y | what it shows} does the same there.
"""
import html, os, re, shutil, sys

here = os.path.dirname(os.path.abspath(__file__))
out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "out")
groups = ["Getting started", "Apps", "Looking after your apps", "On your iPhone", "For developers"]
order = "free-account certificate add-apps sign updates mods renew livecontainer new-certificate backup shortcuts betas links releasing".split()
read = lambda *path: open(os.path.join(here, *path), encoding="utf-8").read()

def inline(text):
    text = html.escape(text, quote=False)
    codes = []
    text = re.sub(r"`([^`]+)`", lambda m: codes.append(m[1]) or f"\0{len(codes) - 1}\0", text)
    text = re.sub(r"\[([^]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"\*([^*]+)\*", r"<em>\1</em>", text)
    text = re.sub(r'"([^"<>]*)"(?![^<]*>)', r"“\1”", text)
    text = re.sub(r"'(?![^<]*>)", "’", text)
    return re.sub(r"\0(\d+)\0", lambda m: f"<code>{codes[int(m[1])]}</code>", text)

def phone(arguments, about, root, eager=False):
    name, *spot = arguments.split()
    if not os.path.exists(os.path.join(here, "pictures", name + ".webp")): sys.exit(f"there's no picture called {name}")
    used.add(name)
    tap = f'<span class="tap" style="left:{2.4 + float(spot[0]) * .952:.1f}%;top:{1.1 + float(spot[1]) * .978:.1f}%"></span>' if spot else ""
    about += " The place to tap is marked." if spot else ""
    return f'<div class="phone"><img src="{root}pictures/{name}.webp" width="690" height="1500" alt="{html.escape(about)}"{"" if eager else " loading=lazy"}>{tap}</div>'

picture = re.compile(r"!\[([^]]*)\]\(([^)]+)\)$")

def markdown(text, root):
    """Just what the guides use."""
    lines, made, i = text.strip().split("\n"), [], 0
    slug = lambda title: re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")
    while i < len(lines):
        line = lines[i]
        if not line.strip(): i += 1
        elif line.startswith("## You need"):
            i += 1; items = []
            while i < len(lines) and lines[i].startswith("- "): items.append(f"<li>{inline(lines[i][2:])}</li>"); i += 1
            made.append(f'<div class="need"><h2>You need</h2><ul>{"".join(items)}</ul></div>')
        elif line.startswith("## "): made.append(f'<h2 id="{slug(line[3:])}">{inline(line[3:])}</h2>'); i += 1
        elif line.startswith("```"):
            end = lines.index("```", i + 1)
            made.append(f'<pre tabindex="0"><code>{html.escape(chr(10).join(lines[i + 1:end]))}</code></pre>'); i = end + 1
        elif line.startswith("> "):
            careful = i + 1 < len(lines) and lines[i + 1] == "careful"
            made.append(f'<div class="note{" careful" if careful else ""}"><p>{inline(line[2:])}</p></div>'); i += 2 if careful else 1
        elif line.startswith("| "):
            rows = []
            while i < len(lines) and lines[i].startswith("|"): rows.append([inline(c.strip()) for c in lines[i].strip("| ").split(" | ")]); i += 1
            head, *body = rows
            made.append("<table><thead><tr>" + "".join(f"<th>{c}</th>" for c in head) + "</tr></thead><tbody>" + "".join("<tr>" + "".join(f"<td>{c}</td>" for c in r) + "</tr>" for r in body) + "</tbody></table>")
        elif line.startswith("- "):
            items = []
            while i < len(lines) and lines[i].startswith("- "): items.append(f"<li>{inline(lines[i][2:])}</li>"); i += 1
            made.append(f'<ul>{"".join(items)}</ul>')
        elif re.match(r"\d+\. ", line):
            steps = []
            while i < len(lines) and re.match(r"\d+\. ", lines[i]):
                title, body, shots = lines[i].split(". ", 1)[1], "", ""
                i += 1
                while i < len(lines) and lines[i].startswith("   "):
                    found = picture.match(lines[i].strip())
                    if found: shots += phone(found[2], found[1], root)
                    else: body += f"<p>{inline(lines[i].strip())}</p>"
                    i += 1
                steps.append(f'<li><div><h3>{inline(title)}</h3>{body}</div>{f"<div class=shots>{shots}</div>" if shots else ""}</li>')
            made.append(f'<ol class="steps">{"".join(steps)}</ol>')
        elif picture.match(line):
            shots = ""
            while i < len(lines) and (found := picture.match(lines[i])): shots += phone(found[2], found[1], root); i += 1
            made.append(f'<div class="shots">{shots}</div>')
        else: made.append(f"<p>{inline(line)}</p>"); i += 1
    return "\n".join(made)

def page(title, about, body, root="", current="", head=""):
    links = [("Get started", "start.html"), ("Guides", "guides/index.html"), ("Features", "features.html"), ("Help", "help.html")]
    nav = "".join(f'<a href="{root}{link}"{" aria-current=page" if link == current else ""}>{name}</a>' for name, link in links)
    return f'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(about)}">
<meta property="og:title" content="{html.escape(title)}">
<meta property="og:description" content="{html.escape(about)}">
<meta name="theme-color" content="#b496dc" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#38274f" media="(prefers-color-scheme: dark)">
<link rel="icon" href="{root}static/icon.svg">
<link rel="preload" href="{root}static/gabarito.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="{root}static/site.css">
{head}</head>
<body>
<a class="skip" href="#main">Skip to the content</a>
<header class="top"><nav class="wrap" aria-label="Main"><a class="home" href="{root}index.html"><img src="{root}static/icon.svg" alt="" width="34" height="34">Pinion</a>{nav}</nav></header>
<main id="main">
{body}
</main>
<footer class="foot"><div class="wrap">
<div><p><b>Pinion</b><br>Signs, installs and updates apps, right on your iPhone. Free and open source, with nothing to buy.</p><p>This website has no cookies and no tracking. The pictures show sample apps and a made-up account.</p></div>
<div><b>Start</b><ul><li><a href="{root}start.html">Get started</a></li><li><a href="{root}guides/free-account.html">Free Apple Account</a></li><li><a href="{root}guides/certificate.html">Your own certificate</a></li></ul></div>
<div><b>Learn</b><ul><li><a href="{root}guides/index.html">All guides</a></li><li><a href="{root}features.html">Features</a></li><li><a href="{root}help.html">Help</a></li></ul></div>
<div><b>Project</b><ul><li><a href="https://github.com/cisxxc/pinion">GitHub</a></li><li><a href="https://github.com/cisxxc/pinion/releases">Releases</a></li><li><a href="https://github.com/cisxxc/pinion/blob/stable/LICENSE">GPL-3.0</a></li></ul></div>
</div></footer>
</body>
</html>
'''

def write(path, text):
    path = os.path.join(out, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w", encoding="utf-8").write(text)

def sections(text):
    """The lines above --- as a dictionary, and the rest."""
    top, body = text.split("\n---\n", 1)
    return dict(line.split(": ", 1) for line in top.split("\n")), body

shutil.rmtree(out, ignore_errors=True)
used = set()
guides = {name: sections(read("guides", name + ".md")) for name in order}
assert {f[:-3] for f in os.listdir(os.path.join(here, "guides"))} == set(order), "a guide is missing from the order"
css = '<link rel="stylesheet" href="{}static/guide.css">\n'

def side(current):
    return "".join(f"<b>{g}</b>" + "".join(f'<a href="{n}.html"{" aria-current=page" if n == current else ""}>{html.escape(m["title"])}</a>' for n, (m, _) in guides.items() if m["group"] == g) for g in groups)

for name, (meta, body) in guides.items():
    body, _, following = body.partition("\nnext: ")
    following = following.strip()
    end = f'<div class="next"><b>Next</b><a href="{following}.html">{html.escape(guides[following][0]["title"])}</a><a href="index.html">All guides</a></div>'
    write(f"guides/{name}.html", page(
        f'{meta["title"]} – Pinion', meta["about"],
        f'<div class="head"><div class="wrap"><a class="back" href="index.html">All guides</a><h1>{html.escape(meta["title"])}</h1><p>{inline(meta["about"])}</p></div></div>\n'
        f'<div class="wrap cols"><nav class="side" aria-label="Guides">{side(name)}</nav><article class="doc">{markdown(body, "../")}\n{end}</article></div>',
        "../", "guides/index.html", css.format("../")))

def fill(text, root):
    text = re.sub(r"\{phone ([^|}]+?) \| ([^}]+)\}", lambda m: phone(m[1], m[2], root, True), text)
    lists = "".join(f'<section><h2>{g}</h2><ul>' + "".join(f'<li data-words="{html.escape((m["title"] + " " + m["about"] + " " + m["words"]).lower())}"><a href="{n}.html">{html.escape(m["title"])}</a><span>{inline(m["about"])}</span></li>' for n, (m, _) in guides.items() if m["group"] == g) + "</ul></section>" for g in groups)
    # Proper apostrophes, but not in tags, scripts and styles.
    parts = re.split(r"(<script.*?</script>|<style.*?</style>|<[^>]+>)", text, flags=re.S)
    text = "".join(part if i % 2 else re.sub(r"(?<=\w)'(?=\w)", "’", part) for i, part in enumerate(parts))
    return text.replace("{guides}", lists)

for file in sorted(os.listdir(os.path.join(here, "pages"))):
    meta, body = sections(read("pages", file))
    path = meta.get("path", file)
    root = "../" * path.count("/")
    write(path, page(meta["title"], meta["about"], fill(body, root), root, path, css.format(root) if meta.get("guide") else ""))

shutil.copytree(os.path.join(here, "static"), os.path.join(out, "static"))
os.makedirs(os.path.join(out, "pictures"), exist_ok=True)
for name in os.listdir(os.path.join(here, "pictures")):
    if name.startswith("moving-") or name[:-5] in used: shutil.copy(os.path.join(here, "pictures", name), os.path.join(out, "pictures"))

# Links that lead nowhere would only be noticed by visitors.
for folder, _, files in os.walk(out):
    for file in files:
        if not file.endswith(".html"): continue
        text = open(os.path.join(folder, file), encoding="utf-8").read()
        for link in re.findall(r'(?:href|src|srcset)="([^"]+)"', text):
            if re.match(r"https?:|pinion:", link): continue
            target, _, part = link.partition("#")
            path = os.path.normpath(os.path.join(folder, target)) if target else os.path.join(folder, file)
            if not os.path.exists(path): sys.exit(f"{file} links to {link}, which isn't there")
            if part and f'id="{part}"' not in open(path, encoding="utf-8").read(): sys.exit(f"{file} links to {link}, which has no such part")
print(f"{len(guides)} guides and {len(os.listdir(os.path.join(here, 'pages')))} other pages, with {len(used)} pictures")
