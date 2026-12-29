#!/usr/bin/env python3
"""Draws the show illustrations once and writes them out for both apps.

Each illustration is a list of outlines on a 120 x 80 canvas. An outline is filled or stroked with a colour
that is either taken from the show's own palette (so the picture always matches the show) or fixed. An outline
can also move: sway back and forth, or loop round and round (see `sway` and `loop`). The apps play the
movement; where movement is switched off they show the picture as it stands at time 0.

    python3 tools/illustrations.py                # rewrite the Swift and Kotlin data files and the
                                                  # pictures in Android's list of widgets
    python3 tools/illustrations.py preview        # also write tools/preview.svg, the pictures at time 0
    python3 tools/illustrations.py preview 1.5    # the same, 1.5 seconds into the movement

The apps draw a background behind every illustration themselves; the preview imitates it.
"""

import math
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SWIFT_OUT = ROOT / "ios/LightOfDot/UI/IllustrationData.swift"
KOTLIN_OUT = ROOT / "android/app/src/main/java/com/lightofdot/app/ui/IllustrationData.kt"
PREVIEW_OUT = ROOT / "tools/preview.svg"
ANDROID_DRAWABLES = ROOT / "android/app/src/main/res/drawable"

# The shows a widget has until the person chooses. Android's list of widgets shows them as plain resources.
WIDGET_SHOWS = ["campfire", "sunset", "ocean", "aurora"]

WIDTH, HEIGHT = 120, 80

WHITE = 0xFFFFFF
NIGHT = 0x05060C
CREAM = 0xFDF6EC
ACCENT = 0xFFC857

# The palettes of the built-in shows, only used to colour the preview. Keep in step with the show catalogs.
PALETTES = {
    "aurora": [0x00E5A0, 0x00B8D9, 0x7C4DFF, 0x1DE9B6, 0xB388FF],
    "sunset": [0xFFB347, 0xFF7043, 0xE91E63, 0x8E24AA, 0xFF8A65],
    "ocean": [0x0D47A1, 0x0288D1, 0x00BCD4, 0x26C6DA, 0x1565C0],
    "rainbow": [0xFF0000, 0xFF8000, 0xFFE600, 0x00D94A, 0x00C8FF, 0x2B50FF, 0x9B30FF, 0xFF2DAA],
    "campfire": [0xFF6A00, 0xFF8C1A, 0xFFB347, 0xE64A19],
    "thunder": [0xDDE8FF, 0xFFFFFF, 0xC9D6FF],
    "running-dot": [0xFFFFFF, 0xFFE082, 0x80DEEA, 0xF48FB1],
    "disco": [0xFF1744, 0x2979FF, 0x00E676, 0xFFEA00, 0xD500F9, 0x00E5FF],
    "starlight": [0xFFFFFF, 0xFFF3D6, 0xCFE3FF],
    "fireworks": [0xFF1744, 0xFFEA00, 0x00E676, 0x2979FF, 0xD500F9, 0xFF9100],
    "lava": [0xFF3D00, 0xFF6D00, 0xD500F9, 0xAA00FF, 0xFF1744],
    "zen": [0xFFD9A0, 0xFFC4B0, 0xE0C3FC, 0xBDE0FE],
    "yoga": [0x8BC6A2, 0xFFC8A2, 0xC3B1E1, 0x7FD1C7, 0xF7B5C4],
    "meditation": [0x3D2C8D, 0x5B3FA8, 0x7E57C2, 0x2C3E91, 0x9C6ADE],
    "rock": [0xFF1A1A, 0xFFFFFF, 0x2962FF, 0xFF8F00],
    "gratitude": [0xFFD9A0, 0xFF9E80, 0xFF80AB, 0xFFE082],
    "sound": [0xFF2D55, 0xFFB300, 0x00E676, 0x00B8FF, 0x7C4DFF, 0xFF4FD8],
    "custom": [0xFFB03A, 0xFF8FA3, 0x9A6BFF, 0x4FC3F7],
}


# ---------------------------------------------------------------------------------------------------------
# Colours


def pal(index, alpha=1.0):
    """A colour from the show's palette (the index wraps around)."""
    return ("palette", index, alpha)


def fixed(rgb, alpha=1.0):
    return ("fixed", rgb, alpha)


# ---------------------------------------------------------------------------------------------------------
# Outlines. Every helper returns path text made of absolute M, L, Q, C and Z, separated by single spaces.


def num(value):
    text = f"{value:.1f}"
    if text.endswith(".0"):
        text = text[:-2]
    return "0" if text == "-0" else text


def join(*parts):
    return " ".join(str(part) if isinstance(part, str) else num(part) for part in parts)


def arc_segments(cx, cy, rx, ry, start, end):
    """Cubic curves along an ellipse from angle `start` to `end` (degrees, clockwise on screen)."""
    parts = []
    sweep = end - start
    pieces = max(1, math.ceil(abs(sweep) / 90))
    step = math.radians(sweep / pieces)
    k = 4 / 3 * math.tan(step / 4)
    angle = math.radians(start)
    for _ in range(pieces):
        a0, a1 = angle, angle + step
        x0, y0 = cx + rx * math.cos(a0), cy + ry * math.sin(a0)
        x1, y1 = cx + rx * math.cos(a1), cy + ry * math.sin(a1)
        parts.append(
            join(
                "C",
                x0 - k * rx * math.sin(a0), y0 + k * ry * math.cos(a0),
                x1 + k * rx * math.sin(a1), y1 - k * ry * math.cos(a1),
                x1, y1,
            )
        )
        angle = a1
    return parts


def point_on(cx, cy, r, degrees):
    a = math.radians(degrees)
    return cx + r * math.cos(a), cy + r * math.sin(a)


def ellipse(cx, cy, rx, ry):
    return " ".join([join("M", cx + rx, cy)] + arc_segments(cx, cy, rx, ry, 0, 360) + ["Z"])


def circle(cx, cy, r):
    return ellipse(cx, cy, r, r)


def arc(cx, cy, r, start, end):
    x, y = point_on(cx, cy, r, start)
    return " ".join([join("M", x, y)] + arc_segments(cx, cy, r, r, start, end))


def poly(points, closed=True):
    parts = [join("M", *points[0])] + [join("L", *p) for p in points[1:]]
    if closed:
        parts.append("Z")
    return " ".join(parts)


def line(x1, y1, x2, y2):
    return poly([(x1, y1), (x2, y2)], closed=False)


def rect(x, y, w, h, r=0):
    if r <= 0:
        return poly([(x, y), (x + w, y), (x + w, y + h), (x, y + h)])
    r = min(r, w / 2, h / 2)
    return join(
        "M", x + r, y,
        "L", x + w - r, y, "Q", x + w, y, x + w, y + r,
        "L", x + w, y + h - r, "Q", x + w, y + h, x + w - r, y + h,
        "L", x + r, y + h, "Q", x, y + h, x, y + h - r,
        "L", x, y + r, "Q", x, y, x + r, y,
        "Z",
    )


def smooth(points):
    """A smooth open curve through `points` (Catmull-Rom turned into cubics)."""
    parts = [join("M", *points[0])]
    for i in range(len(points) - 1):
        p0 = points[max(i - 1, 0)]
        p1, p2 = points[i], points[i + 1]
        p3 = points[min(i + 2, len(points) - 1)]
        parts.append(
            join(
                "C",
                p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6,
                p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6,
                p2[0], p2[1],
            )
        )
    return " ".join(parts)


def wave_points(base, height, length, phase, step=6, margin=0):
    """A wavy line across the canvas. `margin` carries it past both edges, for outlines that slide sideways."""
    first = -math.ceil(margin / step) * step
    return [
        (x, base + height * math.sin(2 * math.pi * x / length + phase))
        for x in range(first, WIDTH - first + step, step)
    ]


def wave_fill(base, height, length, phase, bottom=HEIGHT, margin=0):
    """Everything below a wavy line."""
    points = wave_points(base, height, length, phase, margin=margin)
    return smooth(points) + " " + join("L", points[-1][0], bottom, "L", points[0][0], bottom, "Z")


def ribbon(base, height, length, phase, thickness, margin=0):
    top = wave_points(base, height, length, phase, margin=margin)
    under = [
        (x, y + thickness)
        for x, y in reversed(wave_points(base, height * 0.7, length * 1.15, phase + 0.6, margin=margin))
    ]
    back = smooth(under).replace("M", "L", 1)
    return smooth(top) + " " + back + " Z"


def sparkle(cx, cy, r):
    """A four-pointed twinkle."""
    waist = r * 0.22
    return join(
        "M", cx, cy - r,
        "Q", cx + waist, cy - waist, cx + r, cy,
        "Q", cx + waist, cy + waist, cx, cy + r,
        "Q", cx - waist, cy + waist, cx - r, cy,
        "Q", cx - waist, cy - waist, cx, cy - r,
        "Z",
    )


def heart(cx, cy, s=1.0):
    def p(x, y):
        return cx + x * s, cy + y * s

    return join(
        "M", *p(0, 15),
        "C", *p(-24, 0), *p(-21, -19), *p(-10, -19),
        "C", *p(-4, -19), *p(0, -14), *p(0, -9),
        "C", *p(0, -14), *p(4, -19), *p(10, -19),
        "C", *p(21, -19), *p(24, 0), *p(0, 15),
        "Z",
    )


def crescent(cx, cy, r, bite_dx, bite_dy, bite_r):
    """A moon: the disc at (cx, cy) with another disc bitten out of it."""
    bx, by = cx + bite_dx, cy + bite_dy
    d = math.hypot(bite_dx, bite_dy)
    a = (r * r - bite_r * bite_r + d * d) / (2 * d)
    h = math.sqrt(max(r * r - a * a, 0))
    mx, my = cx + a * bite_dx / d, cy + a * bite_dy / d
    p1 = (mx + h * bite_dy / d, my - h * bite_dx / d)
    p2 = (mx - h * bite_dy / d, my + h * bite_dx / d)

    def angle(px, py, ox, oy):
        return math.degrees(math.atan2(py - oy, px - ox))

    outer_start, outer_end = angle(*p2, cx, cy), angle(*p1, cx, cy)
    while outer_end <= outer_start:
        outer_end += 360
    inner_start, inner_end = angle(*p1, bx, by), angle(*p2, bx, by)
    while inner_end >= inner_start:
        inner_end -= 360
    parts = [join("M", *p2)]
    parts += arc_segments(cx, cy, r, r, outer_start, outer_end)
    parts += arc_segments(bx, by, bite_r, bite_r, inner_start, inner_end)
    parts.append("Z")
    return " ".join(parts)


def wedge(cx, cy, inner, outer, start, end):
    x0, y0 = point_on(cx, cy, outer, start)
    x1, y1 = point_on(cx, cy, inner, end)
    parts = [join("M", x0, y0)]
    parts += arc_segments(cx, cy, outer, outer, start, end)
    parts.append(join("L", x1, y1))
    parts += arc_segments(cx, cy, inner, inner, end, start)
    parts.append("Z")
    return " ".join(parts)


def placed(points, cx, cy, degrees=0.0, scale=1.0):
    """Points drawn around the origin, turned, scaled and moved to (cx, cy)."""
    a = math.radians(degrees)
    return [
        (cx + scale * (x * math.cos(a) - y * math.sin(a)), cy + scale * (x * math.sin(a) + y * math.cos(a)))
        for x, y in points
    ]


BOLT = [(1, -10), (-6, 1), (-1, 1), (-4, 10), (6, -2), (1, -2), (4, -10)]


def fill(path, ink):
    return (path, ink, None, 0, None)


def stroke(path, ink, width):
    return (path, None, ink, width, None)


# ---------------------------------------------------------------------------------------------------------
# Movement. Both apps compute it the same way (see Motion in their sources); keep the three in step.
#
#   sway: w = sin(2 pi (t / period + phase)), from -1 to 1.
#         moved by (dx, dy) * w, turned by turn * w degrees, scaled by 1 + grow * w,
#         opacity times 1 - fade * (0.5 - 0.5 w).
#   loop: c = fraction of (t / period + phase) - 0.5, from -0.5 to 0.5, then it starts again.
#         moved by (dx, dy) * c, turned by turn * c degrees, scaled by 1 + grow * c,
#         opacity times 1 - fade * (1 - cos(pi c)), so with fade 1 the jump back is invisible.
#
# Turning and scaling happen around the point `at`.


def sway(period, phase=0.0, dx=0.0, dy=0.0, turn=0.0, grow=0.0, fade=0.0, at=(60, 40)):
    return ("sway", period, phase, dx, dy, turn, grow, fade, at[0], at[1])


def loop(period, phase=0.0, dx=0.0, dy=0.0, turn=0.0, grow=0.0, fade=0.0, at=(60, 40)):
    return ("loop", period, phase, dx, dy, turn, grow, fade, at[0], at[1])


def moving(shapes, how):
    """One outline or a list of them, given a movement."""
    if isinstance(shapes, tuple):
        return shapes[:4] + (how,)
    return [shape[:4] + (how,) for shape in shapes]


def pose(how, time):
    """Where a movement has brought its outline at `time`: (dx, dy, degrees, scale, opacity)."""
    kind, period, phase, dx, dy, turn, grow, fade, _, _ = how
    u = time / period + phase
    if kind == "sway":
        w = math.sin(2 * math.pi * u)
        return dx * w, dy * w, turn * w, 1 + grow * w, 1 - fade * (0.5 - 0.5 * w)
    c = u - math.floor(u) - 0.5
    return dx * c, dy * c, turn * c, 1 + grow * c, 1 - fade * (1 - math.cos(math.pi * c))


# ---------------------------------------------------------------------------------------------------------
# The drawings


def backdrop(rgb):
    """A drawing's own sky, for shows whose first palette colour would make a dull background."""
    return [fill(rect(0, 0, WIDTH, HEIGHT), fixed(rgb)), fill(ellipse(60, -12, 96, 52), fixed(WHITE, 0.05))]


def stars(spots, ink_alpha=0.8):
    """Small stars that twinkle, each at its own pace."""
    return [
        moving(fill(circle(x, y, r), fixed(WHITE, ink_alpha)), sway(3.2 + (i % 3) * 0.9, phase=i * 0.23, fade=0.75))
        for i, (x, y, r) in enumerate(spots)
    ]


def aurora():
    return (
        stars([(14, 10, 0.9), (34, 6, 0.7), (58, 12, 0.8), (88, 7, 1.0), (106, 16, 0.7), (74, 20, 0.6)])
        + [
            moving(fill(ribbon(18, 6, 90, 3.0, 12, margin=14), pal(2, 0.5)), sway(11, dx=9, dy=1.5)),
            moving(fill(ribbon(27, 8, 110, 0.4, 16, margin=14), pal(0, 0.6)), sway(14, 0.3, dx=-11, dy=2)),
            moving(fill(ribbon(40, 6, 80, 1.8, 10, margin=14), pal(1, 0.5)), sway(9, 0.6, dx=8, dy=-1.5)),
            fill(join("M", 0, 80, "L", 0, 66, "Q", 20, 57, 42, 64, "Q", 62, 71, 82, 62, "Q", 102, 55, 120, 63, "L", 120, 80, "Z"), fixed(NIGHT)),
            fill(poly([(24, 66), (28, 54), (32, 66)]), fixed(NIGHT)),
            fill(poly([(31, 67), (36, 51), (41, 67)]), fixed(NIGHT)),
            fill(poly([(92, 63), (96, 50), (100, 63)]), fixed(NIGHT)),
        ]
    )


def sunset():
    glints = [(46, 74, 54, 0, 0.85), (51, 69, 60, 4, 0.7), (55, 65, 66, 1, 0.6), (57.5, 62.5, 72, 2, 0.5)]
    return (
        [
            fill(rect(0, 0, 120, 18), pal(3, 0.38)),
            fill(rect(0, 18, 120, 15), pal(2, 0.36)),
            fill(rect(0, 33, 120, 15), pal(1, 0.42)),
            moving(fill(circle(60, 48, 25), pal(0, 0.25)), sway(7, grow=0.07, at=(60, 48))),
            moving(fill(circle(60, 48, 17), pal(0)), sway(7, dy=1.2)),
            fill(rect(0, 48, 120, 32), fixed(0x170B22, 0.94)),
        ]
        + [
            moving(stroke(line(x1, y, x2, y), pal(colour, alpha), 2), sway(3.2, i * 0.22, dx=2.5, fade=0.35))
            for i, (x1, x2, y, colour, alpha) in enumerate(glints)
        ]
        + [
            moving(
                stroke(smooth([(88, 16), (91, 13.5), (94, 16), (97, 13.5), (100, 16)]), fixed(NIGHT, 0.8), 1.2),
                sway(6, dx=4, dy=-1.2),
            ),
            moving(
                stroke(smooth([(74, 24), (76, 22.4), (78, 24), (80, 22.4), (82, 24)]), fixed(NIGHT, 0.7), 1),
                sway(7.5, 0.4, dx=-3, dy=1),
            ),
        ]
    )


def ocean():
    foam = [((10, 48), (15, 46.5), (20, 48), 0.6), ((66, 58), (72, 56), (78, 58), 0.6), ((30, 70), (36, 68), (42, 70), 0.7), ((92, 70), (97, 68.5), (102, 70), 0.7)]
    return [
        moving(fill(circle(92, 18, 12), fixed(WHITE, 0.12)), sway(5, grow=0.1, at=(92, 18))),
        fill(circle(92, 18, 7), fixed(0xF4F8FF, 0.95)),
        # Each wave slides by exactly one of its own lengths per round, so the jump back cannot be seen.
        moving(fill(wave_fill(42, 4, 62, 0.0, margin=37), pal(0, 0.95)), loop(12, dx=-62)),
        moving(fill(wave_fill(53, 5, 52, 1.2, margin=32), pal(1, 0.95)), loop(8, 0.3, dx=52)),
        moving(fill(wave_fill(64, 4, 44, 2.6, margin=28), pal(2, 0.97)), loop(6, 0.6, dx=-44)),
    ] + [
        moving(stroke(smooth([a, b, c]), fixed(WHITE, alpha), 1.2), sway(4, i * 0.27, dx=3, dy=1))
        for i, (a, b, c, alpha) in enumerate(foam)
    ]


def rainbow():
    shapes = [fill(circle(60, 40, 35), fixed(WHITE, 0.06))]
    for i in range(8):
        wheel = fill(wedge(60, 40, 13, 31, i * 45 - 90 + 2, (i + 1) * 45 - 90 - 2), pal(i))
        shapes.append(moving(wheel, loop(18, turn=360, at=(60, 40))))
    shapes.append(fill(circle(60, 40, 6), fixed(WHITE, 0.95)))
    return shapes


def campfire():
    sparks = [(43, 30, 1.3, 2, -3), (79, 26, 1.1, 2, 3), (71, 13, 0.9, 1, 2), (49, 17, 1.0, 1, -2)]
    return [
        moving(fill(circle(60, 50, 32), pal(0, 0.14)), sway(1.9, grow=0.07, at=(60, 50))),
        moving(
            fill(join("M", 60, 12, "C", 66, 28, 79, 38, 77, 53, "C", 75, 63, 68, 68, 60, 68, "C", 52, 68, 45, 63, 43, 53, "C", 41, 38, 54, 28, 60, 12, "Z"), pal(3)),
            sway(1.3, grow=0.05, turn=2.5, at=(60, 68)),
        ),
        moving(
            fill(join("M", 61, 28, "C", 65, 39, 72, 45, 71, 55, "C", 70, 62, 66, 66, 60, 66, "C", 54, 66, 50, 62, 49, 55, "C", 48, 45, 57, 39, 61, 28, "Z"), pal(1)),
            sway(0.9, 0.3, grow=0.08, turn=-3.5, at=(60, 67)),
        ),
        moving(
            fill(join("M", 60, 43, "C", 62, 49, 66, 52, 65.5, 58, "C", 65, 62.5, 63, 65, 60, 65, "C", 57, 65, 55, 62.5, 54.5, 58, "C", 54, 52, 58, 49, 60, 43, "Z"), pal(2)),
            sway(0.7, 0.55, grow=0.12, turn=3, at=(60, 66)),
        ),
        stroke(line(40, 62, 80, 72), fixed(0x6B4423), 6),
        stroke(line(40, 72, 80, 62), fixed(0x7D5130), 6),
    ] + [
        moving(fill(circle(x, y, r), pal(colour)), loop(2.4 + i * 0.35, 0.35 + i * 0.21, dx=drift, dy=-16, fade=1))
        for i, (x, y, r, colour, drift) in enumerate(sparks)
    ]


def thunder():
    bolt = poly([(63, 40), (50, 58), (59, 58), (52, 77), (75, 52), (64, 52), (71, 40)])
    drops = [(34, 50), (43, 56), (86, 50), (95, 55), (27, 60), (100, 64)]
    rain = [
        moving(stroke(line(x, y, x - 3, y + 8), pal(2, 0.55), 1.4), loop(1.0 + i * 0.12, 0.4 + i * 0.17, dx=-4.5, dy=12, fade=1))
        for i, (x, y) in enumerate(drops)
    ]
    far_cloud = [
        fill(circle(48, 24, 13), fixed(0x2B3862)),
        fill(circle(70, 22, 15), fixed(0x2B3862)),
        fill(rect(28, 24, 68, 18, 9), fixed(0x2B3862)),
    ]
    near_cloud = [
        fill(circle(38, 32, 12), fixed(0x44558C)),
        fill(circle(56, 26, 15), fixed(0x44558C)),
        fill(circle(76, 31, 13), fixed(0x44558C)),
        fill(circle(90, 36, 9), fixed(0x44558C)),
        fill(rect(27, 31, 72, 15, 7.5), fixed(0x44558C)),
    ]
    return (
        backdrop(0x161F42)
        + moving(far_cloud, sway(9, dx=2.5))
        + moving(near_cloud, sway(7, 0.4, dx=-2))
        + rain
        # The bolt glows and dims slowly; it never flashes.
        + [
            moving(stroke(bolt, pal(0, 0.35), 4), sway(2.6, 0.2, grow=0.04, fade=0.9, at=(62, 58))),
            moving(fill(bolt, pal(1)), sway(2.6, 0.2, fade=0.3)),
        ]
    )


def running_dot():
    # The seven places lie on a wide circle, so turning the bright dot around that circle's centre carries it
    # from one end to the other. The tail dots make the same journey a little later, which keeps them behind
    # the dot in both directions.
    centre, radius, spread = (60, 152), 112, 8
    spots = [point_on(*centre, radius, -90 + (i - 3) * spread) for i in range(7)]
    top = (centre[0], centre[1] - radius)
    period, lead = 3.6, 0.054

    def runner(shape, lag):
        return moving(shape, sway(period, lead - lag, turn=3 * spread, at=centre))

    shapes = backdrop(0x111852) + [stroke(smooth(spots), fixed(WHITE, 0.16), 1)]
    shapes += [fill(circle(x, y, 5.2), fixed(0x2C3A9A)) for x, y in spots]
    for lag, colour, alpha, size in [(0.12, 3, 0.45, 4.6), (0.08, 2, 0.65, 5.0), (0.04, 1, 0.9, 5.4)]:
        shapes.append(runner(fill(circle(*top, size), pal(colour, alpha)), lag))
    shapes += [
        runner(fill(circle(*top, 14), pal(0, 0.14)), 0),
        runner(fill(circle(*top, 10), pal(0, 0.28)), 0),
        runner(fill(circle(*top, 6.8), pal(0)), 0),
    ]
    return shapes


def disco():
    cx, cy, r = 60, 33, 18
    # The beams reach below the canvas, so turning them never shows where they end.
    beams = [((-20, 98), (18, 98), 0), ((41, 98), (79, 98), 1), ((102, 98), (140, 98), 2)]
    shapes = [
        moving(fill(poly([(cx, cy), left, right]), pal(colour, 0.28)), sway(5, colour * 0.33, turn=7, at=(cx, cy)))
        for left, right, colour in beams
    ]
    shapes += [
        stroke(line(cx, 0, cx, cy - r), fixed(WHITE, 0.6), 1),
        fill(circle(cx, cy, r), fixed(0xC9D1E6)),
    ]
    for dy in (-9, 0, 9):
        half = math.sqrt(r * r - dy * dy)
        shapes.append(stroke(line(cx - half, cy + dy, cx + half, cy + dy), fixed(0x39405C, 0.55), 0.9))
    for rx in (6.5, 13.5):
        shapes.append(stroke(ellipse(cx, cy, rx, r), fixed(0x39405C, 0.55), 0.9))
    shapes += [
        moving(fill(rect(50, 25.5, 5.5, 6.5), pal(3, 0.9)), sway(1.8, 0.1, fade=0.7)),
        moving(fill(rect(61, 34.5, 6, 7), pal(4, 0.85)), sway(1.8, 0.45, fade=0.7)),
        moving(fill(rect(67.5, 25.5, 5, 6.5), pal(5, 0.9)), sway(1.8, 0.8, fade=0.7)),
        moving(fill(sparkle(71, 22, 6), fixed(WHITE)), sway(2.2, 0.15, grow=0.35, turn=25, at=(71, 22))),
    ]
    confetti = [(20, 20, 2.6, 3), (101, 22, 2.6, 5), (14, 46, 2, 4), (106, 50, 2, 2), (32, 10, 1.6, 0), (90, 8, 1.6, 1)]
    shapes += [
        moving(fill(circle(x, y, size), pal(colour)), sway(2.6, i * 0.17, dy=2.5, fade=0.4))
        for i, (x, y, size, colour) in enumerate(confetti)
    ]
    return shapes


def twinkle(cx, cy, r, ink, period, phase):
    return moving(fill(sparkle(cx, cy, r), ink), sway(period, phase, grow=0.3, fade=0.45, at=(cx, cy)))


def starlight():
    return backdrop(0x0B1238) + [
        moving(fill(circle(42, 36, 24), pal(1, 0.1)), sway(6, grow=0.1, at=(42, 36))),
        fill(crescent(42, 36, 16, 8, -5, 14), pal(1)),
        twinkle(82, 24, 8, pal(0), 2.8, 0.15),
        twinkle(98, 50, 5, pal(2), 3.4, 0.4),
        twinkle(68, 58, 4, pal(1), 2.4, 0.7),
        twinkle(22, 64, 3.2, pal(2), 3.9, 0.9),
    ] + stars([(66, 12, 0.9), (104, 14, 0.8), (112, 34, 0.7), (84, 44, 0.7), (50, 68, 0.8), (14, 16, 0.8), (90, 68, 0.9)])


def burst(cx, cy, inner, outer, rays, ray_ink, tip_ink, width, turn=0.0):
    shapes = []
    for i in range(rays):
        angle = turn + i * 360 / rays
        x0, y0 = point_on(cx, cy, inner, angle)
        x1, y1 = point_on(cx, cy, outer, angle)
        shapes.append(stroke(line(x0, y0, x1, y1), ray_ink, width))
        tx, ty = point_on(cx, cy, outer + 2.6, angle)
        shapes.append(fill(circle(tx, ty, width * 0.75), tip_ink))
    return shapes


def fireworks():
    skyline = [(0, 70, 10, 10), (10, 64, 9, 16), (19, 72, 12, 8), (86, 68, 10, 12), (96, 60, 9, 20), (105, 70, 15, 10)]
    # Each burst opens from small to large and fades at both ends of its round.
    first = burst(42, 30, 5, 17, 12, pal(0), pal(1), 1.8) + [fill(circle(42, 30, 2.2), pal(1))]
    second = burst(86, 44, 4, 13, 10, pal(3), pal(2), 1.6, turn=18) + [fill(circle(86, 44, 1.8), pal(2))]
    third = burst(70, 15, 2.5, 7, 8, pal(4), pal(5), 1.2)
    return (
        backdrop(0x0A0A26)
        + [
            stroke(line(42, 80, 42, 52), fixed(WHITE, 0.22), 1),
            stroke(line(86, 80, 86, 62), fixed(WHITE, 0.22), 1),
        ]
        + moving(first, loop(3.2, 0.45, grow=1.1, fade=1, at=(42, 30)))
        + moving(second, loop(2.7, 0.62, grow=1.1, fade=1, at=(86, 44)))
        + moving(third, loop(2.2, 0.3, grow=1.2, fade=1, at=(70, 15)))
        + [fill(rect(x, y, w, h), fixed(NIGHT)) for x, y, w, h in skyline]
    )


def lava():
    return [
        moving(fill(ellipse(60, 40, 30, 36), pal(0, 0.12)), sway(7, grow=0.06, at=(60, 40))),
        fill(poly([(50, 16), (70, 16), (77, 60), (43, 60)]), fixed(0x1C1130, 0.95)),
        fill(ellipse(60, 56.5, 13.5, 3.4), pal(1)),
        moving(fill(circle(59, 45, 8), pal(0)), sway(8, dy=-5, grow=0.08, at=(59, 45))),
        moving(fill(circle(63, 36, 4.2), pal(4)), sway(6.5, 0.3, dx=-1.5, dy=6)),
        moving(fill(circle(57, 28, 5), pal(2)), sway(9, 0.55, dx=1.5, dy=5, grow=0.1, at=(57, 28))),
        moving(fill(circle(62, 21, 2.6), pal(3)), sway(5.5, 0.8, dy=3.5)),
        stroke(poly([(50, 16), (70, 16), (77, 60), (43, 60)]), fixed(WHITE, 0.28), 1),
        fill(poly([(53, 6), (67, 6), (70, 16), (50, 16)]), fixed(0x9AA0B8)),
        fill(poly([(43, 60), (77, 60), (72, 75), (48, 75)]), fixed(0x9AA0B8)),
        fill(rect(46, 74, 28, 3, 1.5), fixed(0x6B7088)),
    ]


def zen():
    # The ripples widen over ten seconds, the length of one breath in the show.
    def ripple(rx, ry, alpha, phase):
        return moving(stroke(ellipse(60, 67, rx, ry), pal(3, alpha), 1.1), loop(10, phase, grow=0.5, fade=1, at=(60, 67)))

    return backdrop(0x26213F) + [
        moving(fill(circle(60, 17, 12), pal(0, 0.18)), sway(10, grow=0.14, at=(60, 17))),
        fill(circle(60, 17, 6.5), pal(0)),
        ripple(50, 9.5, 0.3, 0.83),
        ripple(37, 7, 0.42, 0.5),
        ripple(25, 4.6, 0.55, 0.17),
        fill(ellipse(60, 62, 18, 6.8), pal(2)),
        fill(ellipse(60, 50.5, 13, 5.4), pal(1)),
        fill(ellipse(60, 41.5, 8.6, 4), pal(0)),
    ]


def yoga():
    figure = fixed(CREAM)
    floating = [(23, 24, 2.6, 2), (98, 30, 3, 4), (19, 52, 2, 3), (102, 56, 2.2, 0)]
    body = [
        stroke(join("M", 55.5, 32, "Q", 46, 20, 60, 7), figure, 3.4),
        stroke(join("M", 64.5, 32, "Q", 74, 20, 60, 7), figure, 3.4),
        fill(circle(60, 21, 5), figure),
        stroke(line(60, 31, 60, 50), figure, 7.5),
        stroke(line(60, 50, 60, 72), figure, 4.6),
        stroke(poly([(60, 51), (73.5, 58), (62, 63.5)], closed=False), figure, 4.2),
    ]
    return (
        [
            moving(fill(circle(60, 40, 28), pal(1, 0.26)), sway(6, grow=0.07, at=(60, 40))),
            moving(fill(circle(60, 40, 19), pal(1, 0.26)), sway(6, 0.15, grow=0.05, at=(60, 40))),
        ]
        + [
            moving(fill(circle(x, y, size), pal(colour)), sway(4.5, i * 0.27, dy=2.5))
            for i, (x, y, size, colour) in enumerate(floating)
        ]
        + [stroke(line(40, 75, 80, 75), pal(0), 3)]
        # Holding the pose: the whole figure leans a little around its standing foot.
        + moving(body, sway(6, 0.1, turn=1.6, at=(60, 75)))
    )


def meditation():
    figure = fixed(0xF4EEFF)
    return [
        moving(stroke(circle(60, 44, 37), pal(4, 0.22), 1.2), sway(8, 0.16, grow=0.05, fade=0.5, at=(60, 44))),
        moving(stroke(circle(60, 44, 30), pal(4, 0.4), 1.2), sway(8, 0.08, grow=0.04, fade=0.3, at=(60, 44))),
        moving(fill(circle(60, 44, 23), pal(2, 0.3)), sway(8, grow=0.05, at=(60, 44))),
        moving(fill(circle(60, 9, 5.5), fixed(ACCENT, 0.28)), sway(4, grow=0.4, fade=0.4, at=(60, 9))),
        moving(fill(circle(60, 9, 2.6), fixed(ACCENT)), sway(4, dy=-1)),
        fill(join("M", 38, 62, "Q", 60, 51, 82, 62, "Q", 60, 72, 38, 62, "Z"), figure),
        fill(join("M", 51.5, 38, "Q", 60, 33.5, 68.5, 38, "L", 66, 56, "L", 54, 56, "Z"), figure),
        stroke(join("M", 52, 39.5, "Q", 44.5, 48, 43.5, 58.5), figure, 3.6),
        stroke(join("M", 68, 39.5, "Q", 75.5, 48, 76.5, 58.5), figure, 3.6),
        fill(circle(60, 26, 6), figure),
    ] + stars([(20, 18, 0.9), (100, 22, 0.8), (14, 44, 0.7), (106, 52, 0.8), (28, 68, 0.7)], 0.6)


def rock():
    def guitar(points):
        return placed(points, 61, 41, degrees=-38)

    body = [(3, -5), (-6, -6.5), (-33, -21), (-38, -14), (-17, 0), (-38, 14), (-33, 21), (-6, 6.5), (3, 5)]
    neck = [(2, -2.3), (38, -2.3), (38, 2.3), (2, 2.3)]
    head = [(38, -4.2), (48, -3.2), (51, 0), (48, 3.2), (38, 4.2)]
    pickup_a = [(-13.5, -3.4), (-9.5, -3.4), (-9.5, 3.4), (-13.5, 3.4)]
    pickup_b = [(-6.5, -3.4), (-2.5, -3.4), (-2.5, 3.4), (-6.5, 3.4)]
    string_a = guitar([(-15, -1), (47, -1)])
    string_b = guitar([(-15, 1), (47, 1)])
    instrument = [
        fill(poly(guitar(body)), pal(0)),
        fill(poly(guitar(neck)), fixed(0xEAD9BD)),
        fill(poly(guitar(head)), pal(0)),
        fill(poly(guitar(pickup_a)), fixed(0x16161D)),
        fill(poly(guitar(pickup_b)), fixed(0x16161D)),
        stroke(line(*string_a[0], *string_a[1]), fixed(WHITE, 0.75), 0.6),
        stroke(line(*string_b[0], *string_b[1]), fixed(WHITE, 0.75), 0.6),
    ]
    # 1.72 s is four beats of the show; the bolts pump on every second beat.
    return (
        [
            # The beams reach below the canvas, so turning them never shows where they end.
            moving(fill(poly([(30, 0), (-4, 104), (46, 104)]), pal(2, 0.26)), sway(3.44, turn=6, at=(30, 0))),
            moving(fill(poly([(92, 0), (74, 104), (124, 104)]), pal(0, 0.24)), sway(3.44, 0.5, turn=6, at=(92, 0))),
        ]
        + moving(instrument, sway(1.72, turn=5, at=(61, 41)))
        + [
            moving(fill(poly(placed(BOLT, 24, 20, degrees=8, scale=1.15)), pal(3)), sway(0.86, grow=0.18, at=(24, 20))),
            moving(fill(poly(placed(BOLT, 98, 56, degrees=8, scale=1.0)), pal(1)), sway(0.86, 0.5, grow=0.18, at=(98, 56))),
            twinkle(18, 60, 3.4, pal(3), 1.72, 0.2),
            twinkle(74, 66, 2.8, pal(1), 1.72, 0.7),
        ]
    )


def gratitude():
    angles = list(range(-170, 0, 20))
    rays = []
    for i, angle in enumerate(angles):
        x0, y0 = point_on(60, 37, 29, angle)
        x1, y1 = point_on(60, 37, 35, angle)
        # The brightness travels along the rays, from one side of the heart to the other.
        rays.append(moving(stroke(line(x0, y0, x1, y1), pal(3, 0.9), 2), sway(3.2, -i / len(angles), fade=0.7)))
    beat = sway(1.6, grow=0.06, at=(60, 40))
    return (
        backdrop(0x3A1E2E)
        + [
            moving(fill(circle(60, 38, 31), pal(3, 0.16)), sway(3.2, grow=0.08, at=(60, 38))),
            moving(fill(circle(60, 38, 23), pal(2, 0.2)), sway(3.2, 0.1, grow=0.06, at=(60, 38))),
        ]
        + rays
        + [
            moving(fill(heart(60, 38, 1.0), pal(2)), beat),
            moving(fill(ellipse(51.5, 26.5, 4.2, 2.6), fixed(WHITE, 0.5)), beat),
            stroke(join("M", 33, 56, "Q", 39, 73, 60, 71), pal(0), 4.2),
            stroke(join("M", 87, 56, "Q", 81, 73, 60, 71), pal(0), 4.2),
            twinkle(20, 22, 3.6, pal(3), 2.6, 0.1),
            twinkle(102, 26, 4.2, pal(0), 2.6, 0.6),
            moving(fill(heart(104, 60, 0.22), pal(1)), sway(3.4, 0.2, dy=-2.5)),
            moving(fill(heart(17, 50, 0.18), pal(1)), sway(3.4, 0.7, dy=-2.5)),
        ]
    )


def custom():
    lanes = [fill(rect(10, y, 100, 12, 6), fixed(WHITE, 0.08)) for y in (17, 35, 53)]
    blocks = [
        (13, 19, 26, 0), (43, 19, 24, 1), (71, 19, 34, 2),
        (18, 37, 34, 3), (56, 37, 22, 4), (82, 37, 25, 5),
        (13, 55, 18, 2), (35, 55, 32, 0), (71, 55, 28, 1),
    ]
    playhead = [
        stroke(line(54, 13, 54, 71), fixed(WHITE, 0.95), 1.6),
        fill(poly([(49.5, 8), (58.5, 8), (54, 14.5)]), fixed(WHITE)),
    ]
    return (
        backdrop(0x151A36)
        + lanes
        + [fill(rect(x, y, w, 8, 4), pal(colour)) for x, y, w, colour in blocks]
        + moving(playhead, sway(7, dx=32))
    )


def sound():
    # A microphone, the sound leaving it in rings, and a row of level bars in the show's colours.
    bars = []
    heights = [9, 15, 11, 19, 13, 21, 12, 17, 10]
    for i, height in enumerate(heights):
        x = 14 + i * 11.5
        # Each bar grows and shrinks from its foot, out of step with its neighbours.
        bars.append(
            moving(
                fill(rect(x - 3, 74 - height, 6, height, 3), pal(i % 6, 0.95)),
                sway(0.9 + 0.13 * (i % 4), i * 0.17, grow=0.32, at=(x, 74)),
            )
        )
    rings = []
    for i in range(3):
        how = loop(2.4, i / 3, grow=0.9, fade=0.5, at=(60, 30))
        rings.append(moving(stroke(arc(60, 30, 25, -32, 32), pal(3, 0.85), 2.2), how))
        rings.append(moving(stroke(arc(60, 30, 25, 148, 212), pal(5, 0.85), 2.2), how))
    return (
        backdrop(0x1A1030)
        + [moving(fill(circle(60, 31, 24), pal(4, 0.2)), sway(2.4, grow=0.1, at=(60, 31)))]
        + rings
        + [
            stroke(join("M", 47, 33, "Q", 47, 47, 60, 47, "Q", 73, 47, 73, 33), fixed(CREAM, 0.9), 2.6),
            stroke(line(60, 47, 60, 53), fixed(CREAM, 0.9), 2.6),
            fill(rect(53, 11, 14, 29, 7), fixed(CREAM)),
            stroke(line(57, 19, 63, 19), fixed(NIGHT, 0.35), 1.4),
            stroke(line(57, 24, 63, 24), fixed(NIGHT, 0.35), 1.4),
            stroke(line(57, 29, 63, 29), fixed(NIGHT, 0.35), 1.4),
        ]
        + bars
        + [
            twinkle(22, 20, 3.4, pal(1), 2.2, 0.2),
            twinkle(99, 16, 3.0, pal(2), 2.2, 0.7),
        ]
    )


DRAWINGS = {
    "aurora": aurora,
    "sunset": sunset,
    "ocean": ocean,
    "rainbow": rainbow,
    "campfire": campfire,
    "thunder": thunder,
    "running-dot": running_dot,
    "disco": disco,
    "starlight": starlight,
    "fireworks": fireworks,
    "lava": lava,
    "zen": zen,
    "yoga": yoga,
    "meditation": meditation,
    "rock": rock,
    "gratitude": gratitude,
    "sound": sound,
    "custom": custom,
}


# ---------------------------------------------------------------------------------------------------------
# Output


def swift_name(show_id):
    head, *rest = show_id.split("-")
    return head + "".join(part.capitalize() for part in rest)


def alpha_text(alpha):
    return f"{alpha:.2f}".rstrip("0").rstrip(".")


def swift_ink(ink):
    kind, value, alpha = ink
    if kind == "palette":
        return f".palette({value})" if alpha == 1 else f".palette({value}, {alpha_text(alpha)})"
    return f".fixed(0x{value:06X})" if alpha == 1 else f".fixed(0x{value:06X}, {alpha_text(alpha)})"


def kotlin_ink(ink):
    kind, value, alpha = ink
    if kind == "palette":
        return f"Ink.palette({value})" if alpha == 1 else f"Ink.palette({value}, {alpha_text(alpha)}f)"
    return f"Ink.fixed(0x{value:06X})" if alpha == 1 else f"Ink.fixed(0x{value:06X}, {alpha_text(alpha)}f)"


MOTION_FIELDS = ("phase", "dx", "dy", "turn", "grow", "fade")


def motion_arguments(how):
    """The parts of a movement that are not at their default, as (name, text) pairs; `at` comes last."""
    _, period, *values, px, py = how
    named = [(name, num2(value)) for name, value in zip(MOTION_FIELDS, values) if value != 0]
    turns_or_grows = how[5] != 0 or how[6] != 0
    return num2(period), named, (num2(px), num2(py)) if turns_or_grows else None


def num2(value):
    text = f"{value:.3f}".rstrip("0").rstrip(".")
    return "0" if text in ("-0", "") else text


def swift_motion(how):
    if how is None:
        return ""
    period, named, at = motion_arguments(how)
    parts = [period] + [f"{name}: {text}" for name, text in named]
    if at:
        parts.append(f"at: {at[0]}, {at[1]}")
    return f", motion: .{how[0]}({', '.join(parts)})"


def kotlin_motion(how):
    if how is None:
        return ""
    period, named, at = motion_arguments(how)
    parts = [f"{period}f"] + [f"{name} = {text}f" for name, text in named]
    if at:
        parts += [f"px = {at[0]}f", f"py = {at[1]}f"]
    return f", motion = Motion.{how[0]}({', '.join(parts)})"


def write_swift(drawings):
    out = [
        "// Written by tools/illustrations.py. Change the drawings there, then run it again.",
        "",
        "/// The outlines of every show illustration, on a 120 × 80 canvas, and how each of them moves.",
        "enum IllustrationData {",
        "    /// The drawing every show made in the editor shares; it takes its colours from that show.",
        '    static let customID = "custom"',
        "",
        "    static func shapes(for showID: String) -> [IllustrationShape] {",
        '        all[showID.hasPrefix("custom-") ? customID : showID] ?? []',
        "    }",
        "",
        "    static let all: [String: [IllustrationShape]] = [",
    ]
    out += [f'        "{show_id}": {swift_name(show_id)},' for show_id in drawings]
    out.append("    ]")
    for show_id, shapes in drawings.items():
        out += ["", f"    private static let {swift_name(show_id)}: [IllustrationShape] = ["]
        for path, fill_ink, stroke_ink, width, how in shapes:
            if fill_ink is not None:
                out.append(f'        IllustrationShape("{path}", fill: {swift_ink(fill_ink)}{swift_motion(how)}),')
            else:
                out.append(
                    f'        IllustrationShape("{path}", stroke: {swift_ink(stroke_ink)}, width: {num(width)}{swift_motion(how)}),'
                )
        out.append("    ]")
    out += ["}", ""]
    SWIFT_OUT.write_text("\n".join(out))


def write_kotlin(drawings):
    out = [
        "// Written by tools/illustrations.py. Change the drawings there, then run it again.",
        "package com.lightofdot.app.ui",
        "",
        "import com.lightofdot.app.core.Motion",
        "",
        "/** The outlines of every show illustration, on a 120 × 80 canvas, and how each of them moves. */",
        "internal object IllustrationData {",
        "    /** The drawing every show made in the editor shares; it takes its colours from that show. */",
        '    const val CUSTOM = "custom"',
        "",
        "    fun shapesFor(showId: String): List<IllustrationShape> =",
        '        all[if (showId.startsWith("custom-")) CUSTOM else showId] ?: emptyList()',
        "",
        "    val all: Map<String, List<IllustrationShape>> by lazy {",
        "        mapOf(",
    ]
    out += [f'            "{show_id}" to {swift_name(show_id)}(),' for show_id in drawings]
    out += ["        )", "    }"]
    for show_id, shapes in drawings.items():
        out += ["", f"    private fun {swift_name(show_id)}(): List<IllustrationShape> = listOf("]
        for path, fill_ink, stroke_ink, width, how in shapes:
            if fill_ink is not None:
                out.append(f'        IllustrationShape("{path}", fill = {kotlin_ink(fill_ink)}{kotlin_motion(how)}),')
            else:
                out.append(
                    f'        IllustrationShape("{path}", stroke = {kotlin_ink(stroke_ink)}, '
                    f"strokeWidth = {num(width)}f{kotlin_motion(how)}),"
                )
        out.append("    )")
    out += ["}", ""]
    KOTLIN_OUT.write_text("\n".join(out))


def mix(a, b, amount):
    channels = []
    for shift in (16, 8, 0):
        ca, cb = (a >> shift) & 0xFF, (b >> shift) & 0xFF
        channels.append(round(ca + (cb - ca) * amount))
    return (channels[0] << 16) | (channels[1] << 8) | channels[2]


def svg_ink(ink, palette):
    kind, value, alpha = ink
    rgb = palette[value % len(palette)] if kind == "palette" else value
    return f"#{rgb:06X}", alpha


def write_widget_pictures(drawings):
    """The widgets' first shows at time 0 as Android vector drawables, `widget_picture_<show>.xml`."""
    for show_id in WIDGET_SHOWS:
        palette = PALETTES[show_id]
        top = mix(0x0B0D17, palette[0], 0.30)
        bottom = mix(0x07080F, palette[1 % len(palette)], 0.12)
        out = [
            '<?xml version="1.0" encoding="utf-8"?>',
            "<!-- Written by tools/illustrations.py. Change the drawings there, then run it again. -->",
            '<vector xmlns:android="http://schemas.android.com/apk/res/android"',
            '    xmlns:aapt="http://schemas.android.com/aapt"',
            f'    android:width="{WIDTH}dp"',
            f'    android:height="{HEIGHT}dp"',
            f'    android:viewportWidth="{WIDTH}"',
            f'    android:viewportHeight="{HEIGHT}">',
            f'    <path android:pathData="M0,0h{WIDTH}v{HEIGHT}h-{WIDTH}z">',
            '        <aapt:attr name="android:fillColor">',
            f'            <gradient android:type="linear" android:startX="0" android:startY="0" android:endX="0" android:endY="{HEIGHT}"'
            f' android:startColor="#{top:06X}" android:endColor="#{bottom:06X}" />',
            "        </aapt:attr>",
            "    </path>",
        ]
        for path, fill_ink, stroke_ink, width, how in drawings[show_id]:
            opacity = 1.0
            if how is not None:
                dx, dy, degrees, scale, opacity = pose(how, 0.0)
                out.append(
                    f'    <group android:translateX="{dx:.3f}" android:translateY="{dy:.3f}" android:rotation="{degrees:.3f}"'
                    f' android:scaleX="{scale:.4f}" android:scaleY="{scale:.4f}" android:pivotX="{how[8]}" android:pivotY="{how[9]}">'
                )
            colour, alpha = svg_ink(fill_ink if fill_ink is not None else stroke_ink, palette)
            if fill_ink is not None:
                ink = f'android:fillColor="{colour}" android:fillAlpha="{alpha * opacity:.3f}"'
            else:
                ink = (
                    f'android:strokeColor="{colour}" android:strokeAlpha="{alpha * opacity:.3f}"'
                    f' android:strokeWidth="{width}" android:strokeLineCap="round" android:strokeLineJoin="round"'
                )
            out.append(f'    <path {ink} android:pathData="{path}" />')
            if how is not None:
                out.append("    </group>")
        out += ["</vector>", ""]
        (ANDROID_DRAWABLES / f"widget_picture_{show_id}.xml").write_text("\n".join(out))


def write_preview(drawings, time):
    columns, gap, label = 4, 10, 12
    rows = math.ceil(len(drawings) / columns)
    total_w = columns * WIDTH + (columns + 1) * gap
    total_h = rows * (HEIGHT + label) + (rows + 1) * gap
    out = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {total_w} {total_h}" width="{total_w * 4}" height="{total_h * 4}">',
        f'<rect width="{total_w}" height="{total_h}" fill="#0B0D17"/>',
        "<defs>",
    ]
    cells = []
    for index, (show_id, shapes) in enumerate(drawings.items()):
        palette = PALETTES[show_id]
        top = mix(0x0B0D17, palette[0], 0.30)
        bottom = mix(0x07080F, palette[1 % len(palette)], 0.12)
        out.append(
            f'<linearGradient id="g{index}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#{top:06X}"/>'
            f'<stop offset="1" stop-color="#{bottom:06X}"/></linearGradient>'
            f'<clipPath id="c{index}"><rect width="{WIDTH}" height="{HEIGHT}" rx="8"/></clipPath>'
        )
        x = gap + (index % columns) * (WIDTH + gap)
        y = gap + (index // columns) * (HEIGHT + label + gap)
        cell = [f'<g transform="translate({x} {y})"><g clip-path="url(#c{index})">', f'<rect width="{WIDTH}" height="{HEIGHT}" fill="url(#g{index})"/>']
        for path, fill_ink, stroke_ink, width, how in shapes:
            placing, opacity = "", 1.0
            if how is not None:
                dx, dy, degrees, scale, opacity = pose(how, time)
                px, py = how[8], how[9]
                placing = (
                    f' transform="translate({dx + px:.3f} {dy + py:.3f}) rotate({degrees:.3f}) scale({scale:.4f}) '
                    f'translate({-px} {-py})"'
                )
            if fill_ink is not None:
                colour, alpha = svg_ink(fill_ink, palette)
                cell.append(f'<path d="{path}" fill="{colour}" fill-opacity="{alpha * opacity:.3f}"{placing}/>')
            else:
                colour, alpha = svg_ink(stroke_ink, palette)
                cell.append(
                    f'<path d="{path}" fill="none" stroke="{colour}" stroke-opacity="{alpha * opacity:.3f}" '
                    f'stroke-width="{width}" stroke-linecap="round" stroke-linejoin="round"{placing}/>'
                )
        cell.append(f'</g><text x="2" y="{HEIGHT + 9}" font-family="Helvetica" font-size="7" fill="#FFFFFF">{show_id}</text></g>')
        cells.append("".join(cell))
    out.append("</defs>")
    out += cells
    out.append("</svg>")
    PREVIEW_OUT.write_text("\n".join(out))


def main():
    drawings = {show_id: draw() for show_id, draw in DRAWINGS.items()}
    write_swift(drawings)
    write_kotlin(drawings)
    write_widget_pictures(drawings)
    arguments = sys.argv[1:]
    if "preview" in arguments:
        after = arguments[arguments.index("preview") + 1:]
        time = float(after[0]) if after else 0.0
        write_preview(drawings, time)
        print(f"preview at {time:g} s: {PREVIEW_OUT}")
    count = sum(len(shapes) for shapes in drawings.values())
    moving_count = sum(1 for shapes in drawings.values() for shape in shapes if shape[4] is not None)
    print(f"{len(drawings)} drawings, {count} shapes, {moving_count} of them moving")


if __name__ == "__main__":
    main()
