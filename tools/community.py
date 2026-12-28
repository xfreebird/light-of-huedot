#!/usr/bin/env python3
"""The community shows of the website: one file per show in community/shows/, and the list the gallery reads.

    python3 tools/community.py add "<link or token>" [--by NAME] [--about TEXT] [--name NAME] [--slug SLUG]
                                       turn a link copied from the app's Share into community/shows/<slug>.json
                                       and write the list again
    python3 tools/community.py build   write docs/community/shows.json from the files
    python3 tools/community.py check   change nothing; fail if a file is not a show the apps take as it stands
                                       (the limits of spec/show-link.md), if two files hold the same show, or
                                       if docs/community/shows.json is out of date

A file, community/shows/evening-walk.json, is written to be read in a diff:

    {
      "name": "Evening walk",            1 to 30 characters
      "by": "Light of Huedot",           who made it; may be left out
      "about": "Amber into violet.",     one line about it; may be left out
      "steps": [                         1 to 24 steps, played in order and repeated
        {
          "seconds": 4,                  how long the step lasts: 0.3 to 60
          "fade": 2,                     how many of those seconds the lights glide to the colours; 0 is a jump
          "colours": [                   1 to 6: one goes to every light, several repeat along the lights
            {"hue": 30, "saturation": 75, "brightness": 90}
          ]
        }
      ]
    }

"hue" is in degrees round the colour wheel (0 red, 60 yellow, 120 green, 240 blue, up to 360), "saturation" and
"brightness" are in per cent, and brightness 0 is a light switched off. The name of the file, without ".json",
is the show's name in the gallery's address: small letters, digits and single hyphens.

The list, docs/community/shows.json, holds for each show its token, made with the reference encoder
(tools/show_link.py), and its steps in the form a link carries them, so the gallery draws a preview without
unpacking the token. Two encoders may squeeze a show into different tokens, so `check` compares what a token
holds, not its letters.
"""

import argparse
import json
import math
import re
import sys
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import show_link  # noqa: E402  (the reference encoder and decoder, beside this file)

ROOT = Path(__file__).resolve().parent.parent
SHOWS = ROOT / "community/shows"
LIST = ROOT / "docs/community/shows.json"
ABOUT = ("The community shows of Light of Huedot. Written by tools/community.py from community/shows/*.json: "
         "change those files, not this one.")

SLUG = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*")
MAX_SLUG, MAX_BY, MAX_ABOUT = 40, 40, 140
MIN_S, MAX_S = show_link.MIN_MS / 1000, show_link.MAX_MS / 1000
ABRUPT_MS = 150      # a fade shorter than this is a jump (CustomShow.swift, isAbrupt)


class Invalid(Exception):
    pass


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def one_line(value, most, what):
    if not isinstance(value, str) or not value or value != value.strip():
        raise Invalid(f"{what} is a text with nothing before or after it")
    if any(unicodedata.category(character).startswith("C") for character in value):
        raise Invalid(f"{what} is one line of plain text")
    if len(value) > most:
        raise Invalid(f"{what} is at most {most} characters, and this is {len(value)}")
    return value


def whole_ms(seconds, what):
    ms = seconds * 1000
    if abs(ms - round(ms)) > 1e-6:
        raise Invalid(f"{what} has at most three decimals")
    return round(ms)


def keys(given, known, required, what):
    if not isinstance(given, dict):
        raise Invalid(f"{what} is an object")
    for key in given:
        if key not in known:
            raise Invalid(f"{what} has \"{key}\", which is not one of {', '.join(known)}")
    for key in required:
        if key not in given:
            raise Invalid(f"{what} has no \"{key}\"")


def show_of(data):
    """The show in a community file, in the form the reference encoder takes. Raises Invalid with the reason."""
    keys(data, ("name", "by", "about", "steps"), ("name", "steps"), "the file")
    name = one_line(data["name"], show_link.MAX_NAME, "\"name\"")
    if "by" in data:
        one_line(data["by"], MAX_BY, "\"by\"")
    if "about" in data:
        one_line(data["about"], MAX_ABOUT, "\"about\"")
    if not isinstance(data["steps"], list) or not 1 <= len(data["steps"]) <= show_link.MAX_STEPS:
        raise Invalid(f"\"steps\" is a list of 1 to {show_link.MAX_STEPS} steps")
    steps = []
    for index, step in enumerate(data["steps"], start=1):
        what = f"step {index}"
        keys(step, ("seconds", "fade", "colours"), ("seconds", "fade", "colours"), what)
        if not number(step["seconds"]) or not MIN_S <= step["seconds"] <= MAX_S:
            raise Invalid(f"{what}: \"seconds\" is a number from {MIN_S:g} to {MAX_S:g}")
        if not number(step["fade"]) or not 0 <= step["fade"] <= step["seconds"]:
            raise Invalid(f"{what}: \"fade\" is a number from 0 to the step's \"seconds\"")
        if not isinstance(step["colours"], list) or not 1 <= len(step["colours"]) <= show_link.MAX_COLOURS:
            raise Invalid(f"{what}: \"colours\" is a list of 1 to {show_link.MAX_COLOURS} colours")
        colours = []
        for at, colour in enumerate(step["colours"], start=1):
            where = f"{what}, colour {at}"
            keys(colour, ("hue", "saturation", "brightness"), ("hue", "saturation", "brightness"), where)
            if not number(colour["hue"]) or not 0 <= colour["hue"] <= 360:
                raise Invalid(f"{where}: \"hue\" is a number from 0 to 360")
            for key in ("saturation", "brightness"):
                if not number(colour[key]) or not 0 <= colour[key] <= 100:
                    raise Invalid(f"{where}: \"{key}\" is a number from 0 to 100")
            colours.append({"h": round(colour["hue"] / 360, 3), "s": round(colour["saturation"] / 100, 3),
                            "b": round(colour["brightness"] / 100, 3)})
        steps.append({"durationMs": whole_ms(step["seconds"], f"{what}: \"seconds\""),
                      "fadeMs": whole_ms(step["fade"], f"{what}: \"fade\""), "colors": colours})
    show = {"name": name, "steps": steps}
    if not same(show_link.decode(show_link.encode(show)), show):
        raise Invalid("the apps would change this show when they read its link")
    return show


def same(a, b):
    """Whether two shows are the same to the apps: the name, and every number within what a link can hold."""
    if a["name"] != b["name"] or len(a["steps"]) != len(b["steps"]):
        return False
    for one, other in zip(a["steps"], b["steps"]):
        if abs(one["durationMs"] - other["durationMs"]) > 0.5 or abs(one["fadeMs"] - other["fadeMs"]) > 0.5:
            return False
        if len(one["colors"]) != len(other["colors"]):
            return False
        for c, d in zip(one["colors"], other["colors"]):
            if any(abs(c[key] - d[key]) > 0.0005 for key in ("h", "s", "b")):
                return False
    return True


def steps_of(show):
    """The steps as a link carries them: [[durationMs, fadeMs, [[h, s, b], …]], …]."""
    return json.loads(show_link.compact_json(show))["s"]


def flashes(show):
    """The rule of the apps (CustomShow.config): more than one step, and one of them a jump under a second."""
    return len(show["steps"]) > 1 and any(s["fadeMs"] < ABRUPT_MS and s["durationMs"] < 1000 for s in show["steps"])


def plain(value):
    """A number as a person writes it: 4, 0.5, 29.9."""
    text = f"{round(float(value), 3):.3f}".rstrip("0").rstrip(".")
    return "0" if text in ("", "-0") else text


def file_of(show, by=None, about=None):
    """A show from a link, in the form of a community file."""
    data = {"name": show["name"]}
    if by:
        data["by"] = by
    if about:
        data["about"] = about
    data["steps"] = [{
        "seconds": step["durationMs"] / 1000, "fade": step["fadeMs"] / 1000,
        "colours": [{"hue": round(c["h"] * 360, 1), "saturation": round(c["s"] * 100, 1), "brightness": round(c["b"] * 100, 1)}
                    for c in step["colors"]],
    } for step in show["steps"]]
    return data


def file_text(data):
    def quoted(text):
        return json.dumps(text, ensure_ascii=False)

    lines = ["{", f'  "name": {quoted(data["name"])},']
    for key in ("by", "about"):
        if key in data:
            lines.append(f'  "{key}": {quoted(data[key])},')
    lines.append('  "steps": [')
    for index, step in enumerate(data["steps"]):
        lines += ["    {", f'      "seconds": {plain(step["seconds"])},', f'      "fade": {plain(step["fade"])},', '      "colours": [']
        for at, colour in enumerate(step["colours"]):
            comma = "," if at < len(step["colours"]) - 1 else ""
            lines.append(f'        {{"hue": {plain(colour["hue"])}, "saturation": {plain(colour["saturation"])}, '
                         f'"brightness": {plain(colour["brightness"])}}}{comma}')
        lines += ["      ]", "    }" + ("," if index < len(data["steps"]) - 1 else "")]
    lines += ["  ]", "}", ""]
    return "\n".join(lines)


def read_all():
    """Every file as (slug, data, show), in the gallery's order, and what is wrong with the ones that are not shows."""
    found, faults = [], []
    for path in sorted(SHOWS.glob("*")):
        name = path.relative_to(ROOT)
        if path.suffix != ".json" or not SLUG.fullmatch(path.stem) or len(path.stem) > MAX_SLUG:
            faults.append(f"{name}: a show's file is named in small letters, digits and single hyphens, at most "
                          f"{MAX_SLUG} of them, and ends in .json")
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            found.append((path.stem, data, show_of(data)))
        except (ValueError, Invalid, show_link.Refused) as error:
            faults.append(f"{name}: {error}")
    found.sort(key=lambda item: (item[2]["name"].casefold(), item[0]))
    seen_steps, seen_names = {}, {}
    for slug, _, show in found:
        steps, name = json.dumps(steps_of(show)), show["name"].casefold()
        if steps in seen_steps:
            faults.append(f"community/shows/{slug}.json holds the same steps as community/shows/{seen_steps[steps]}.json")
        if name in seen_names:
            faults.append(f"community/shows/{slug}.json has the same name as community/shows/{seen_names[name]}.json")
        seen_steps.setdefault(steps, slug)
        seen_names.setdefault(name, slug)
    return found, faults


def entries(found):
    listed = []
    for slug, data, show in found:
        entry = {"id": slug, "name": show["name"]}
        for key in ("by", "about"):
            if key in data:
                entry[key] = data[key]
        entry["token"] = show_link.encode(show)
        entry["steps"] = steps_of(show)
        listed.append(entry)
    return listed


def list_text(listed):
    lines = ["{", ' "about": ' + json.dumps(ABOUT, ensure_ascii=False) + ",", ' "shows": [']
    lines += [("  " + json.dumps(entry, ensure_ascii=False, separators=(",", ":")) + ("," if index < len(listed) - 1 else ""))
              for index, entry in enumerate(listed)]
    lines += [" ]", "}", ""]
    return "\n".join(lines)


def up_to_date(listed):
    """Whether docs/community/shows.json says what the files say. A token is compared by the show it holds."""
    try:
        written = json.loads(LIST.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return False
    if not isinstance(written, dict) or written.get("about") != ABOUT or not isinstance(written.get("shows"), list):
        return False
    if len(written["shows"]) != len(listed):
        return False
    for have, want in zip(written["shows"], listed):
        if not isinstance(have, dict) or {k: v for k, v in have.items() if k != "token"} != {k: v for k, v in want.items() if k != "token"}:
            return False
        try:
            if not same(show_link.decode(have.get("token", "")), show_link.decode(want["token"])):
                return False
        except show_link.Refused:
            return False
    return True


def summary(found):
    abrupt = [show["name"] for _, _, show in found if flashes(show)]
    count = "1 community show" if len(found) == 1 else f"{len(found)} community shows"
    if not abrupt:
        return count
    return f"{count}, {len(abrupt)} of them marked as changing abruptly ({', '.join(abrupt)})"


def build():
    found, faults = read_all()
    if faults:
        raise SystemExit("\n".join(faults))
    listed = entries(found)
    if up_to_date(listed):
        print(f"{LIST.relative_to(ROOT)} is up to date: {summary(found)}")
        return
    LIST.parent.mkdir(parents=True, exist_ok=True)
    LIST.write_text(list_text(listed), encoding="utf-8")
    print(f"wrote {LIST.relative_to(ROOT)}: {summary(found)}")


def check():
    found, faults = read_all()
    if not faults and not up_to_date(entries(found)):
        faults.append(f"{LIST.relative_to(ROOT)} is out of date: run python3 tools/community.py build")
    if faults:
        raise SystemExit("\n".join(faults))
    print(f"{summary(found)}: every file is a show the apps take as it stands, and {LIST.relative_to(ROOT)} is up to date")


def slug_of(name):
    letters = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode("ascii").lower()
    return re.sub(r"[^a-z0-9]+", "-", letters).strip("-")[:MAX_SLUG].strip("-")


def add(arguments):
    parser = argparse.ArgumentParser(prog="community.py add", description="Add a show from a link copied from the app's Share.")
    parser.add_argument("link", help="the web link, the app link or the bare token")
    parser.add_argument("--by", help="who made it, as it is shown in the gallery")
    parser.add_argument("--about", help="one line about the show")
    parser.add_argument("--name", help="another name than the one in the link")
    parser.add_argument("--slug", help="the name of the file, when the show's name does not give one")
    given = parser.parse_args(arguments)
    try:
        show = show_link.decode(given.link)
    except show_link.Refused as error:
        raise SystemExit(f"This link does not hold a show that Light of Huedot can read ({error}).")
    if given.name:
        show["name"] = given.name.strip()
    if not show["name"]:
        raise SystemExit("The show in this link has no name. Give it one with --name.")
    data = file_of(show, given.by, given.about)
    try:
        listed = show_of(data)
    except Invalid as error:
        raise SystemExit(f"Not added: {error}.")
    slug = given.slug or slug_of(show["name"])
    if not SLUG.fullmatch(slug) or len(slug) > MAX_SLUG:
        raise SystemExit("The show's name gives no file name. Give one with --slug: small letters, digits and single hyphens.")
    path = SHOWS / f"{slug}.json"
    if path.exists():
        raise SystemExit(f"{path.relative_to(ROOT)} is already there. Give another file name with --slug.")
    for other, _, known in read_all()[0]:
        if steps_of(known) == steps_of(listed):
            raise SystemExit(f"Not added: community/shows/{other}.json already holds these steps, as “{known['name']}”.")
        if known["name"].casefold() == listed["name"].casefold():
            raise SystemExit(f"Not added: community/shows/{other}.json already has this name. Give another with --name.")
    SHOWS.mkdir(parents=True, exist_ok=True)
    path.write_text(file_text(data), encoding="utf-8")
    loop = sum(step["durationMs"] for step in listed["steps"]) / 1000
    print(f"wrote {path.relative_to(ROOT)}: “{listed['name']}”, {len(listed['steps'])} steps, a loop of {plain(loop)} s")
    if flashes(listed):
        print("This show changes abruptly: the gallery marks it, and its preview does not start by itself.")
    build()


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    if command == "add":
        add(sys.argv[2:])
    elif command == "build":
        build()
    elif command == "check":
        check()
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
