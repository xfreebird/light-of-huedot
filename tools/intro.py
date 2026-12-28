#!/usr/bin/env python3
"""The reference for the intro animation (spec/intro.md): where everything is at a given moment.

    python3 tools/intro.py vectors        write spec/intro-vectors.json
    python3 tools/intro.py check          fail if that file is out of date
    python3 tools/intro.py at <seconds>   print the scene at that moment

The apps do not run this; their own tests read the vectors it writes.
"""

import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VECTORS = ROOT / "spec/intro-vectors.json"

# The scene (section 1): units of the stage's height from its middle, y upwards.
SPHERE_RADIUS = 0.212
RING_ACROSS, RING_ALONG, RING_ROLL_DEGREES = 0.405, 0.128, -16.0
DEPTH = 0.30
# The small spheres in the order they set off: rest angle in degrees, radius at the ring's own distance.
ORBS = [("blue", 300.0, 0.040), ("red", 212.0, 0.035), ("violet", 38.0, 0.036), ("green", 148.0, 0.034)]

# The motion (section 2), in seconds.
LENGTH, LEAVE = 2.2, 0.35
CALM_LENGTH, CALM_LEAVE = 1.0, 0.25
SAMPLES = [0, 0.1, 0.25, 0.3, 0.45, 0.6, 0.8, 1.0, 1.2, 1.45, 1.7, 2.2, 3.4]


def clamp(u):
    return 0.0 if u < 0 else 1.0 if u > 1 else float(u)


def smooth(u):
    u = clamp(u)
    return u * u * (3 - 2 * u)


def ease_out_cubic(u):
    return 1 - (1 - clamp(u)) ** 3


def ease_out_back(u):
    u = clamp(u)
    c1 = 1.70158
    c3 = c1 + 1
    return 1 + c3 * (u - 1) ** 3 + c1 * (u - 1) ** 2


def sphere_scale(t):
    return 0.55 + 0.45 * ease_out_back(t / 0.60)


def sphere_opacity(t):
    return clamp(t / 0.25)


def glow(t):
    """How strong the sphere's light is. After the intro it breathes while the app is still getting ready."""
    breath = 1 + 0.06 * math.sin(2 * math.pi * (t - LENGTH) / 2.4) if t > LENGTH else 1.0
    return smooth((t - 0.10) / 0.70) * breath


def ring_opacity(t):
    return smooth((t - 0.30) / 0.50)


def orb_start(index):
    return 0.25 + 0.09 * index


def orb_angle(index, t):
    start = orb_start(index)
    left = 1 - ease_out_cubic((t - start) / (1.70 - start))
    return ORBS[index][1] - left * (420 + 30 * index)


def orb_opacity(index, t):
    return clamp((t - orb_start(index)) / 0.25)


def on_ring(degrees):
    """Where a point of the ring is on the stage, and how near it is: 1 nearest, -1 farthest."""
    angle = math.radians(degrees)
    roll = math.radians(RING_ROLL_DEGREES)
    x, y = RING_ACROSS * math.cos(angle), RING_ALONG * math.sin(angle)
    return x * math.cos(roll) - y * math.sin(roll), x * math.sin(roll) + y * math.cos(roll), -math.sin(angle)


def name_opacity(t):
    return smooth((t - 1.05) / 0.50)


def name_rise(t):
    return 0.03 * (1 - name_opacity(t))


def calm_opacity(t):
    return smooth(t / 0.40)


def scene(t):
    orbs = []
    for index, (name, _, radius) in enumerate(ORBS):
        angle = orb_angle(index, t)
        x, y, near = on_ring(angle)
        orbs.append({"name": name, "angle": angle, "x": x, "y": y, "near": near,
                     "radius": radius * (1 + DEPTH * near), "opacity": orb_opacity(index, t)})
    return {"t": t, "sphereScale": sphere_scale(t), "sphereOpacity": sphere_opacity(t), "glow": glow(t),
            "ringOpacity": ring_opacity(t), "nameOpacity": name_opacity(t), "nameRise": name_rise(t), "orbs": orbs}


def rounded(value):
    if isinstance(value, float):
        return round(value, 6) + 0.0      # no "-0.0"
    if isinstance(value, list):
        return [rounded(item) for item in value]
    if isinstance(value, dict):
        return {key: rounded(item) for key, item in value.items()}
    return value


def document():
    return {
        "about": "Made by tools/intro.py from spec/intro.md. Compare numbers with a tolerance of 0.00001.",
        "scene": {"sphereRadius": SPHERE_RADIUS, "ringAcross": RING_ACROSS, "ringAlong": RING_ALONG,
                  "ringRollDegrees": RING_ROLL_DEGREES, "depth": DEPTH,
                  "orbs": [{"name": name, "restAngle": rest, "radius": radius} for name, rest, radius in ORBS]},
        "length": LENGTH, "leave": LEAVE, "calmLength": CALM_LENGTH, "calmLeave": CALM_LEAVE,
        "moments": [rounded(scene(float(t))) for t in SAMPLES],
        "calm": [{"t": float(t), "opacity": rounded(calm_opacity(float(t)))} for t in (0, 0.1, 0.2, 0.4, 1.0)],
    }


def text():
    return json.dumps(document(), indent=1, ensure_ascii=False) + "\n"


def main(arguments):
    if arguments == ["vectors"]:
        VECTORS.write_text(text())
        print(f"wrote {VECTORS.relative_to(ROOT)}")
    elif arguments == ["check"]:
        if not VECTORS.is_file() or VECTORS.read_text() != text():
            sys.exit("spec/intro-vectors.json is out of date: run python3 tools/intro.py vectors")
        print("spec/intro-vectors.json is up to date")
    elif len(arguments) == 2 and arguments[0] == "at":
        print(json.dumps(rounded(scene(float(arguments[1]))), indent=1))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
