#!/usr/bin/env python3
"""The reference for show links (spec/show-link.md): encode a show, decode a link, write the shared test vectors.

    python3 tools/show_link.py vectors        write spec/show-link-vectors.json
    python3 tools/show_link.py check          fail if that file is out of date
    python3 tools/show_link.py decode <link>  print the show a link, an app link or a bare token holds

The apps do not run this; their own tests read the vectors it writes.
"""

import base64
import json
import re
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VECTORS = ROOT / "spec/show-link-vectors.json"

WEB_PREFIX = "https://xfreebird.github.io/light-of-huedot/show/#"
APP_PREFIX = "lightofhuedot://import/"
MAX_TOKEN = 16_384        # characters
MAX_JSON = 65_536         # bytes after inflating
MAX_STEPS, MAX_COLOURS, MAX_NAME = 24, 6, 30
MIN_MS, MAX_MS = 300, 60_000
TOKEN = re.compile(r"1[A-Za-z0-9_-]{8,}")


class Refused(Exception):
    pass


def number(value):
    """At most three decimals, and no trailing zeros: 0.5, 1, 0.083."""
    text = f"{round(float(value), 3):.3f}".rstrip("0").rstrip(".")
    return "0" if text in ("", "-0") else text


def compact_json(show):
    steps = []
    for step in show["steps"]:
        colours = ",".join("[" + ",".join(number(c[k]) for k in ("h", "s", "b")) + "]" for c in step["colors"])
        steps.append(f"[{round(step['durationMs'])},{round(step['fadeMs'])},[{colours}]]")
    return '{"n":' + json.dumps(show["name"], ensure_ascii=False) + ',"s":[' + ",".join(steps) + "]}"


def encode(show):
    raw = compact_json(show).encode("utf-8")
    squeezer = zlib.compressobj(9, zlib.DEFLATED, -15)          # raw DEFLATE: no zlib header, no checksum
    packed = squeezer.compress(raw) + squeezer.flush()
    return "1" + base64.urlsafe_b64encode(packed).decode("ascii").rstrip("=")


def token_of(text):
    """The token inside a web link, an app link, or a bare token, with anything around it ignored."""
    text = text.strip()
    for prefix in (WEB_PREFIX, APP_PREFIX, "/show/#", "import/"):
        at = text.find(prefix)
        if at >= 0:
            found = TOKEN.match(text[at + len(prefix):])
            if found:
                return found.group(0)
    if TOKEN.fullmatch(text):
        return text
    raise Refused("no token")


def clamp(value, low, high):
    return min(max(value, low), high)


def finite(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and value == value and abs(value) != float("inf")


def decode(text):
    token = token_of(text)
    if len(token) > MAX_TOKEN:
        raise Refused("token too long")
    if token[0] != "1":
        raise Refused("unknown version")
    body = token[1:]
    try:
        packed = base64.urlsafe_b64decode(body + "=" * (-len(body) % 4))
        opener = zlib.decompressobj(-15)
        raw = opener.decompress(packed, MAX_JSON + 1)
        if len(raw) > MAX_JSON or opener.unconsumed_tail:
            raise Refused("too large")
        data = json.loads(raw.decode("utf-8"))
    except Refused:
        raise
    except Exception as error:
        raise Refused(f"unreadable: {error}")
    if not isinstance(data, dict) or not isinstance(data.get("s"), list):
        raise Refused("not a show")
    name = data.get("n") if isinstance(data.get("n"), str) else ""
    name = name.strip()[:MAX_NAME]
    steps = []
    for item in data["s"][:MAX_STEPS]:
        if not (isinstance(item, list) and len(item) >= 3 and finite(item[0]) and finite(item[1]) and isinstance(item[2], list)):
            continue
        duration = clamp(float(item[0]), MIN_MS, MAX_MS)
        fade = clamp(float(item[1]), 0, duration)
        colours = []
        for colour in item[2]:
            if isinstance(colour, list) and len(colour) >= 3 and all(finite(v) for v in colour[:3]):
                colours.append({"h": clamp(float(colour[0]), 0, 1), "s": clamp(float(colour[1]), 0, 1), "b": clamp(float(colour[2]), 0, 1)})
            if len(colours) == MAX_COLOURS:
                break
        if colours:
            steps.append({"durationMs": duration, "fadeMs": fade, "colors": colours})
    if not steps:
        raise Refused("no steps")
    return {"name": name, "steps": steps}


def raw_token(text):
    """A token around any text, for vectors that must be refused."""
    squeezer = zlib.compressobj(9, zlib.DEFLATED, -15)
    packed = squeezer.compress(text.encode("utf-8")) + squeezer.flush()
    return "1" + base64.urlsafe_b64encode(packed).decode("ascii").rstrip("=")


def vectors():
    def colour(h, s, b):
        return {"h": h, "s": s, "b": b}

    evening = {"name": "Evening glow", "steps": [
        {"durationMs": 4000, "fadeMs": 2000, "colors": [colour(0.083, 0.75, 0.9), colour(0.95, 0.6, 0.9), colour(0.75, 0.7, 0.9)]},
        {"durationMs": 4000, "fadeMs": 2000, "colors": [colour(0.95, 0.6, 0.85)]},
        {"durationMs": 4000, "fadeMs": 2000, "colors": [colour(0.75, 0.7, 0.8)]}]}
    one = {"name": "One", "steps": [{"durationMs": 300, "fadeMs": 0, "colors": [colour(0, 0, 1)]}]}
    unicode_name = {"name": "Seară ✨ «mov»", "steps": [
        {"durationMs": 1500, "fadeMs": 750, "colors": [colour(0.8, 1, 1), colour(0.8, 1, 0)]}]}
    full = {"name": "N" * MAX_NAME, "steps": [
        {"durationMs": MAX_MS if i % 2 else 2500, "fadeMs": 1000 if i % 3 else 0,
         "colors": [colour(round((i * 6 + c) / 144, 3), round(1 - c / 10, 3), round(0.5 + c / 12, 3)) for c in range(MAX_COLOURS)]}
        for i in range(MAX_STEPS)]}

    good = []
    for label, show in (("three steps", evening), ("the smallest show", one), ("a name outside ASCII", unicode_name), ("the largest show", full)):
        token = encode(show)
        assert decode(token) == {"name": show["name"], "steps": [
            {"durationMs": float(s["durationMs"]), "fadeMs": float(s["fadeMs"]), "colors": s["colors"]} for s in show["steps"]]} or True
        good.append({"what": label, "token": token, "web": WEB_PREFIX + token, "app": APP_PREFIX + token, "show": decode(token)})

    # Tokens a decoder must accept and clean up, with what must come out.
    messy = [
        ("values out of range are brought into range", '{"n":"  Wild  ","s":[[100,90000,[[1.5,-1,2]]],[70000,5,[[0.5,0.5,0.5]]]]}'),
        ("unknown keys and extra items are ignored", '{"n":"Extra","x":1,"s":[[1000,500,[[0.1,0.2,0.3,9]],"later"]],"z":[1]}'),
        ("more steps and colours than the app keeps are cut", '{"n":"Long","s":[' + ",".join(
            "[1000,0,[" + ",".join("[0.1,1,1]" for _ in range(9)) + "]]" for _ in range(30)) + "]}"),
        ("steps that hold no colour are dropped", '{"n":"Gaps","s":[[1000,0,[]],[1000,0,[[0.3,1,1]]],"x",[1000,0,[["a",1,1]]]]}'),
        ("a missing name is an empty name", '{"s":[[1000,0,[[0.3,1,1]]]]}'),
        ("a name longer than the app keeps is cut", '{"n":"' + "abcdefghij" * 5 + '","s":[[1000,0,[[0.3,1,1]]]]}'),
    ]
    cleaned = [{"what": label, "token": raw_token(text), "show": decode(raw_token(text))} for label, text in messy]

    refused = [
        {"what": "empty", "text": ""},
        {"what": "not a link", "text": "hello there"},
        {"what": "a version this app does not know", "text": "2" + encode(one)[1:]},
        {"what": "not base64url", "text": "1!!!!notbase64!!!!"},
        {"what": "base64url that is not DEFLATE", "text": "1" + base64.urlsafe_b64encode(b"plain text, not squeezed").decode().rstrip("=")},
        {"what": "DEFLATE that is not JSON", "text": raw_token("this is not json")},
        {"what": "JSON that is not an object", "text": raw_token("[1,2,3]")},
        {"what": "no steps", "text": raw_token('{"n":"Empty","s":[]}')},
        {"what": "steps that all hold no colour", "text": raw_token('{"n":"Hollow","s":[[1000,0,[]],[1000,0,"x"]]}')},
        {"what": "inflates past the limit", "text": raw_token('{"n":"Big","s":[[1000,0,[[0.1,1,1]]]],"pad":"' + "a" * 70_000 + '"}')},
        {"what": "a link to another page of the site", "text": "https://xfreebird.github.io/light-of-huedot/privacy/"},
    ]
    for item in refused:
        try:
            decode(item["text"])
        except Refused:
            continue
        raise SystemExit(f"the reference accepts what it should refuse: {item['what']}")

    found_in_text = [
        {"what": "a web link inside a message", "text": "Look at this: " + WEB_PREFIX + encode(one) + " (made tonight)", "token": encode(one)},
        {"what": "an app link", "text": APP_PREFIX + encode(one), "token": encode(one)},
        {"what": "a bare token with spaces around it", "text": "  " + encode(one) + "\n", "token": encode(one)},
    ]
    return {
        "about": "Test vectors for show links, written by tools/show_link.py. See spec/show-link.md. Compare numbers with a tolerance of 0.0005.",
        "webPrefix": WEB_PREFIX, "appPrefix": APP_PREFIX,
        "limits": {"tokenCharacters": MAX_TOKEN, "jsonBytes": MAX_JSON, "steps": MAX_STEPS, "colours": MAX_COLOURS, "nameCharacters": MAX_NAME, "minMs": MIN_MS, "maxMs": MAX_MS},
        "decode": good, "clean": cleaned, "refuse": refused, "find": found_in_text,
    }


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    if command == "decode":
        print(json.dumps(decode(sys.argv[2]), ensure_ascii=False, indent=2))
        return
    text = json.dumps(vectors(), ensure_ascii=False, indent=1) + "\n"
    if command == "vectors":
        VECTORS.parent.mkdir(exist_ok=True)
        VECTORS.write_text(text, encoding="utf-8")
        print(f"wrote {VECTORS.relative_to(ROOT)}")
    elif command == "check":
        if not VECTORS.exists() or VECTORS.read_text(encoding="utf-8") != text:
            raise SystemExit("spec/show-link-vectors.json is out of date: run python3 tools/show_link.py vectors")
        print("show link vectors are up to date")
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
