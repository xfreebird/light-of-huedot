# Signing, store uploads and store listings

Everything here is done by fastlane lanes in `fastlane/Fastfile`. Run them from the repository root with
`bundle exec fastlane <lane>` after `bundle install`.

## Identifiers

| What | Identifier |
|---|---|
| iOS app and Mac app (one App Store record) | `com.xfreebird.lightofhuedot` |
| iOS extension with the Live Activity | `com.xfreebird.lightofhuedot.widgets` |
| Android app | `com.xfreebird.lightofhuedot` |

The Kotlin code stays in the package `com.lightofdot.app` and the Xcode targets are still called
`LightOfDot…`: only the identifiers the stores see were changed.

## Where the signing material lives

- **Apple certificates and provisioning profiles**: in the match storage repository named in
  `fastlane/Matchfile`, encrypted with `MATCH_PASSWORD`. Reading it needs no account, writing it needs
  push access (`MATCH_GIT_URL=git@github.com:…`).
- **Android upload key**: a keystore file kept outside the repository by the owner, and as a GitHub
  Actions secret. Google Play signs what users install (Play App Signing); the upload key only proves
  where an upload comes from.
- **Nothing secret is in this repository.** `.gitignore` refuses keystores, keys and profiles.

## Variables

| Variable | Used by | What it is |
|---|---|---|
| `ASC_KEY_ID`, `ASC_ISSUER_ID` | every Apple lane | App Store Connect API key id and issuer id |
| `ASC_KEY_P8` or `ASC_KEY_PATH` | every Apple lane | the key itself: its text (CI) or the path of the `.p8` file (a Mac) |
| `MATCH_PASSWORD` | `certs`, `ios_release`, `mac_release` | password of the match storage |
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
| `register_ids` | Registers the two App IDs. Does nothing when they exist. |
| `certs` | Owner only, on a Mac: creates missing certificates and profiles and stores them. `force:true` renews the profiles. |
| `ios_release` | Archives the iOS app and exports the App Store `.ipa` into `dist/ios`. Uploads to TestFlight in CI, or with `upload:true`. |
| `mac_release` | The same for the Mac app: a signed `.pkg` in `dist/macos`. |
| `apple_metadata` | Sends `fastlane/metadata/apple` and `fastlane/screenshots/{ios,mac}` to App Store Connect. `platform:ios` or `platform:osx`; `screenshots:false` sends texts only. |
| `android_upload` | Uploads the bundle at `AAB_PATH` to a Play track as a draft. `track:internal` by default. |
| `android_metadata` | Sends `fastlane/metadata/android` (texts, icon, feature graphic, screenshots) to the Play listing. `images:false` sends texts only. |

No lane sends anything to App Review or to Google's review, and none rolls a release out. Those stay
decisions made in App Store Connect and in Play Console.

## Workflows

| Workflow | Starts | Does |
|---|---|---|
| `CI` (`ci.yml`) | every pull request, every push to `main` | shared texts check; Android build, unit tests and lint; iOS and macOS build and unit tests. Uses no secrets. |
| `Apple TestFlight` (`apple-testflight.yml`) | by hand, from `main` | `ios_release` and/or `mac_release` with the build number you give, uploaded to TestFlight. |
| `Google Play` (`android-play.yml`) | by hand, from `main` | signed bundle with the build number you give as version code, uploaded to a testing track as a draft. |

Both release workflows have an `upload` switch. Off, they build and sign, keep the result as an artifact of
the run and upload nothing: a way to try the signing without touching a store.

## A release, step by step

1. Raise `MARKETING_VERSION` in `ios/project.yml` (then `xcodegen generate` in `ios/`) and `versionName`
   in `android/app/build.gradle.kts` when the version people see changes.
2. Run **Apple TestFlight** and **Google Play** with a build number higher than the last one.
3. Try the builds: TestFlight on a device, the internal track on Android.
4. Send the texts and pictures if they changed: `apple_metadata`, `android_metadata`.
5. In App Store Connect choose the build and submit for review; in Play Console roll the draft out.

## Store pictures

They are taken from the apps running in demo mode (`-demo YES`, and `-appearance dark` or `light` on iOS
and macOS), so no picture shows a real bridge or room.

- App Store: `fastlane/screenshots/ios/en-US` holds the iPhone 6.9-inch and the iPad 13-inch set (App
  Store Connect tells them apart by their pixel size), `fastlane/screenshots/mac/en-US` the Mac set.
- Google Play: `fastlane/metadata/android/en-US/images` holds `icon.png` (512 x 512),
  `featureGraphic.png` (1024 x 500, drawn by `tools/feature_graphic.swift`) and the folders
  `phoneScreenshots`, `sevenInchScreenshots` and `tenInchScreenshots`. Play refuses a picture whose long
  side is more than twice its short side.
