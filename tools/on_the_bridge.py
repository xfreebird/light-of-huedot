#!/usr/bin/env python3
"""Reference for spec/on-the-bridge.md: what the bridge is given for a show, and taking a place over.

    tools/on_the_bridge.py check     the cases in spec/on-the-bridge-vectors.json give what this code gives,
                                     and spec/bridge-shows.json is well formed
    tools/on_the_bridge.py write     write the expected values of the cases from this code

Every app has the same two functions and runs the same cases.
"""
import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VECTORS = ROOT / "spec" / "on-the-bridge-vectors.json"
BUILT_IN = ROOT / "spec" / "bridge-shows.json"
MOST_COLOURS = 9


def hundredth(value):
    """Rounds half up, the same in every language."""
    return math.floor(value * 100 + 0.5)


def colours_of(steps):
    """Section 3: the colours of a custom show's steps for the bridge, as [hue 0…360, saturation, brightness]."""
    seen, found = set(), []
    for step in steps:
        for colour in step["colors"]:
            h, s, b = (min(max(colour[k], 0.0), 1.0) for k in ("h", "s", "b"))
            if b <= 0.001:                      # a light that is off in this step: nothing to drift to
                continue
            key = (hundredth(h), hundredth(s), hundredth(b))
            if key not in seen:
                seen.add(key)
                found.append([round(h * 360.0, 1), round(float(s), 3), round(float(b), 3)])
    if not found:
        return [[0.0, 0.0, 0.5]]
    if len(found) > MOST_COLOURS:
        last = len(found) - 1
        found = [found[math.floor(i * last / (MOST_COLOURS - 1) + 0.5)] for i in range(MOST_COLOURS)]
    return found


def speed_of(steps, setting=1.0):
    """Section 3: the pace for the bridge, from the mean length of a step."""
    mean = sum(step["durationMs"] for step in steps) / len(steps) / 1000.0
    speed = min(max(1 - math.log2(mean) / 5, 0.05), 1.0)
    return round(min(max(speed * setting, 0.05), 1.0), 3)


def scene_speed(pace):
    """Section 3: the `speed` of the scene. Lights drift visibly from about 0.65 on; below that they seem to stand still."""
    return round(0.65 + 0.35 * min(max(pace, 0.05), 1.0) ** 1.5, 3)


def take_over(mark, scene, other, lights):
    """Section 5. Returns ("playing" | "over", positions of the lights to be given their old state)."""
    if scene is not None and scene["appdata"] != "lohd." + mark:
        return "over", []
    if scene is not None and scene["active"] == "dynamic_palette":
        return "playing", []
    if other:
        return "over", []
    drifting = [i for i, light in enumerate(lights) if light["drifts"]]
    all_on = all(light["on"] for light in lights)
    all_that_can = all(light["drifts"] for light in lights if light["can"])
    if lights and all_on and all_that_can and drifting:
        return "playing", []
    return "over", drifting


def expected(document):
    for case in document["paces"]:
        yield case, {"speed": scene_speed(case["pace"])}
    for case in document["shows"]:
        yield case, {"colours": colours_of(case["steps"]), "speed": speed_of(case["steps"], case.get("speedSetting", 1.0))}
    for case in document["cases"]:
        result, still = take_over(case["mark"], case["scene"], case["other"], case["lights"])
        yield case, {"result": result, "still": still}


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    document = json.loads(VECTORS.read_text())
    if command == "write":
        for case, value in expected(document):
            case["expect"] = value
        text = json.dumps(document, indent=2, ensure_ascii=False)
        VECTORS.write_text(text + "\n")
        print(f"on the bridge: {len(document['paces'])} paces, {len(document['shows'])} shows and {len(document['cases'])} cases written")
        return 0
    if command != "check":
        print(__doc__)
        return 2
    wrong = [case["name"] for case, value in expected(document) if case.get("expect") != value]
    built_in = json.loads(BUILT_IN.read_text())["shows"]
    for name, show in built_in.items():
        fine = 0.05 <= show["speed"] <= 1 and 1 <= len(show["colours"]) <= MOST_COLOURS and all(
            len(c) == 3 and 0 <= c[0] <= 360 and 0 <= c[1] <= 1 and 0 < c[2] <= 1 for c in show["colours"])
        if not fine:
            wrong.append(f"bridge-shows.json: {name}")
    if "sound" in built_in:
        wrong.append("bridge-shows.json: Live Sound cannot be carried on")
    if wrong:
        print("on the bridge: these do not match:", "; ".join(wrong))
        return 1
    print(f"on the bridge: {len(document['paces'])} paces, {len(document['shows'])} shows, {len(document['cases'])} cases and "
          f"{len(built_in)} built-in shows, everything in step")
    return 0


if __name__ == "__main__":
    sys.exit(main())
