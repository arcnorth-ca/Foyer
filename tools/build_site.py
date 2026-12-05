#!/usr/bin/env python3
"""Builds Foyer TV's website (GitHub Pages) into site/.

  python3 tools/build_site.py          (needs: pip install pillow fonttools brotli)

The page is site-src/index.html. This fills in the version and "What's new" (from VERSION and
CHANGELOG.md, so the site never goes stale), makes web-sized pictures of the screenshots and
scenes, and trims Foyer's font to what a web page needs. The "Foyer TV website" workflow runs it
on every push to main and publishes the result.
"""
import html
import json
import re
import shutil
from pathlib import Path

from fontTools import subset
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "site"

# the photo scenes: where the clock (top) and the cut-out strip (front) go, as in lib/scenes.dart,
# and the hours of the day each one stands for on the page (Foyer's "follow the sun", roughly)
SCENES = [
    ("meadow", "Misty meadow", "Sunrise", 150, 310, 5, 8),
    ("mistforest", "Misty forest", "Morning", 150, None, 8, 11),
    ("matterhorn", "Matterhorn", "Midday", 150, None, 11, 13),
    ("lakeland", "Mountain lake", "Afternoon", 150, 150, 13, 16),
    ("beach", "Palm beach", "Golden hour", 150, 280, 16, 18),
    ("volcano", "Volcano at dusk", "Dusk", 150, 400, 18, 20),
    ("starlake", "Starry lake", "Night", 150, None, 20, 24),
    ("badlands", "Starry badlands", "Late night", 150, 300, 0, 5),
]

SHOTS = ["home", "search", "alert", "sleep", "settings", "companion"]


def web_picture(src: Path, dst: Path, width: int, quality: int = 80):
    im = Image.open(src)
    alpha = "A" in im.getbands() or "transparency" in im.info
    im = im.convert("RGBA" if alpha else "RGB")
    if im.width > width:
        im = im.resize((width, round(im.height * width / im.width)), Image.LANCZOS)
    dst.parent.mkdir(parents=True, exist_ok=True)
    im.save(dst, "WEBP", quality=quality, method=6)


def fonts():
    (OUT / "fonts").mkdir(parents=True, exist_ok=True)
    for weight, name in [(200, "ExtraLight"), (400, "Regular"), (500, "Medium"), (700, "Bold"), (800, "ExtraBold")]:
        opts = subset.Options()
        opts.flavor = "woff2"
        opts.layout_features = ["kern", "liga", "tnum"]
        opts.name_IDs = []
        opts.notdef_outline = True
        font = subset.load_font(str(ROOT / "fonts" / f"PlusJakartaSans-{name}.ttf"), opts)
        s = subset.Subsetter(opts)
        # Latin, French accents, punctuation, arrows
        s.populate(unicodes=list(range(0x20, 0x7F)) + list(range(0xA0, 0x180)) + [0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2026, 0x2192, 0x00B0])
        s.subset(font)
        subset.save_font(font, str(OUT / "fonts" / f"jakarta-{weight}.woff2"), opts)


def inline_md(t: str) -> str:
    t = html.escape(t, quote=False)
    t = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", t)
    t = re.sub(r"`(.+?)`", r"<code>\1</code>", t)
    return re.sub(r"\[(.+?)\]\((https?://[^)]+)\)", r'<a href="\2">\1</a>', t)


def whats_new(n: int = 3) -> str:
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    parts = re.split(r"^## ", text, flags=re.M)[1:n + 1]
    out = []
    for p in parts:
        lines = p.strip().splitlines()
        ver = lines[0].strip()
        body, in_list = [], False
        for ln in lines[1:]:
            ln = ln.rstrip()
            m = re.match(r"^\*\*(.+?)\*\*\s*$", ln)
            if m:
                if in_list:
                    body.append("</ul>")
                    in_list = False
                body.append(f"<h4>{html.escape(m.group(1))}</h4>")
            elif ln.startswith("- "):
                if not in_list:
                    body.append("<ul>")
                    in_list = True
                body.append(f"<li>{inline_md(ln[2:])}</li>")
            elif ln.strip() and in_list and body:
                body[-1] = body[-1][:-5] + " " + inline_md(ln.strip()) + "</li>"
        if in_list:
            body.append("</ul>")
        out.append(f'<article><h3>{html.escape(ver)}</h3>{"".join(body)}</article>')
    return "\n      ".join(out)


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir()
    version = (ROOT / "VERSION").read_text().strip()

    for name in SHOTS:
        src = next(p for p in (ROOT / "docs/screenshots").glob(name + ".*"))
        web_picture(src, OUT / "img" / f"{name}.webp", 1600)
    for key, *_ in SCENES:
        web_picture(ROOT / "scenes" / f"{key}.jpg", OUT / "scenes" / f"{key}.webp", 1920, 78)
        web_picture(ROOT / "scenes" / f"{key}.jpg", OUT / "scenes" / f"{key}-small.webp", 480, 74)
        front = ROOT / "scenes" / f"{key}-front.webp"
        if front.exists():
            shutil.copy2(front, OUT / "scenes" / front.name)
    Image.open(ROOT / "docs/icon.png").convert("RGBA").resize((192, 192), Image.LANCZOS).save(OUT / "icon.png")
    fonts()

    scenes_json = json.dumps([
        {"key": k, "name": n, "when": w, "top": top, "front": front, "from": a, "to": b}
        for k, n, w, top, front, a, b in SCENES
    ])
    buttons = "".join(
        f'<button class="scene" type="button" data-key="{k}" aria-pressed="false">'
        f'<img src="scenes/{k}-small.webp" width="480" height="270" loading="lazy" alt="">'
        f"<span>{html.escape(n)}<small>{html.escape(w)}</small></span></button>"
        for k, n, w, *_ in SCENES
    )
    page = (ROOT / "site-src/index.html").read_text(encoding="utf-8")
    page = (page.replace("{{VERSION}}", html.escape(version))
                .replace("{{WHATSNEW}}", whats_new())
                .replace("{{SCENES_JSON}}", scenes_json)
                .replace("{{SCENE_BUTTONS}}", buttons))
    left = re.search(r"\{\{[A-Z_]+\}\}", page)
    if left:
        raise SystemExit("unfilled placeholder " + left.group(0))
    (OUT / "index.html").write_text(page, encoding="utf-8")
    (OUT / ".nojekyll").write_text("")
    size = sum(f.stat().st_size for f in OUT.rglob("*") if f.is_file())
    print(f"site/ built for Foyer TV {version}: {size // 1024} KB")


if __name__ == "__main__":
    main()
