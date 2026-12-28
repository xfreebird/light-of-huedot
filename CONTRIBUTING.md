# Contributing

## Share a show

The website has a page of [community shows](https://xfreebird.github.io/light-of-huedot/community/): shows
that people made in the app's editor. Anyone can add one of them to their own app with one click. This is
how a show of yours gets there.

Start in the app: open a show you made, choose Share and copy the link. The link holds the show itself, its
name and, for each step, its length and colours. Nothing about you, your bridge or your lights is in it.

### With the form

Open the form [Share a show](https://github.com/xfreebird/light-of-huedot/issues/new?template=share-a-show.yml)
and paste the link. You can add the name you want to be credited by and one line about the show. The form is
an issue on GitHub, so it needs a GitHub account, and what you write in it is public.

When the show has been looked at, a maintainer adds it and closes the issue.

### With a pull request

A show is one file in `community/shows/`. The script writes it from your link:

```sh
python3 tools/community.py add "<the link>" --by "your name" --about "One line about it."
```

That writes `community/shows/<name-of-the-show>.json` and writes the list the gallery reads,
`docs/community/shows.json`, again. `--by` and `--about` may be left out. Commit both files and open a pull
request.

The file is written to be read and changed by hand:

```json
{
  "name": "Evening walk",
  "by": "your name",
  "about": "Amber into violet.",
  "steps": [
    {
      "seconds": 4,
      "fade": 2,
      "colours": [
        {"hue": 30, "saturation": 75, "brightness": 90}
      ]
    }
  ]
}
```

`hue` is in degrees round the colour wheel, `saturation` and `brightness` are in per cent. A step lasts
`seconds`, and the lights glide to its colours for the first `fade` of them. One colour goes to every light;
several repeat along the lights. After a change by hand, run

```sh
python3 tools/community.py build
python3 tools/community.py check
```

`check` fails when a file is not a show the apps take as it stands, when two files hold the same show, or
when the list is out of date. The same check runs on a pull request. `python3 tools/community.py --help`
describes the file in full.

### A sound for a show

A show can come with a sound: an audio file that plays, in a loop, for as long as the show plays. The show's
card in the gallery says whose sound it is and has a button to hear it, and the app asks whoever adds the
show whether they want the sound with it ([spec/community-sound.md](spec/community-sound.md)).

A sound comes by pull request only, with its show or for a show that is already listed. The form is for
shows without one.

1. Put the audio file in `community/sounds/`, named after the show's file: the sound of
   `community/shows/evening-walk.json` is `community/sounds/evening-walk.mp3` or `evening-walk.m4a`.
2. Name it in the show's file, after `"about"`:

   ```json
   "sound": {"file": "evening-walk.mp3", "by": "your name", "licence": "CC0-1.0"},
   ```

   | Key | What it is |
   |---|---|
   | `file` | The name of the audio file. Needed. |
   | `by` | Who made the sound: a name or handle, one line, at most 40 characters. Left out, it is the show's `by`. |
   | `licence` | `MIT`, `CC0-1.0` or `CC-BY-4.0`. Left out, it is `MIT`, the licence of this repository. |
   | `source` | An `https://` address where the sound comes from, when it was not made for this show. May be left out. |

3. Run `python3 tools/community.py build` and then `python3 tools/community.py check`. `build` copies the
   sound to `docs/community/sounds/`, where the website serves it from, and writes its size and its SHA-256
   into the list. Commit all four: the show's file, the sound, its copy and `docs/community/shows.json`.

The limits:

- One sound for a show.
- An MP3, or AAC in an M4A file. These are what every app plays.
- 5 MiB (5 242 880 bytes) at most. Smaller is better: the app downloads the file when someone adds the show
  with its sound.
- It plays in a loop, so it is worth making its end lead into its beginning.

`check` fails when a show names a file that is not there, when a file is not the kind its name says, is too
large or belongs to no show, or when the copy the website serves differs from the file.

The sounds of the twelve starter shows are made by `python3 tools/starter_sounds.py community`, which is the
record of how each was made. A sound of yours needs no such record.

To see the show in the gallery before you send it:

```sh
cd docs && python3 -m http.server 8000 --bind 127.0.0.1
```

and open `http://127.0.0.1:8000/community/`.

### What is looked at

A person reads every show before it is listed.

- **The limits of a link.** At most 24 steps, at most 6 colours in a step, steps of 0.3 to 60 seconds, a
  name of at most 30 characters. These are the limits the apps apply to any link
  ([spec/show-link.md](spec/show-link.md)); `check` applies the same ones.
- **Names.** The name of a show, its credit and its line of text do not name a real product, brand or
  person. A credit is the name or handle of whoever made the show, or is left out.
- **Nothing offensive** in the name, the credit or the line of text.
- **Flashing.** A show that changes colour abruptly, with a step shorter than a second and a fade shorter
  than 0.15 seconds, is listed with a warning, and its preview does not start by itself. The gallery works
  that out from the steps.
- **One of each.** A show that is already listed, or that differs from a listed one only in its name, is not
  added again.
- **Sounds.** A person listens to a sound before it is listed, and reads its credit as a show's credit is
  read. Whether it may be published under the licence it names is for whoever sends it to know: see below.

A maintainer may shorten the line of text or ask for another name.

### What you agree to

By sending a show in, with the form or with a pull request, you say that you made it and you agree that it is
published in this repository and on the website, for anyone to add to their app, change and share, under the
MIT licence of this repository ([`LICENSE`](LICENSE)).

By sending a sound in, you say that you may publish it under the licence you name for it: that you made it
yourself, or that whoever made it allows it. You answer for that yourself; nobody here checks it for you.
You agree that it is published in this repository and on the website under that licence, with the credit you
give, and that the apps download it from the website for anyone who adds the show with its sound.

### For maintainers: adding a show from the form

```sh
python3 tools/community.py add "<the link from the issue>" --by "<the credit>" --about "<the line>"
```

Look at the show in the gallery as described above, commit `community/shows/<name>.json` together with
`docs/community/shows.json`, and close the issue. To take a show out, delete its file, and its sound in
`community/sounds/` if it has one, and run `python3 tools/community.py build`.

A show with a sound arrives as a pull request. Listen to the sound on the show's card, see that the check
passed, and merge. To take only a sound out, delete its file and the `"sound"` line of its show, and run
`python3 tools/community.py build`.

## The website

The website is the `docs/` folder: plain pages, one style sheet and a few scripts, served by GitHub Pages as
they are. It loads nothing from other sites, and `python3 tools/site.py check` fails if a page would. After
changing a page, run

```sh
python3 tools/site.py build
python3 tools/site.py check
```

`build` writes the parts every page shares (the head, the bar at the top and the foot) into each page.
`python3 tools/site.py --help` says more.

## Problems and ideas

Open an [issue](https://github.com/xfreebird/light-of-huedot/issues). For a problem with the app, say which
device and system you use and what the app said.
