#!/usr/bin/env bash
# Installs the release build and what the desktop needs to know about it into a folder. One layout for every
# package: scripts/package-linux.sh, debian/rules, rpm/lightofhuedot.spec and the Flatpak manifest all call
# this.
#
#   linux/packaging/install.sh <destdir> [prefix=/usr]
#
# <destdir> is the folder that stands for the root ("" installs for real). Expects the release build
# (override with LIGHTOFHUEDOT_BIN):
#   linux/.build/release/lightofhuedot      cd linux && swift build -c release --static-swift-stdlib
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
linux="$(cd "$here/.." && pwd)"
dest="${1?usage: install.sh <destdir> [prefix=/usr]}"
dest="${dest%/}"
prefix="${2:-/usr}"
root="$dest$prefix"
id=io.github.xfreebird.LightOfHuedot

bin="${LIGHTOFHUEDOT_BIN:-$linux/.build/release/lightofhuedot}"
[[ -f "$bin" ]] || { echo "install.sh: missing $bin (build it: cd linux && swift build -c release --static-swift-stdlib)" >&2; exit 1; }

install -Dm755 "$bin" "$root/bin/lightofhuedot"
install -Dm644 "$linux/../LICENSE" "$root/share/licenses/lightofhuedot/LICENSE"
install -Dm644 "$linux/data/$id.desktop" "$root/share/applications/$id.desktop"
install -Dm644 "$linux/data/$id.metainfo.xml" "$root/share/metainfo/$id.metainfo.xml"
for icon in "$linux"/data/icons/hicolor/*/apps/"$id".png; do
  size="$(basename "$(dirname "$(dirname "$icon")")")"
  install -Dm644 "$icon" "$root/share/icons/hicolor/$size/apps/$id.png"
done
# The sounds of the built-in shows, and the list that says how long each one is. The app looks for them beside
# itself (../share from the program), so they are found wherever the two folders are unpacked together.
sounds="$linux/../sounds/builtin"
[[ -f "$sounds/sounds.json" ]] || { echo "install.sh: missing $sounds/sounds.json" >&2; exit 1; }
for sound in "$sounds"/*.mp3 "$sounds/sounds.json"; do
  install -Dm644 "$sound" "$root/share/lightofhuedot/sounds/$(basename "$sound")"
done
