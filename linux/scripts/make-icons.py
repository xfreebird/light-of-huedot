#!/usr/bin/env python3
"""Makes the Linux app's icons from the app icon every Light of Huedot app shares.

    python3 linux/scripts/make-icons.py [picture.png]

The source is the 1024 pixel icon of the iOS app (or the square picture given, to try another one). The
outputs are committed, so a build needs neither this script nor a Mac:

  linux/data/icons/hicolor/<size>x<size>/apps/io.github.xfreebird.LightOfHuedot.png

To change the icon: change the source picture (tools/platform_icons.swift draws it), run this, commit.

The icon is drawn with rounded corners on a clear canvas, a little smaller than the canvas, so that it sits
among other apps' icons at the size they have. The drawing itself is the Windows icon script's, which is
plain Python: `sips` (part of macOS) or ImageMagick resizes the picture.
"""
import importlib.util
import os
import sys
import tempfile

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
LINUX = os.path.dirname(HERE)
REPO = os.path.dirname(LINUX)
ICONS = os.path.join(LINUX, "data", "icons", "hicolor")
NAME = "io.github.xfreebird.LightOfHuedot.png"

# The sizes desktops ask for; 512 is what software centres show.
SIZES = [32, 48, 64, 128, 256, 512]
# How much of the canvas the icon fills.
FILL = 0.875


def windows_script():
    path = os.path.join(REPO, "windows", "scripts", "make-icons.py")
    spec = importlib.util.spec_from_file_location("make_icons", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    draw = windows_script()
    if len(sys.argv) > 2:
        sys.exit("usage: make-icons.py [picture.png]")
    if len(sys.argv) == 2:
        draw.SOURCE = os.path.abspath(sys.argv[1])
    if not os.path.exists(draw.SOURCE):
        sys.exit(f"the app icon is not where it is expected: {os.path.relpath(draw.SOURCE, REPO)}")
    with tempfile.TemporaryDirectory() as tmp:
        for size in SIZES:
            # An even margin on both sides, so the icon is in the middle to the pixel.
            icon = size - 2 * round(size * (1 - FILL) / 2)
            folder = os.path.join(ICONS, f"{size}x{size}", "apps")
            os.makedirs(folder, exist_ok=True)
            with open(os.path.join(folder, NAME), "wb") as f:
                f.write(draw.encode_png(size, size, draw.placed(draw.rounded(icon, tmp), icon, size, size)))
    print(f"wrote {len(SIZES)} icons under", os.path.relpath(ICONS, REPO))


if __name__ == "__main__":
    main()
