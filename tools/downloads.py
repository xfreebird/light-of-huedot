#!/usr/bin/env python3
"""The Downloads page: the Linux packages of a release, and the store pages of all the other apps.

    python3 tools/downloads.py list  <version> <build>             what dist/ holds for that build: size and SHA-256
    python3 tools/downloads.py write <version> <build> [date]      put them into docs/downloads/downloads.json
    python3 tools/downloads.py notes <version> <build>             the text of the GitHub release, with the checksums
    python3 tools/downloads.py store <platform> [<platform> ...]   link these cards to their store page, when it answers

The website sends people to the stores; only Linux, which has none, has files to download. Its packages are
put into dist/linux/, which is not in the repository, and are published in the GitHub release
`v<version>-<build>` under the name they have there.

The apps for iPhone, Mac, Apple TV and Vision Pro share one page in the App Store and are released one by one,
so `store` takes the platforms that are out: `store ios watch mac`.
"""

import datetime
import hashlib
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"
DATA = ROOT / "docs/downloads/downloads.json"
REPOSITORY = "https://github.com/xfreebird/light-of-huedot"

# The store page of each app. A page exists only once its store has published the app, so the website names it
# when `store` is run for it, and says "soon" until then. The watch app comes with the iPhone app. Linux has no
# store: its packages are the only files the website offers.
APP_STORE = "https://apps.apple.com/app/id6852855674"
STORES = {
    "ios": APP_STORE, "mac": APP_STORE, "tv": APP_STORE, "vision": APP_STORE, "watch": APP_STORE,
    "android": "https://play.google.com/store/apps/details?id=com.xfreebird.lightofhuedot",
    "windows": "https://apps.microsoft.com/detail/9PCCQ7Q1DZ1W",
}
PLATFORMS = [*STORES, "linux"]

# Platform, where the file is in dist/, what it is called on the page, what is said about it, what it runs on.
# {v} is the version and {b} the build. The order is the order on the page.
FILES = [
    ("linux", "linux/lightofhuedot-{v}-{b}-x86_64.flatpak", "Flatpak, x86-64",
     "For any distribution with Flatpak: flatpak install --user followed by the file.", "x86-64"),
    ("linux", "linux/lightofhuedot-{v}-{b}-aarch64.flatpak", "Flatpak, ARM64",
     "For any distribution with Flatpak: flatpak install --user followed by the file.", "ARM64"),
    ("linux", "linux/lightofhuedot_{v}-{b}_amd64.deb", "Debian and Ubuntu, x86-64",
     "Install it with apt install followed by the file.", "x86-64"),
    ("linux", "linux/lightofhuedot_{v}-{b}_arm64.deb", "Debian and Ubuntu, ARM64",
     "Install it with apt install followed by the file.", "ARM64"),
    ("linux", "linux/lightofhuedot-{v}-{b}.x86_64.rpm", "Fedora, x86-64",
     "Install it with dnf install followed by the file.", "x86-64"),
    ("linux", "linux/lightofhuedot-{v}-{b}.aarch64.rpm", "Fedora, ARM64",
     "Install it with dnf install followed by the file.", "ARM64"),
    ("linux", "linux/lightofhuedot-{v}-{b}-x86_64.tar.gz", "Archive, x86-64",
     "The program and its files, to unpack where you like.", "x86-64"),
    ("linux", "linux/lightofhuedot-{v}-{b}-aarch64.tar.gz", "Archive, ARM64",
     "The program and its files, to unpack where you like.", "ARM64"),
]


def tag(version, build):
    return f"v{version}-{build}"


def found(version, build):
    """The packages of this build that are in dist/: (platform, path, label, what, architecture, size, sha256)."""
    result = []
    for platform, pattern, label, what, architecture in FILES:
        path = DIST / pattern.format(v=version, b=build)
        if path.is_file():
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            result.append((platform, path, label, what, architecture, path.stat().st_size, digest))
    return result


def megabytes(size):
    return f"{size / 1_000_000:.1f} MB"


def listing(version, build):
    files = found(version, build)
    if not files:
        sys.exit(f"dist/ holds no package of {version} ({build})")
    for platform, path, label, _, architecture, size, digest in files:
        print(f"{platform:8} {path.relative_to(ROOT)}  {megabytes(size)}  {architecture}\n         sha256 {digest}")
    return files


def published():
    """What the page says now, with an entry for every card."""
    data = json.loads(DATA.read_text()) if DATA.is_file() else {"version": None, "date": None, "release": None}
    now = data.get("platforms", {})
    data["platforms"] = {name: {"store": now.get(name, {}).get("store") or "soon",
                                "files": now.get(name, {}).get("files", []) if name == "linux" else []}
                         for name in PLATFORMS}
    return data


def save(data):
    DATA.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
    print(f"wrote {DATA.relative_to(ROOT)}: check it with python3 tools/site.py check")


def write(version, build, date):
    files = listing(version, build)
    data = published()
    data.update(version=version, date=date, release=f"{REPOSITORY}/releases/tag/{tag(version, build)}")
    data["platforms"]["linux"]["files"] = [{
        "label": label, "what": what,
        "url": f"{REPOSITORY}/releases/download/{tag(version, build)}/{path.name}",
        "version": f"{version} ({build})", "architecture": architecture, "size": size, "sha256": digest,
    } for _, path, label, what, architecture, size, digest in files]
    save(data)


def store(names):
    data = published()
    for name in names:
        if name not in STORES:
            sys.exit(f"{name} has no store; the cards with one are {', '.join(STORES)}")
        try:
            request = urllib.request.Request(STORES[name], headers={"User-Agent": "Mozilla/5.0"})
            urllib.request.urlopen(request, timeout=20).close()
        except (urllib.error.URLError, TimeoutError) as error:
            sys.exit(f"{name}: {STORES[name]} is not there yet ({error}); nothing was written")
        data["platforms"][name]["store"] = STORES[name]
    save(data)


def notes(version, build):
    files = found(version, build)
    lines = [f"Light of Huedot {version}, build {build}.", "",
             "What each file is and how it is installed is on the downloads page:",
             "https://xfreebird.github.io/light-of-huedot/downloads/", "",
             "| File | For | Size | SHA-256 |", "|---|---|---|---|"]
    for _, path, label, _, architecture, size, digest in files:
        lines.append(f"| `{path.name}` | {label} | {megabytes(size)} | `{digest}` |")
    print("\n".join(lines))


def main(arguments):
    if len(arguments) >= 2 and arguments[0] == "store":
        store(arguments[1:])
    elif len(arguments) >= 3 and arguments[0] in ("list", "write", "notes"):
        command, version, build = arguments[:3]
        if command == "list":
            listing(version, build)
        elif command == "notes":
            notes(version, build)
        else:
            write(version, build, arguments[3] if len(arguments) > 3 else datetime.date.today().isoformat())
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
