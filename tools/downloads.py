#!/usr/bin/env python3
"""The files of a release, for the Downloads page and the GitHub release.

    python3 tools/downloads.py list  <version> <build>             what dist/ holds for that build: size and SHA-256
    python3 tools/downloads.py write <version> <build> [date]      write docs/downloads/downloads.json for it
    python3 tools/downloads.py notes <version> <build>             the text of the GitHub release, with the checksums

The packages are built on this machine into dist/ (fastlane/SIGNING.md), which is not in the repository. Each
is published in the GitHub release `v<version>-<build>` under the name it has in dist/. A platform that has no
package in this build, because nothing changed for it, keeps the files the page names now. The stores' own
pages are named in STORES below once an app is in a store.
"""

import datetime
import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"
DATA = ROOT / "docs/downloads/downloads.json"
REPOSITORY = "https://github.com/xfreebird/light-of-huedot"

# The store page of each app: "soon" until it is in the store. The watch app comes with the iPhone app.
STORES = {
    "ios": "soon", "mac": "soon", "tv": "soon", "vision": "soon", "watch": "soon",
    "android": "soon", "windows": "soon", "linux": "soon",
}

# Platform, where the file is in dist/, what it is called on the page, what is said about it, what it runs on.
# {v} is the version and {b} the build. The order is the order on the page.
FILES = [
    ("mac", "macos/LightOfHuedot-{v}-{b}.dmg", "Disk image",
     "Open it and drag the app into Applications. It is signed and checked by Apple, and it is the same app "
     "as the one for the Mac App Store.", "Apple silicon and Intel"),
    ("android", "android/LightOfHuedot-{v}-{b}.apk", "Android package",
     "For a phone or tablet without Google Play. Android asks before it installs a file from a browser. "
     "It cannot be installed over the app from Google Play, or the other way round: remove the one first.",
     "arm64, arm, x86-64, x86"),
    ("windows", "windows/LightOfHuedot-{v}-{b}-windows-x64.zip", "Windows, x64",
     "Unpack it anywhere and start Light of Huedot. It is not signed, so Windows asks once whether to run it.",
     "x64"),
    ("windows", "windows/LightOfHuedot-{v}-{b}-windows-arm64.zip", "Windows, ARM64",
     "Unpack it anywhere and start Light of Huedot. It is not signed, so Windows asks once whether to run it.",
     "ARM64"),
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


def write(version, build, date):
    files = listing(version, build)
    platforms = {name: {"store": store, "files": []} for name, store in STORES.items()}
    for platform, path, label, what, architecture, size, digest in files:
        platforms[platform]["files"].append({
            "label": label, "what": what,
            "url": f"{REPOSITORY}/releases/download/{tag(version, build)}/{path.name}",
            "version": f"{version} ({build})", "architecture": architecture, "size": size, "sha256": digest,
        })
    published = json.loads(DATA.read_text())["platforms"] if DATA.is_file() else {}
    for name, platform in platforms.items():
        platform["files"] = platform["files"] or published.get(name, {}).get("files", [])
    data = {"version": version, "date": date, "release": f"{REPOSITORY}/releases/tag/{tag(version, build)}",
            "platforms": platforms}
    DATA.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
    print(f"wrote {DATA.relative_to(ROOT)}: check it with python3 tools/site.py check")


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
    if len(arguments) >= 3 and arguments[0] in ("list", "write", "notes"):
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
