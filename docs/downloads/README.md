# The Downloads page and its data

`index.html` holds one card for each kind of device, written by hand: the name, what the app needs there and
one line about it. As written, the page says that the app is not in the stores yet. `downloads.js` then reads
`downloads.json` and puts into each card what that file knows: the link to the store, and for Linux the
packages. If the file cannot be read, the page stays as it is written.

**The website leads to the stores only.** Linux has no store, so it is the one card with files; the check
refuses files in any other card.

`python3 tools/site.py check` reads `downloads.json` and fails when it does not have the shape below.

The file is not written by hand:

- `python3 tools/downloads.py store ios watch` gives these cards their store button. Run it when a store has
  published the app; it stops when the store's page does not answer.
- `python3 tools/downloads.py write <version> <build>` lists the Linux packages in `dist/linux/` (their sizes
  and SHA-256), and `notes` prints the text of their GitHub release.

## downloads.json

```json
{
  "version": "1.0.0",
  "date": "2027-01-31",
  "release": "https://github.com/xfreebird/light-of-huedot/releases/tag/v1.0.0",
  "platforms": {
    "ios": {"store": "https://apps.apple.com/app/id0000000000", "files": []},
    "watch": {"store": "https://apps.apple.com/app/id0000000000", "files": []},
    "android": {"store": "soon", "files": []},
    "linux": {"store": "soon", "files": [
      {
        "label": "Debian and Ubuntu, x86-64",
        "what": "Install it with apt install followed by the file.",
        "url": "https://github.com/xfreebird/light-of-huedot/releases/download/v1.0.0-5/lightofhuedot_1.0.0-5_amd64.deb",
        "version": "1.0.0 (5)",
        "architecture": "x86-64",
        "size": 18734112,
        "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
      }
    ]}
  }
}
```

The addresses and numbers above are made up to show the shape.

| Key | What it is |
|---|---|
| `version` | The release of the Linux packages, shown after "Light of Huedot /" at the top. `null` before the first release. |
| `date` | The day of that release, written `2027-01-31`, or `null`. |
| `release` | The page of the release on GitHub, or `null`. The page links to it as "What changed, on GitHub". |
| `platforms` | One entry for each card. The names are `ios`, `mac`, `tv`, `vision`, `watch`, `android`, `windows` and `linux`. A card without an entry stays as it is written. |

An entry of `platforms`:

| Key | What it is |
|---|---|
| `store` | `"soon"` while the app is not in the store, or the `https://` address of its store page, which becomes the card's button. The watch app comes with the iPhone app, so `watch` takes the address of `ios`. The Linux card has no store in the page (`data-store=""`), so its `store` is not read. |
| `files` | The Linux packages, in the order they are shown. Empty for every other card. |

A file:

| Key | What it is |
|---|---|
| `label` | What the file is called on the page: "Windows installer". Needed. |
| `url` | Where it is downloaded from, an `https://` address, a file of the GitHub release. Needed. |
| `what` | One or two sentences: what it is and how it is installed. May be left out. |
| `version` | The version of the file. May be left out. |
| `architecture` | What it runs on: "x64", "ARM64", "arm64, x86-64". May be left out. |
| `size` | Its size in bytes, a whole number. Shown as megabytes. May be left out. |
| `sha256` | Its SHA-256 as 64 hexadecimal digits in lower case. Shown under "SHA-256 of …". May be left out. |

The line "On the way to the stores" at the top of the page goes away once every card with a store has its button.
Only `https://` addresses become links; anything else is ignored. Keys the page does not know are ignored.

## Changing a card

The text of a card, the text of its store button (`data-store`) and its picture are in `index.html`. To give
Linux a store, write the button's text into the `data-store` of its card. A line of a card marked
`data-before-files` is hidden once the card has files.
