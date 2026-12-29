#!/usr/bin/env python3
"""The reference for show links (spec/show-link.md) and for the sound a link may name beside its show
(spec/community-sound.md): encode a show, decode a link, read a link's sound, write the shared test vectors.

    python3 tools/show_link.py vectors        write spec/show-link-vectors.json and spec/community-sound-vectors.json
    python3 tools/show_link.py check          fail if one of those files is out of date
    python3 tools/show_link.py decode <link>  print the show a link, an app link or a bare token holds
    python3 tools/show_link.py sound <link>   print the sound a link names beside its show, or null

The apps do not run this; their own tests read the vectors it writes.
"""

import base64
import hashlib
import json
import re
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VECTORS = ROOT / "spec/show-link-vectors.json"
SOUND_VECTORS = ROOT / "spec/community-sound-vectors.json"

WEB_PREFIX = "https://xfreebird.github.io/light-of-huedot/show/#"
APP_PREFIX = "lightofhuedot://import/"
MAX_TOKEN = 16_384        # characters
MAX_JSON = 65_536         # bytes after inflating
MAX_STEPS, MAX_COLOURS, MAX_NAME = 24, 6, 30
MIN_MS, MAX_MS = 300, 60_000
TOKEN = re.compile(r"1[A-Za-z0-9_-]{8,}")

# The sound of a community show (spec/community-sound.md, section 3). The apps fetch a sound from SOUNDS_AT and
# from nowhere else; a link gives only the file's name, its size and its SHA-256.
SOUNDS_AT = "https://xfreebird.github.io/light-of-huedot/community/sounds/"
MAX_SOUND_NAME = 64               # characters
MAX_SOUND_BYTES = 5 * 1024 * 1024
SOUND_NAME = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*\.(mp3|m4a)")
SOUND_SIZE = re.compile(r"[1-9][0-9]{0,6}")
SOUND_SUM = re.compile(r"[0-9a-f]{64}")
PARAMETERS = re.compile(r"[a-z0-9.=&-]*")
# Each way a link starts, and the character that opens the sound's parameters straight after its token.
FORMS = ((WEB_PREFIX, "&"), (APP_PREFIX, "?"), ("/show/#", "&"), ("import/", "?"))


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


def link_in(text):
    """What a text holds: the token, the character that would open a sound's parameters after it (None for a
    bare token, which has none), and the text that follows the token."""
    text = text.strip()
    for prefix, opener in FORMS:
        at = text.find(prefix)
        if at >= 0:
            found = TOKEN.match(text, at + len(prefix))
            if found:
                return found.group(0), opener, text[found.end():]
    if TOKEN.fullmatch(text):
        return text, None, ""
    raise Refused("no token")


def token_of(text):
    """The token inside a web link, an app link, or a bare token, with anything around it ignored."""
    return link_in(text)[0]


def checked_sound(file, size, digest):
    """A sound from the three values as a link writes them, or None when one is missing or not as the contract says."""
    if not (isinstance(file, str) and len(file) <= MAX_SOUND_NAME and SOUND_NAME.fullmatch(file)):
        return None
    if not (isinstance(size, str) and SOUND_SIZE.fullmatch(size) and int(size) <= MAX_SOUND_BYTES):
        return None
    if not (isinstance(digest, str) and SOUND_SUM.fullmatch(digest)):
        return None
    return {"file": file, "size": int(size), "sum": digest}


def sound_of(text):
    """The sound a link names beside its show, {"file", "size", "sum"}, or None. It never refuses: a link whose
    sound is incomplete or badly written is a link without a sound, and its show is read as before.

    The parameters open straight after the token, with "&" in a web link and "?" in an app link. They are the
    characters from there up to the first that is not a small letter, a digit, ".", "-", "=" or "&", without the
    full stops at their end (a sentence may end after a link). Nothing is decoded: "%2D" is not a hyphen."""
    try:
        _, opener, rest = link_in(text)
    except Refused:
        return None
    if opener is None or not rest.startswith(opener):
        return None
    given = {}
    for piece in PARAMETERS.match(rest, 1).group(0).rstrip(".").split("&"):
        name, _, value = piece.partition("=")
        if name in ("sound", "size", "sum"):          # any other name is passed over
            if name in given:
                return None                           # each once
            given[name] = value
    return checked_sound(given.get("sound"), given.get("size"), given.get("sum"))


def sound_parameters(sound):
    return f"sound={sound['file']}&size={sound['size']}&sum={sound['sum']}"


def web_link(token, sound=None):
    """The link of a show's page, as the website writes it for a show that has a sound."""
    return WEB_PREFIX + token + ("&" + sound_parameters(sound) if sound else "")


def app_link(token, sound=None):
    return APP_PREFIX + token + ("?" + sound_parameters(sound) if sound else "")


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


def sound_vectors():
    """Links that name a sound beside their show, and what each must be read as. What is expected is written
    down here case by case, and the reference is held to it: writing the file fails if the two disagree."""
    show = {"name": "Forest walk", "steps": [
        {"durationMs": 7000, "fadeMs": 5000, "colors": [{"h": 0.333, "s": 0.75, "b": 0.62}, {"h": 0.264, "s": 0.7, "b": 0.45}]},
        {"durationMs": 7000, "fadeMs": 5000, "colors": [{"h": 0.189, "s": 0.62, "b": 0.88}]}]}
    token = encode(show)
    name, size, digest = "forest-walk.mp3", 412345, hashlib.sha256(b"forest-walk.mp3").hexdigest()
    sound = {"file": name, "size": size, "sum": digest}
    letter = next(at for at, character in enumerate(digest) if character in "abcdef")
    longest = "a" * (MAX_SOUND_NAME - 4) + ".mp3"

    def parameters(file=name, bytes_=size, sum_=digest):
        return f"sound={file}&size={bytes_}&sum={sum_}"

    def named(file):
        return {"file": file, "size": size, "sum": digest}

    def sized(bytes_):
        return {"file": name, "size": bytes_, "sum": digest}

    # What follows the character that opens the parameters, and the sound it must be read as.
    written = [
        ("the three parameters as the website writes them", parameters(), sound),
        ("another order", f"sum={digest}&sound={name}&size={size}", sound),
        ("yet another order", f"size={size}&sum={digest}&sound={name}", sound),
        ("an M4A file", parameters(file="forest-walk.m4a"), named("forest-walk.m4a")),
        ("a name of one character", parameters(file="a.mp3"), named("a.mp3")),
        ("a name with digits and hyphens", parameters(file="2-am-rain-v2.mp3"), named("2-am-rain-v2.mp3")),
        (f"a name of {MAX_SOUND_NAME} characters, the longest", parameters(file=longest), named(longest)),
        ("the smallest size", parameters(bytes_=1), sized(1)),
        ("the largest size", parameters(bytes_=MAX_SOUND_BYTES), sized(MAX_SOUND_BYTES)),
        ("a parameter this reader does not know is passed over", parameters() + "&later=1", sound),
        ("an unknown parameter first", "v=2&" + parameters(), sound),
        ("an empty piece between two & is passed over", f"sound={name}&&size={size}&sum={digest}", sound),
        ("a piece without = is passed over", f"sound={name}&loop&size={size}&sum={digest}", sound),
        ("an & at the end", parameters() + "&", sound),

        ("nothing after the character that opens the parameters", "", None),
        ("no name", f"size={size}&sum={digest}", None),
        ("no size", f"sound={name}&sum={digest}", None),
        ("no sum", f"sound={name}&size={size}", None),
        ("the name alone", f"sound={name}", None),
        ("the name twice, the same both times", f"sound={name}&" + parameters(), None),
        ("the name twice, two names", parameters() + "&sound=other.mp3", None),
        ("the size twice", parameters() + f"&size={size}", None),
        ("the sum twice", f"sum={digest}&" + parameters(), None),
        ("a name without a value", f"sound=&size={size}&sum={digest}", None),
        ("a name without =", f"sound&size={size}&sum={digest}", None),
        ("the names of the parameters in capitals", f"Sound={name}&Size={size}&Sum={digest}", None),
        ("the name of one parameter in capitals", f"sound={name}&SIZE={size}&sum={digest}", None),
        ("; where & belongs", f"sound={name};size={size};sum={digest}", None),
        ("&amp; where & belongs, as in the source of a page", f"sound={name}&amp;size={size}&amp;sum={digest}", None),
        ("%26 and %3D where & and = belong", f"sound%3D{name}%26size%3D{size}%26sum%3D{digest}", None),
        ("a second ? among the parameters", f"sound={name}&size={size}?sum={digest}", None),

        ("a capital in the name", parameters(file="Forest-walk.mp3"), None),
        ("the name in capitals", parameters(file="FOREST-WALK.MP3"), None),
        ("the ending in capitals", parameters(file="forest-walk.MP3"), None),
        ("a second dot in the name", parameters(file="forest.walk.mp3"), None),
        ("a dot before the name", parameters(file=".forest-walk.mp3"), None),
        ("a folder before the name", parameters(file="sounds/forest-walk.mp3"), None),
        ("the folder above", parameters(file="../forest-walk.mp3"), None),
        ("the folder above, written %2E%2E%2F", parameters(file="%2E%2E%2Fforest-walk.mp3"), None),
        ("two dots and nothing else", parameters(file=".."), None),
        ("a backslash in the name", parameters(file="sounds\\forest-walk.mp3"), None),
        ("a whole address for a name", parameters(file=SOUNDS_AT + name), None),
        ("a hyphen first", parameters(file="-forest-walk.mp3"), None),
        ("a hyphen last", parameters(file="forest-walk-.mp3"), None),
        ("two hyphens together", parameters(file="forest--walk.mp3"), None),
        ("an underscore", parameters(file="forest_walk.mp3"), None),
        ("a space, written %20", parameters(file="forest%20walk.mp3"), None),
        ("a space, written +", parameters(file="forest+walk.mp3"), None),
        ("a hyphen written %2D is not a hyphen", parameters(file="forest%2Dwalk.mp3"), None),
        ("a letter outside a to z", parameters(file="forêt.mp3"), None),
        ("no ending", parameters(file="forest-walk"), None),
        ("an ending and no name", parameters(file=".mp3"), None),
        ("a WAV file", parameters(file="forest-walk.wav"), None),
        ("an OGG file", parameters(file="forest-walk.ogg"), None),
        ("an MP4 file", parameters(file="forest-walk.mp4"), None),
        ("an ending that only starts as mp3", parameters(file="forest-walk.mp3x"), None),
        ("two endings", parameters(file="forest-walk.mp3.m4a"), None),
        (f"a name of {MAX_SOUND_NAME + 1} characters", parameters(file="a" + longest), None),

        ("size 0", parameters(bytes_="0"), None),
        ("one byte too large", parameters(bytes_=MAX_SOUND_BYTES + 1), None),
        ("eight digits", parameters(bytes_="10000000"), None),
        ("more digits than a number holds", parameters(bytes_="9" * 30), None),
        ("a zero before the size", parameters(bytes_="0412345"), None),
        ("a size with a minus", parameters(bytes_="-412345"), None),
        ("a size with a plus", parameters(bytes_="+412345"), None),
        ("a size with a decimal point", parameters(bytes_="412345.0"), None),
        ("a size with a comma", parameters(bytes_="412,345"), None),
        ("a size with an exponent", parameters(bytes_="4e5"), None),
        ("a size in hexadecimal", parameters(bytes_="0x64ab9"), None),
        ("a size in hexadecimal digits alone", parameters(bytes_="64ab9"), None),
        ("a size in digits that are not 0 to 9", parameters(bytes_="٤١٢٣٤٥"), None),
        ("a size in words", parameters(bytes_="large"), None),
        ("a size with its unit", parameters(bytes_="412345b"), None),
        ("no value for the size", parameters(bytes_=""), None),

        ("a sum of 63 digits", parameters(sum_=digest[:-1]), None),
        ("a sum of 65 digits", parameters(sum_=digest + "0"), None),
        ("a sum in capitals", parameters(sum_=digest.upper()), None),
        ("one capital in the sum", parameters(sum_=digest[:letter] + digest[letter].upper() + digest[letter + 1:]), None),
        ("a letter after f in the sum", parameters(sum_="g" + digest[1:]), None),
        ("a sum that starts with 0x", parameters(sum_="0x" + digest), None),
        ("a sum with hyphens in it", parameters(sum_="-".join(digest[at:at + 8] for at in range(0, 64, 8))), None),
        ("a sum written in base64", parameters(sum_=base64.b64encode(bytes.fromhex(digest)).decode("ascii")), None),
        ("an MD5 sum", parameters(sum_=hashlib.md5(b"forest-walk.mp3").hexdigest()), None),
        ("no value for the sum", parameters(sum_=""), None),
    ]

    read = []

    def case(what, form, text, expected):
        if token_of(text) != token or decode(text) != decode(token):
            raise SystemExit(f"the reference does not find the show in: {what}")
        if sound_of(text) != expected:
            raise SystemExit(f"the reference reads {sound_of(text)} where {expected} is expected: {what}")
        read.append({"what": what, "form": form, "text": text, "sound": expected})

    for what, after, expected in written:
        case(what, "web", WEB_PREFIX + token + "&" + after, expected)
        case(what, "app", APP_PREFIX + token + "?" + after, expected)

    web, app = web_link(token, sound), app_link(token, sound)
    for what, form, text, expected in [
        ("a web link as the apps share it, without parameters", "web", WEB_PREFIX + token, None),
        ("an app link without parameters", "app", APP_PREFIX + token, None),
        ("? where a web link has &", "web", WEB_PREFIX + token + "?" + parameters(), None),
        ("& where an app link has ?", "app", APP_PREFIX + token + "&" + parameters(), None),
        ("/ between the token and the parameters", "web", WEB_PREFIX + token + "/&" + parameters(), None),
        ("/ between the token and the parameters", "app", APP_PREFIX + token + "/?" + parameters(), None),
        ("# between the token and the parameters", "app", APP_PREFIX + token + "#" + parameters(), None),

        ("a web link inside a message", "text", "Look at this: " + web + " (made tonight)", sound),
        ("an app link inside a message", "text", "Open " + app + " on your phone", sound),
        ("spaces and a new line around the link", "text", "  " + web + " \n", sound),
        ("a full stop ends the sentence after the link", "text", "Try this show: " + web + ".", sound),
        ("three full stops after the link", "text", web + "...", sound),
        ("a full stop and a new sentence", "text", web + ". It has a sound.", sound),
        ("the link in brackets", "text", "(" + web + ")", sound),
        ("the link in quotation marks", "text", "“" + web + "”", sound),
        ("a comma after the link", "text", app + ", for the app", sound),
        ("a new line after the link", "text", web + "\nSee you", sound),
        ("a capital straight after the link ends the parameters", "text", web + "Thanks", sound),
        ("small letters straight after the link are taken for the last value", "text", web + "thanks", None),
        ("a full stop and small letters straight after the link", "text", web + ".thanks", None),
        ("a space between the token and the parameters", "text", WEB_PREFIX + token + " &" + parameters(), None),
        ("the parameters on the next line", "text", APP_PREFIX + token + "\n?" + parameters(), None),
        ("a web link without the site's name", "text", "/show/#" + token + "&" + parameters(), sound),
        ("an app link without its scheme", "text", "import/" + token + "?" + parameters(), sound),
        ("a web link with a sound, then an app link without one: the web link is the one that is read", "text",
         web + " " + APP_PREFIX + token, sound),
        ("an app link with a sound, then a web link without one: the web link is the one that is read", "text",
         app + " " + WEB_PREFIX + token, None),
        ("a bare token has no sound", "text", "  " + token + "\n", None),
    ]:
        case(what, form, text, expected)

    refused = [
        {"what": "a bare token with & and parameters after it is not a token", "text": token + "&" + parameters()},
        {"what": "a bare token with ? and parameters after it is not a token", "text": token + "?" + parameters()},
        {"what": "parameters and no token", "text": WEB_PREFIX + "&" + parameters()},
        {"what": "a sound's address is not a link to a show", "text": SOUNDS_AT + name},
    ]
    for item in refused:
        try:
            decode(item["text"])
        except Refused:
            if sound_of(item["text"]) is None:
                continue
        raise SystemExit(f"the reference accepts what it should refuse: {item['what']}")

    made = [
        {"what": "a show with a sound", "token": token, "sound": sound, "web": web, "app": app},
        {"what": "a show without one, as before", "token": token, "sound": None, "web": web_link(token), "app": app_link(token)},
    ]
    return {
        "about": "Test vectors for the sound a link names beside its show, written by tools/show_link.py. See "
                 "spec/community-sound.md, section 3. Every text in \"read\" holds \"token\": a reader finds that token "
                 "in it and reads \"show\" from it (numbers within 0.0005), whatever comes after the token. \"sound\" in "
                 "a case is what must be read beside the show: the file's name, its size in bytes and its SHA-256, or "
                 "null for a link without a sound. \"refuse\" holds texts that are no link at all, with or without a "
                 "sound. \"make\" holds the links the website writes; the apps never write a sound into a link.",
        "reading": [
            "Find the token as spec/show-link.md says. A sound never changes which token is found or what show it holds.",
            "The parameters open straight after the token: with & when the token was found after /show/# (a web "
            "link), with ? when it was found after import/ (an app link). Any other character there, or the end of "
            "the text, is a link without a sound. A bare token has no parameters.",
            "The parameters are the characters after that & or ?, up to the first one that is not a small letter a "
            "to z, a digit 0 to 9, a full stop, a hyphen, = or &. Full stops at their end are then dropped, so that a "
            "sentence may end after a link.",
            "They are split at every &, and each piece at its first = into a name and a value. A piece whose name "
            "is not sound, size or sum is passed over. One of those three names twice is a link without a sound.",
            "sound is at most 64 characters and matches [a-z0-9]+(-[a-z0-9]+)*\\.(mp3|m4a) as a whole. size "
            "matches [1-9][0-9]{0,6} as a whole and is at most 5242880. sum matches [0-9a-f]{64} as a whole. All "
            "three must be there and as written here; otherwise it is a link without a sound.",
            "Nothing is decoded and nothing is trimmed: %2D is three characters and not a hyphen, and a capital is "
            "not a small letter.",
            "The file is fetched from \"soundsAt\" followed by the name, and from nowhere else.",
        ],
        "webPrefix": WEB_PREFIX, "appPrefix": APP_PREFIX, "soundsAt": SOUNDS_AT,
        "limits": {"nameCharacters": MAX_SOUND_NAME, "bytes": MAX_SOUND_BYTES, "sumCharacters": 64},
        "token": token, "show": decode(token),
        "make": made, "read": read, "refuse": refused,
    }


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    if command == "decode":
        print(json.dumps(decode(sys.argv[2]), ensure_ascii=False, indent=2))
        return
    if command == "sound":
        print(json.dumps(sound_of(sys.argv[2]), ensure_ascii=False, indent=2))
        return
    files = [(VECTORS, vectors()), (SOUND_VECTORS, sound_vectors())]
    texts = [(path, json.dumps(content, ensure_ascii=False, indent=1) + "\n") for path, content in files]
    if command == "vectors":
        for path, text in texts:
            path.parent.mkdir(exist_ok=True)
            path.write_text(text, encoding="utf-8")
            print(f"wrote {path.relative_to(ROOT)}")
    elif command == "check":
        for path, text in texts:
            if not path.exists() or path.read_text(encoding="utf-8") != text:
                raise SystemExit(f"{path.relative_to(ROOT)} is out of date: run python3 tools/show_link.py vectors")
        print("the vectors for show links and for their sounds are up to date")
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
