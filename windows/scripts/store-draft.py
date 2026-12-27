#!/usr/bin/env python3
"""Stages the Microsoft Store submission of Light of Huedot: the listing, the pictures and the package.

It never sends anything for certification: there is no "commit" call in this file.

    store-draft.py state
    store-draft.py fill --package dist/LightOfHuedot-1.0.0.0.msixupload [--new-draft]

Reads MSSTORE_TENANT_ID, MSSTORE_CLIENT_ID, MSSTORE_CLIENT_SECRET and MSSTORE_PRODUCT_ID from the
environment. The texts come from windows/store/listing/<language>/ and the pictures from
windows/store/screenshots/.

What to expect: the Store keeps what this tool sends beside the draft, and Partner Center does not
show it. The package and the pictures are only read when the submission is committed, and committing
is the request for certification. So for the first version the draft is filled in Partner Center by
hand (the age rating is a questionnaire there in any case), and this tool is for the versions after it,
together with a commit step that a person starts.

A draft that was started in Partner Center has no address to upload files to. `--new-draft` deletes
that draft and starts one through the interface this tool uses; without it the tool stops and says so.
"""
import argparse
import http.client
import json
import os
import pathlib
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
LISTING = ROOT / "store" / "listing"
PICTURES = ROOT / "store" / "screenshots"
SITE = "https://xfreebird.github.io/light-of-huedot"
BASE = "https://manage.devcenter.microsoft.com/v1.0/my"
CATEGORY = "Lifestyle"


def env(name):
    value = os.environ.get(name, "").strip()
    if not value:
        sys.exit(f"{name} is not set")
    return value


def token():
    body = urllib.parse.urlencode({
        "grant_type": "client_credentials",
        "client_id": env("MSSTORE_CLIENT_ID"),
        "client_secret": env("MSSTORE_CLIENT_SECRET"),
        "resource": "https://manage.devcenter.microsoft.com",
    }).encode()
    url = f"https://login.microsoftonline.com/{env('MSSTORE_TENANT_ID')}/oauth2/token"
    with urllib.request.urlopen(urllib.request.Request(url, data=body)) as answer:
        return json.load(answer)["access_token"]


def call(method, path, bearer, payload=None):
    data = None if payload is None else json.dumps(payload).encode()
    request = urllib.request.Request(BASE + path, data=data, method=method, headers={
        "Authorization": "Bearer " + bearer,
        "Content-Type": "application/json; charset=utf-8",
    })
    try:
        with urllib.request.urlopen(request) as answer:
            raw = answer.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        sys.exit(f"{method} {path}: HTTP {error.code} {error.read().decode('utf-8', 'replace')[:1200]}")


def text(folder, name):
    return (folder / name).read_text(encoding="utf-8").strip()


def lines(folder, name):
    return [line.strip() for line in text(folder, name).splitlines() if line.strip()]


def listing(folder, pictures):
    return {
        "title": "Light of Huedot",
        "description": text(folder, "description.txt"),
        "shortDescription": text(folder, "short_description.txt"),
        "features": lines(folder, "features.txt"),
        "keywords": lines(folder, "keywords.txt"),
        "releaseNotes": text(folder, "release_notes.txt") if (folder / "release_notes.txt").is_file() else "",
        "privacyPolicy": f"{SITE}/privacy/",
        "supportContact": f"{SITE}/support/",
        "websiteUrl": f"{SITE}/",
        "images": [{"fileName": f"screenshots/{p.name}", "fileStatus": "PendingUpload",
                    "imageType": "Screenshot"} for p in pictures],
    }


def describe(app, draft):
    print("app:", app.get("primaryName"), "| has a published version:",
          app.get("lastPublishedApplicationSubmission") is not None)
    if not draft:
        print("no draft")
        return
    print("draft status:", draft.get("status"), "| category:", draft.get("applicationCategory"),
          "| visibility:", draft.get("visibility"), "| price:", draft.get("pricing", {}).get("priceId"),
          "| can take files:", bool(draft.get("fileUploadUrl")))
    for package in draft.get("applicationPackages", []):
        print("package:", package.get("fileName"), package.get("fileStatus"), package.get("version"),
              package.get("architecture"))
    for language, entry in draft.get("listings", {}).items():
        base = entry.get("baseListing", {})
        print(f"listing {language}: title {base.get('title')!r}, description {len(base.get('description') or '')} "
              f"characters, {len(base.get('images', []))} pictures "
              f"({', '.join(sorted({i.get('fileStatus', '?') for i in base.get('images', [])})) or 'none'})")
    for kind in ("errors", "warnings"):
        for item in (draft.get("statusDetails") or {}).get(kind, []):
            print(f"{kind[:-1]}: {item.get('code')}: {item.get('details')}")


def upload(address, archive):
    parts = urllib.parse.urlsplit(address)
    size = archive.stat().st_size
    connection = http.client.HTTPSConnection(parts.netloc, timeout=900)
    with archive.open("rb") as body:
        connection.request("PUT", parts.path + "?" + parts.query, body=body, headers={
            "x-ms-blob-type": "BlockBlob", "Content-Length": str(size), "Content-Type": "application/zip"})
        answer = connection.getresponse()
        detail = answer.read().decode("utf-8", "replace")[:600]
    if answer.status not in (200, 201):
        sys.exit(f"the upload was refused: HTTP {answer.status} {detail}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("command", choices=["state", "fill"])
    parser.add_argument("--package", type=pathlib.Path, help="the .msixupload file to put into the draft")
    parser.add_argument("--new-draft", action="store_true",
                        help="replace a draft that cannot take files with a new one")
    arguments = parser.parse_args()

    product = env("MSSTORE_PRODUCT_ID")
    bearer = token()
    app = call("GET", f"/applications/{product}", bearer)
    pending = app.get("pendingApplicationSubmission")
    draft = call("GET", f"/applications/{product}/submissions/{pending['id']}", bearer) if pending else None

    if arguments.command == "state":
        describe(app, draft)
        return

    if not arguments.package or not arguments.package.is_file():
        sys.exit("fill needs --package <file.msixupload>")
    languages = sorted(p for p in LISTING.iterdir() if p.is_dir())
    pictures = sorted(PICTURES.glob("*.png"))
    if not languages or not pictures:
        sys.exit("no listing texts or no pictures in windows/store")

    if draft and not draft.get("fileUploadUrl"):
        if not arguments.new_draft:
            sys.exit("the draft was started in Partner Center and cannot take files; run again with --new-draft")
        call("DELETE", f"/applications/{product}/submissions/{draft['id']}", bearer)
        draft = None
    if not draft:
        draft = call("POST", f"/applications/{product}/submissions", bearer)

    address = draft.pop("fileUploadUrl")
    draft["applicationCategory"] = CATEGORY
    draft["pricing"] = dict(draft.get("pricing") or {}, priceId="Free")
    draft["visibility"] = "Public"
    # Nothing goes public by itself: after certification a person presses "Publish now".
    draft["targetPublishMode"] = "Manual"
    # The Store refuses a draft unless every device family is named here.
    families = draft.get("allowTargetFutureDeviceFamilies") or {}
    draft["allowTargetFutureDeviceFamilies"] = {
        family: bool(families.get(family, False)) for family in ("Desktop", "Mobile", "Xbox", "Holographic")}
    draft["notesForCertification"] = text(languages[0], "certification_notes.txt")
    draft["listings"] = {folder.name: {"baseListing": listing(folder, pictures), "platformOverrides": {}}
                         for folder in languages}
    draft["applicationPackages"] = [{"fileName": arguments.package.name, "fileStatus": "PendingUpload",
                                     "minimumDirectXVersion": "None", "minimumSystemRam": "None"}]
    draft = call("PUT", f"/applications/{product}/submissions/{draft['id']}", bearer, draft)

    with tempfile.TemporaryDirectory() as folder:
        archive = pathlib.Path(folder) / "draft.zip"
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_STORED) as bundle:
            bundle.write(arguments.package, arguments.package.name)
            for picture in pictures:
                bundle.write(picture, f"screenshots/{picture.name}")
        print(f"sending {archive.stat().st_size / 1e6:.0f} MB")
        upload(address, archive)

    describe(app, call("GET", f"/applications/{product}/submissions/{draft['id']}", bearer))
    print("staged; NOT sent for certification")


if __name__ == "__main__":
    main()
