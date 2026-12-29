# Light of Huedot for Linux

The Linux app of Light of Huedot: Swift, with GTK 4 and libadwaita called through their C API. It needs
GTK 4.14 and libadwaita 1.5 or later (Ubuntu 24.04, Fedora 40 and what came after), on x86-64 and ARM64.

It has the screens of the Windows app: Connect and pairing, Home with the shows' pictures, a show for every
place and what plays where, places on several bridges, a show with its stage and its sound, the editor for
shows of your own, shows shared as links and added from a link, demo mode, the settings, and the light and the
dark appearance. The engine is not a port: it is the iOS app's own Swift code, so a show plays here exactly as
it does there.

## Project map

```
linux/
  Package.swift                   one Swift package, no packages from elsewhere
  Sources/
    LightOfDot/                   the app, as a library (it has the iOS app's module name, so the shared
                                  tests import it as they are)
      Shared/                     links into ../ios/LightOfDot: the show engine and its patterns, the
                                  seventeen shows, the editor's shows, show links, the Hue API client, the
                                  queue that keeps to the bridge's rate limit, the sound analysis, the
                                  bridges, their places and what plays there, the shows' sounds, the bridge's own scenes,
                                  AppModel, Storage, the intro's motion, the outlines of the show pictures
      Linux/                      what Linux does itself, under the names the shared code asks for:
        Network.swift, HueTransport.swift   HTTPS with libsoup 3, pinned to the bridge's certificate
        Mdns.swift, HueDiscovery.swift      finding a bridge: mDNS, the cloud lookup, a typed address
        KeychainStore.swift                 each bridge's key in the Secret Service (libsecret)
        FileDefaults.swift                  settings and shows as two JSON files (see below)
        SoundListener.swift                 the microphone, through PulseAudio or PipeWire
        ShowSoundPlayer.swift               the sound of a show: SoundSource.swift decodes and turns the
                                            loop, SoundMixer.swift fades, MP3Turn.swift reads where an MP3
                                            begins and ends
        InstalledFiles.swift                where the built-in sounds are
        WebSoundFetcher.swift, SoundSum.swift   the sound of a community show, and its checksum
        SleepWatch.swift                    the computer's going to sleep, from systemd's logind
        Deflate.swift                       zlib, where Apple's systems have the Compression framework
        MainLoop.swift                      Swift's main actor inside GLib's loop
        L10n+Lookup.swift                   the texts in the desktop's language
      Generated/L10n.swift        the texts, written by tools/strings.py
      UI/                         the window and its screens; Painters.swift and IntroView.swift draw the
                                  dots, the show pictures and the intro with Cairo
    lightofhuedot/main.swift      the program: it only starts the app
    CAdwaita/, CSoup/, CLibSecret/, CPulse/, CGStreamer/, CZlib/     the C libraries, as Swift sees them
    CHuedot/                      a small GTK widget class (a height that follows the width) and the calls to
                                  logind, in C
    CHuedotSound/                 GStreamer's decoder and sound output, in C
    Accelerate/                   the six sums the shared sound analysis asks Apple's Accelerate for
  Tests/LightOfDotTests/
    Shared/                       links into ../ios/LightOfDotTests: the engine's tests as they are
    *.swift                       tests of the Linux pieces
  data/                           the desktop file, the AppStream metainfo, the icons
  packaging/                      install.sh (one layout for every package), debian/, rpm/
  flatpak/                        the Flatpak manifest
  scripts/make-icons.py           writes data/icons from the app icon
  screenshots/                    pictures of the app
```

Nothing under `ios/` was moved for this. A few shared files have a short `#if` where Apple's systems and
Linux differ (the Compression framework, SwiftUI, iCloud); `git grep -n 'os(Linux)\|canImport(' ios/`
finds them.

## Build, test, run

A Swift 6 toolchain ([swift.org](https://www.swift.org/install/linux/)) and the libraries' development
packages:

```sh
# Fedora
sudo dnf install libadwaita-devel libsoup3-devel libsecret-devel pulseaudio-libs-devel zlib-devel \
  gstreamer1-devel gstreamer1-plugins-base-devel gstreamer1-plugins-good
# Ubuntu, Debian
sudo apt install libadwaita-1-dev libsoup-3.0-dev libsecret-1-dev libpulse-dev zlib1g-dev \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev gstreamer1.0-plugins-base gstreamer1.0-plugins-good
```

```sh
cd linux
swift build
swift test
.build/debug/lightofhuedot --demo
```

`--demo` shows three places with six, four and three dots on screen and no bridge: nothing is sent anywhere,
nothing is read from or written to the settings, the shows or the keyring, and the app stands apart from one
that is already running.

The tests need no bridge, no network, no desktop and no loudspeaker. The ones for the connection start a
stand-in bridge or website on 127.0.0.1 (a few lines of Python, with a certificate made by `openssl`), the
one for sleep a stand-in for logind on a bus of its own (`dbus-daemon`, Python's GObject bindings); they are
skipped where one of these is missing. What the player would sound goes into a file and is counted. Two tests touch the desktop and run only when asked:

```sh
LIGHTOFHUEDOT_TEST_KEYRING=1 swift test --filter SystemTests                        # one key in, out again
LIGHTOFHUEDOT_TEST_SOUND_SOURCE=@DEFAULT_MONITOR@ swift test --filter SystemTests   # a stream opens and closes
```

## Start arguments

| Argument | What it does |
|---|---|
| `--demo` | Demo mode for this run, as above |
| `--no-intro` | Starts without the intro |
| a link | `lightofhuedot://import/…` or a show's web address: asks whether to add that show |

A build made for development (`swift build` without `-c release`) also takes these, next to `--demo`
only. They open one screen, for pictures and for looking at one thing:

| Argument | What it does |
|---|---|
| `--appearance light\|dark\|system` | The appearance for this run |
| `--demo-bridges 2` | Demo mode with two bridges that are not there: the first has the demo room and the demo kitchen, the second the demo bedroom |
| `--screen home\|places\|show\|sound\|editor\|settings\|import\|connect\|bridge\|pair` | The screen to open. `connect` is the first screen, `bridge` the search for one more bridge, `pair` the one that waits for a bridge's button; in demo mode they ask nothing on the network |
| `--show <id>\|custom` | The show that screen is about; `custom` is a sample show of one's own |
| `--autoplay` | Starts that show |
| `--storeshots` | The stage does not say that the show plays in demo mode |
| `--intro-at <seconds>` | The intro held still at that moment (`2.2` is where it comes to rest) |
| `--motion on\|off` | Things move, or do not, whatever the desktop says |
| `--place <id>` | The place that is chosen: `room`, `kitchen` or `bedroom` |
| `--playing <place>=<show>,…` | Shows that play already, such as `room=aurora,kitchen=campfire` |
| `--carried <place>=<show>,…` | Shows the bridge is playing by itself |
| `--refused` | A bridge without room for the shows |
| `--sound <file>\|tone\|none\|on\|off` | The sound of the show on the screen: a file, a short tone, none of one's own, or its switch |
| `--linksound <file>\|offline\|none` | What the website answers when a community show's sound is fetched |

The app people get drops all of these: no argument can make it play on real lights by itself.

## Pictures

`screenshots/` shows the app on GNOME, in demo mode: Home in both appearances, once with two places playing,
a show with its sound, the editor and the intro at rest. Each is the window of a development build started
with the arguments above:

```sh
swift run lightofhuedot --demo --appearance dark --screen home --playing room=aurora,kitchen=campfire   # home-dark.png
swift run lightofhuedot --demo --appearance dark --screen show --show aurora --autoplay --storeshots   # show-playing.png
swift run lightofhuedot --demo --appearance dark --screen editor --show custom                         # editor.png
swift run lightofhuedot --demo --appearance light --screen home                                        # home-light.png
swift run lightofhuedot --demo --intro-at 2.2                                                          # intro.png
```

The AppStream metainfo names the first four by their address in the repository, so the file names stay.

## What Linux does its own way

- **One app, one window.** A second start hands its link to the app that runs and ends. That is also how
  a show link from the browser arrives: the desktop file says the app opens `lightofhuedot:` links.
- **Shows play for as long as the window is open**, also behind other windows and while minimised, and
  the desktop is kept from going to sleep meanwhile when that setting is on. When the window closes, the
  session ends or the computer goes to sleep, the shows are handed to the bridge, which plays them more
  simply (`spec/on-the-bridge.md`); at the next start and after waking the app takes them over again. With
  "Shows go on without the app" off they stop and the lights are put back first. There is no
  notification and no tray icon; the window's title says what plays.
- **Before sleep** logind waits for the app while a show plays: a delay lock, let go of as soon as the bridge
  has the shows and after four and a half seconds at the latest (logind itself waits five).
- **A show's sound** is decoded by GStreamer; the loop, the fades and the volume are the app's own. An MP3
  says in its first frame how many samples its encoder put in front and behind: the app reads that and drops
  exactly those, so a loop turns without a gap. Up to about a minute and a half stays in memory decoded;
  longer files are decoded again each turn, two seconds ahead. Which files can be played depends on the
  plugins that are installed; a file that cannot be is refused when it is chosen. Other programs go on
  sounding beside it.
- **The sounds of the built-in shows** are files in `share/lightofhuedot/sounds`, beside the program's
  `bin`. A development build takes them from `sounds/builtin`.
- **Several bridges** (`spec/bridges.md`). "Add a bridge" in the settings opens the search again; a bridge
  that is paired is shown there as such. The settings have a section for each bridge, with how it is and what
  helps, and the list of places a heading for each. What goes wrong with one bridge is said on the home
  screen with its name, and the shows on the others play on. When the app closes, every bridge is handed its
  own places, all at the same time. With one bridge nothing is different but "Add a bridge".
- **An update keeps the bridge.** Settings written by a version that knew one bridge are taken in at the first
  start: the bridge, its key and the chosen place. An older version does not find the bridge in them again.
- **The bridge's certificate is pinned.** While pairing, the certificate the bridge shows is remembered;
  afterwards only that one is accepted, and nothing is sent to a device that shows another.
- **Finding a bridge** asks the local network first (mDNS, `_hue._tcp`, with a socket of the app's own:
  no Avahi is needed). Only when nothing answers within three seconds is Philips' lookup service asked
  (`discovery.meethue.com`). An address can always be typed.
- **The bridge keys are in the Secret Service** (GNOME Keyring, KWallet), through libsecret, one for each
  bridge under the bridge's id.
- **Settings and shows are two files a person can read**, written whole each time:
  `$XDG_CONFIG_HOME/lightofhuedot/settings.json` and `$XDG_DATA_HOME/lightofhuedot/shows.json`, with the
  sound files of one's own in `Sounds/` beside the shows. What the bridge was handed is in
  `$XDG_STATE_HOME/lightofhuedot/handed-over.json`
  (`~/.config`, `~/.local/share` and `~/.local/state` when those are not set; `~/.var/app/io.github.xfreebird.LightOfHuedot/`
  for the Flatpak).
- **Live Sound** listens through PulseAudio's simple API, which PipeWire answers as well, to the input
  chosen in the desktop's sound settings.
- **Keys.** Everything can be reached with Tab, the arrows, Enter, Space and Escape. Ctrl+N makes a new
  show, Ctrl+, opens the settings, Ctrl+Enter plays or stops the show on the screen, and Ctrl+. stops all
  shows from anywhere.
- **Less motion.** When the desktop's animations are switched off (GNOME: Settings > Accessibility >
  Seeing), the show pictures and the tiles stand still, previews are off and the intro fades in at rest.
- **Texts** are the shared ones (`strings/strings.json`), in the language of the desktop (`LANGUAGE`,
  `LC_ALL`, `LC_MESSAGES`, `LANG`) when the file has it.
- **Not there:** the assistant, notifications, a tray icon, media keys, and keeping shows and sounds in step
  between devices. To move a show, share it.

## Icons

`python3 linux/scripts/make-icons.py` writes `data/icons/hicolor/<size>/apps/` from the 1024 pixel icon of
the iOS app, which `tools/platform_icons.swift` draws. To change the icon, change that picture, run the
script and commit what it wrote. It runs on macOS (`sips`) and on Linux (ImageMagick).

## Packages

```sh
scripts/package-linux.sh 5            # 5 is the build number, the one all the apps of a release share
```

runs on Linux, for the architecture it runs on, and writes into `dist/linux/` (not in the repository). With
version 1.0.0 and build 5:

| On ARM64 | On x86-64 | What |
|---|---|---|
| `lightofhuedot-1.0.0-5-aarch64.tar.gz` | `lightofhuedot-1.0.0-5-x86_64.tar.gz` | The program and its files, to unpack where you like |
| `lightofhuedot_1.0.0-5_arm64.deb` | `lightofhuedot_1.0.0-5_amd64.deb` | Debian and Ubuntu |
| `lightofhuedot-1.0.0-5.aarch64.rpm` | `lightofhuedot-1.0.0-5.x86_64.rpm` | Fedora |
| `lightofhuedot-1.0.0-5-aarch64.flatpak` | `lightofhuedot-1.0.0-5-x86_64.flatpak` | Any distribution with Flatpak |

These are the names `tools/downloads.py` looks for. The version is the newest `<release>` in
`data/io.github.xfreebird.LightOfHuedot.metainfo.xml`; the settings screen shows the same one
(`AppVersion` in `UI/SettingsPage.swift`), and both the tests and the script fail when the two differ.

`LIGHTOFHUEDOT_PACKAGES="tar rpm"` makes only those. A package whose tool is not installed is skipped with
a message. The tools: `rpm-build` for the `.rpm`; `dpkg-dev` and `debhelper` for the `.deb`;
`flatpak-builder` for the Flatpak, which fetches the GNOME runtime and Flathub's Swift toolchain on its
first run and builds the app inside them.

The Swift libraries are linked into the program, so the archive, the `.deb` and the `.rpm` need no Swift
where they are installed. They do need libraries as new as the ones they were built with: a package built on
Fedora 44 is for Fedora 44 and later, one built on Ubuntu 24.04 serves everything newer than that. The
Flatpak brings its own and runs anywhere.

So the archive, the `.deb` and the `.rpm` of a release are cut on Ubuntu 24.04: in a container on any
Linux machine, with the steps of the workflow. Run it in a copy of the repository of its own, because the
container's build folder must not be the machine's:

```sh
podman run --rm -v "$PWD":/src:Z -w /src swift:6.4.1-noble bash -euc '
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    libadwaita-1-dev libsoup-3.0-dev libsecret-1-dev libpulse-dev zlib1g-dev pkg-config \
    libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
    python3 python3-gi openssl dbus-daemon ca-certificates dpkg-dev debhelper rpm desktop-file-utils appstream
  LIGHTOFHUEDOT_PACKAGES="tar deb rpm" scripts/package-linux.sh 5'
```

The Flatpak is built on the machine itself, by `flatpak-builder`: `LIGHTOFHUEDOT_PACKAGES=flatpak
scripts/package-linux.sh 5`.

`.github/workflows/linux.yml` builds and tests on Ubuntu 24.04, for x86-64 and ARM64, and keeps the
packages with the run. It is for what the development machine cannot do; build and test locally first.
