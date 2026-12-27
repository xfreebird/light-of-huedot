#!/usr/bin/env python3
"""Makes the Windows app's icons from the app icon every Light of Huedot app shares.

    python3 windows/scripts/make-icons.py

The source is the 1024 pixel icon of the iOS app. The outputs are committed, so the Windows build needs
neither this script nor a Mac:

  src/LightOfHuedot.App/Assets/AppIcon.ico    the program's own icon (window, taskbar, protocol links)
  src/LightOfHuedot.App/Assets/*.png          the logos of the MSIX package (the WinUI template set, and the
                                              sizes the taskbar and Start ask for by name)

The icon is drawn with rounded corners on a clear background, as Windows 11 shows app icons.

Plain Python 3.9+, no packages. `sips` (part of macOS) or ImageMagick resizes the picture; this script
rounds the corners, places the icon on its canvas and writes the PNG and ICO files.
"""
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
WINDOWS = os.path.dirname(HERE)
REPO = os.path.dirname(WINDOWS)
SOURCE = os.path.join(REPO, "ios", "LightOfDot", "Resources", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png")
ASSETS = os.path.join(WINDOWS, "src", "LightOfHuedot.App", "Assets")

# How round the corners are, as a share of the icon's side.
CORNER = 0.225

ICO_SIZES = [16, 20, 24, 32, 40, 48, 64, 256]

# File name -> (canvas width, canvas height, icon size inside the canvas).
LOGOS = {
    "Square44x44Logo.scale-100.png": (44, 44, 44),
    "Square44x44Logo.scale-200.png": (88, 88, 88),
    "Square150x150Logo.scale-100.png": (150, 150, 100),
    "Square150x150Logo.scale-200.png": (300, 300, 200),
    "Wide310x150Logo.scale-100.png": (310, 150, 100),
    "Wide310x150Logo.scale-200.png": (620, 300, 200),
    "SplashScreen.scale-100.png": (620, 300, 150),
    "SplashScreen.scale-200.png": (1240, 600, 300),
    "LockScreenLogo.scale-200.png": (48, 48, 48),
    "StoreLogo.png": (50, 50, 50),
    "StoreLogo.scale-200.png": (100, 100, 100),
}
# The taskbar, Start and the window list ask for the icon at an exact size, with and without a plate.
for _size in (16, 20, 24, 32, 40, 48, 64, 256):
    LOGOS[f"Square44x44Logo.targetsize-{_size}.png"] = (_size, _size, _size)
    LOGOS[f"Square44x44Logo.targetsize-{_size}_altform-unplated.png"] = (_size, _size, _size)
    LOGOS[f"Square44x44Logo.targetsize-{_size}_altform-lightunplated.png"] = (_size, _size, _size)


# --- resizing ------------------------------------------------------------------------------------------------

def resized(size, tmp):
    """The source picture at size x size, as rows of RGBA bytes."""
    out = os.path.join(tmp, f"icon-{size}.png")
    sips = shutil.which("sips")
    magick = shutil.which("magick") or shutil.which("convert")
    if sips:
        subprocess.run([sips, "-s", "format", "png", "-z", str(size), str(size), SOURCE, "--out", out],
                       check=True, stdout=subprocess.DEVNULL)
    elif magick:
        subprocess.run([magick, SOURCE, "-filter", "Lanczos", "-resize", f"{size}x{size}!", "-depth", "8", out], check=True)
    else:
        sys.exit("neither sips (macOS) nor ImageMagick was found: one of them is needed to resize the icon")
    with open(out, "rb") as f:
        width, height, rows = decode_png(f.read())
    if (width, height) != (size, size):
        sys.exit(f"the resized icon is {width}x{height}, not {size}x{size}")
    return rows


# --- PNG -----------------------------------------------------------------------------------------------------

def decode_png(data):
    """Reads an 8-bit RGB or RGBA PNG that is not interlaced: what sips and ImageMagick write."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos, idat, header = 8, b"", None
    while pos < len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat += body
        pos += 12 + length
    width, height, depth, color, _, _, interlace = header
    if depth != 8 or color not in (2, 6) or interlace:
        raise ValueError(f"unsupported PNG (depth {depth}, colour type {color}, interlace {interlace})")
    bpp = 4 if color == 6 else 3
    raw = zlib.decompress(idat)
    stride = width * bpp
    rows, previous, pos = [], bytearray(stride), 0
    for _ in range(height):
        kind, line = raw[pos], bytearray(raw[pos + 1:pos + 1 + stride])
        pos += 1 + stride
        if kind == 1:
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 0xFF
        elif kind == 2:
            for i in range(stride):
                line[i] = (line[i] + previous[i]) & 0xFF
        elif kind == 3:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((a + previous[i]) >> 1)) & 0xFF
        elif kind == 4:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                b = previous[i]
                c = previous[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 0xFF
        if bpp == 4:
            rows.append(bytearray(line))
        else:
            row = bytearray(width * 4)
            row[0::4], row[1::4], row[2::4] = line[0::3], line[1::3], line[2::3]
            row[3::4] = b"\xff" * width
            rows.append(row)
        previous = line
    return width, height, rows


def encode_png(width, height, rows):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    raw = b"".join(b"\x00" + bytes(row) for row in rows)
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))


# --- drawing -------------------------------------------------------------------------------------------------

def coverage(x, y, size, radius):
    """How much of the pixel at (x, y) lies inside a square of that size with rounded corners, 0 to 1."""
    near_x = x < radius or x >= size - radius
    near_y = y < radius or y >= size - radius
    if not (near_x and near_y):
        return 1.0
    cx = radius if x < radius else size - radius
    cy = radius if y < radius else size - radius
    inside, parts = 0, 4
    for sy in range(parts):
        for sx in range(parts):
            px = x + (sx + 0.5) / parts
            py = y + (sy + 0.5) / parts
            if (px - cx) ** 2 + (py - cy) ** 2 <= radius * radius:
                inside += 1
    return inside / (parts * parts)


def rounded(size, tmp):
    """The icon at one size with rounded corners, as rows of RGBA bytes."""
    rows = resized(size, tmp)
    radius = size * CORNER
    for y in range(size):
        row = rows[y]
        for x in range(size):
            share = coverage(x, y, size, radius)
            if share < 1.0:
                row[x * 4 + 3] = int(round(row[x * 4 + 3] * share))
                if share == 0.0:
                    row[x * 4:x * 4 + 3] = b"\x00\x00\x00"
    return rows


def placed(icon_rows, icon, width, height):
    """The icon in the middle of a clear canvas."""
    left, top = (width - icon) // 2, (height - icon) // 2
    canvas = [bytearray(width * 4) for _ in range(height)]
    for y in range(icon):
        canvas[top + y][left * 4:(left + icon) * 4] = icon_rows[y]
    return canvas


# --- ICO -----------------------------------------------------------------------------------------------------

def bmp_frame(size, rows):
    """32-bit BGRA picture (bottom row first) and a 1-bit mask: the ICO frame every Windows API reads."""
    pixels = bytearray()
    for row in reversed(rows):
        line = bytearray(row)
        line[0::4], line[2::4] = row[2::4], row[0::4]
        pixels += line
    mask_stride = ((size + 31) // 32) * 4
    mask = bytearray()
    for row in reversed(rows):
        line = bytearray(mask_stride)
        for px in range(size):
            if row[px * 4 + 3] == 0:
                line[px // 8] |= 0x80 >> (px % 8)
        mask += line
    header = struct.pack("<IiiHHIIiiII", 40, size, size * 2, 1, 32, 0, len(pixels) + len(mask), 0, 0, 0, 0)
    return header + bytes(pixels) + bytes(mask)


def write_ico(path, frames):
    """frames: (size, rows). 256 and larger stay PNG-compressed, smaller ones become bitmaps."""
    images = [(size, encode_png(size, size, rows) if size >= 256 else bmp_frame(size, rows)) for size, rows in frames]
    offset = 6 + 16 * len(images)
    out = bytearray(struct.pack("<HHH", 0, 1, len(images)))
    for size, blob in images:
        dim = 0 if size >= 256 else size
        out += struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(blob), offset)
        offset += len(blob)
    for _, blob in images:
        out += blob
    with open(path, "wb") as f:
        f.write(out)


def main():
    if not os.path.exists(SOURCE):
        sys.exit(f"the app icon is not where it is expected: {os.path.relpath(SOURCE, REPO)}")
    os.makedirs(ASSETS, exist_ok=True)
    icons = {}
    with tempfile.TemporaryDirectory() as tmp:
        def icon(size):
            if size not in icons:
                icons[size] = rounded(size, tmp)
            return icons[size]

        write_ico(os.path.join(ASSETS, "AppIcon.ico"), [(size, icon(size)) for size in ICO_SIZES])
        print("wrote", os.path.relpath(os.path.join(ASSETS, "AppIcon.ico"), REPO))
        for name, (width, height, size) in sorted(LOGOS.items()):
            with open(os.path.join(ASSETS, name), "wb") as f:
                f.write(encode_png(width, height, placed(icon(size), size, width, height)))
        print(f"wrote {len(LOGOS)} logos to", os.path.relpath(ASSETS, REPO))


if __name__ == "__main__":
    main()
