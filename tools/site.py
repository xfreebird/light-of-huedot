#!/usr/bin/env python3
"""The website is the docs/ folder: plain pages that GitHub Pages serves as they are. This keeps the parts
every page shares in one place and checks what a browser would otherwise be the first to notice.

    python3 tools/site.py build      write the shared parts into every page of docs/
    python3 tools/site.py check      change nothing; fail if a page is out of date, a link inside the site
                                     leads nowhere, or a page would load something from another site
    python3 tools/site.py pictures   rewrite docs/assets/shows/*.svg, the pictures of the built-in shows,
                                     from tools/illustrations.py
    python3 tools/site.py shots      rewrite docs/shots/*.webp from the store pictures (a Mac with sips,
                                     and cwebp from the webp package)

A page is written by hand and is its own source. Three places in it belong to this script, each between a
pair of comments:

    <!-- site:head -->    …  <!-- /site:head -->      character set, viewport, the content security policy,
                                                      the icon, the style sheet and the script for the theme
    <!-- site:header -->  …  <!-- /site:header -->    the bar at the top
    <!-- site:footer -->  …  <!-- /site:footer -->    the foot of the page

`<!-- site:head fetch -->` is for a page whose script reads a data file of this site (the gallery, the
downloads): its policy also allows connections to the site itself. `<!-- site:head sound -->` is for a page
that can play the sound of a community show: its policy also allows audio from the site itself. A page may
ask for both, `<!-- site:head fetch sound -->`. Every other page may load scripts, styles and pictures from
this site and nothing else, so a page cannot break the promise the privacy page makes. The policy also
refuses scripts and styles written into a page, so there are none: `check` says so before a browser does,
and it says when a page loads a script that plays audio without allowing audio.

The home page gets the hero's animation when docs/assets/intro.css and docs/assets/intro.js exist: `build`
then links them from that page.
"""

import html.parser
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
SHOW_PICTURES = DOCS / "assets/shows"
SHOTS = DOCS / "shots"

REPOSITORY = "https://github.com/xfreebird/light-of-huedot"
SHARE_FORM = REPOSITORY + "/issues/new?template=share-a-show.yml"

# The bar at the top: folder, text.
SECTIONS = [("community", "Community shows"), ("downloads", "Downloads"), ("support", "Support")]

# What a script of the site may name: places it links to, never places it loads from. The last is where the
# licences are that a community sound may have.
SITE = "https://xfreebird.github.io/light-of-huedot/"
SCRIPT_MAY_NAME = (REPOSITORY, SITE, "http://www.w3.org/2000/svg", "https://creativecommons.org/")

PLATFORMS = ("ios", "mac", "tv", "vision", "watch", "android", "windows", "linux")

MARK = re.compile(r"<!-- site:(head|header|footer)((?: [a-z]+)*) -->\n?(.*?)<!-- /site:\1 -->", re.S)

SUN = ('<svg class="sun" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" '
       'stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4.2"/>'
       '<path d="M12 2.5v2.2M12 19.3v2.2M2.5 12h2.2M19.3 12h2.2M5.3 5.3l1.6 1.6M17.1 17.1l1.6 1.6M5.3 18.7l1.6-1.6M17.1 6.9l1.6-1.6"/></svg>')
MOON = ('<svg class="moon" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" '
        'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 14.2A8 8 0 0 1 9.8 4a8 8 0 1 0 10.2 10.2z"/></svg>')
MENU = ('<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" '
        'stroke-linecap="round" aria-hidden="true"><path d="M4 7h16M4 12h16M4 17h16"/></svg>')


def pages():
    return sorted(DOCS.rglob("*.html"))


def root_of(page):
    """The way from a page back to the top of the site: "" for the home page, "../" one folder down."""
    return "../" * (len(page.relative_to(DOCS).parts) - 1)


def section_of(page):
    parts = page.relative_to(DOCS).parts
    return parts[0] if len(parts) > 1 else ""


def head(page, options):
    root = root_of(page)
    policy = ["default-src 'none'", "script-src 'self'", "style-src 'self'", "img-src 'self'"]
    if "sound" in options:
        policy.append("media-src 'self'")
    if "fetch" in options:
        policy.append("connect-src 'self'")
    policy += ["base-uri 'none'", "form-action 'none'"]
    lines = [
        '<meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width, initial-scale=1">',
        f'<meta http-equiv="Content-Security-Policy" content="{"; ".join(policy)}">',
        '<meta name="referrer" content="no-referrer">',
        '<meta name="color-scheme" content="light dark">',
        f'<link rel="icon" href="{root}icon.png">',
        f'<link rel="stylesheet" href="{root}style.css">',
    ]
    home = page == DOCS / "index.html"
    if home and (DOCS / "assets/intro.css").exists():
        lines.append('<link rel="stylesheet" href="assets/intro.css">')
    lines.append(f'<script src="{root}assets/theme.js"></script>')
    if home and (DOCS / "assets/intro.js").exists():
        lines.append('<script src="assets/intro.js" defer></script>')
    return "\n".join(lines) + "\n"


def brand(root):
    return (f'<a class="brand" href="{root or "./"}"><img src="{root}icon.png" alt="" width="32" height="32">'
            '<span>Light of Huedot</span></a>')


def header(page, options):
    root, here = root_of(page), section_of(page)
    links = []
    for folder, text in SECTIONS:
        current = ' aria-current="page"' if folder == here else ""
        links.append(f'<a href="{root}{folder}/"{current}>{text}</a>')
    links.append(f'<a href="{REPOSITORY}">Source</a>')
    return "\n".join([
        '<a class="skip-link" href="#main">Skip to the content</a>',
        '<header class="site-header">',
        '<div class="site-bar">',
        brand(root),
        '<button class="icon-button menu-button" type="button" aria-label="Menu" aria-expanded="false" '
        'aria-controls="site-nav" hidden>' + MENU + '</button>',
        '<nav class="site-nav" id="site-nav" aria-label="Site">',
        *links,
        '</nav>',
        '<button class="icon-button theme-toggle" type="button" aria-label="Switch to the dark appearance" hidden>'
        + SUN + MOON + '</button>',
        '</div>',
        '</header>',
    ]) + "\n"


def footer(page, options):
    root = root_of(page)
    return "\n".join([
        '<footer class="site-footer">',
        '<div class="footer-grid">',
        f'<div class="footer-brand">{brand(root)}<p>Light shows for Philips Hue lights.</p></div>',
        '<nav aria-labelledby="foot-app"><h2 id="foot-app">The app</h2>'
        f'<a href="{root or "./"}">Home</a><a href="{root}community/">Community shows</a><a href="{root}downloads/">Downloads</a></nav>',
        '<nav aria-labelledby="foot-help"><h2 id="foot-help">Help</h2>'
        f'<a href="{root}support/">Support</a><a href="{root}privacy/">Privacy</a></nav>',
        '<nav aria-labelledby="foot-project"><h2 id="foot-project">The project</h2>'
        f'<a href="{REPOSITORY}">Source on GitHub</a><a href="{REPOSITORY}/blob/main/LICENSE">MIT licence</a>'
        f'<a href="{REPOSITORY}/issues">Report a problem</a>'
        f'<a href="{SHARE_FORM}">Share a show</a></nav>',
        '</div>',
        '<p class="legal">Light of Huedot is an independent app. It is not affiliated with, endorsed by or sponsored by '
        'Signify or Philips. Philips Hue is a trademark of its owner.</p>',
        '</footer>',
    ]) + "\n"


PARTS = {"head": head, "header": header, "footer": footer}


def stamped(page):
    text = page.read_text(encoding="utf-8")
    found = set()

    def fill(match):
        name, options = match.group(1), match.group(2).split()
        found.add(name)
        return f"<!-- site:{name}{match.group(2)} -->\n{PARTS[name](page, options)}<!-- /site:{name} -->"

    result = MARK.sub(fill, text)
    missing = [name for name in PARTS if name not in found]
    return result, missing


# ---------------------------------------------------------------------------------------------------------
# check


class Reader(html.parser.HTMLParser):
    """What a page links to, loads and names."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.links, self.loads, self.ids, self.faults, self.policy = [], [], set(), [], None

    def handle_starttag(self, tag, attributes):
        given = dict(attributes)
        if "id" in given:
            self.ids.add(given["id"])
        if "style" in given:
            self.faults.append(f"<{tag}> has a style attribute, which the content security policy refuses")
        for name in given:
            if name.startswith("on"):
                self.faults.append(f"<{tag}> has an {name} attribute, which the content security policy refuses")
        if tag == "style":
            self.faults.append("a <style> block, which the content security policy refuses")
        if tag == "script" and "src" not in given:
            self.faults.append("a script written into the page, which the content security policy refuses")
        if tag == "meta" and (given.get("http-equiv") or "").lower() == "content-security-policy":
            self.policy = given.get("content", "")
        if tag == "a" and given.get("href") is not None:
            self.links.append(given["href"])
        for name in ("src", "poster", "data"):
            if given.get(name) is not None and tag != "a":
                self.loads.append(given[name])
        if tag in ("link", "use", "image") and given.get("href") is not None:
            self.loads.append(given["href"])
        if given.get("srcset"):
            self.loads += [part.split()[0] for part in given["srcset"].split(",") if part.split()]

    handle_startendtag = handle_starttag


def target_of(page, address):
    """The file an address inside the site leads to, and the part after its #."""
    address, _, fragment = address.partition("#")
    address = address.partition("?")[0]
    target = (page.parent / address).resolve() if address else page
    if target.is_dir():
        target = target / "index.html"
    return target, fragment


def check_page(page, readers):
    name = page.relative_to(ROOT)
    reader = readers[page]
    faults = [f"{name}: {fault}" for fault in reader.faults]
    if reader.policy is None or "default-src 'none'" not in reader.policy:
        faults.append(f"{name}: no content security policy")
    for address in reader.loads:
        if re.match(r"[a-z][a-z0-9+.-]*:|//", address, re.I):
            faults.append(f"{name}: loads {address}, which is not part of this site")
            continue
        target, _ = target_of(page, address)
        if not target.is_file() or DOCS.resolve() not in target.parents:
            faults.append(f"{name}: loads {address}, which is not there")
        elif target.suffix == ".js" and "new Audio(" in target.read_text(encoding="utf-8") and "media-src 'self'" not in (reader.policy or ""):
            faults.append(f"{name}: loads {address}, which plays audio, and its policy allows none: "
                          "write <!-- site:head sound --> in the page")
    for address in reader.links:
        if address.startswith(("https://", "lightofhuedot://")):
            continue
        if re.match(r"[a-z][a-z0-9+.-]*:|//", address, re.I):
            faults.append(f"{name}: links to {address}; a link out of the site starts with https://")
            continue
        target, fragment = target_of(page, address)
        if not target.is_file() or DOCS.resolve() not in target.parents:
            faults.append(f"{name}: links to {address}, which is not there")
        elif fragment and target in readers and fragment not in readers[target].ids and target.parent != DOCS / "show":
            faults.append(f"{name}: links to {address}, and that page has nothing named {fragment}")
    return faults


def check_styles():
    faults = []
    for sheet in sorted(DOCS.rglob("*.css")):
        name, text = sheet.relative_to(ROOT), sheet.read_text(encoding="utf-8")
        if "@import" in text:
            faults.append(f"{name}: @import; keep the styles in the file itself")
        for address in re.findall(r"url\(\s*['\"]?([^'\")]+)", text):
            if re.match(r"[a-z][a-z0-9+.-]*:|//", address, re.I):
                faults.append(f"{name}: loads {address}, which is not part of this site")
            elif not (sheet.parent / address.partition("#")[0]).is_file():
                faults.append(f"{name}: loads {address}, which is not there")
    main = (DOCS / "style.css").read_text(encoding="utf-8")
    dark = re.findall(r"/\* dark:start \*/(.*?)/\* dark:end \*/", main, re.S)
    if len(dark) != 2 or dark[0].split() != dark[1].split():
        faults.append("docs/style.css: the dark colours are written twice (for the system setting and for the switch) "
                      "and the two copies must be the same")
    return faults


def check_scripts():
    faults = []
    for script in sorted(DOCS.rglob("*.js")):
        text = script.read_text(encoding="utf-8")
        for address in re.findall(r"https?://[^\s\"'`)<>]+", text):
            if not address.startswith(SCRIPT_MAY_NAME):
                faults.append(f"{script.relative_to(ROOT)}: names {address}; a script of the site reaches no other site")
    return faults


def check_downloads():
    """docs/downloads/downloads.json in the shape docs/downloads/README.md describes. Keys it does not know are left alone."""
    path = DOCS / "downloads/downloads.json"
    name = path.relative_to(ROOT)
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        return [f"{name}: {error}"]
    faults = []

    def https(value):
        return isinstance(value, str) and re.fullmatch(r"https://[^\s\"'<>]+", value) is not None

    def text(value):
        return isinstance(value, str) and value.strip() != ""

    if not isinstance(data, dict) or not isinstance(data.get("platforms"), dict):
        return [f"{name}: an object with \"platforms\" is expected"]
    if data.get("version") is not None and not text(data["version"]):
        faults.append(f"{name}: \"version\" is a text or null")
    if data.get("date") is not None and not (isinstance(data["date"], str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", data["date"])):
        faults.append(f"{name}: \"date\" is written 2027-01-31, or null")
    if data.get("release") is not None and not https(data["release"]):
        faults.append(f"{name}: \"release\" is an https address or null")
    for platform, entry in data["platforms"].items():
        where = f"{name}: {platform}"
        if platform not in PLATFORMS:
            faults.append(f"{where}: the page has no card of that name (it has {', '.join(PLATFORMS)})")
            continue
        if not isinstance(entry, dict):
            faults.append(f"{where}: an object is expected")
            continue
        store = entry.get("store")
        if store is not None and store != "soon" and not https(store):
            faults.append(f"{where}: \"store\" is \"soon\", an https address or null")
        files = entry.get("files", [])
        if not isinstance(files, list):
            faults.append(f"{where}: \"files\" is a list")
            continue
        if files and platform != "linux":
            faults.append(f"{where}: only Linux has files; the other cards lead to their store")
        for index, item in enumerate(files, start=1):
            at = f"{where}, file {index}"
            if not isinstance(item, dict):
                faults.append(f"{at}: an object is expected")
                continue
            if not text(item.get("label")):
                faults.append(f"{at}: \"label\" is missing")
            if not https(item.get("url")):
                faults.append(f"{at}: \"url\" is an https address")
            for key in ("what", "version", "architecture"):
                if item.get(key) is not None and not text(item[key]):
                    faults.append(f"{at}: \"{key}\" is a text or left out")
            size = item.get("size")
            if size is not None and not (isinstance(size, int) and not isinstance(size, bool) and size > 0):
                faults.append(f"{at}: \"size\" is a whole number of bytes")
            digest = item.get("sha256")
            if digest is not None and not (isinstance(digest, str) and re.fullmatch(r"[0-9a-f]{64}", digest)):
                faults.append(f"{at}: \"sha256\" is 64 hexadecimal digits in lower case")
    return faults


def check():
    faults, readers = [], {}
    for page in pages():
        text = page.read_text(encoding="utf-8")
        result, missing = stamped(page)
        name = page.relative_to(ROOT)
        for part in missing:
            faults.append(f"{name}: no <!-- site:{part} --> … <!-- /site:{part} -->")
        if result != text:
            faults.append(f"{name} is out of date: run python3 tools/site.py build")
        reader = Reader()
        reader.feed(text)
        readers[page] = reader
    for page in pages():
        faults += check_page(page, readers)
    faults += check_styles() + check_scripts() + check_downloads()
    if faults:
        raise SystemExit("\n".join(faults))
    print(f"the site is up to date: {len(readers)} pages, every link inside it leads somewhere, nothing is loaded from elsewhere")


def build():
    for page in pages():
        result, missing = stamped(page)
        if missing:
            raise SystemExit(f"{page.relative_to(ROOT)}: no <!-- site:{missing[0]} --> … <!-- /site:{missing[0]} -->")
        if result != page.read_text(encoding="utf-8"):
            page.write_text(result, encoding="utf-8")
            print(f"wrote {page.relative_to(ROOT)}")
    print("the pages are up to date")


# ---------------------------------------------------------------------------------------------------------
# pictures of the built-in shows


def pictures():
    """One SVG per drawing of tools/illustrations.py, as the apps show it where movement is switched off."""
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import illustrations as art

    SHOW_PICTURES.mkdir(parents=True, exist_ok=True)
    for show_id, draw in art.DRAWINGS.items():
        palette = art.PALETTES[show_id]
        top = art.mix(0x0B0D17, palette[0], 0.30)
        bottom = art.mix(0x07080F, palette[1 % len(palette)], 0.12)
        out = [
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {art.WIDTH} {art.HEIGHT}">',
            f'<defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#{top:06X}"/>'
            f'<stop offset="1" stop-color="#{bottom:06X}"/></linearGradient>'
            f'<clipPath id="frame"><rect width="{art.WIDTH}" height="{art.HEIGHT}"/></clipPath></defs>',
            f'<rect width="{art.WIDTH}" height="{art.HEIGHT}" fill="url(#sky)"/>',
            '<g clip-path="url(#frame)">',
        ]
        for path, fill_ink, stroke_ink, width, how in draw():
            placing, opacity = "", 1.0
            if how is not None:
                dx, dy, degrees, scale, opacity = art.pose(how, 0.0)
                px, py = how[8], how[9]
                placing = (f' transform="translate({dx + px:.2f} {dy + py:.2f}) rotate({degrees:.2f}) '
                           f'scale({scale:.3f}) translate({-px} {-py})"')
            if fill_ink is not None:
                colour, alpha = art.svg_ink(fill_ink, palette)
                out.append(f'<path d="{path}" fill="{colour}" fill-opacity="{alpha * opacity:.2f}"{placing}/>')
            else:
                colour, alpha = art.svg_ink(stroke_ink, palette)
                out.append(f'<path d="{path}" fill="none" stroke="{colour}" stroke-opacity="{alpha * opacity:.2f}" '
                           f'stroke-width="{width}" stroke-linecap="round" stroke-linejoin="round"{placing}/>')
        out += ["</g>", "</svg>", ""]
        (SHOW_PICTURES / f"{show_id}.svg").write_text("\n".join(out), encoding="utf-8")
    print(f"wrote {len(art.DRAWINGS)} pictures to {SHOW_PICTURES.relative_to(ROOT)}")


# ---------------------------------------------------------------------------------------------------------
# web copies of the store pictures

# name in docs/shots, the store picture it is made from, its width in pixels (about twice the width it is shown at).
SHOT_SOURCES = [
    ("iphone-home", "fastlane/screenshots/ios/en-US/iphone69-01-home.png", 600),
    ("iphone-playing", "fastlane/screenshots/ios/en-US/iphone69-02-playing.png", 600),
    ("iphone-editor", "fastlane/screenshots/ios/en-US/iphone69-05-editor.png", 600),
    ("mac-dark", "fastlane/screenshots/mac/en-US/mac-01-home.png", 1440),
    ("mac-light", "fastlane/screenshots/mac/en-US/mac-08-light.png", 1440),
    ("tv-home", "fastlane/screenshots/tv/en-US/tv-01-home.png", 1280),
    ("vision-home", "fastlane/screenshots/vision/en-US/vision-01-home.png", 1280),
    ("watch-shows", "fastlane/screenshots/ios/en-US/watch-s10-01-shows.png", 416),
    ("watch-playing", "fastlane/screenshots/ios/en-US/watch-s10-02-playing.png", 416),
    ("android-home", "fastlane/metadata/android/en-US/images/phoneScreenshots/1.png", 540),
    ("windows-dark", "windows/store/screenshots/01-home-dark.png", 1360),
    ("windows-light", "windows/store/screenshots/07-home-light.png", 1360),
    # The first page's stage: the app icon, large enough for a sharp screen. The intro is drawn over it.
    ("icon-large", "ios/LightOfDot/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png", 640),
]


def shots():
    SHOTS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        for name, source, width in SHOT_SOURCES:
            small, out = Path(scratch) / f"{name}.png", SHOTS / f"{name}.webp"
            subprocess.run(["sips", "--resampleWidth", str(width), str(ROOT / source), "--out", str(small)],
                           check=True, stdout=subprocess.DEVNULL)
            subprocess.run(["cwebp", "-quiet", "-q", "84", "-m", "6", "-sharp_yuv", str(small), "-o", str(out)], check=True)
            print(f"wrote {out.relative_to(ROOT)}: {out.stat().st_size // 1000} kB")


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    commands = {"build": build, "check": check, "pictures": pictures, "shots": shots}
    if command not in commands:
        raise SystemExit(__doc__)
    commands[command]()


if __name__ == "__main__":
    main()
