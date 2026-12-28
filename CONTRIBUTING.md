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

A maintainer may shorten the line of text or ask for another name.

### What you agree to

By sending a show in, with the form or with a pull request, you say that you made it and you agree that it is
published in this repository and on the website, for anyone to add to their app, change and share, under the
MIT licence of this repository ([`LICENSE`](LICENSE)).

### For maintainers: adding a show from the form

```sh
python3 tools/community.py add "<the link from the issue>" --by "<the credit>" --about "<the line>"
```

Look at the show in the gallery as described above, commit `community/shows/<name>.json` together with
`docs/community/shows.json`, and close the issue. To take a show out, delete its file and run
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
