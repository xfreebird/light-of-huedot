# Signing, store uploads and store listings

Everything here is done by fastlane lanes in `fastlane/Fastfile`. Run them from the repository root with
`bundle exec fastlane <lane>` after `bundle install`.

## Identifiers

| What | Identifier |
|---|---|
| iOS, Mac, Apple TV and Vision Pro apps (one App Store record) | `com.xfreebird.lightofhuedot` |
| iOS extension with the widgets and the Live Activity | `com.xfreebird.lightofhuedot.widgets` |
| App group of the iOS app and that extension | `group.com.xfreebird.lightofhuedot` |
| Apple Watch app, which travels inside the iOS app | `com.xfreebird.lightofhuedot.watchkitapp` |
| iCloud container of the iOS, Mac, Apple TV and Vision Pro apps | `iCloud.com.xfreebird.lightofhuedot` |
| Windows app | the package identity Partner Center gave it: repository variables `LIGHTOFHUEDOT_MSIX_*` |
| Android app | `com.xfreebird.lightofhuedot` |

The Kotlin code stays in the package `com.lightofdot.app` and the Xcode targets are still called
`LightOfDot…`: only the identifiers the stores see were changed.

### iCloud: what the app's identifier needs

The app's identifier has the iCloud capability with two things in it, and the provisioning profiles of
the four apps carry both:

- **Key-value storage**, for the shows a person made (`spec/show-link.md`, section 6) and for the list of
  which shows have a sound.
- **CloudKit with the container `iCloud.com.xfreebird.lightofhuedot`**, for the audio files of those
  sounds (`spec/show-sound.md`, section 4). The entitlements are
  `com.apple.developer.icloud-container-identifiers` with that container and
  `com.apple.developer.icloud-services` with `CloudKit`, in `ios/project.yml` for the iOS, Apple TV and
  Vision Pro apps and in `ios/LightOfDotMac/LightOfDotMac-Release.entitlements` for the Mac app. A
  container cannot be deleted once it is registered.

It also has **push notifications**, for the Apple TV app alone: App Store Connect refuses an Apple TV app
that has CloudKit without the entitlement `aps-environment` (error 90575). No app sends or asks for a
notification.

The app and its widget extension share the **app group** `group.com.xfreebird.lightofhuedot`: the app writes
there what its widgets show (`spec/widgets.md`). `register_ids` switches the capability on for both
identifiers; the group itself is made in the developer portal (Identifiers, App Groups) and chosen there for
each of the two, and the profiles are renewed afterwards.

The container holds one record type, used in each person's **private database, default zone**:

| Record type | Field | Type | What it is |
|---|---|---|---|
| `ShowSound` | `file` | Asset | the audio file |
| | `sum` | String | the file's SHA-256, 64 hexadecimal digits in lower case |

A record's name is the id of the show it belongs to. Records are fetched, saved and deleted by name only,
so the type needs no index, and the container no zone of its own, no subscription and no push. The type has to
exist in the container's **Production** environment before a build from TestFlight or the App Store can
keep a sound there: make it in the Development environment in the CloudKit Console (or let a development
build save one record) and deploy the schema to Production. A build signed for development uses the
Development environment, one from TestFlight or the store Production.

The type with these two fields was made and deployed to Production on 2026-12-28. A deployed type and
its fields cannot be removed or renamed afterwards, only added to: a change to this table is a new field
or a new type, made in Development first and deployed again.

## Where the signing material lives

- **Apple certificates and provisioning profiles**: in the match storage repository named in
  `fastlane/Matchfile`, encrypted with `MATCH_PASSWORD`. Reading it needs no account, writing it needs
  push access (`MATCH_GIT_URL=git@github.com:…`).
- **The Mac download** is signed with a Developer ID Application certificate. Apple lets only the account
  holder make one, in the developer portal; the storage has to hold it already (`certs` makes the profile
  for it, not the certificate).
- **Android upload key**: a keystore file kept outside the repository by the owner, and as a GitHub
  Actions secret. Google Play signs what users install (Play App Signing); the upload key only proves
  where an upload comes from.
- **Nothing secret is in this repository.** `.gitignore` refuses keystores, keys and profiles.

## Variables

| Variable | Used by | What it is |
|---|---|---|
| `ASC_KEY_ID`, `ASC_ISSUER_ID` | every Apple lane | App Store Connect API key id and issuer id |
| `ASC_KEY_P8` or `ASC_KEY_PATH` | every Apple lane | the key itself: its text (CI) or the path of the `.p8` file (a Mac) |
| `MATCH_PASSWORD` | `certs` and the four Apple release lanes | password of the match storage |
| `APPLE_TEAM_ID` | Apple lanes | the developer team |
| `MATCH_GIT_URL` | `certs` | the storage repository over SSH, for writing |
| `BUILD_NUMBER` | release lanes, Gradle | whole number, higher than every build already in the store |
| `SIGNING_KEYCHAIN` | release lanes on a Mac | optional: a keychain other than the login keychain |
| `ANDROID_KEYSTORE_PATH` | Gradle | path of the upload keystore; without it the release build is unsigned |
| `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Gradle | for that keystore |
| `AAB_PATH` | `android_upload` | the signed bundle to upload |
| `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` | Google Play lanes | the service account key, as text |
| `APP_REVIEW_FIRST_NAME`, `APP_REVIEW_LAST_NAME`, `APP_REVIEW_PHONE`, `APP_REVIEW_EMAIL` | `apple_metadata` | optional: who App Review may contact (phone as `+` and country code). With all four set, the lane also sends them and `fastlane/metadata/apple/review_notes.txt`; without them it leaves the review information in App Store Connect alone. |

GitHub Actions has the same names as repository secrets, plus `ANDROID_KEYSTORE_BASE64` (the keystore
file, base64) in place of `ANDROID_KEYSTORE_PATH`.

## Lanes

| Lane | What it does |
|---|---|
| `register_ids` | Registers the three App IDs and switches iCloud (key-value storage) on for the app. Does nothing when that is done. |
| `certs` | Owner only, on a Mac: creates missing certificates and profiles and stores them. `force:true` renews the profiles. |
| `ios_release` | Archives the iOS app, with the watch app inside it, and exports the App Store `.ipa` into `dist/ios`. Uploads to TestFlight in CI, or with `upload:true`. |
| `mac_release` | The same for the Mac app: a signed `.pkg` in `dist/macos`. |
| `mac_download` | The Mac app outside the store, which the website does not offer: signed with Developer ID, notarized by Apple, a disk image `LightOfHuedot-<version>-<build>.dmg` in `dist/macos`. Nothing goes to a store. |
| `tv_release` | The same for the Apple TV app: an `.ipa` in `dist/tvos`. |
| `vision_release` | The same for the Vision Pro app: an `.ipa` in `dist/visionos`. It is signed with the iOS profile, which covers visionOS. |
| `apple_metadata` | Sends texts and pictures to App Store Connect. `platform:ios`, `osx`, `appletvos` or `xros`; `screenshots:false` sends texts only. The Apple TV has its own texts in `fastlane/metadata/apple-tv`; the others share `fastlane/metadata/apple`. |
| `android_upload` | Uploads the bundle at `AAB_PATH` to a Play track as a draft. `track:internal` by default. |
| `android_metadata` | Sends `fastlane/metadata/android` (texts, icon, feature graphic, screenshots) to the Play listing. `images:false` sends texts only. |

No lane sends anything to App Review or to Google's review, and none rolls a release out. Those stay
decisions made in App Store Connect and in Play Console.

## Workflows

| Workflow | Starts | Does |
|---|---|---|
| `CI` (`ci.yml`) | every pull request, every push to `main` | shared texts check; Android build, unit tests and lint; iOS, macOS and Apple TV build and unit tests; Apple Watch and Vision Pro builds. Uses no secrets. |
| `Apple TestFlight` (`apple-testflight.yml`) | by hand, from `main` | the release lane of every Apple platform, or of the one you choose, with the build number you give, uploaded to TestFlight. |
| `Windows` (`windows.yml`) | pull requests and pushes that touch the Windows app | tests of the shared core, the app for x64 and ARM64, and the packages as artifacts. Uploads nothing to the Store. |
| `Google Play` (`android-play.yml`) | by hand, from `main` | signed bundle with the build number you give as version code, uploaded to a testing track as a draft. |

The two release workflows have an `upload` switch. Off, they build and sign, keep the result as an artifact of
the run and upload nothing: a way to try the signing without touching a store.

## On this machine first

Releases are built on the owner's Mac; the release workflows are for when that is not possible.

| Script | Does | Leaves in |
|---|---|---|
| `scripts/release-apple.sh <build> [ios] [mac] [tv] [vision]` | the release lanes, one after another, signed from a keychain of its own that is removed at the end, uploaded to TestFlight (`UPLOAD=false`: archive and export only) | `dist/ios`, `dist/macos`, `dist/tvos`, `dist/visionos`, logs in `dist/logs` |
| `scripts/release-apple.sh <build> download` | `mac_download`: the notarized disk image of the Mac app | `dist/macos` |
| `scripts/package-android.sh <build>` | unit tests, the signed bundle for Google Play and a signed APK for trying it on a device | `dist/android` |

Both take what they need from the environment under the names in the table above. The bundle goes to a
track with `AAB_PATH=dist/android/….aab bundle exec fastlane android_upload track:internal`.
`dist/` is not in the repository.

## A release, step by step

1. Raise `MARKETING_VERSION` in `ios/project.yml` (then `xcodegen generate` in `ios/`) and `versionName`
   in `android/app/build.gradle.kts` when the version people see changes.
2. With a build number higher than the last one, run `scripts/release-apple.sh` and
   `scripts/package-android.sh`, then `android_upload`. Where there is no Mac at hand, the **Apple
   TestFlight** and **Google Play** workflows do the same.
3. Try the builds: TestFlight on a device, the internal track on Android.
4. Send the texts and pictures if they changed: `apple_metadata`, `android_metadata`.
5. In App Store Connect choose the build and submit for review; in Play Console roll the draft out; in
   Partner Center put the Store package into a submission (`windows/README.md`).

## Store pictures

They are taken from the apps running in demo mode (`-demo YES`, and `-appearance dark` or `light` on iOS
and macOS), so no picture shows a real bridge or room.

- App Store: `fastlane/screenshots/ios/en-US` holds the iPhone 6.9-inch, the iPad 13-inch and the Apple
  Watch sets (App Store Connect tells them apart by their pixel size), `fastlane/screenshots/mac/en-US`
  the Mac set, `fastlane/screenshots/tv/en-US` the Apple TV set and `fastlane/screenshots/vision/en-US`
  the Vision Pro set.
- Microsoft Store: `windows/store/screenshots`.
- Google Play: `fastlane/metadata/android/en-US/images` holds `icon.png` (512 x 512),
  `featureGraphic.png` (1024 x 500, drawn by `tools/feature_graphic.swift`) and the folders
  `phoneScreenshots`, `sevenInchScreenshots` and `tenInchScreenshots`. Play refuses a picture whose long
  side is more than twice its short side.
