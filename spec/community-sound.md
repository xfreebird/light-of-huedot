# The sound of a community show

A show in the community gallery can come with a sound. The audio file is kept in this repository beside the
show and served by the website. Someone who adds the show to their app can have the sound with it: the app
asks, fetches the file from the website, checks it, and from then on it is that show's sound like any other
([`show-sound.md`](show-sound.md)). This is the only time an app asks the website for anything.

## 1. In the repository

- A show file `community/shows/<slug>.json` may have a `sound`:

  ```json
  "sound": {"file": "forest-walk.mp3", "by": "Light of Huedot", "licence": "MIT", "source": "https://…"}
  ```

  | Key | What it is |
  |---|---|
  | `file` | The audio file, in `community/sounds/`. Its name is the show's slug and `.mp3` or `.m4a`. Needed. |
  | `by` | Who made the sound: a name or handle, one line, 40 characters at most. Left out, it is the show's `by`. |
  | `licence` | `MIT` (the licence of this repository, and what it is when left out), `CC0-1.0` or `CC-BY-4.0`. |
  | `source` | An `https://` address where the sound comes from, when it was not made for this show. May be left out. |

- One sound for a show. MP3, or AAC in an M4A file: what every app plays. 5 MiB (5 242 880 bytes) at most.
- A sound comes in by pull request, with its show or for a show that is listed. Whoever sends it says that
  they may publish it under the licence they name, and answers for that.
- `python3 tools/community.py build` copies the sounds to `docs/community/sounds/` and writes, for each
  show that has one, into `docs/community/shows.json`:

  ```json
  "sound": {"file": "forest-walk.mp3", "size": 412345, "sha256": "<64 hex digits>", "by": "…", "licence": "MIT"}
  ```

  with `source` when the show file has one. `check` fails when a show names a file that is not there, a
  file is not what its name says, is too large or belongs to no show, or the published copy differs.

## 2. On the website

- A show's card in the gallery says that it has a sound and whose it is, and has a control to hear it. The
  audio is not loaded until that control is pressed.
- "Add to the app", "Open its page" and "Copy link" carry the sound as section 3 says. The show's own page
  has the same control, and hands the sound on to the app.

## 3. In a link

The token of [`show-link.md`](show-link.md) is unchanged and still holds the show alone. A sound is named
beside it by three parameters:

| Form | Looks like |
|---|---|
| App link | `lightofhuedot://import/<token>?sound=<file>&size=<bytes>&sum=<sha256>` |
| Web link | `https://xfreebird.github.io/light-of-huedot/show/#<token>&sound=<file>&size=<bytes>&sum=<sha256>` |

- `<file>` is at most 64 characters and matches `[a-z0-9]+(-[a-z0-9]+)*\.(mp3|m4a)`.
- `<bytes>` is the size of the file in decimal, from 1 to 5242880.
- `<sum>` is the SHA-256 of the file as 64 hexadecimal digits in lower case.
- The parameters may come in any order, each once. **A link whose sound is incomplete or not as above is a
  link without a sound:** the show in it is read as before. A sound never makes a show unreadable.
- Only the website makes such links. A link an app makes with Share never has a sound in it.
- "Add from a link" in an app finds the parameters in pasted text too, after the token.

`spec/community-sound-vectors.json` holds links and what each must be read as; every app tests against it.
`tools/show_link.py` is the reference.

## 4. What the apps do

- The sheet that shows a show before it is added says that the show comes with a sound and how large it
  is, and offers to add the show with its sound or without it. **Nothing is fetched before that choice.**
- With the sound, the app adds the show and then fetches
  `https://xfreebird.github.io/light-of-huedot/community/sounds/<file>`. That address is fixed in the app;
  nothing but the file's name comes from the link. The fetch uses HTTPS, sends no cookies and nothing about
  the person or the device, follows no redirect to another host, and stops as soon as more than `<bytes>`
  have arrived.
- The file is kept only if it is exactly `<bytes>` long, its SHA-256 is `<sum>`, and the device can play it.
  Then it is the show's sound as if the person had picked it: it is copied into the app's storage under
  the show's id, shown under the name `<file>`, at volume 1.
- If the fetch or a check fails, the show stays, without a sound. Its screen says that the sound could not
  be fetched and offers to try again or to leave it. That offer is kept on the device until one of the two
  is chosen; it is not synced and not backed up.
- A show can be played while its sound is on the way. When the sound arrives it is as if it had just been
  added.
- Fetching a sound has nothing to do with a bridge: it works in demo mode too.
- An Apple TV does not open links and fetches nothing. It has the sounds that iCloud brings
  (`show-sound.md`, section 4).
- Tests never ask the real website: the fetch goes through something a test replaces.

## 5. What it means for privacy

Fetching a sound is a download from GitHub Pages, which, like any web host, sees the address of the device
that asks. The app sends nothing else, and it happens only after the person chose it. The privacy page says
so. The apps collect nothing, as before.
