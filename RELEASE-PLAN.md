# Release plan: Light of Huedot 1.0.0, builds 6 to 9

The first version sent to the stores for review. This file says what goes into it, in which order it is
made ready, and where each store stands. It is kept up to date while the work goes on; the last section
is the state on the day written beside it.

## What the version contains

Everything build 5 had, and since then:

- A show for each room, zone or bridge, several at once (`spec/rooms.md`)
- A sound for a show, with other speakers where the system has them (`spec/show-sound.md` 1 to 4)
- A sound that comes with every built-in show but Live Sound, and a switch for silence (`spec/show-sound.md` 5)
- Shows that go on without the app, carried by the Hue Bridge (`spec/on-the-bridge.md`)
- Several Hue Bridges (`spec/bridges.md`)
- Community shows with their sounds, added from the website (`spec/community-sound.md`)
- Sounds in iCloud on Apple devices, Apple TV included
- Liquid Glass on Apple systems that have it, tiles included
- Tiles that answer a pointer (`spec/tiles.md`) and apps usable with a keyboard alone (`spec/keyboard.md`)
- The intro (`spec/intro.md`) and the new icon

Build 9 adds, before the first review has begun:

- Widgets for the home screen on iPhone, iPad and Android (`spec/widgets.md`)
- Two devices in one room: the show started last has the lights (`spec/on-the-bridge.md`, section 9). Both
  devices need build 9
- Apple TV: a show with a sound plays on behind other apps, each show has a switch for its sound, and the
  selection in Settings is no longer cut off
- The show's picture in the system's player, and a Live Activity that fits a narrow iPhone

## Order of work

1. **Finish the features on every platform** and merge each into `main`, with CI green after each merge.
   Apple: shows on the bridge, hover, glass tiles, keyboard, several bridges, built-in sounds.
   Android: built-in sounds, community sounds, keyboard.
   Windows: built-in sounds, community sounds, hover, keyboard.
   Linux: catch up with all of the above (it shares the Apple engine), then merge.
2. **Build from one commit of `main`**, on this Mac and in the two virtual machines first, GitHub's
   runners only for what cannot be built here (Linux x86-64):
   iPhone and iPad, Mac, Apple TV, Vision Pro (with the watch app inside the iPhone app), Android bundle
   and APK, Windows Store package and ZIPs, Linux packages.
3. **Pictures**: the store screenshots are taken again from the finished apps in demo mode, because the
   look changed (glass tiles, rooms, sound).
4. **Texts and answers** for each store, from `fastlane/metadata` and `windows/store`: description, what
   is new, keywords, review notes, privacy answers, age rating, content declarations.
5. **Upload and send for review**, store by store (next section).
6. **GitHub release** `v1.0.0-7` from the same commit, with the direct downloads and their checksums, and
   the downloads page of the website pointing at it.

## Store by store

### App Store (iPhone, iPad, Mac, Apple TV, Vision Pro; Apple Watch inside the iPhone app)

- Upload the four builds with the lanes in `fastlane/Fastfile` (`ios_release`, `mac_release`, `tv_release`,
  `vision_release`).
- Send texts and pictures with `apple_metadata` for each platform.
- App Privacy: no data collected. The answers say so; they are published before the first submission.
- Age rating, category, price (free), availability, export compliance (no encryption of its own beyond
  the system's HTTPS and TLS), content rights.
- Review notes: demo mode as the way to review without a bridge, the microphone, the local network,
  background audio, the scene the app keeps on the bridge, sounds in iCloud, the sound fetched from the
  project's website.
- Submit each platform's version 1.0.0 for review, released by hand after approval.

### Google Play

- Upload the bundle to the **internal testing** track and send that release for review.
- Store listing texts and pictures with `android_metadata`.
- App content: privacy policy, data safety (nothing collected or shared), ads (none), content rating
  questionnaire, target audience, news app (no), government app (no), financial features (none), health
  (none), foreground service declaration (media playback, connected device), permissions.
- Google reviews an app only with a closed test, so build 7 goes to one as well. Nothing goes to the open or
  production tracks in this round.

### Microsoft Store

- The first submission passed and the app is in the Store. Every later version is an update made in Partner
  Center: "Start update", the new `.msixupload`, and "What's new" from `windows/store/listing/en-us/release_notes.txt`.

### Outside the stores

- Windows ZIPs (x64, ARM64), Linux packages (tarball, deb, rpm, Flatpak; x86-64 and ARM64), the Android
  APK and the Mac disk image go to the GitHub release.

## What stays with the owner

- Anything that needs a password, a code sent to a phone, or a new agreement to be accepted.
- Releasing an approved version to the public, and any rollout beyond testing on Google Play.
- Trying the apps on real hardware: a real Hue Bridge, two Apple devices on one iCloud account, speakers,
  a Vision Pro.

## State

Written on 2026-12-29 in the evening, after build 9 was sent.

| Piece | State |
|---|---|
| Features | complete on `main` on every platform: iPhone, iPad, Watch, Mac, Apple TV, Vision Pro, Android, Windows, Linux |
| Builds | build 10 for iPhone, iPad, Watch, Mac, Apple TV and Vision Pro, on TestFlight, and for Android on the closed test: shows carried by the bridge visibly move, and old marks no longer end a show. The App Store reviews have build 10 too. Windows has build 10 as an update for the Store. Linux has build 9, as packages |
| App Store: iPhone, iPad, Watch | **sent for review** again on 2026-12-30, with build 10 in place of build 9 |
| App Store: Mac | **sent for review** again on 2026-12-30, with build 10 in place of build 9 |
| App Store: Apple TV | **sent for review** again on 2026-12-30, with build 10 in place of build 9 |
| App Store: Vision Pro | **sent for review** again on 2026-12-30, with build 10 in place of build 9; "Contains High Motion" is answered "No" |
| Google Play | build 7 **passed review** and was published to the closed test; build 10 was sent to it on 2026-12-30 in place of build 9; build 6 is live on internal testing |
| Microsoft Store | **published** on 2026-12-30 with build 9 (package 1.0.9.0). The update to build 10 (package 1.0.10.0) was sent for certification the same day; it is published by itself when it passes |
| Website | the downloads page leads to the stores only; Linux, which has no store, has its packages there (GitHub release `v1.0.0-9`; the files for Mac, Android and Windows were taken off GitHub). A store button appears with `python3 tools/downloads.py store <platform>` once that store has published the app |

Google Play: the closed test runs in 178 countries for a list of testers. Its first build, 7, passed review on
2026-12-29. The declaration for the foreground service permissions names two tasks (continuous data transfer to
an external device; media playback) and links to an unlisted video of a show that goes on in the background.
Google's automatic check first said that the privacy policy page was not found. The page answers normally,
so the issue was marked as fixed, and the review passed. Production comes after a
closed test with at least 12 testers for at least 14 days.

The iPhone version was withdrawn a first time on 2026-12-29 and sent again with the same build 7, to add eight
pictures of the folded iPhone Duo (`iphoneduo-*` in `fastlane/screenshots/ios`). Pictures of the open
screen can come with a later version: the simulated phone can only be opened by hand.

The app is offered in every country but mainland China. For new apps there Apple asks for a security
assessment, a declaration about generated content and a filing number, and does not take a submission
without them. China can be added under Pricing and Availability once they exist.

When a show from outside the project is first taken into `community/`, the App Store's content rights
answer has to change from "no third-party content" to "yes, with the rights to it".
