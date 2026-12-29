#!/usr/bin/env bash
# Builds the Linux app's packages on this machine, into dist/linux/. Runs on Linux, for the architecture it
# runs on.
#
#   scripts/package-linux.sh <build number>                 everything whose tools are installed
#   LIGHTOFHUEDOT_PACKAGES="tar rpm" scripts/package-linux.sh <build number>
#
# The version is the newest <release> in linux/data/io.github.xfreebird.LightOfHuedot.metainfo.xml; the build
# number is the one all the apps of a release share. With version 1.0.0 and build 5, on ARM64 (and on x86-64):
#
#   tar      dist/linux/lightofhuedot-1.0.0-5-aarch64.tar.gz    (…-x86_64.tar.gz)    the program and its files
#   deb      dist/linux/lightofhuedot_1.0.0-5_arm64.deb         (…_amd64.deb)        dpkg-buildpackage, debhelper
#   rpm      dist/linux/lightofhuedot-1.0.0-5.aarch64.rpm       (….x86_64.rpm)       rpmbuild
#   flatpak  dist/linux/lightofhuedot-1.0.0-5-aarch64.flatpak   (…-x86_64.flatpak)   flatpak-builder, GNOME runtime
#
# These are the names tools/downloads.py looks for. Packages of another architecture that are already in
# dist/linux/ are left alone.
#
# Needs a Swift 6 toolchain and the development packages named in linux/README.md. A package whose tool is
# missing is skipped with a message; the script fails only if a package it attempts fails. Nothing is
# uploaded anywhere.
#   LIGHTOFHUEDOT_SKIP_BUILD=1   use the release build that is already there
#   LIGHTOFHUEDOT_SKIP_TESTS=1   do not run the tests first
#
# A program runs on distributions as new as the one it was built on, or newer. For packages to hand out,
# build on the oldest distribution they should serve.
set -euo pipefail

build=${1:-}
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo "usage: scripts/package-linux.sh <build number>" >&2; exit 2; }
if [[ "$(uname -s)" != "Linux" ]]; then
  echo "package-linux.sh builds Linux packages and runs on Linux only (this is $(uname -s)); see linux/README.md." >&2
  exit 1
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/dist/linux"
work="$root/dist/.work-linux"
packages="${LIGHTOFHUEDOT_PACKAGES:-tar deb rpm flatpak}"
id=io.github.xfreebird.LightOfHuedot
metainfo="$root/linux/data/$id.metainfo.xml"

version="$(sed -n 's/.*<release version="\([^"]*\)".*/\1/p' "$metainfo" | head -1)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "cannot read a version like 1.2.3 from $metainfo" >&2; exit 1; }
arch="$(uname -m)"
case "$arch" in
  x86_64) deb_arch=amd64 ;;
  aarch64) deb_arch=arm64 ;;
  *) echo "no packages are made for $arch" >&2; exit 1 ;;
esac

wants() { [[ " $packages " == *" $1 "* ]]; }
skip() { echo "-- $1: skipped: $2"; }
have() { command -v "$1" >/dev/null 2>&1; }

rm -rf "$work"
mkdir -p "$out" "$work"
built=()

# ── Build and stage, for the packages that are cut from a build on this machine ──────────────────────────
# (The Flatpak builds the program itself, inside its own SDK.)
stage="$work/stage"
if wants tar || wants deb || wants rpm; then
  if [[ "${LIGHTOFHUEDOT_SKIP_BUILD:-0}" != 1 ]]; then
    have swift || { echo "swift not found: install a Swift 6 toolchain (https://www.swift.org/install/linux/)" >&2; exit 1; }
    if [[ "${LIGHTOFHUEDOT_SKIP_TESTS:-0}" != 1 ]]; then
      echo "== the tests"
      (cd "$root/linux" && swift test)
    fi
    # The Swift libraries are linked into the program, so no Swift package is needed where it runs.
    echo "== the program (release)"
    (cd "$root/linux" && swift build -c release --static-swift-stdlib)
  fi

  # One layout (/usr) for every package.
  echo "== staging into $stage"
  "$root/linux/packaging/install.sh" "$stage" /usr
  if have strip; then
    strip --strip-unneeded "$stage/usr/bin/lightofhuedot"
  fi
fi

# The version the app shows in its settings must be the one the packages carry.
shown="$(sed -n 's/^ *static let current = "\(.*\)"$/\1/p' "$root/linux/Sources/LightOfDot/UI/SettingsPage.swift")"
[[ "$shown" == "$version" ]] || { echo "the app says it is version $shown, the packages would say $version" >&2; exit 1; }

if have desktop-file-validate; then
  desktop-file-validate "$root/linux/data/$id.desktop"
fi
if have appstreamcli; then
  # What it finds is shown and does not stop the packages.
  appstreamcli validate --no-net "$metainfo" ||
    echo "!! appstreamcli found problems in the metainfo (see above)"
fi

# ── tar.gz: the same files, to unpack where one likes ────────────────────────────────────────────────────
if wants tar; then
  echo "== archive"
  name="lightofhuedot-$version-$build-$arch"
  mkdir -p "$work/tar/$name"
  cp -a "$stage/usr/." "$work/tar/$name/"
  cp "$root/LICENSE" "$work/tar/$name/LICENSE"
  cat > "$work/tar/$name/README.txt" <<EOF
Light of Huedot $version (build $build) for Linux, $arch

Start it:     bin/lightofhuedot
Demo mode:    bin/lightofhuedot --demo

It needs GTK 4.14 and libadwaita 1.5 or later, libsoup 3, libsecret, the PulseAudio client library
(PipeWire's stand-in for it will do) and GStreamer 1.24 or later with its "base" and "good" plugins, which
play the sounds. With GStreamer's "libav" plugin it also plays M4A files.

Keep bin and share side by side: the sounds of the shows are in share.

For the desktop to list it and to open show links with it, copy the folders into ~/.local:
    cp -r bin share ~/.local/
    update-desktop-database ~/.local/share/applications
(~/.local/bin has to be in PATH.)

https://xfreebird.github.io/light-of-huedot/
EOF
  rm -f "$out/$name.tar.gz"
  tar -C "$work/tar" --owner=0 --group=0 -czf "$out/$name.tar.gz" "$name"
  built+=("$name.tar.gz")
fi

# ── .deb (debhelper, cut from the staged folder) ─────────────────────────────────────────────────────────
if wants deb; then
  if have dpkg-buildpackage && have dh; then
    echo "== Debian package"
    src="$work/deb/lightofhuedot-$version"
    mkdir -p "$src"
    cp -a "$root/linux/packaging/debian" "$src/debian"
    # The version in the changelog is the one of this build.
    sed -i "1s/^lightofhuedot ([^)]*)/lightofhuedot ($version-$build)/" "$src/debian/changelog"
    # -d: the Swift toolchain is not a Debian package; -b: the binary package only.
    (cd "$src" && LIGHTOFHUEDOT_STAGE="$stage" dpkg-buildpackage -us -uc -b -d)
    name="lightofhuedot_${version}-${build}_${deb_arch}.deb"
    [[ -f "$work/deb/$name" ]] || { echo "expected $name, found: $(cd "$work/deb" && ls *.deb 2>/dev/null)" >&2; exit 1; }
    cp "$work/deb/$name" "$out/$name"
    dpkg-deb --info "$out/$name" | sed -n '/Package:/p;/Version:/p;/Architecture:/p;/Depends:/p'
    built+=("$name")
  else
    skip deb "dpkg-buildpackage or debhelper not found (apt install dpkg-dev debhelper; dnf install dpkg-dev debhelper)"
  fi
fi

# ── .rpm (rpmbuild, cut from the staged folder) ──────────────────────────────────────────────────────────
if wants rpm; then
  if have rpmbuild; then
    echo "== RPM package"
    # --nodeps: BuildRequires are for a build from source; here the program is built already, and the
    # machine may not be an RPM one at all. What the program links to still becomes its requirements.
    rpmbuild -bb --nodeps \
      --define "_topdir $work/rpm" \
      --define "huedot_version $version" \
      --define "huedot_build $build" \
      --define "huedot_stage $stage" \
      "$root/linux/packaging/rpm/lightofhuedot.spec"
    name="lightofhuedot-$version-$build.$arch.rpm"
    cp "$work/rpm/RPMS/$arch/$name" "$out/$name"
    rpm -qp --queryformat '%{NAME} %{VERSION}-%{RELEASE} %{ARCH}\n' "$out/$name"
    built+=("$name")
  else
    skip rpm "rpmbuild not found (dnf install rpm-build; apt install rpm)"
  fi
fi

# ── Flatpak bundle (GNOME runtime and the Swift extension, from Flathub) ─────────────────────────────────
if wants flatpak; then
  if have flatpak-builder && have flatpak; then
    echo "== Flatpak bundle"
    flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    flatpak-builder --user --install-deps-from=flathub --force-clean --disable-rofiles-fuse \
      --state-dir="$work/flatpak-state" --repo="$work/flatpak-repo" \
      "$work/flatpak-build" "$root/linux/flatpak/$id.yml"
    name="lightofhuedot-$version-$build-$arch.flatpak"
    rm -f "$out/$name"
    flatpak build-bundle --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo \
      "$work/flatpak-repo" "$out/$name" "$id"
    built+=("$name")
  else
    skip flatpak "flatpak-builder not found (dnf install flatpak-builder; apt install flatpak flatpak-builder)"
  fi
fi

rm -rf "$work"
echo "== written to dist/linux: ${built[*]:-nothing}"
(cd "$out" && ls -l "${built[@]}" 2>/dev/null) || true
