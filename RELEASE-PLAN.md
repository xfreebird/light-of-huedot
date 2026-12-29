# Release plan: Light of Huedot 1.0.0, build 6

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

## Order of work

1. **Finish the features on every platform** and merge each into `main`, with CI green after each merge.
   Apple: shows on the bridge, hover, glass tiles, keyboard, several bridges, built-in sounds.
   Android: built-in sounds, community sounds, keyboard.
   Windows: built-in sounds, community sounds, hover, keyboard.
   Linux: catch up with all of the above (it shares the Apple engine), then merge.
2. **Build 6 from one commit of `main`**, on this Mac and in the two virtual machines first, GitHub's
   runners only for what cannot be built here (Linux x86-64):
   iPhone and iPad, Mac, Apple TV, Vision Pro (with the watch app inside the iPhone app), Android bundle
   and APK, Windows Store package and ZIPs, Linux packages.
3. **Pictures**: the store screenshots are taken again from the finished apps in demo mode, because the
   look changed (glass tiles, rooms, sound).
4. **Texts and answers** for each store, from `fastlane/metadata` and `windows/store`: description, what
   is new, keywords, review notes, privacy answers, age rating, content declarations.
5. **Upload and send for review**, store by store (next section).
6. **GitHub release** `v1.0.0-6` from the same commit, with the direct downloads and their checksums, and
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
- Nothing goes to closed, open or production tracks in this round.

### Microsoft Store

- A first submission is in certification already. It stays untouched until Microsoft answers.
- Prepared for the update that follows: the build 6 package, the listing texts in `windows/store`, new
  screenshots. The update is created once the first submission is through.

### Outside the stores

- Windows ZIPs (x64, ARM64), Linux packages (tarball, deb, rpm, Flatpak; x86-64 and ARM64), the Android
  APK and the Mac disk image go to the GitHub release.

## What stays with the owner

- Anything that needs a password, a code sent to a phone, or a new agreement to be accepted.
- Releasing an approved version to the public, and any rollout beyond internal testing on Google Play.
- Trying the apps on real hardware: a real Hue Bridge, two Apple devices on one iCloud account, speakers,
  a Vision Pro.

## State

Written on 2026-12-29, 03:50.

| Piece | State |
|---|---|
| Android | complete on `main` |
| Windows | complete on `main`; packages built and started by GitHub's run |
| Apple: rooms, sound, glass, iCloud sounds, community sounds, shows on the bridge, hover, glass tiles, built-in sounds | on `main`, CI green |
| Apple: keyboard | mostly on `main`, the last screens on a branch |
| Apple: several bridges | in work on the same branch |
| Linux | in work on its branch: catching up with `main` |
| Google Play | listing texts and pictures sent; build 6 is live on internal testing |
| App Store | texts, review notes and review contact sent for all four platforms; privacy answers published; available in all countries; build 5 in TestFlight; missing: build 6, its pictures, the submission |
| Microsoft Store | first submission in certification; texts for the update written |
| Pictures | Google Play retaken; App Store and Microsoft Store still to be retaken |

Open on Google Play before closed testing or production: the content rating questionnaire (its first page
accepts the terms of the rating body) and the trader declaration. Both are the owner's to give. Google
does not review an internal release until they are done.

Open on the App Store for mainland China only: Apple asks for a filing number and two declarations there.
They are left empty, so the app may not be offered in mainland China.

When a show from outside the project is first taken into `community/`, the App Store's content rights
answer has to change from "no third-party content" to "yes, with the rights to it".
