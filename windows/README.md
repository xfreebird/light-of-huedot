# Light of Huedot for Windows

The Windows app of Light of Huedot: C# and WinUI 3, for Windows 10 version 2004 (build 19041) or later, on
x64 and ARM64. It behaves as the Android app does. The part that knows about colours, shows and the Hue
Bridge is a port of the Kotlin code, and the tests that cover that part were ported with it.

## Project map

```
windows/
  LightOfHuedot.slnx              all projects (the app builds for x64 and ARM64)
  LightOfHuedot.Portable.slnf     Core and its tests: builds and tests on any system
  Directory.Build.props           shared settings; Version is the one place the version is written
  global.json                     .NET SDK 10
  src/LightOfHuedot.Core/         class library (net10.0, no Windows API), namespace LightOfHuedot.Core
    Colour/     colour sums, the two palettes, the outlines and movement of the show pictures, window sizes
    Shows/      the show engine and its patterns, the seventeen shows, shows made in the editor,
                what is sent to the lights, and show links (spec/show-link.md)
    Sound/      the analyser of Live Sound
    Hue/        the Hue API v2 client and its certificate check, finding a bridge (mDNS, the cloud lookup,
                a typed address), pairing, and the queue that keeps to the bridge's rate limit
    Playback/   the clock everything runs on, when a show may play, the places that play at once
                (spec/rooms.md) on however many bridges (spec/bridges.md), a show's sound
                (spec/show-sound.md), and whether a show the bridge carried still plays (spec/on-the-bridge.md)
    Data/       what the app remembers (a JSON file; no bridge key is in it)
    App/        AppModel: the state of the whole app, the same as Android's view model; what the app was
                started with; and where everything in the intro is at a moment (spec/intro.md)
    Text/, Generated/   the texts and the show pictures, written by tools (see below)
  src/LightOfHuedot.App/          LightOfHuedot.exe: the WinUI 3 app (net10.0-windows10.0.19041.0)
    Program.cs                    one window per user: a second start hands its link to the first
    App.xaml(.cs), MainWindow.xaml(.cs)
    Ui/         the screens, written in C#: Connect, Pair, Home, a show, the editor, Settings, and the intro
    Platform/   the Windows credential store, the microphone, sharing, links, where settings are kept
    Assets/     the icon and the logos of the package (written by scripts/make-icons.py)
    Package.appxmanifest          the package, with placeholders for its identity
  tests/LightOfHuedot.Core.Tests/ xUnit tests of Core
  scripts/
    package-windows.ps1           the MSIX and the ZIP for each architecture, and the package for the Store
    smoke-test.ps1                starts a build and closes it again
    make-icons.py                 writes Assets/ from the app icon
    make-illustrations.py         writes the show pictures from tools/illustrations.py
  store/screenshots/              the pictures for the Store listing
```

## Build, test, run

The Core library and its tests build on any system with the .NET SDK 10:

```sh
cd windows
dotnet test LightOfHuedot.Portable.slnf
```

The app builds on Windows only (the XAML compiler is a Windows tool):

```powershell
cd windows
dotnet build src\LightOfHuedot.App\LightOfHuedot.App.csproj -c Debug -p:Platform=x64      # or ARM64
src\LightOfHuedot.App\bin\x64\Debug\net10.0-windows10.0.19041.0\win-x64\LightOfHuedot.exe --demo
```

That is the unpackaged app: a plain folder that runs where it lies.

| Argument | What it does |
| --- | --- |
| `--demo` | Starts in demo mode: three places with six, four and three lights on screen, and no bridge. The app does not stay in demo mode because of it |
| `--demo-bridges 2` | With `--demo`: demo mode with two bridges, for checks and pictures. The first has the demo room and the demo kitchen, the second the demo bedroom |
| `--link <text>` | Opens a show link, as if it had been pressed in a browser |
| `--no-intro` | Starts on the first screen at once, without the intro |
| `--intro-at <seconds>` | Builds made for development (Debug) only: holds the intro still at that moment, to compare it with the other apps'. `--intro-at 2.2` is the scene at rest |
| `--unregister` | Takes the unpackaged app off the list of apps for `lightofhuedot:` links, clears what that registration left in the registry, and ends |

## What is in it, next to Android

The same: finding a bridge (mDNS, the cloud lookup, an address typed in), pairing, the seventeen shows with
their pictures, speed and brightness for each show, the room, zone or whole home to play in, the editor,
shows shared as links and added from a link, the settings, the light and the dark appearance with the same
indigo tint, and demo mode. Texts come from `strings/strings.json`.

**A show for each place** (`spec/rooms.md`). Several places play at once, each with its own show. The place
the screens act on is chosen on Home and on a show's screen; choosing never stops anything. Home lists what
plays where, with a Stop for each place and one for all, and the window's title says it to Windows: the show
started last and its place, with the number of the others.

**Several Hue Bridges** (`spec/bridges.md`). "Add a bridge" in Settings opens the search again. Each bridge
has its own connection, queue and budget; the places are listed bridge by bridge; a bridge that does not
answer, or wants to be paired again, is listed with what is wrong and the way out. An app that knew one
bridge keeps it, its key and the chosen place.

**A sound for a show** (`spec/show-sound.md`, sections 1 to 3). An audio file picked on the show's screen is
copied into `sounds` beside the settings and plays in a loop while the show plays, at the show's own volume;
one sound is heard at a time.

**The sounds that come with the app, and silence** (`spec/show-sound.md`, section 5). Every built-in show
but Live Sound has the sound of `sounds/builtin` as its own. The app's project links those files in from
where they are in the repository; they are `Sounds\<show id>.mp3` beside the exe and inside the package,
and `scripts/package-windows.ps1` stops when a package lacks one. A built-in show's screen has a switch for
its sound, "Choose a file of your own" and, with such a file, "Go back to the sound that came with the app",
which deletes the copy. "Play sounds with shows" in Settings silences every show and changes no show's
sound; it is kept on this computer.

**The sound of a community show** (`spec/community-sound.md`, sections 3 and 4). A link from the gallery can
name a sound beside its show. The sheet that offers the show then says so and how large the file is, and
offers the show with its sound or without it. With it, the show is added and the file is fetched from the
website's folder of sounds and from nowhere else: over HTTPS, without cookies, never onward to another host,
and not a byte beyond the size the link gave. It is kept only when its size and SHA-256 are the link's and
Windows can play it. If not, the show's screen offers "Try again" and "Leave it" until one is chosen. This is
the only time the app asks the website for anything; the tests put a stand-in in its place.

**A show goes on without the app** (`spec/on-the-bridge.md`). The app keeps one scene named Light of Huedot
in each room it has played in and hands the playing places over to their bridges when it is quit and when the
computer goes to sleep; it takes them over again when it starts and when the computer wakes. The switch is in
Settings and is on by default. While it plays, the app also reads each bridge's scenes every three seconds,
or less often where the bridge is slow to answer: when another device has started a show on the same lights,
the show here gives way, with a notice and without a word to the lights. A show held while the window is
minimised (Live Sound) or while the computer sleeps carries on only after such a look.

**A show's tile under a pointer** (`spec/tiles.md`). On Home a tile under a mouse or a hovering pen grows to
1.03, its edge gets lighter and it casts a shadow, within 150 ms; pressed there it sinks to 0.98. With
"Animation effects" switched off in Windows only the edge changes, keyboard focus shows that same edge, and a
finger changes nothing. This stands in place of the fill WinUI gives a button under a pointer
(`Ui/TilePointer.cs`; the look itself is `TileLook` in Core, with tests). Hovering starts nothing.

**With a keyboard alone** (`spec/keyboard.md`). Tab and Shift+Tab go through a screen in reading order; a
grid of tiles, the steps and the colours of the editor are one stop each, and the arrow keys move inside
them, as they do in the lists (what plays, the places, the bridges). Enter or Space presses, Escape goes
back or closes what is open on top, and a dialog that deletes has Cancel on both Escape and Enter. The
screens build parts of themselves again as things change, so `Ui/FocusKeeper.cs` gives the focus to the
control that stands where the one that went away stood, puts it back where it was on a screen one returns
to, and on a new screen's first control. A step is moved with "Move earlier" and "Move later".

| Keys | What |
|---|---|
| Ctrl+, | Settings |
| Ctrl+N | A new show of one's own |
| Ctrl+Enter | Play the show on screen, or stop it if it plays here |
| Ctrl+. | Stop every show |

The tooltips of the buttons that do the same name the keys. Ctrl+F is left out: no screen of this app has
a search field. Escape, Alt+Left and the Back key go back, as before.

**The intro** (`spec/intro.md`) plays once when the app starts: the icon's scene comes together on a dark
field that fills the window, whatever the appearance, and then the first screen fades in. A click or a key
ends it, a show link ends it at once, and a start with a link has none. With "Animation effects" switched
off in Windows nothing moves: the scene fades in at rest. It is drawn with XAML shapes and gradients
(`Ui/IntroOverlay.cs`); the numbers come from `IntroMotion` in Core, which the tests compare with
`spec/intro-vectors.json`. The app is at work underneath in the meantime.

Different, because Windows is:

- **The app plays for as long as the window is open**, also behind other windows and while it is minimised.
  Closing the window quits the app, and nothing of it runs afterwards: the bridge carries the shows on, or,
  with "Shows go on without the app" switched off, the shows stop and the lights are put back before the
  app ends. There is no notification for what plays; the window's title says it.
- **Sleep.** Windows gives an app about two seconds before the computer sleeps. A bridge takes one request
  about a scene a second, so with many places playing not every one is handed over in that time. A place
  whose bridge was not heard to take it plays on when the computer wakes, as it did before.
- **Where a show's sound is heard.** On the default output of Windows; the volume mixer has it under the
  app's name, and that is also where another output can be chosen for this app. Windows gives an app no
  button for choosing speakers, so the show's screen has none. The sound is kept out of the media keys and
  the media overlay of Windows: they would pause the sound and leave the lights running. On a computer with
  nothing to play on the show is simply silent.
- **Live Sound** listens while the window is open and waits while it is minimised. Windows asks for the
  microphone in its own settings (Privacy & security > Microphone), not in a dialog of the app; when it is
  switched off there, the show says so and offers to open that page.
- **Links.** `lightofhuedot:` links open the app: the package registers them, and the unpackaged app
  registers itself for the signed-in user when it starts. The web page of a shared show has a button that
  uses such a link.
- **Sharing** opens the Share window of Windows. Where that is not available the link is copied to the
  clipboard, and the app says so.
- **The bridge keys** are kept in the Windows credential store (Credential Manager > Web Credentials,
  "LightOfHuedot"), one for each bridge under the bridge's id, never in a file. The other settings are in `%LOCALAPPDATA%\LightOfHuedot\settings.json`,
  or in the package's own folder when the app was installed from a package.

Not on Windows: launcher shortcuts, the functions Android offers to an assistant, and anything that keeps
shows in step between devices.

## Texts and show pictures

Both come from what every app shares, through tools; do not edit the two generated files by hand.

```sh
python3 tools/strings.py                        # writes src/LightOfHuedot.Core/Generated/L10n.cs (and the other apps' files)
python3 windows/scripts/make-illustrations.py   # writes src/LightOfHuedot.Core/Generated/IllustrationData.cs
python3 windows/scripts/make-icons.py           # writes src/LightOfHuedot.App/Assets/ (needs a Mac, or ImageMagick)
```

A text that only Windows shows has `"only": "windows"` in `strings/strings.json`; `"only"` may also be a
list, such as `["android", "windows"]`. `python3 tools/strings.py check` fails when a generated file is out
of date, and when a Windows-only text is not used by the Windows app.

## Packages

One script builds them all, on any Windows computer (x64 or ARM64) with the .NET SDK 10 on the `PATH`: by
hand, in a virtual machine, and in the workflow. It runs in Windows PowerShell 5.1, which every Windows
has, and in PowerShell 7.

```powershell
powershell -ExecutionPolicy Bypass -File windows\scripts\package-windows.ps1 -StoreBundle -PortableZip -BuildNumber 5
```

writes into `windows/dist/` (`<version>` is the package version, four parts, such as `1.0.5.0`):

| File | What it is |
| --- | --- |
| `LightOfHuedot-<version>-x64.msix`, `-arm64.msix` | The package for each architecture, self-contained |
| `LightOfHuedot-1.0.0-<build>-windows-x64.zip`, `-arm64.zip` | With `-PortableZip`: the app as one folder, `LightOfHuedot`, that runs where it is unpacked and needs nothing installed. Named as the packages of the other platforms are |
| `LightOfHuedot-test-signing.cer` | With `-SelfSignForTesting`: the public part of the certificate the two packages were signed with |
| `store/LightOfHuedot-<version>.msixbundle`, `.msixupload` | With `-StoreBundle`: both architectures in one unsigned package, for Partner Center |
| `SHA256SUMS.txt` | The SHA-256 of every file above |

**The ZIP is not signed.** Nobody's certificate is on it, so Windows asks before it starts the app from a
ZIP that came from the internet: "Windows protected your PC", with "Unknown publisher"; "More info" and then
"Run anyway" start it. A computer with Smart App Control switched on refuses it and offers no way round;
there the Store's package is the one to use. Unblocking the ZIP before unpacking it (Properties > Unblock)
avoids the question. The app from the ZIP keeps its settings in `%LOCALAPPDATA%\LightOfHuedot` and registers
the `lightofhuedot:` links for the signed-in user when it starts; `LightOfHuedot.exe --unregister` takes
that back before the folder is deleted.

**The package identity is not in the repository.** `src/LightOfHuedot.App/Package.appxmanifest` holds
placeholders (`Placeholder.LightOfHuedot`, `CN=Light of Huedot placeholder publisher`, `Placeholder
publisher`). The script reads the real values from three environment variables while it builds, and puts
the manifest back afterwards:

| Variable | Goes to |
| --- | --- |
| `LIGHTOFHUEDOT_MSIX_IDENTITY` | `Package/Identity/@Name` |
| `LIGHTOFHUEDOT_MSIX_PUBLISHER` | `Package/Identity/@Publisher` |
| `LIGHTOFHUEDOT_MSIX_PUBLISHER_DISPLAY_NAME` | `Package/Properties/PublisherDisplayName` |

On GitHub they are repository variables of the same names; the workflow passes them on and keeps them out
of its log. Without them a package carries the placeholders: it installs and runs for testing, and the
Store refuses it.

**Signing.** The Store signs what is uploaded to it, so the Store package is unsigned. A package that is
installed by hand must be signed: `-SelfSignForTesting` makes a certificate on the spot (30 days, removed
from the certificate store again when the script ends) and signs the two packages with it. To install one
on a test computer, import the `.cer` into Local Machine > Trusted People first, as an administrator:

```powershell
Import-Certificate -FilePath LightOfHuedot-test-signing.cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople
Add-AppxPackage LightOfHuedot-1.0.0.0-x64.msix
```

**Version.** `Directory.Build.props` holds the version (1.0.0); the package gets `1.0.0.0`. `-BuildNumber`
(1 to 65535, or the environment variable `BUILD_NUMBER`) is the build number the packages of every platform
share. With build 5 the package version becomes `1.0.5.0` (the Store wants every upload to be higher than
the last), the ZIPs are called `LightOfHuedot-1.0.0-5-windows-<arch>.zip`, and Settings shows `1.0.0 (5)`.

Nothing is uploaded to the Store from here.

## Pictures for the Store

`store/screenshots/` holds eight pictures of 2720 × 1604 pixels, in the order of the listing: Home in the dark
appearance with shows playing in two rooms, a show playing, a show with its sound, the list of places with two
bridges, the editor, a community show about to be added with its sound, Home in the light appearance, and
Settings. They were taken in demo mode from the ARM64 app of the ZIP (both Home pictures, the list of places and
the community show from a Debug build), in a maximised window on a desktop of 2720 × 1700 pixels at 200 %, and
cut to the window, so no taskbar and no pointer is in them. To take them again, start the app with these
arguments, maximise the window, and capture each screen:

| Picture | Arguments after `--demo --no-intro` |
| --- | --- |
| Home, the editor, Settings | none; `--link lightofhuedot://show/<id>` opens a show, and its pencil the editor |
| A show playing, a show with its sound | `--link lightofhuedot://show/rainbow`, `--link lightofhuedot://show/ocean` |
| The list of places | `--demo-bridges 2` |
| The community show | `--link "lightofhuedot://import/<token>?sound=<file>&size=<bytes>&sum=<sha256>"`, with the values from `docs/community/shows.json` |

The app writes numbers in the regional format of Windows, and the listing is in English. For the pictures the
app was started with `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1` in its own environment: .NET then writes `1.00×`
whatever the regional format is, and nothing in Windows is changed. Do the same on a desktop that is not set to
English.

## The Store listing

`store/listing/en-us/` holds the texts of the Store listing: the description, the short description, the
product features, the keywords and the notes for certification. Partner Center has the same texts; change
them here first.

The first submission is filled in Partner Center by hand: price and markets, properties (category Lifestyle,
the privacy page, the website and the support page), the listing with the pictures, and "Don't publish
this submission until I select Publish now". Two things are left to a person there: the age rating, which
is a questionnaire, and the package, which is the `.msixupload` file from the workflow's Store artifact,
dragged onto the Packages page (tick "Windows 10/11 Desktop" below it). Then "Submit for certification".

`scripts/store-draft.py` sends the same listing, the pictures and a package through the Store's submission
interface, with the `MSSTORE_*` values in the environment:

```
python3 windows/scripts/store-draft.py state
python3 windows/scripts/store-draft.py fill --package LightOfHuedot-1.0.0.0.msixupload
```

It never asks for certification. Partner Center does not show what it staged: the Store reads the staged
files only when a submission is committed, and committing is the request for certification. It is meant
for the versions after the first one.

## The workflow

`.github/workflows/windows.yml` runs for pushes and pull requests that touch the Windows app or what it is
generated from, and by hand:

- **Generated files** (Ubuntu): the texts and the show pictures are up to date.
- **Core tests on Windows.**
- **App for x64 and ARM64**: builds the unpackaged app for x64 and starts it once in demo mode
  (`scripts/smoke-test.ps1`), builds the packages and the ZIPs for both architectures with
  `scripts/package-windows.ps1`, unpacks the x64 ZIP and starts it, installs the x64 package on the runner
  and opens a show link with it, then removes it again. The run keeps the packages
  (`light-of-huedot-windows-msix`), the ZIPs (`light-of-huedot-windows-zip`) and, when the repository
  variables are set, the Store package (`light-of-huedot-windows-store-<package version>`).

The smoke test sees that a build starts, shows its window and closes cleanly. It presses nothing.
