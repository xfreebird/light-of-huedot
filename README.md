# Light of Huedot

Light shows for Philips Hue lights. Three native apps that behave the same way:

- `ios/`: Swift and SwiftUI, one Xcode project with two apps built from the same code:
  - iOS 17 or later (iPhone, iPhone Duo and iPad)
  - macOS 14 or later
- `android/`: Kotlin and Jetpack Compose (Android 8.0 or later; phones, foldables, tablets and resizable
  windows)

Each app finds the Hue Bridge on the local network, pairs with it once (you press the button on the bridge),
and then plays one of seventeen built-in shows, or a show you made yourself, in a room, a zone or the whole
home. A demo mode plays every show on screen without touching a light.

Around the shows:

- **Live Sound**, a show that follows the microphone: the note sets the colour, the loudness the brightness.
- **Siri, Shortcuts and an on-device assistant** on iOS and macOS; **AppFunctions, launcher shortcuts and
  links** on Android.
- **A Live Activity** on iOS, **a menu bar item** on macOS and **an ongoing notification** on Android for
  the show that is playing, each with a way to stop it.
- **One file of texts** for all three apps, `strings/strings.json`.
- **A light and a dark appearance**, see "Appearance".

Website, privacy policy and support: <https://xfreebird.github.io/light-of-huedot/> (the `docs/` folder).

## The seventeen shows

| Show | What it does | Pattern |
| --- | --- | --- |
| Aurora | Greens, teals and violets drifting like northern lights | wave |
| Sunset Drift | Amber, coral and magenta changing very slowly | wave |
| Ocean Tide | Blues and cyans rising and falling from light to light | wave |
| Rainbow Wheel | The full colour wheel spread across the lights, turning | wave |
| Campfire | Warm oranges that flicker and dip at random | flicker |
| Thunderstorm | A dim stormy sky with sudden white strikes | lightning |
| Running Dot | One bright dot bouncing end to end with a fading tail | chase |
| Disco Pulse | Saturated colours jumping on a steady beat | beat |
| Starlight | A dark blue night where single lights twinkle | sparkle |
| Fireworks | Quick colourful bursts in a dark room | sparkle |
| Lava Lamp | Each light wandering through reds, oranges and purples | lava |
| Zen Breath | The whole room brightening for 4 s and dimming for 6 s | breathe |
| Yoga | Sage, peach and lavender gliding gently from light to light | wave |
| Meditation | Deep indigo and violet, dim and barely moving | lava |
| Rock | Red, white and electric blue on a driving beat | beat |
| Gratitude | A warm golden room where single lights bloom in rose and amber | sparkle |
| Live Sound | The lights follow what the microphone hears (see below) | sound |

Every show has a speed (0.25× to 2×) and a brightness (10 % to 100 %) setting, remembered per show. Live
Sound has only brightness: it answers as fast as the lights allow. Thunderstorm, Disco Pulse, Fireworks and
Rock contain flashes, and Live Sound jumps with a clap or a drum; the apps say so on those shows, and
abrupt changes are held below three per second at any speed.

The show definitions live in `ios/LightOfDot/Shows/ShowCatalog.swift` and in
`android/app/src/main/java/com/lightofdot/app/shows/ShowCatalog.kt`. They hold the same ids, colours, texts
and timings; change both when you change one.

## Your own shows

"New show" on the home screen opens the editor. A show is a row of up to 24 steps that play in order and
repeat. Each step has:

- a **length**, from 0.3 s to 60 s;
- a **fade**: how much of that length the lights spend gliding to the step's colours before they hold
  (none at all makes the step a jump);
- one to six **colours**, each with its own brightness or switched off. One colour goes to every light;
  several repeat along the lights in order, so shifting the colours from step to step makes them travel.

The editor shows the selected step on a row of dots and can preview the whole show on screen before any
light is touched. Saved shows appear under "Your shows", play like the built-in ones, and are stored on the
device (on iOS and macOS in your iCloud as well, see "iCloud" below). A step that is too short for the number of lights plays as fast as the bridge allows, and the
editor says so. A show with quick jumps gets the same flash notice as the built-in ones.

## Sharing a show (iOS and macOS)

A show made in the editor has a Share button on its screen and in the editor; the editor shares the show
as it stands there, saved or not. It hands the system's share sheet, on a Mac the share menu, two lines of
text: the show's name and a link. The link holds the show itself, its name and its steps and nothing else,
so no server and no account is involved. `spec/show-link.md` describes the format. It is the same on
Android, so a link made on one kind of phone opens on the other.

To take a show in, "Add from a link" on the home screen (on a Mac also in the File menu) takes a pasted
link, or the whole pasted message, and a `lightofhuedot://import/<token>` link opens the app by itself.
Either way the app shows the name, the length and a preview, and asks before it adds anything:

- adding makes a new show; it never replaces one;
- nothing plays because a link arrived;
- a show you already have (the same name and the same steps) is opened and not added twice;
- a link that cannot be read gives one message and changes nothing.

The first time a link opens the app from somewhere else, iOS itself asks "Open in "Light of Huedot"?".
That also happens with `xcrun simctl openurl` on a simulator, and until the question is answered the link
has not reached the app.

A link is a stranger's data: it goes through one decoder with fixed limits
(`ios/LightOfDot/Shows/ShowLink.swift`), and the decoder's tests read `spec/show-link-vectors.json`.

A link from the community gallery can name a sound beside its show (`spec/community-sound.md`); what the
Apple apps do about it is under "A sound for a show". A link the app makes with Share never names one.

## iCloud (iOS and macOS)

The shows you make are kept in your iCloud as well, so they appear on your other Apple devices that use the
same iCloud account, and so are the sounds you give to shows. Settings has the switch, "Keep my shows in
iCloud", and it is on to begin with.

- **What is kept there:** the shows you made or added from a link, that is their names and steps. They go
  into iCloud's key-value store for this app (`NSUbiquitousKeyValueStore`, key `shows.v1`), which belongs
  to your iCloud account. There is no server of ours and no account to make.
- **The sounds of shows** go the same way, for built-in shows as well as your own (`spec/show-sound.md`,
  section 4). The key-value store says which shows have a sound (key `sounds.v1`: the name the file had,
  its volume, its size and its SHA-256; or, for a built-in show, that its sound was switched off or is the
  one that came with the app again), and the audio file itself is a record in your private iCloud
  database (CloudKit, container `iCloud.com.xfreebird.lightofhuedot`), which only your own devices can
  read. More under "A sound for a show".
- **What is not:** the bridge and its key, the room you chose, the speed and brightness you set for a
  show, how loud a sound that came with the app plays, the appearance and the other settings. Every device pairs with the bridge itself.
- **When devices differ,** each show is settled by itself and the newer change wins. A show deleted on one
  device is deleted on the others; the deletion is remembered for 90 days, so that a device that was away
  for a while does not bring the show back.
- **Switched off,** the app neither reads nor writes iCloud, and the shows on the device stay. What is
  already in iCloud stays too, so other devices keep their shows. Switched on again, the two are merged.
- iCloud gives this store one megabyte, room for about two hundred shows of the largest size and far more
  ordinary ones. Shows that no longer fit stay on the device, and Settings says so.
- A device that is not signed in to iCloud keeps its shows and their sounds to itself, and Settings says
  so.
- The Apple TV app reads the same store and the same database and never writes to either; it has no
  switch. The watch app does not use iCloud: the iPhone app tells it which shows there are, your own
  included.

The merge is `ShowSync` in `ios/LightOfDot/App/ShowSync.swift`, and for the sounds `SoundSync` beside it;
their tests run two devices against one stand-in store, and for the sounds against a stand-in for the
database (`SoundCloud`) as well. Syncing between two real devices has not been seen yet: simulators have
no iCloud account.

The apps carry the entitlement `com.apple.developer.ubiquity-kvstore-identifier`, and for the sounds
`com.apple.developer.icloud-container-identifiers` with the container and
`com.apple.developer.icloud-services` with `CloudKit`, so the App ID needs the iCloud capability with
CloudKit and that container (`fastlane/SIGNING.md` has the record's type and fields). A Debug build of the
Mac app, signed to run on this Mac only, leaves all three out, because macOS does not start an app that
has them and no provisioning profile; such a build keeps its shows and sounds on the Mac. A Release build
of the Mac app has them and so has to be signed with a team
(`ios/LightOfDotMac/LightOfDotMac-Release.entitlements`).

CloudKit ends an app that asks for a container it is not entitled to, so the app looks at what it was
built with before it makes its first CloudKit object (`CloudEntitlement` in
`ios/LightOfDot/Sound/CloudKitSounds.swift`): a Mac app at its own signature, an app in a simulator at
the entitlements in its executable, an app on a device at its provisioning profile. A build without the
entitlement (the Mac Debug build, a simulator build made with `CODE_SIGNING_ALLOWED=NO`, a build signed by
another team that has no such container) runs as before and keeps every sound on the device it was added
on. A simulator build signed to run locally, which is what `xcodebuild test` makes, has the entitlements
and no iCloud account, which to the app is a device that is not signed in.

## Live Sound

Sing, talk, whistle or play music near the device and the lights follow. The app listens in windows of
2048 samples, finds the note with the McLeod pitch method and measures the loudness:

- the **note** sets the colour. One octave is one turn of the colour wheel with A (110, 220, 440 Hz…) at
  red, so a note has the same colour in every octave;
- the **loudness** sets the brightness, between a dim resting level and the brightness you chose;
- a sound without a clear note, such as a clap, keeps the last colour and washes it out;
- in silence the lights settle, dim, in the last colour.

One light is updated every 125 ms, in turn, which is as fast as a bridge passes commands on, so a sound
sweeps across the room. A light brightens quickly (120 ms) and dims slowly (350 ms), and no light gets a
new target more often than every 350 ms, however few lights there are.

**Privacy.** Sound is analysed on the device, in memory. Nothing is recorded, stored or sent anywhere. The
microphone is on only while Live Sound plays. On iOS and Android that also means only while the app is on
screen: the show pauses when you leave the app. On a Mac the show carries on behind other windows, so it
can follow music from another app, and the system's microphone indicator stays lit until you stop it. The
first Play asks for permission; if it is refused the show does not start and the app says where
to allow it. The preview on the show's screen plays a made-up tune and does not use the microphone.

The analyser and the pattern are in `ios/LightOfDot/Sound/` and in `android/.../sound/` with
`SoundPattern` in `android/.../shows/Patterns.kt`. They hold the same numbers; change both when you change
one.

## Illustrations

Every show has a small drawing in its own colours, and all shows made in the editor share one. The drawings
are vector outlines on a 120 × 80 canvas, defined once in `tools/illustrations.py`. Running

```sh
python3 tools/illustrations.py              # writes the Swift and Kotlin data files, and four pictures for Android's list of widgets
python3 tools/illustrations.py preview      # also writes tools/preview.svg to look at
python3 tools/illustrations.py preview 2.5  # the same, as the drawings look 2.5 seconds in
```

rewrites `ios/LightOfDot/UI/IllustrationData.swift` and
`android/app/src/main/java/com/lightofdot/app/ui/IllustrationData.kt`. Do not edit those two by hand.
A new built-in show needs a drawing with the show's id in that script.

The drawings move: waves roll, flames flicker, the wheel turns, the heart beats. Each outline can carry
one movement, either a `sway` (back and forth) or a `loop` (from one end to the other, then again), which
shifts, turns, scales or fades it. Every movement repeats without a visible jump, and none flashes. The
sums are in `tools/illustrations.py`, `ios/LightOfDot/Core/Motion.swift` and
`android/.../core/Motion.kt`; keep the three in step. The picture stands still when Reduce Motion (iOS)
or "Remove animations" (Android) is on.

The movement is made to cost next to nothing:

- **iOS and macOS:** every outline is a layer, and its movement is handed to Core Animation once as a repeating
  animation. The system's compositor then moves the layers; the app draws nothing and runs no code while
  a picture plays. Measured in the simulator with six pictures on screen: the app went from 13–28 % of a
  processor core (redrawing a canvas 30 times a second) to 0 %.
- **Android:** each moving piece of a picture is drawn once into a layer of its own, and a new frame only
  shifts, turns, scales or fades those layers; nothing is drawn again. One clock steps every picture on
  screen 20 times a second, or 30 if something in it moves quickly, and sleeps in between. Measured in the
  emulator on a phone's home screen: the render thread went from 13.8 % to 5.3 % of a processor core and
  the main thread from 4.7 % to 3.3 %. A tablet with all seventeen pictures on screen: 7.8 % and 5.2 %.
  Not measured on a device yet.

On both, a picture stops when it leaves the screen or the app leaves the foreground.

## Several places at once (Apple apps)

A show plays in a place: a room, a zone or the whole home. On iPhone, iPad, Mac, Apple TV and Vision Pro
more than one place can play at the same time, each with its own show. The rules are in `spec/rooms.md`;
this is how the Apple apps look with them.

- **The current place.** The chip at the top of the home screen names the place the screens act on. Play
  starts a show there. Choosing another place stops nothing.
- **With one room nothing is new.** The bar at the bottom of the home screen shows the one show that plays
  and stops it, as before. Only when there are two places that share no light does a show's screen get
  a small button beside Play that leads to the list of places.
- **With shows in several places** the bar lists them in the order they were started, each with its own
  Stop, under a line that says "Playing in 2 places" and has "Stop all". Tapping a row makes its place the
  current one and opens the show's screen, which then shows what plays there. More than three are cut to
  the three started last; the list of places has every one, each with what it plays and a button that
  stops it.
- **A light is driven by one show at most.** A zone and its room, or the whole home and any room, share
  lights. Starting a show in a place stops the shows of the places that share a light with it; the lights
  the new place did not take are put back, and the ones it took go back to what they were before any show
  when the new place stops.
- **One bridge, one budget.** A bridge has one queue of commands. Every show paces its fades by all the
  lights of all places that play on its bridge, so with twice the lights each fade is twice as long, and
  starting or stopping one place drops only what waited for that place's lights.
- **Speed and brightness** belong to the show, so a show that plays in two places changes in both.
- **Demo mode** has three places that share no dot: "Demo room" with six dots, "Demo kitchen" with four
  and "Demo bedroom" with three.

The bookkeeping (which place plays what, and whose record of a light it is) is `PlaceBoard` in
`ios/LightOfDot/Shows/PlaceBoard.swift`; `AppModel` keeps one engine for each playing place.

## Several bridges (Apple apps)

The iPhone, iPad, Mac, Apple TV and Vision Pro apps can be paired with more than one Hue Bridge and treat
their rooms and zones as one list of places. The rules are in `spec/bridges.md`. With one bridge every
screen and every answer is what it was; only "Add a bridge" in Settings is new.

- **Settings** lists the bridges in the order they were paired, each with how it is doing, its address, id
  and number of lights, and Disconnect. A bridge that cannot be reached has "Try again"; one that no
  longer accepts the app has "Pair again", which leaves the others alone. "Add a bridge" opens the same
  search as the start. A bridge that is paired already is shown there as "Paired" and cannot be chosen.
- **The list of places** is grouped by bridge. All the lights of a bridge are a place named after that
  bridge. A bridge that cannot be reached or wants to be paired again has no places for as long as that
  lasts; what is wrong and the way out stand in their stead, and on the home screen.
- **Names.** Two bridges of the same name are written with the end of their ids: `Hue Bridge · 1A2B3C`.
  Where a place is named by itself (the chip on the home screen, the Lock Screen, an answer from Siri) its
  bridge comes with it only when another bridge has a place of that name: "Kitchen (Upstairs)".
- **Each bridge by itself.** Each has its own connection, its own queue with the whole budget, and its own
  count of failed commands. Eight in a row that fail stop the shows of that bridge's places; the others
  play on. Carrying shows on and taking them over goes on with each bridge at the same time.
- **Disconnecting** a bridge removes its key and the app's scenes there and stops the shows of its places
  only. If the current place was one of them, the first room of the first bridge that is left becomes the
  current one. Disconnecting the last bridge leads back to the first screen.
- **An update** from a version that knew one bridge keeps that bridge, its key and the current place.
  Shortcuts that name a place go on meaning the same one.
- **Demo mode** is one bridge that is not there. Started with `-demoBridges 2` (Debug builds) it has two:
  the first with the demo room and the demo kitchen, the second with the demo bedroom.

A place is identified by its bridge's id and its own id there (`PlaceID` in
`ios/LightOfDot/Hue/HueModels.swift`). One bridge with its connection, queue and state is a `BridgeLink`
(`ios/LightOfDot/Hue/BridgeLink.swift`), and what places are called is `PlaceList`
(`ios/LightOfDot/Shows/PlaceList.swift`). The list of bridges stays on the device: it is not in iCloud.

## A sound for a show (Apple apps)

A show can have a sound: an audio file that plays in a loop for as long as the show plays. The rules are
in `spec/show-sound.md`; this is how iPhone, iPad, Mac and Vision Pro do it. Every built-in show but Live
Sound comes with one (see "The sounds that come with the app, and silence" below); the others have the file
you give them. An Apple TV has no way to pick a file: it plays the sounds that come with the app and those
that iCloud brings from the other devices.

- **On a show's screen**, under speed and brightness, "Add a sound" opens the system's file picker for
  audio files. The app copies the file into a folder of its own and plays the copy, so the original can be
  moved or deleted. A file over 100 MB, or one the device cannot play, is refused with a message. With a
  sound the card shows the file's name, a volume, "Choose another file" and a button that removes it. Live
  Sound has no such card: it listens, and would hear itself.
- **It starts and stops with the show**, fades in and out over half a second, and loops without a gap.
  One sound at a time: with several places playing, it is the sound of the show started last among those
  that have one, and when that show stops the one before it comes back from its beginning.
- **AirPlay.** Beside the sound, iPhone, iPad and Mac have the system's button for choosing speakers.
  visionOS has no such button for apps; there the speakers are chosen in Control Centre.
- **The system's controls** (Control Centre, the Lock Screen, the Mac's Now Playing) show the show's name
  and where it plays, with the show's own picture, and can pause and stop it. Pausing there pauses the show in that place as well; its
  screen then says "Paused" and has "Carry on".
- **In the background.** While a sound is heard, iOS, tvOS and visionOS keep the app running, so the app goes
  on playing the lights itself with the screen locked, or on Apple TV behind other apps (`UIBackgroundModes: audio`). A show without a
  sound, one whose sound is switched off or turned down to nothing, and one whose sound another app or a
  phone call has taken, is carried on by the Hue Bridge instead (see "A show goes on without the app").
  After a phone call the sound comes back when the app is opened.
- **Where it is kept.** The copies and what is kept about them (name, volume) are in
  `Application Support/<bundle id>/Sounds`, which no backup takes along. Nothing of it is in a show link
  or in the app's settings. Deleting a show deletes its sound.
- **On your other Apple devices.** With "Keep my shows in iCloud" on, a sound follows its show to your
  other Apple devices (see "iCloud"). The device it is added on sends the file first and writes down
  that the show has it afterwards, so no device is ever told of a file that is not there. The others
  fetch it at their next launch, when they come to the front or when iCloud says something changed, and
  keep it only if it is the very file (its SHA-256 is compared); until then the show's screen says that
  its sound is on the way, and the show can be played. Changing the volume sends only the new volume.
  Removing a sound, or deleting its show, removes it everywhere.
- **When iCloud cannot take it,** the sound stays on the device it was added on and nothing else
  changes: with the switch off or no iCloud account, without a network (it is sent later), when your
  iCloud storage has no room, and when the file is larger than 50 MB. For the last two Settings says so
  under the switch. 50 MB is the one figure Apple has published for the file of a CloudKit record (in
  the reference of CloudKit's web services); the app's own limit for a sound stays 100 MB.
- **Apple TV** plays a show's sound through the TV, at the volume it was given, and its show screen
  names the sound and has a switch, "Play this show's sound", for this Apple TV alone: the other devices are
  told nothing. Its Settings have "Play sounds with shows" for all of them. It keeps the fetched files among its caches, the one place tvOS lets an app keep
  files, and tvOS may empty that: what is gone is fetched again at the next launch and when its show
  starts. The show starts at once, and the sound joins when it is there.
- **A show from the community gallery** can come with a sound (`spec/community-sound.md`). The sheet
  that offers the show then says so, with the file's size, and has two buttons: "Add with its sound" and
  "Add without the sound". Nothing is fetched before that choice. With the sound, the show is added and
  the file is fetched from `https://xfreebird.github.io/light-of-huedot/community/sounds/`: only the
  file's name comes from the link, the request carries no cookies and nothing about you or the device,
  it follows no redirect to another host, and it ends as soon as more bytes arrive than the link
  promised. The file is kept only if it has exactly the promised size and SHA-256 and the device can
  play it; from then on it is the show's sound like one you picked, and goes to your other devices the
  same way. If any of that fails the show stays, and its screen says that the sound could not be
  fetched, with "Try again" and "Leave it"; that offer stays on the device until you choose. It works in
  demo mode. This is the only time the app asks the website for anything.
- **A sound that is gone or damaged** does not stop the show: it plays silently and its screen says that
  the sound is missing.

**The sounds that come with the app, and silence.** The files are in the repository once, in
`sounds/builtin`. The Xcode project refers to that folder and puts it as it is into the apps for iPhone and
iPad, Mac, Apple TV and Vision Pro (`ios/project.yml`), not into the watch app or the widgets. The app's list
is `ios/LightOfDot/Shows/BuiltInSounds.swift`, and `BuiltInSoundTests` holds it, `sounds/builtin/sounds.json`
and the files in the built app together.

- A built-in show's screen names its sound "The sound that came with the app" and has the switch "Play this
  show's sound", a volume, and a button to choose a file of your own in its place. With a file of your own
  the card names the file, and a second button goes back to the sound that came with the app, which deletes
  your copy. If your copy is gone, the show plays without a sound and its screen says so, until you choose
  the file again or go back.
- Settings has "Play sounds with shows", on unless it is switched off. Off, no show makes a sound and every
  show keeps the sound it has. The switch belongs to the device.
- Only a sound that is heard counts. A show whose sound is switched off or turned down to nothing, and every
  show while sounds are off in Settings, is a show without a sound: nothing in Now Playing, no audio session,
  nothing that keeps the app running, and with the screen locked the Hue Bridge carries it on. That holds
  from the moment it is switched, also while the app is in the background. It is one place in the code,
  `AppModel.heardSound(for:)`.
- No sound begins while the app is off screen, unless one is heard there already: iOS would not let it. A
  show started from the watch or by Siri then goes to the bridge, and its sound starts when the app is opened.
- iCloud has an entry for a built-in show only when something was changed: `"x": true` for a sound that was
  switched off, `"b": true` after going back to the sound that came with the app, or the entry of a file of
  your own. That a sound is switched off is not forgotten after 90 days, because without its entry the sound
  would be on again. A version of the app from before these sounds does not know `"b"`: it keeps the file
  it has, until it is updated.
- The files are MP3s made to loop (`tools/starter_sounds.py`). `AVPlayerLooper` leaves out the samples an MP3
  has before and after its sound, so the turn is exact; `BuiltInSoundTests` takes the samples from the player
  at volume 0 and counts none between the end of a turn and the beginning of the next.

What decides which sound plays is `SoundDirector`, and what is kept is `SoundLibrary`, both in
`ios/LightOfDot/Shows/ShowSound.swift` and free of any audio framework; the player is
`ios/LightOfDot/Sound/ShowSoundPlayer.swift`. The microphone of Live Sound and the player share one audio
session on iOS, which `AudioSessionDesk` sets up for whichever of them is in use. What goes to iCloud and
what is fetched from it is decided by `SoundSync` (`ios/LightOfDot/App/SoundSync.swift`), which knows
neither iCloud nor files; CloudKit is behind the protocol `SoundCloud` (`CloudKitSounds`), and the website
behind `SoundFetcher` (`WebSoundFetcher`), so the tests replace both and none of them needs an account or
a network. A link's sound is read by `ShowLink.sound(in:)` into a `CommunitySound`, and its tests read
`spec/community-sound-vectors.json`.

## A show goes on without the app (Apple apps)

A show is sent from the device, light by light. An iPhone, an iPad, an Apple TV and a Vision Pro suspend
an app soon after it leaves the screen, and a Mac app is gone when it quits or the Mac sleeps. So that
the lights do not stop then, the Hue Bridge carries the show on by itself (`spec/on-the-bridge.md`): the
show's colours drift across the lights at the show's pace. Its steps, flashes and beats, and its sound,
are there only while the app plays; they come back when it does.

- **The scene.** In each room or zone it has played in, the app keeps one scene named "Light of Huedot".
  When a show starts, once its first changes have been sent, the app puts the show into that scene: its
  colours as the scene's palette, its pace as the speed, and a mark of eleven letters and digits chosen
  anew for every start. "All lights" has no scene of its own and uses those of the rooms. An assistant
  linked to the Hue account, such as Alexa, may announce the scene once. Disconnecting the bridge in
  Settings deletes the app's scenes; nothing else does. The built-in shows' colours and pace are in
  `spec/bridge-shows.json`; a show from the editor gives the colours of its steps (nine at most) and a
  pace from how long a step lasts.
- **Handing over.** When the app cannot keep playing it recalls the scene, one request for each place and
  one a second for the bridge, and from then on sends those lights nothing. That is: on iPhone, iPad and
  Vision Pro when the app goes to the background or the device locks, and on Apple TV when the app leaves
  the screen, unless a sound that is heard keeps the app running; on a Mac when the app quits or the Mac
  goes to sleep (quitting waits for it, three seconds and one more for each place, eight at most; sleep
  is held for as long). A show you paused is not handed over, and Live Sound never is: it needs the
  microphone. "All lights" is handed over as its rooms and is its rooms from then on.
- **While the bridge has it** the place counts as playing. The app's screens, the Live Activity and the
  watch say "On the bridge" where they would say Playing or Paused, and Stop works everywhere, also from
  the Lock Screen and from Siri with the app closed: every light is written its colour and brightness
  again, which is what ends the drift, and a light that was off before is switched off after that.
- **Taking over.** When the app is on screen again (a Mac: when it starts or wakes) it asks the bridge
  twice, for the scenes and for the lights, and decides for each place: if nobody touched it, the app
  plays the show again from its beginning; if someone used the lights since, the show is over there, and
  the lights that still drift are given what they had before the show without being switched on or off.
  A bridge that does not answer is asked again, and the place stays "On the bridge" meanwhile.
- **The switch** "Shows go on without the app" in Settings is on by default. Off, nothing is handed over
  and no scene is made or written: a show pauses when the app leaves the screen, and quitting the Mac
  app stops it and puts the lights back, as before. If a bridge refuses the show or does not answer as
  the app leaves, the show pauses, and Settings says that the bridge could not carry it on.
- **Demo mode** has no bridge: a show that was playing when the app was left plays again from its
  beginning when the app is back.
- **Two devices in one room.** The show that was started last has the lights. While the app plays it reads
  the bridge's scenes every three seconds; when another device's mark stands in a scene that shares a light
  with the place, the show ends here, the app says so, and nothing more is sent to those lights. A place
  that was paused looks first and carries on afterwards. The decision is in
  `ios/LightOfDot/Shows/TwoDevices.swift`, with the cases of `spec/two-devices-vectors.json`. A device with
  the switch above off gives way too, but others cannot see that it started a show.

What the app handed over (place, show, mark, when it started, what the lights were before) is kept on the
device, outside any backup, and is not synced. The pure parts, what the bridge is given for a show and
the take-over decision, are in `ios/LightOfDot/Shows/OnTheBridge.swift` and are tested with the cases of
`spec/on-the-bridge-vectors.json`, which `tools/on_the_bridge.py` writes; the scene is in
`ios/LightOfDot/Hue/HueScenes.swift`.

## Siri, Shortcuts and the assistant (iOS and macOS)

The iOS app offers its shows to Siri, Spotlight, the Shortcuts app and the Action button through App
Intents, and the Mac app offers the same to Siri, Spotlight and Shortcuts on the Mac. Nothing has to be
set up; the phrases work once the app has been opened:

| Say | What happens |
| --- | --- |
| "Play Aurora in Light of Huedot" | Opens the app and starts the show in the current place |
| "Stop Light of Huedot" | Stops every show and puts the lights back, without bringing the app forward |
| "Set Light of Huedot brightness" | Asks for 10 to 100 percent and applies it to the show that is playing |
| "What is playing in Light of Huedot" | Says which show is playing and where |
| "Ask Light of Huedot" | Asks what you would like and hands it to the assistant (below) |
| "Open Yoga in Light of Huedot" | Opens the show's screen without starting it |

Shows made in the editor answer to their own names. Playing opens the app where the system lets it,
because only the app plays a show in full. Where it cannot open (the device is locked, the request came
from a shortcut that runs by itself), from iOS 26 the show is put on the Hue Bridge, which carries it on
from the first moment (see "A show goes on without the app"); Live Sound, demo mode and "Shows go on
without the app" switched off ask you to open the app, and a show the bridge does not take is stopped
again with its lights put back. Stop and "What is playing" also know a show the bridge carries.

**Shortcuts.** The Shortcuts app has seven actions: Play Light Show, Stop Light Show, Set Light Show
Brightness, Set Light Show Speed, Get Playing Light Show, Open Light Show and Ask for a Light Show. A show
is a value there, with a name, a tagline and whether it was made in the editor, so a shortcut can find
shows, filter and sort them, pass one from action to action, and start one from an automation.

**Places.** Play Light Show, Stop Light Show and Get Playing Light Show take an optional Place: a room or
zone of a bridge, found by its name. Without one, Play starts in the current place, Stop stops every
show, and Get Playing answers for the current place, or else for the show that was started last. With
one, Play starts there and makes it the current place, and Stop stops that place only. A place no bridge
has is refused; a request never falls back to another place. With several bridges each place is offered
with its bridge's name. A name that several bridges have means the place on the bridge of the current
place; when that bridge has none of that name, the system asks which one is meant. Brightness and speed belong to a
show, so those two actions name a show and no place.

**The assistant.** "Ask for a show" (the sparkle button on the home screen, the Shortcuts action, or "Ask
Light of Huedot") takes a request in your own words: "something calm for reading", "a sunset on the
beach", "make it dimmer", "stop". It runs on the device, on Apple's Foundation Models framework; what you
type or say does not leave the device, and there is no account or key. The model has four tools: play a
show, stop, change brightness and speed, and make a new show of two to eight steps, which is saved under
"Your shows". It needs iOS 26 or macOS 26 and a device with Apple Intelligence switched on and ready.
Without them the screen says what is missing, and the rest of the app works as before. The model does not
run in the simulator.

The code is in `ios/LightOfDot/Intents/` and `ios/LightOfDot/Assistant/`. The apps run on iOS 17 and
macOS 14; newer systems add to them:

| System | Adds |
| --- | --- |
| iOS 17, macOS 14 | App Shortcuts, Siri phrases with show names, Shortcuts actions; the Live Activity (iOS), the menu bar item (macOS) |
| iOS 18, macOS 15 | Shows listed in Spotlight |
| iOS 26, macOS 26 | The assistant, on devices with Apple Intelligence; Play declares how it runs (`supportedModes`): in front on a Mac, in the background or in front on iOS, where it decides when it runs |
| iOS 27.1 | Layouts that follow the fold of iPhone Duo |

## Assistants, shortcuts and links (Android)

- **AppFunctions.** The app describes six functions to the system with `androidx.appfunctions`:
  `listShows`, `listPlaces`, `getPlayingShows`, `playShow`, `stopShow` and `setShowBrightness`. An assistant
  on the device that supports AppFunctions (Android 16 and later) can call them for the user. Whether and
  when it does is up to that assistant. `playShow` and `stopShow` take an optional place, by the id or the
  name `listPlaces` gives: without one, a show starts in the place chosen in the app and Stop stops every
  show; a name no bridge has is refused. With several bridges `listPlaces` gives each place the name of its
  bridge, and a name that several bridges have means the place on the bridge of the place chosen in the app;
  when that bridge has none of that name the request is refused, and the answer says that the id tells
  which place is meant. `getPlayingShows` answers with every place that plays. The code is in
  `android/.../assistant/ShowAppFunctions.kt`.
- **Launcher shortcuts.** Press and hold the app's icon: "Stop the show", which stops every show, and the
  three shows played most recently, which start in the place chosen in the app.
- **Links.** `lightofhuedot://show/<id>` opens a show's screen, on iOS as well. A link never starts a show.
  `lightofhuedot://import/<token>` carries a show somebody shared: the app shows it and asks before adding
  it (see "Android", below).

## While a show plays

**iOS: Live Activity.** Starting a show starts a Live Activity, on the Lock Screen and in the Dynamic
Island: the show's name and colours, where it plays, and a Stop button that works without opening the app.
When the app leaves the screen the Hue Bridge carries the show on, and the Live Activity then says where
with "On the bridge" ("Kitchen · On the bridge"), its clock running on; that is written before the app
is suspended. Its Stop button stops a carried show too. A show the bridge does not carry (Live Sound, or
with "Shows go on without the app" off) pauses, and the Live Activity says "Paused. Open the app to carry
on." While the sound of a show is heard the app keeps running and plays every show itself with the
screen locked (see "A sound for a show"). An activity that outlived the app is kept and brought up to
date at the next start. It ends when the last show stops. With shows in several places there is still one Live
Activity: the Lock Screen lists up to three places, the ones started last, each with its own Stop button,
under "Playing in 2 places" and "Stop all"; the Dynamic Island, which has room for one, shows the place
started last with the number of the others ("Kitchen +1") and a button that stops all. A tap on a place
opens its show in the app. The views are in the widget extension, `ios/LightOfDotWidgets/`.

**iOS: home screen widgets** (`spec/widgets.md`). "A show" (small) has one show with its picture and a
button that starts and stops it; "Light shows" (medium) has four, under a line that says what plays, with a
Stop button. The shows and the place are chosen in the widget's settings. A start button wakes the app in the
background, and the Hue Bridge carries the show on from the first moment; with "Shows go on without the app"
off, and in demo mode, it opens the show's screen instead. The widgets are in
`ios/LightOfDotWidgets/ShowWidgets.swift`. What they know the app writes into the app group
`group.com.xfreebird.lightofhuedot` (`ios/Shared/WidgetState.swift`, `ios/LightOfDot/Live/WidgetDesk.swift`): the
person's own shows, the names of the places, what plays; no key and no address of a bridge. A build that is
not signed for the group has widgets that start shows and do not know what plays.

**macOS: menu bar item.** A Mac does not suspend an app behind other windows, so a show keeps playing
there, also after the window is closed. For as long as a show plays, the menu bar has an item with the
show's name, where it plays, Stop Show and Open Light of Huedot. With shows in several places it lists
each with "Stop in Kitchen", and has Stop All Shows. Stop Show is in the Show menu as well (⌘.), where it
stops everything that plays. Closing the window quits the app only when nothing is playing. Quitting in
the middle of a show hands the shows over to the Hue Bridge and waits for that; a show the bridge does not
take, and every show when "Shows go on without the app" is off, is stopped first and its lights are put
back. Sleep hands over as well, and the app takes the shows over when it starts and when the Mac wakes. While a show plays the app asks the system not to
slow it down; with "Keep this Mac awake during shows" on, the Mac and its display stay awake too.

**Android: ongoing notification.** A show keeps playing when you leave the app or the device locks. It runs
in a foreground service of the type `connectedDevice`, with a notification that says what is playing and
where and has a Stop button. On Android 16 and later the notification asks to be shown as a Live Update;
the system decides whether it is. When the app can no longer play, because it was closed from the recent
apps, or because notifications are not allowed and it left the screen, the Hue Bridge carries the show on
by itself (see "A show goes on without the app" under "Android", below); with that switched off in
Settings the show stops, or pauses, as it did before. Live Sound always pauses in the background,
because it listens only while the app is on screen. With shows in several places there is still one
notification: it names the show started last and its place with the number of the others ("Kitchen +1"),
lists every place with its show when it is opened out, and its one button is "Stop all". While a show's
sound plays the notification is a media notification instead (see "Android", below).

## The intro

When an app is started, the scene of its icon comes together: the sphere lights up, the ring appears and the
four small spheres sweep round it, behind the sphere and in front of it, to where the icon has them; then the
first screen fades in. It takes a little over two seconds, a tap, a click or a key ends it, and the app gets
ready underneath in the meantime. With less motion asked for in the system's settings nothing moves: the
scene fades in at rest. Apple Watch has no intro.

`spec/intro.md` is the contract, with the scene's numbers and the motion's formulas. `tools/intro.py` is the
reference: `python3 tools/intro.py vectors` writes `spec/intro-vectors.json`, the moments each app's tests
compare its own code with (`IntroMotion` in Swift and Kotlin), and `check` fails when that file is out of
date. Start an Apple app with `-intro NO`, the Android app with `--ez intro false`, or the Linux app with
`--no-intro`, to go without it; the pictures for the stores and the tests do. A build made for development
holds the intro at one moment with `-introAt 1.2` (Android: `--ef introAt 1.2`, Linux: `--intro-at 1.2`),
which is how the apps' intros are compared with each other.
The website plays the same scene on its first page (`docs/assets/intro.js`, `?intro-at=1.2` holds it).

## Appearance

Settings has an Appearance choice: System follows the device, Light and Dark override it. The tint is a
blue indigo, darker on a light page (`#3D4ED8`) and lighter on a dark one (`#8C9EFF`) so text and buttons
keep at least 4.5:1 contrast. The stage that previews the lights and the show pictures stay dark in both,
because lights glow on dark.

**Liquid Glass.** On iOS 26, macOS 26 and tvOS 26 or later the apps use the system's glass where the
system itself has it. The bars and their buttons are the system's and need nothing. What the app draws to
lie over the page or to be pressed is glass too: the bar that says what plays, Play and Stop and the
button for the place beside them (which float over the page on a phone), the chip for the place and the
two buttons of the home screen's heading, and the buttons of a show's sound, the AirPlay button among
them. A sheet that leaves part of the screen free, such as the list of places, is left as the pane of
glass the system makes it. On Apple TV the buttons of the home screen's bar and of a show's screen are
glass. The cards of the other screens, the stage and the pictures are what their page is about and stay
as they were. Earlier systems (iOS 17 to 18, macOS 14 and 15, tvOS 17 and 18) look exactly as before, and
a Vision Pro has a glass of its own. With Reduce Transparency on, the system makes its glass solid and the
strip behind the play button is back. The few helpers are at the end of `ios/LightOfDot/UI/Theme.swift`,
each behind `#available(iOS 26.0, macOS 26.0, tvOS 26.0, *)`.

**The tiles of the home screen** are glass too on iPhone, iPad and Mac from iOS 26 and macOS 26
(`ios/LightOfDot/UI/Tiles.swift`): each tile is one piece of glass with a little of the tile's own colour
in it, the picture stands in from its edge with corners that follow the glass's, and the name is written
on the glass. The tiles of a grid are drawn together in one glass container. A touch is answered by the
glass itself. Glass over a flat page is a grey card, so the page behind the tiles has three soft fields
of colour: the colours of the show that plays, or the app's own while nothing does. The fields stay in
place while the tiles pass over them, are plain gradients drawn once, and are weak enough that a tile's
name and line keep 4.5:1 over any colour a show has (a test measures it). The pictures move as before.
On the Mac the app itself uses no measurable processor time on the home screen with the glass, as
without it.

**Under a pointer** a tile answers as `spec/tiles.md` says. On a Mac it grows to 1.03 of its size, its
edge gets lighter and its shadow deeper, within 150 ms, and it sinks to 0.98 while it is pressed; with
Reduce Motion only the edge changes, and the keyboard's focus shows the same edge. On an iPad with a
trackpad or mouse the system's pointer effect lifts the tile, on a Vision Pro it lights up when it is
looked at, and an Apple TV has its focus. Hovering starts nothing. The rows of the list of places are
quietly marked under a Mac's pointer.

To start an app in one appearance without touching the setting: the launch argument `-appearance light`
(or `dark`, `system`) on iOS and macOS; on Android the app follows the device while System is chosen, so
`adb shell cmd uimode night yes` (or `no`) switches it. On Android the status and navigation bar icons
follow the in-app choice, and from Android 12 on the start-up splash does too. On Android 8 to 11 the
splash follows the device, because those versions draw it before the app has run.

## With a keyboard alone (iOS and macOS)

`spec/keyboard.md` says what must hold. What the Apple apps do for it:

| Keys | What | Where it is found |
| --- | --- | --- |
| Command-, | Settings | The app's menu |
| Command-N | A new show of one's own | File |
| Command-Return | Play the show on screen, or stop it if it plays in the current place | Show |
| Command-. | Stop every show | Show |
| Command-[ | Back one screen | View |
| Command-S | Save the show in the editor | On its Save button |
| Command-E | Edit the show on screen, if it is one of your own | On its Edit button |
| Command-Delete | In a question that deletes, disconnects or throws changes away: do it | On that button |

Command-F is left out: no screen has a search field. On a Mac the commands are in the menus; on an iPad
with a keyboard they are in the list that holding Command shows and in its menu bar; on an iPhone with a
keyboard the keys work without being shown anywhere. A command that cannot be used now is greyed and does
nothing: nothing leaves the editor behind with changes in it, for one (`ios/LightOfDot/UI/Keyboard.swift`,
with tests of when each can be used).

- **The tiles of the home screen** take the focus, the arrow keys move it to the tile beside, above or
  below (from the last row of the built-in shows down to your own and back up), and Return or Space opens
  the tile. At the edge of the grid an arrow key is left to the system, which scrolls with it. The tile
  that has the focus shows the lighter edge a Mac's tile has under a pointer, on an iPad and iPhone
  too.
- **On a Mac every other button, switch and slider** takes the focus as well: Tab and Shift-Tab go through
  them, Space or Return presses, the arrow keys move a slider, a choice between words, a row of colours or
  steps, and the list of places. That does not depend on "Keyboard navigation" in System Settings.
- **On an iPad and an iPhone** the system gives the focus to text fields only. So the home screen and the
  list of places keep a mark of their own on one entry, which the arrow keys and Tab move and Return or
  Space presses. The other controls are reached with Full Keyboard Access (Settings, Accessibility,
  Keyboards) or with the shortcuts above.
- **The list of places** begins with the current place. Up and Down move along it and Return or Space
  chooses. On a Mac Tab leads to the Stop of a place that plays.
- **A key without a modifier** does something only for what has the focus. In a text field it types, and
  while a sheet is open nothing behind it hears a key.
- **A question on a Mac** gives Tab no way to a button that deletes, so Command-Delete presses it. Return
  does nothing there, and Escape is Cancel.
- **Escape** closes a sheet or a dialog, leads back from the screen that waits for a bridge's button, and
  in a dialog that asks before deleting it is Cancel.
- **Moving a step** of a show of your own earlier or later is done with the two buttons of the step, not
  by dragging, so it works with keys as it is.

`ios/LightOfDotKeyboardUITests/` drives the iOS app with keys only, in demo mode, on an iPhone or iPad
simulator (scheme `LightOfDotKeyboardUITests`, run when asked for).

## Screen sizes

The layouts go by the size of the app's window, never by the kind of device, so a tablet in split screen,
a resized window and a phone on its side all get a fitting layout.

- Home: as many columns of cards as fit, two on a phone and up to six on a large tablet.
- Show and editor: one column in a narrow window; two panes side by side in a wide one (from 760 points
  on iOS, 840 dp on Android), with the lights in one pane and the controls in the other.
- Settings, connecting and pairing: one column of readable width, centred.

**Mac.** The window can be any size from 420 points wide, and gets the phone layout or the two panes by
the same rule. The home screen's heading is in the window's title bar there, with the assistant and
Settings as toolbar buttons, and Settings is also under the app's menu (⌘,).

**iPhone Duo.** The outer display gets the phone layout, the open display the two panes. On iOS 27.1 the
app asks the system where the fold is and puts one pane on each side of it. When the device stands half
open like a small laptop, the lights are on the upright half and the controls on the flat half. Toolbar
buttons carry symbols so they can move into the bar the Duo places along the side; a text-only button
would be left out of it. The rules are in `ios/LightOfDot/UI/Layout.swift`, with tests in
`LayoutTests.swift`. All four orientations are supported.

## How it talks to the bridge

- **Finding it**: Bonjour (`_hue._tcp`) first. Only if that finds nothing after three seconds, the Hue cloud
  lookup at `discovery.meethue.com`. An IP address can also be typed in.
- **Pairing**: `POST /api` while someone presses the bridge button. The key it returns is stored in the
  iOS keychain under the bridge's id, or on Android encrypted with an Android Keystore key.
- **Trust**: a bridge's certificate is issued by Signify's private authority and the apps connect by IP
  address, so normal certificate checks cannot pass. The apps record the SHA-256 of the certificate shown
  during pairing and afterwards only talk to a device that presents exactly that certificate.
- **Commands**: the Hue API v2 (`/clip/v2/resource/...`). The bridge passes on about ten light commands a
  second, so the apps send at most one every 125 ms, at most one group command a second, send only the
  attributes that changed, and let the lamps do the fading with transition times.
- **Which lights**: only dimmable lights. Smart plugs and other on/off devices are never driven by a show.
- **Afterwards**: the state of the lights is recorded before the first show starts and put back when you
  stop (this can be switched off in Settings).

## Things to know

- Shows are sent from the device. On iOS the app plays a show while it is on screen, or in the background
  while a sound of the show is heard. On Android it plays for as long as its notification is showing, and
  on a Mac for as long as the app runs (see "While a show plays"). When the app can no longer play, the Hue
  Bridge carries the show's colours on (see "A show goes on without the app"). The screen is kept awake
  during a show unless you switch that off.
- With many lights a show moves more slowly, because each light gets its turn within the bridge's rate
  limit. The Hue Entertainment streaming API, which would lift that limit, is not used.
- If the app is closed in the middle of a show, the lights stay as they were at that moment.
- Lights that were off before a show are switched off again when it stops. The next time one of them is
  switched on directly, and not through a scene, it may come on in the last colour the show gave it.
- If the router gives the bridge a new address, the apps look for the bridge by its id and carry on.

## Texts

Every text of both apps is in one file, `strings/strings.json`, one entry per line:

```json
"home.your_shows": {"en": "Your shows"},
"count.lights": {"en": {"one": "{count:d} light", "other": "{count:d} lights"}},
"pair.waiting": {"en": "Waiting for the button… {seconds:d} s", "only": "android"},
```

`{name}` stands for a piece of text and `{count:d}` for a whole number. An entry with `one` and `other` is
a plural, `"only"` keeps a text to one platform, and `"note"` is a hint for the translator. After a change
run

```sh
python3 tools/strings.py          # writes the files below
python3 tools/strings.py check    # changes nothing; fails if something is out of step
```

| For | Written (do not edit by hand) |
| --- | --- |
| iOS and macOS | `ios/Shared/Generated/Localizable.xcstrings`, `InfoPlist.xcstrings` and `L10n.swift` |
| Android | `android/app/src/main/res/values/strings.xml` and `android/.../l10n/L10n.kt` |
| Linux | `linux/Sources/LightOfDot/Generated/L10n.swift` |

The code names a text the same way in both apps: `L10n.homeYourShows`, `L10n.countLights(3)`.

`check` fails when a written file is out of date, when a text is shown by neither app, when the Siri
wording in the Swift code differs from the file, and when the texts in `ios/project.yml` differ from the
file. Siri and Shortcuts find some texts by their English wording (action titles, parameter names,
phrases), so those are written out in the Swift code too, and the file lists them with `"ios": {"key": …}`.

**Another language.** Add its code to `"languages"`, give the entries a text under that code
(`"de": "Deine Shows"`) and run the script; Android gets a `values-de/strings.xml`. A text without a
translation shows in English. No second language has been added yet, so this path is untried.

**Not in the file.** Sentences that only an assistant model reads: the instructions and tool results of the
iOS assistant and the descriptions of the Android AppFunctions. They stay in English in the code.

## iOS

Open `ios/LightOfDot.xcodeproj` in Xcode and run the `LightOfDot` scheme. The simulator needs no signing;
for a device, choose your team under Signing & Capabilities, for the app and for the `LightOfDotWidgets`
extension that holds the Live Activity. The first launch asks for permission to use the local network,
which the app needs to reach the bridge. Live Sound asks for the microphone the first time it plays.

From the command line (replace the simulator name with one you have):

```sh
cd ios
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDot \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDot \
  -destination 'platform=iOS Simulator,name=iPhone 17' test
```

The project file is generated by [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `ios/project.yml`.
After adding or removing source files, run `xcodegen generate` in `ios/`.

Two launch arguments help with pictures: `-demo YES` starts the app in demo mode, and in a Debug build
`-storeshots YES` leaves out the caption "Playing in demo mode" under the stage. People always see it.

In a Debug build and in demo mode, a few more open the app on one screen, so that a picture of it can be
taken without a hand on the device. They work the same way in the Mac app and the Vision Pro app:

| Argument | What it does |
| --- | --- |
| `-screen home\|show\|editor\|settings\|import\|places\|sound\|connect\|bridge\|pair` | The screen the app opens on. `import` is the sheet that offers a show which came in a link; `places` is the home screen with the list of places up; `sound` is a show's screen moved up to its sound; `connect` is the first screen, `bridge` the search for one more bridge and `pair` the screen that waits for a bridge's button. Those three find two bridges that are not there and ask nothing on the network. |
| `-demoBridges 2` | Demo mode with two bridges that are not there (see "Several bridges"). |
| `-show <id>` | The show for that screen: a built-in one by its id (`aurora`, `ocean`, …), or `custom` for a sample show of the kind people make. The sample is on the screens for that run only; it is not stored and does not go to iCloud. |
| `-autoplay YES` | The show is playing when the app is up, in the current place. Live Sound is left out, because it would ask for the microphone. |
| `-place room\|kitchen\|bedroom` | Which of demo mode's three places is the current one. Without it, the demo room. |
| `-playing kitchen=campfire,bedroom=ocean` | Shows that play in demo places when the app is up, started in the order given, before `-autoplay`. Live Sound is left out here too. |
| `-carried kitchen=campfire` | Demo places that are shown as carried on by the Hue Bridge ("On the bridge"), in the same form as `-playing`. Demo mode has no bridge that could, so this stands in for one, for that run only. |
| `-refused YES` | Settings as it is after a bridge could not carry a show on. |
| `-hover <id>` | The tile of that show is drawn as if a pointer were over it (Mac), since no picture can be taken of a real pointer. |
| `-sound <path>\|tone\|none\|off\|on` | Gives the show of `-show` the audio file at that path as its sound, as if it had been picked. `tone` is a short tone the app makes itself, for where no file can be reached; `none` takes that file away; `off` and `on` turn the switch of a built-in show's sound. |
| `-playsSounds NO` | Every show is silent, as with "Play sounds with shows" off in Settings. Without it, `-autoplay` and `-playing` are heard: nearly every show has a sound. |
| `-linksound <path>\|offline\|none` | Stands in for the website, which no start argument ever asks. With `-screen import` the show on offer comes with the audio file at that path as its sound. With `-screen show` the show of `-show` is as if it had just been added with it: a file that is there becomes its sound, and `offline` leaves "Try again" and "Leave it" on its screen. `none` takes such an offer away. |
| `-soundcloud ok\|full\|large` | Stands in for your iCloud database, in memory: it takes every sound, has no room for any, or takes none for being too large. For the texts of Settings and of a show's sound without an iCloud account. |

For example `-demo YES -storeshots YES -appearance dark -screen show -show ocean -autoplay YES`,
`-demo YES -screen editor -show custom`, or, for two places playing behind the home screen,
`-demo YES -playing kitchen=campfire -show aurora -autoplay YES`. Outside demo mode and in the app people get they do nothing, so
no argument can start a show on real lights. They are in `ios/LightOfDot/App/PictureArguments.swift`.

## macOS

The Mac app is the `LightOfDotMac` target and scheme of the same project, `ios/LightOfDot.xcodeproj`. It
is a native Mac app, not the iPad app running on a Mac, and it is built from the same files as the iOS
app:

- what only one platform has is inside `#if os(iOS)` or `#if os(macOS)`. The larger pieces: the Live
  Activity and the fold of iPhone Duo are iOS only; the audio session that iOS needs around the microphone
  has no counterpart on a Mac;
- `ios/LightOfDot/App/Platform.swift` holds the small differences (keeping the device awake, the way to
  the microphone's privacy setting, navigation bar details);
- `ios/LightOfDotMac/` holds what only the Mac app has: the menu bar item, the menus, and what happens
  when the window is closed or the app quits.

```sh
cd ios
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDotMac -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData build
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDotMac -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData test
open "build/DerivedData/Build/Products/Debug/Light of Huedot.app" --args -demo YES   # starts in demo mode
```

The tests are the same files as the iOS tests, run on the Mac itself, so they need no simulator.

The app is sandboxed. It may make outgoing network connections (to reach the bridge, iCloud, and the
website for the sound of a community show), use the microphone (for Live Sound) and read a file the
person picks (the audio file for a show's sound, which it copies), and nothing else. The first time it looks for a bridge, macOS asks whether it
may find devices on the local network. As generated, the target is signed to run on this Mac only; choose
your team under Signing & Capabilities before giving it to anyone (the App Store build is signed by the
`mac_release` lane, see `fastlane/SIGNING.md`). A build signed that way gets a new
signature each time it is built, and macOS may then ask for your password before it hands the bridge's key
back from the keychain; a build signed with a team does not have that.

The icon is one scene for every app: a glowing sphere, a ring around it seen from a little above, and four
small coloured spheres on the ring. `tools/platform_icons.swift` draws it, in layers where a platform wants
layers, and the other tools take the iPhone picture from there:

```sh
ICONS=ios/LightOfDot/Resources/Assets.xcassets/AppIcon.appiconset
xcrun swift tools/platform_icons.swift ios              # iPhone, Apple TV, Vision Pro, Apple Watch, Android, Play, website
xcrun swift tools/mac_icon.swift $ICONS/icon-1024.png $ICONS   # the Mac's rounded square, with its shadow
python3 windows/scripts/make-icons.py                   # the Windows icon and package logos
xcrun swift tools/feature_graphic.swift $ICONS/icon-1024.png fastlane/metadata/android/en-US/images/featureGraphic.png
```

The numbers of the scene (sizes, where the small spheres sit on the ring) are at the top of
`tools/platform_icons.swift`. Change them there and run the four commands again; no icon file is edited by
hand.

## Apple TV

The Apple TV app is the `LightOfDotTV` target and scheme of the same project (tvOS 17 or later). It plays
shows, with the sounds that come with the app or that they were given on your other devices, and changes
none.

It is built from the iOS app's own files for the engine, the shows, the bridge, pairing and storage, and
has its own screens in `ios/LightOfDotTV/`, made for the remote:

- Connect (with "Try demo mode") and Pair, as on iPhone;
- the shows as a grid. The picture of the card the focus is on moves, the others stand still;
- a show's screen with the stage, Play, a switch for the show's sound, and speed and brightness as steps to either side of the value (a
  quarter and a tenth), since a remote cannot drag a slider. With more than one room or zone, the place is
  a menu there and at the top of the grid; a place that plays says what it plays there;
- Settings: the bridges (it pairs with its own, see "Several bridges"), whether the lights are put back
  when a show stops, whether shows play with their sounds, the appearance, and the way out of demo mode.

Play/Pause on the remote starts and stops a show in the current place, on the grid and on a show's
screen. Several places can play at once, as on iPhone (see "Several places at once"): choose another place
in the menu and start a show there. The button at the top of the grid that leads to the show that plays
becomes a menu then, "Playing in 2 places", with each place's show, a way to stop each, and Stop all. The
Apple TV stays awake for as long as a show plays; left alone it would start its screen saver and then
sleep. When the app leaves the screen while a show's sound is heard, both play on behind the other app
(`UIBackgroundModes: audio`), and the remote's Play/Pause and Control Centre act on them. tvOS suspends an
app that plays no sound, so a silent show is carried on by the Hue Bridge, and the app takes it over when it
is back, as on iOS; Settings has the switch for it.

What it does not have:

- an editor, sharing, "Add from a link" or the assistant. The shows you made on iPhone, iPad or Mac are
  listed under "Your shows" and can be played. They arrive through iCloud (see "iCloud" above), and the
  Apple TV only reads there: `TVCloud.model` in `ios/LightOfDotTV/LightOfDotTVApp.swift` makes the app's
  model with `cloudWrites: false`, so it never writes a show or a deletion. What arrived is kept on the
  Apple TV, so the shows are there at the next launch before iCloud has answered. While there are none,
  "Your shows" says where they come from, or to sign in to iCloud when the Apple TV is not;
- Live Sound: an Apple TV has no microphone, so the show is not listed;
- a way to give a show a sound, to change its volume or to remove it: an
  Apple TV has no way to pick a file. A show that has a sound has a switch for it on its screen, for this
  Apple TV alone. It plays the sounds that come with the app and those that iCloud
  brings (see "A sound for a show"), and a show's screen says "The sound that came with the app", or
  "Plays with a sound" and the file's name, or that the sound is on its way. It takes no links and so
  fetches nothing from the website;
- Siri, Shortcuts, a Live Activity or anything outside the app's own screens.

`ios/LightOfDotTV/TVPlatform.swift` stands in for `ios/LightOfDot/App/Platform.swift` and for the `Route`
type of the iOS app's `RootView.swift`, which are not part of this target. When the shared code starts to
use something new from either, it needs its Apple TV form there.

The app has the iOS app's bundle identifier, so it is the same record in the App Store, and the iCloud
key-value store and the CloudKit container of the iOS app in its entitlements.

```sh
cd ios
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDotTV \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)' \
  -derivedDataPath build/DerivedData test
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDotTVUITests \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)' \
  -derivedDataPath build/DerivedData test
```

The first runs the tests of the shared code that make sense on an Apple TV and the app's own
(`ios/LightOfDotTVTests/`). The second drives the app with the remote in demo mode
(`ios/LightOfDotTVUITests/`): through the grid, into a show, Play/Pause, the speed steps, Settings.

Debug builds read launch arguments, for pictures and tests: `-demo YES`, `-appearance light|dark|system`,
`-screen home|show|settings|connect|bridge`, `-demoBridges 2`, `-show <id>`, `-autoplay YES`, `-place room|kitchen|bedroom` and
`-playing kitchen=campfire,bedroom=ocean` (as on iOS), `-sampleshow YES` (one show as if it had arrived
through iCloud), `-sound tone|<path>|none` (gives the show of `-show` a sound as if iCloud had brought it,
or takes it away), `-playsSounds NO` (every show silent, as with the switch in Settings), `-carried kitchen=campfire` and `-refused YES` (a place shown as carried on by the Hue
Bridge, and Settings after a bridge could not, as on iOS) and `-storeshots YES` (the screens as they are with a bridge, without the words "demo
mode", and with the demo places named Living room, Kitchen and Bedroom). Never start the app without `-demo YES` on a network where the bridge must be left alone:
the first screen looks for it.

## Apple Watch

The Apple Watch app is the `LightOfDotWatch` target (watchOS 10 or later). It is a remote for the shows the
iPhone app plays, and it travels inside the iOS app: the `LightOfDot` scheme builds it and puts it there.

It is a remote because a show is played by the iPhone app, and a watch app is suspended minutes after
the wrist goes down. So the watch does not talk to the bridge. It talks to the
iPhone app, over WatchConnectivity:

- the iPhone app tells the watch which shows there are (the built-in ones and your own, with their
  colours) and what is playing in which place;
- the watch lists them. Tap one to start it in the iPhone app's current place. The screen of the show
  that plays has Stop, brightness on the Digital Crown, and slower and faster;
- with shows in several places the list starts with a row for each place, the one started last on top,
  and "Stop all". A row opens that place's show, where Stop ends that place only. When the iPhone has
  several bridges the rows stand under the bridges' names;
- a place whose show the Hue Bridge carries on says "On the bridge" where it would say Playing or Paused,
  and its screen says that the bridge is carrying the show;
- when a show cannot be started, the first row of the list says why: the iPhone is not reachable, the
  iPhone app is off screen and the bridge could not carry the show from the start ("Open Light of
  Huedot on your iPhone": demo mode, or "Shows go on without the app" is off), or no bridge is connected.

What the watch sends is a request, and the iPhone app checks each one
(`ios/LightOfDot/Watch/WatchLink.swift`). With the iPhone app on screen a show starts there, with a
bridge or in demo mode. With it off screen a show is started only if the Hue Bridge can carry it on from
the first moment: it is put into the room's scene and handed over before the answer goes out, so nothing
is ever left waiting for the app because a message arrived in the background (Live Sound, demo mode and
the switch off are refused, and a show the bridge does not take is stopped again). A show the app does not have is refused, and brightness and speed are
brought into range; while the bridge carries a show they are kept for when the app plays again. Stop
always works, also for a show the bridge carries: with a place it stops that place, without one it stops
every show, and off screen the lights are put back before the answer goes out. The form of the messages is one file
compiled into both apps, `ios/Shared/WatchMessage.swift`; a watch app and an iPhone app from before
several places could play still understand each other, for the one show they know.

What it does not have:

- a way to the bridge of its own: without the iPhone nearby, with Light of Huedot on its screen, the
  watch starts nothing;
- an editor, sharing, Siri, a complication or a place in the Smart Stack;
- anything for an iPad or a Mac: a watch pairs with an iPhone.

```sh
cd ios
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDotWatch \
  -destination 'platform=watchOS Simulator,name=Apple Watch Series 10 (46mm)' \
  -derivedDataPath build/DerivedData build
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDotWatchUITests \
  -destination 'platform=watchOS Simulator,name=Apple Watch Series 10 (46mm)' \
  -derivedDataPath build/DerivedData test -only-testing:LightOfDotWatchUITests/WatchRemoteTests
```

The tests of the messages and of the iPhone's answers are part of the iOS tests (`WatchMessageTests`,
`WatchLinkTests`). The UI tests (`ios/LightOfDotWatchUITests/`) tap through the watch app and turn the
crown; they run it with `-demo YES`, which in debug builds gives it an iPhone that is not there
(`-screen list|playing|places` chooses the screen; `places` is the list with a show in each of two
places). `PairedPhoneTests` in the same folder is for a watch
simulator paired with an iPhone simulator that has Light of Huedot on screen; it is skipped unless asked
for, see the comment above it.

## Apple Vision Pro

The Vision Pro app is the `LightOfDotVision` target and scheme of the same project. It is a native
visionOS app, built from the same files as the iOS app, and it is the whole app: connecting and pairing,
the shows, the editor, sharing a show and adding one from a link, iCloud, Live Sound, Siri and Shortcuts,
and the assistant.

- **One window of glass.** The window opens at 1280 × 940 points with the two panes of the iPad app and
  can be made any size down to 480 × 600, where it has the single column of the iPhone app. In the dark
  look, which is the device's own, the page lets the window's glass through and the cards are a darker veil
  on it; in the light look the page is frosted nearly white. The stage and the show pictures are dark
  panels in both.
- **Looking at a button lights it up**, the app's own buttons and cards included.
- **Left out, because visionOS has no such thing:** the Live Activity, and with it the widget extension,
  which holds nothing else; and the setting that keeps the screen awake (the displays are on for as long
  as the device is worn). When the window is closed or the device is taken off the Hue Bridge carries
  the show on, as on iPhone, and Settings says so.
- **A show's sound** is there as on iPhone, and keeps the app and its shows running when the window is
  closed, for as long as it plays. There is no AirPlay button: visionOS has none for apps, and the
  speakers are chosen in Control Centre.
- **visionOS 26 or later**, which every Apple Vision Pro runs. It is the first visionOS with everything
  the shared code asks of iOS 26, so that code needs no conditions of its own for a Vision Pro.

```sh
cd ios
xcodebuild -project LightOfDot.xcodeproj -scheme LightOfDotVision \
  -destination 'platform=visionOS Simulator,name=Apple Vision Pro' test
```

What only this app needs is in `ios/LightOfDotVision/`: the app's entry point with the window's sizes, and
the icon, which on a Vision Pro is made of three layers.

A picture taken from the Vision Pro simulator has an alpha channel, which App Store Connect refuses.
`xcrun swift tools/opaque_png.swift fastlane/screenshots/vision/en-US/*.png` takes it out.

## Android

```sh
cd android
./gradlew :app:assembleDebug        # build
./gradlew :app:installDebug         # install on a connected device or emulator
./gradlew :app:testDebugUnitTest    # unit tests
./gradlew :app:lintDebug            # Android lint
```

The build runs Gradle on JDK 17 (`gradle/gradle-daemon-jvm.properties`), whatever `java` is on the path.

On an emulator:

- Bonjour services on your Wi-Fi are out of reach, so the bridge is found through the cloud lookup, or use
  "Enter IP address". "Try demo mode" needs no bridge at all.
- Start it with `-no-audio` unless you want Live Sound to hear the computer's microphone. Opening the host
  microphone froze and ended the emulator here once.
- The notification does not become a Live Update and assistants do not call AppFunctions on the images
  tried so far; both need a device.
- With `-no-audio` a show's sound still plays as far as the app and the system can tell, into an output
  nobody hears. `adb shell dumpsys media_session` shows the session and its state, and `adb shell dumpsys
  audio` the player and who has the audio focus.
- `adb shell am start -n com.xfreebird.lightofhuedot/com.lightofdot.app.MainActivity --ei demoBridges 2`
  starts demo mode with two bridges that are not there, which is how everything about several bridges can
  be seen without them (see "Several bridges" below). It lasts for that run of the app, and a device that
  is paired with a bridge ignores it.

**A tile under a pointer.** With a mouse, a trackpad or a pen that hovers (a tablet, a Chromebook, a
desktop window), a show's tile on the home screen rises a little and lights up, and sinks while it is
pressed. The rule is `spec/tiles.md`, and `ui/TileLook.kt` is what it comes to. A finger changes nothing,
keyboard focus shows the same lighter edge, and with "Remove animations" on only the edge changes.

**With a keyboard alone.** On a tablet or a Chromebook with a keyboard, and with a D-pad, every screen
can be used without touching it (`spec/keyboard.md`). Tab and Shift-Tab go through the controls, the arrow
keys move between the tiles of the home screen and the rows of a list, Return or Space presses, and the
arrow keys move a slider. Escape goes back: it closes a dialog or the list of places, leaves a screen, and
on the home screen does nothing. Android no longer turns Escape into Back for an app, so the app does it
(`MainActivity`), and the list of places, a sheet, closes on it too.

- What the keyboard is on shows the lighter edge a tile has under a pointer: the app's buttons, switches,
  sliders, rows and chips draw it (`ui/Buttons.kt`, `Modifier.focusEdge` in `ui/Focus.kt`), because the
  faint layer of colour Material lays on a focused control cannot be seen on the dark page. A finger never
  brings it up.
- A screen that opens has the focus on its first control, and a screen that comes back has it where it
  was: on the tile that opened a show, on Edit after the editor (`FocusMemory`). A dialog takes the focus
  and gives it back, which is the system's doing. A question before deleting a show, discarding what was
  changed or disconnecting a bridge comes up with the keyboard on the answer that changes nothing, so
  Return never deletes.
- A step of a show of one's own is moved earlier or later, duplicated and deleted with the buttons under
  the steps; nothing in the app is done by dragging only.
- Shortcuts, with Control: comma opens Settings, N starts a new show, Return plays the show on screen or
  stops it if it plays here, and the full stop stops every show. The app hands them to the system's
  list of keyboard shortcuts (the Search key with the slash, on a keyboard that has one). No screen has a search
  field, so Control with F does nothing. While the editor is open, Control with N does nothing: the show
  being made there would be lost without a question.
- A key ends the intro, as a tap does, and reaches nothing under it.

**Several places at once.** A show plays in a place: a room, a zone or the whole home. More than one place
can play at the same time, each with its own show; the rules are in `spec/rooms.md`. This is how the
Android app looks with them:

- The chip at the top of the home screen names the place the screens act on, and Play starts a show there.
  The list behind the chip says what plays in each place. Choosing another place stops nothing. A show's
  screen has the same chip under Play.
- With a show in one place the bar at the bottom of the home screen is what it was: the show and Stop.
  With shows in several places it lists them in the order they were started, each with its own Stop, under
  "Playing in 2 places" and "Stop all". Tapping a row makes its place the chosen one and opens its show.
- A zone and its room, or the whole home and any room, share lights, and a light is driven by one show at
  most. Starting a show in a place stops the shows of the places that share a light with it. The lights the
  new place did not take are put back; the ones it took go back to what they were before any show when the
  new place stops.
- A bridge has one queue of commands. Every show paces its fades by all the lights of all the places
  playing on its bridge, and starting or stopping one place drops only what waited for that place's lights.
- Demo mode has three places that share no dot: "Demo room" with six dots, "Demo kitchen" with four and
  "Demo bedroom" with three.

Which place plays what, and whose record of a light it is, is `PlayingPlaces` with `LightRecords` in
`android/.../playback/`; the view model keeps one engine for each playing place.

**Several bridges.** The app can be paired with more than one Hue Bridge, and treats their rooms and zones
as one list of places; the rules are in `spec/bridges.md`. With one bridge every screen and every answer is
what it was. This is how the Android app looks with several:

- Settings lists the bridges in the order they were paired, each with its name, address, id and number of
  lights, how it is doing, and Disconnect. A bridge that cannot be reached says so and has "Try again"; one
  that no longer accepts the app has "Pair again", which pairs that bridge and leaves the others alone.
  "Add a bridge" opens the same search as the start, with "Enter IP address"; a bridge that is paired
  already is shown there as "Paired" and cannot be chosen. With one bridge "Add a bridge" is the only thing
  that is new.
- The list of places is grouped by bridge, each group under the bridge's name. All the lights of a bridge
  are a place named after that bridge. A bridge that cannot be reached, or that wants to be paired again,
  keeps its heading, says what is wrong and lists no places until that is over.
- Two bridges of the same name are written with the end of their ids, as in `Hue Bridge · 1A2B3C`. Where a
  place is named by itself (the chip, what is playing, the notification, an answer to an assistant) it has
  its bridge with it only when another bridge has a place of that name: "Kitchen (Garden house)".
- Each bridge has its own connection, its own queue and its own count of failed commands, so two bridges
  carry twice the commands, and a show paces itself by the lights driven on its own bridge. Eight commands
  in a row that fail on a bridge stop the shows of that bridge's places; the message names the bridge, and
  the shows on the other bridges play on.
- Disconnecting a bridge removes its key and stops the shows of its places only. If the chosen place was
  one of them, the first room of the first bridge that is left becomes the chosen place. Disconnecting the
  last bridge leads back to the Connect screen.
- An update from a version that knew one bridge keeps that bridge, its key and the chosen place: the
  bridge becomes the first of the list, and its key is moved under the bridge's id in the same store.
- Demo mode is one bridge that is not there, as before. Started with `--ei demoBridges 2` it has two,
  "Demo bridge 1" with the demo room and the demo kitchen and "Demo bridge 2" with the demo bedroom, and
  Settings lists them with Disconnect and "Add a bridge", which then offers the demo bridges only.

A place is identified by its bridge's id together with its id on that bridge (`HueGroup.key`), wherever it
is stored or passed. The list of bridges and its migration are in `android/.../data/Storage.kt`, the keys in
`BridgeKeys`, the queues and the failure rule in `android/.../hue/BridgeQueues.kt`, and what the places of
several bridges are called in `android/.../playback/PlaceList.kt`.

**A sound for a show.** A show's screen has "Add a sound" (`spec/show-sound.md`). The system's file picker
chooses an audio file, so the app asks for no access to storage; the app copies the file into its own
storage and plays the copy in a loop for as long as the show plays, with its own volume. A show that has
a sound shows the file's name, a volume slider and two small buttons, one to choose another file and one
to remove the sound; they are kept to one row so that Play stays on the screen under them.

- The player is ExoPlayer from AndroidX Media3, the one library added for this. It decodes what the device
  decodes (MP3, AAC/M4A, WAV, Ogg, FLAC and more). A file it cannot play, or one over 100 MB, is refused
  when it is picked.
- While a sound plays, the foreground service has the type `mediaPlayback` beside `connectedDevice`, and
  the notification is a media notification with a media session: the notification shade and the lock
  screen show the show's name and its picture with Pause and Stop, and the system's chooser of speakers and
  headphones is on it. The picture is the show's illustration standing still, 512 pixels square, drawn away
  from the main thread and kept (`ui/StillPictures.kt`). On Android 14 and later a third small button beside
  the sound, "Choose speakers", opens the same chooser from the show's screen while the sound plays. A media
  notification cannot be a Live Update.
- Pause there pauses the show together with its sound, and the show's screen then offers "Carry on".
- The chooser has the device's speaker and wired and Bluetooth outputs. There is no Cast: a Cast device
  fetches what it plays over the network, and the sound is a file that stays on the device.
- Another app that starts to play stops the sound, and so does unplugging the headphones; the show
  carries on, and its screen has "Play the sound again". A phone call pauses the sound, and it comes back
  when the call is over.
- One sound at a time: with several places playing it is that of the show started last among those that
  have one, and the media notification names that show, because its buttons act on it.
- The copies are in the app's `no_backup` folder (`noBackupFilesDir/sounds/`), which no backup and no
  transfer to a new phone takes. The name of the file and the volume are kept with the show's other
  settings, so after a restore the show's screen says that the sound is missing and offers to choose the
  file again; until then the show plays without it.

**The sounds that come with the app, and silence.** Every built-in show except Live Sound comes with a
sound (`spec/show-sound.md`, section 5). The files are in the repository once, in `sounds/builtin`: the
build takes `sounds/` as a folder of assets (`android/app/build.gradle.kts`), so they are in the app as
`builtin/<show id>.mp3` and nothing is copied into `android/`. The app's list of them is
`android/.../playback/BuiltInSounds.kt`, and a test holds it to `sounds/builtin/sounds.json`.

- A built-in show's screen names its sound "The sound that came with the app" and has the switch "Play
  this show's sound", a volume, and a button to choose a file of your own in its place. With a file of
  your own the card names the file, and a second button goes back to the sound that came with the app,
  which deletes your copy. If your copy is gone, as after a restore, the show plays without a sound
  until you choose the file again or go back.
- Settings has "Play sounds with shows", on unless it is switched off. Off, no show makes a sound and
  every show keeps the sound it has. The switch is kept with what belongs to the device, so it is in no
  backup; what a built-in show's sound is set to (off, its volume) is kept with the show's other settings.
- Only a sound that is heard counts. A show whose sound is switched off or turned down to nothing, and
  every show while sounds are off in Settings, is a show without a sound: no media session and no media
  notification, the service is `connectedDevice` only, the device's sound is not asked for, and it is not
  the show that the one sound belongs to (`SoundSetting.heard` in `android/.../playback/SoundCue.kt`).
- The files are MP3s made to loop (`tools/starter_sounds.py`). ExoPlayer plays one as a single item that
  repeats, reads the encoder's delay and padding from the file's header and leaves those samples out, so
  the end meets the beginning without the silence an MP3 otherwise has there.

**A community show with its sound.** A link from the community gallery can name a sound beside its show
(`spec/community-sound.md`). The sheet that offers the show then says so, with the file's size, and has
"Add with its sound", "Add without the sound" and "Cancel". Nothing is fetched before that choice. With
the sound, the show is added and the file is fetched from
`https://xfreebird.github.io/light-of-huedot/community/sounds/`: only the file's name comes from the link,
the request is one plain GET over HTTPS with no cookies, no cache and nothing about you or the device, a
redirect is followed only to the same host over HTTPS, and it ends as soon as more bytes arrive than the
link promised. The file is kept only if it has exactly the promised size and SHA-256 and the device can
play it; from then on it is the show's sound like one you picked, under the link's file name, at full
volume. If any of that fails the show stays, and its screen says that the sound could not be fetched, with
"Try again" and "Leave it"; that offer is kept on the device only, until you choose. It works in demo
mode, and it is the only time the app asks the website for anything. The app already had the `INTERNET`
permission, for the bridge, and has no network security configuration of its own: Android's default lets
no request go out unencrypted. The link's three parameters are read by `ShareLink.soundIn`
(`android/.../shows/ShareLink.kt`), whose tests read `spec/community-sound-vectors.json`; the website is
behind the interface `SoundFetcher` (`android/.../playback/CommunitySounds.kt`), so no test asks it.

**Sharing a show.** A show made in the editor has a Share button on its screen and in the editor. It hands
the system's share sheet two lines of text: the show's name and a link. The link holds the show itself, its
name and its steps and nothing else, so no server is involved; `spec/show-link.md` describes the format.
"Add from a link" on the home screen takes a pasted link or the whole pasted message, and a
`lightofhuedot://import/<token>` link opens the app. Either way the app shows the show with a preview and
asks before adding it. Nothing plays because a link arrived, and a show that is already there is opened and
not added twice. A link is a stranger's data: it goes through one decoder with fixed limits
(`android/.../shows/ShareLink.kt`), and the decoder's tests read `spec/show-link-vectors.json`.

**A show goes on without the app.** The rules are in `spec/on-the-bridge.md`; this is what the Android app
does with them. Settings has the switch "Shows go on without the app", on unless it is switched off.

- In every room or zone a show has played in, the app keeps one scene of its own on the bridge, named
  "Light of Huedot" and marked as the app's in the scene's `appdata`. After a show's first changes have
  gone out, the show's colours and pace are written into it (`playback/OnTheBridge.kt`, with the values of
  `spec/bridge-shows.json` in `shows/ShowCatalog.kt`). The app never changes or deletes any other scene,
  and disconnecting a bridge deletes the app's scenes on it.
- When the app is about to stop playing without Stop having been pressed, it recalls that scene, one
  request for each room, and the bridge lets the colours drift across the lights at the show's pace
  (`playback/Handover.kt`). That happens when the app is closed from the recent apps, when its screens are
  closed in another way, when the device shuts down, and when the app leaves the screen with no
  notification to keep it playing. A show in all the lights of a bridge is handed over as its rooms, and
  is its rooms from then on. A paused show and Live Sound are not handed over. Nothing can be handed over
  when the system ends the app without telling it (Force stop, a crash, the app being updated): the lights
  then stay as the show's last step left them.
- A notification with a Stop button stays for what the bridge carries, and Stop there, in the app, from the
  launcher shortcut and from an assistant ends it without the app's screens having to open: the lights
  get the colour and brightness they had before the show, and a light that was off is then switched off
  again. With putting back switched off in Settings, the scene is recalled once more as it stands.
- When the app runs again it asks the bridge twice, for its scenes and its lights, and decides with the
  function the spec gives (`OnTheBridge.takeOver`, checked against `spec/on-the-bridge-vectors.json`). A
  show the bridge still plays is played by the app again, from its beginning. One that is over is
  forgotten, and lights that still drift get their old colour and brightness without being switched. A
  bridge that does not answer is asked again later, and its places stay listed as "On the bridge".
- What was handed over is in `carried_places.json` in the folder Android keeps out of every backup
  (`noBackupFilesDir`). If a bridge refuses the scene or the recall, the show stays with the app, and
  Settings says that this bridge could not carry it on.
- In demo mode there is no bridge: a show that was playing when the app was closed is playing when the app
  is back.

**Two devices, one room.** When two devices play in the same room, the show that was started last has the
lights and the other gives way (`spec/on-the-bridge.md`, section 9).

- While the app plays, it reads the scenes of that bridge every three seconds, one request however many
  places play there, and less often on a bridge that takes long to answer. When a scene that shares a light with a place carries a mark this run of the app has
  not written, the show in that place ends, with its sound. What waited for its lights is dropped and no light is
  put back. The other places play on. The decision is `OnTheBridge.look`, checked against
  `spec/two-devices-vectors.json`; the looking is in `playback/Handover.kt`.
- The app says once that another device started a show there: on its screen, or in a notification that can
  be swiped away while the app is not on the screen.
- A paused show is looked after in the same way, and the app looks once more before it carries on and before
  a place is handed over to the bridge.
- Live Sound goes into no scene. Where the app has a scene already it writes a new mark into it and nothing
  else, so that other devices see that a show has started.
- Eight seconds after a show was started, its lights are told once more what the show last told them,
  because the device that gave way may have had the last word.

**Widgets.** The app has two widgets for the home screen (`spec/widgets.md`): "A show", with one show, and
"Light shows", with up to four and a line that says what plays and where, with Stop. They are plain
`RemoteViews`, with no library added for them; the code is in `android/.../widget/`.

- Start plays the show in the widget's place with its sound and leaves the app closed. The button starts the
  foreground service, which the system allows for a widget, and the service has the app's one view model play
  the show without a screen (`AppHost.kt`). Opened later, the app finds the show playing. If the show cannot
  start, a short line says why. When the app may not show notifications it cannot play without its screen:
  Start then opens the app and plays there.
- Stop in a tile stops the show of that place, and Stop over the four stops every show, also one a bridge
  carries on while the app does not run. The picture and the name open the show in the app and start nothing.
- Press and hold a widget and choose its settings to pick the shows and the place
  (`WidgetSetupActivity.kt`). Before Android 12 this also opens when a widget is added. Without a choice
  the widgets have Campfire, or Campfire, Sunset Drift, Ocean Tide and Aurora, and play in the place chosen
  in the app.
- They can be resized: "A show" becomes a row when it is one cell high, "Light shows" has two, three or four
  tiles by its width and leaves the names out when it is low. The colours follow the device's light or dark
  appearance, not the one chosen in Settings.
- The app draws the widgets again whenever something they show has changed (`Widgets.changed`), and nothing
  runs on a timetable. What plays is never written down for them. If the system ends the app in the middle
  of a show, the service is started once more without it, the widgets are drawn as things are, and it ends.
  After "Force stop" Android lets no part of the app run until it is opened again.
- What each widget was set to, and the names of the places, are in a file of their own that is in no backup.

**The device's backup.** The shows made in the editor, each show's speed and brightness, and the settings
are in one file of preferences, `light_of_dot_shows_and_settings`. That file is part of the device's backup,
both Google's cloud backup and the transfer to a new phone: `allowBackup` is on, and
`res/xml/data_extraction_rules.xml` (Android 12 and later) and `res/xml/backup_rules.xml` (earlier) include
that one file and nothing else. The key of each bridge, the bridges' ids, addresses and certificates, the
chosen place, demo mode, the recently played shows and what a bridge is carrying on are in other files and
stay on the device, and so do the sounds added to shows. After a restore the app therefore has the shows and the settings and no bridge:
it opens on the Connect screen, and after pairing again everything is as before, except that the sounds
have to be chosen again. Settings says so under "Good to know". This is a backup that comes back
when the app is installed on a device. It does not keep two devices in step while both are in use.

To see what the backup takes, on an emulator: `adb shell bmgr enable true`, `adb shell bmgr transport
com.android.localtransport/.LocalTransport`, `adb shell bmgr backupnow com.xfreebird.lightofhuedot`, then
`adb shell pm clear com.xfreebird.lightofhuedot` and `adb shell bmgr restore 1 com.xfreebird.lightofhuedot`.
Put the transport and `bmgr enable` back afterwards.

Before publishing on Google Play, the Play Console asks for a declaration of each foreground service type
the app has: `connectedDevice` (the show is sent to lights on the local network while the app is in the
background) and, since a show can have a sound, `mediaPlayback` (the sound of a show goes on playing while
the app is in the background or the device is locked). The Data safety form has to say that the microphone
is used on the device only and that no audio is collected; the audio file picked for a show is copied into
the app's own storage and never leaves the device.

## Windows

`windows/` holds the Windows app: C# and WinUI 3, for Windows 10 version 2004 or later, on x64 and ARM64.
It behaves as the Android app does: the same seventeen shows and pictures, the editor, shows shared as links
and added from a link, demo mode, the same texts from `strings/strings.json`, and the light and the dark
appearance with the same tint. The part that knows about colours, shows and the bridge
(`windows/src/LightOfHuedot.Core`) is a port of the Kotlin code and has no Windows API in it, so it builds
and its tests run on any system:

```sh
cd windows && dotnet test LightOfHuedot.Portable.slnf
```

The app itself builds on Windows:

```powershell
cd windows
dotnet build src\LightOfHuedot.App\LightOfHuedot.App.csproj -c Debug -p:Platform=x64     # or ARM64
```

Start `LightOfHuedot.exe --demo` to see it without a bridge.

What Windows does its own way:

- A show plays for as long as the window is open, also behind other windows and while minimised. Closing
  the window stops the show and puts the lights back first. There is no notification for the show that is
  playing.
- Live Sound is there. It listens while the window is open and waits while it is minimised. The microphone
  is allowed in the settings of Windows (Privacy & security > Microphone).
- `lightofhuedot:` links open the app, so the button on a shared show's web page works.
- The bridge key is in the Windows credential store. The other settings are in a file under
  `%LOCALAPPDATA%`.
- Not there: launcher shortcuts, the functions Android offers to an assistant, and keeping shows in step
  between devices.

`windows/scripts/package-windows.ps1` builds an MSIX for each architecture and the package for the Microsoft
Store. The package identity is not in the repository: the manifest holds placeholders, and the real values
come from the repository variables `LIGHTOFHUEDOT_MSIX_IDENTITY`, `LIGHTOFHUEDOT_MSIX_PUBLISHER` and
`LIGHTOFHUEDOT_MSIX_PUBLISHER_DISPLAY_NAME` while a package is built. `.github/workflows/windows.yml` runs
the tests on Windows, builds the packages and keeps them with the run; nothing is uploaded to the Store
from there. More in [`windows/README.md`](windows/README.md).

## Linux

`linux/` holds the Linux app: Swift with GTK 4 and libadwaita, for distributions with GTK 4.14 and
libadwaita 1.5 or later (Ubuntu 24.04, Fedora 40 and what came after), on x86-64 and ARM64. It has the
screens of the Windows app: the same seventeen shows and pictures, a show for every place, several bridges,
the shows' sounds, the editor, shows shared as links and added from a link, demo mode, the intro, the same
texts from `strings/strings.json`, and the light and the dark appearance. Its engine is not a port:
`linux/Sources/LightOfDot/Shared` and the tests beside it are links into `ios/`, so the show engine, the Hue
client and the show links are the very files of the iOS app, with a short `#if` in the few places where
Apple's systems and Linux differ.

```sh
cd linux
swift build && swift test
.build/debug/lightofhuedot --demo                    # three places with dots on screen, no bridge
.build/debug/lightofhuedot --demo --demo-bridges 2   # the same places on two bridges that are not there
```

What Linux does its own way:

- Shows play for as long as the window is open, also behind other windows. When it closes and before the
  computer sleeps (logind waits for it) they are handed to the bridge, or stopped when that setting is off.
  There is no notification and no tray icon.
- Sounds play through GStreamer; the built-in ones are in every package, in `share/lightofhuedot/sounds`.
- A second start hands its link to the app that runs, and the desktop file says the app opens
  `lightofhuedot:` links, so the button on a shared show's web page works.
- Several bridges work as on the Apple apps (see "Several bridges"): Settings has a section for each and
  "Add a bridge", and the list of places is grouped by bridge.
- A bridge is found with mDNS by the app itself, and its certificate is pinned from pairing on. The key of
  each bridge is in the Secret Service (GNOME Keyring, KWallet); settings and shows are two JSON files under
  `~/.config/lightofhuedot` and `~/.local/share/lightofhuedot`.
- Live Sound listens through PulseAudio or PipeWire to the input chosen in the desktop's sound settings.
- Not there: the assistant, and keeping shows and sounds in step between devices.

`scripts/package-linux.sh <build number>` runs on Linux and writes an archive, a `.deb`, an `.rpm` and a
Flatpak bundle for the architecture it runs on into `dist/linux/`. `.github/workflows/linux.yml` builds,
tests and packages on Ubuntu 24.04 for both architectures and keeps the packages with the run; nothing is
published from there. More in [`linux/README.md`](linux/README.md).

## Identifiers

| App | Identifier |
|---|---|
| iOS app and Mac app | `com.xfreebird.lightofhuedot` |
| iOS extension with the widgets and the Live Activity | `com.xfreebird.lightofhuedot.widgets` |
| iCloud container of the Apple apps, for the sounds of shows | `iCloud.com.xfreebird.lightofhuedot` |
| Android app | `com.xfreebird.lightofhuedot` |
| Linux app | `io.github.xfreebird.LightOfHuedot` |

The iOS and the Mac app share the identifier on purpose, so that they are one record, and one purchase,
in the App Store. Folders, Xcode targets and the Kotlin package (`com.lightofdot.app`) still say
`lightofdot` from before the app was renamed; only the name people see and the identifiers the stores see
were changed. To publish under another account, change `PRODUCT_BUNDLE_IDENTIFIER` and the iCloud
container in `ios/project.yml` (the container also in `CloudKitSounds` and in the Mac app's Release
entitlements), `applicationId` in `android/app/build.gradle.kts`, `targetPackage` in
`android/app/src/main/res/xml/shortcuts.xml` and the constants at the top of `fastlane/Fastfile`. A new
identifier is a new app as far as a device is concerned, and it has to be paired with the bridge again.

## Checks, releases and the stores

- **Pull requests and `main`** are checked by the `CI` workflow: the shared texts, the Android build with
  unit tests and lint, and the iOS and macOS builds with unit tests. It uses no secrets.
- **TestFlight** and **Google Play** uploads are workflows started by hand from `main`, each with a build
  number. They upload a build for testing; neither sends anything to review or releases it.
- **Signing, the store listings and the lanes behind all of this** are described in
  [`fastlane/SIGNING.md`](fastlane/SIGNING.md). The store texts are in `fastlane/metadata`, the store
  pictures in `fastlane/screenshots` and `fastlane/metadata/android/en-US/images`.
- **The website** is the `docs/` folder, served by GitHub Pages from `main`.
- **Community shows** are the files in `community/shows/`, one for each show, and the sounds some of them
  come with are in `community/sounds/` ([`spec/community-sound.md`](spec/community-sound.md)).
  `python3 tools/community.py build` writes the list the website reads and copies the sounds to
  `docs/community/sounds/`, where the apps fetch them; `check` fails when the two do not match.
  `tools/show_link.py` is the reference for a show's link and for the sound a link names beside the show,
  and writes the vectors every app tests against (`spec/show-link-vectors.json`,
  `spec/community-sound-vectors.json`). The sounds of the twelve starter shows are made by
  `tools/starter_sounds.py community`. [`CONTRIBUTING.md`](CONTRIBUTING.md) says how to add a show or a sound.
- **The sounds of the built-in shows** are in `sounds/builtin/`, one MP3 for each show but Live Sound, which
  listens and has none, named after the show's id; `sounds/builtin/sounds.json` lists them with their length,
  size and SHA-256 and a line about each. They are made by `python3 tools/starter_sounds.py builtin`, which
  needs LAME; nothing else does, the files are committed. `python3 tools/starter_sounds.py check` fails when
  the list and the files do not agree or a built-in show has no sound.

## Licence

The code, the pictures drawn for the app, the shows in `community/` and the sounds in `sounds/builtin/` are
under the MIT licence: see [`LICENSE`](LICENSE). You may use, change and pass on all of it, as long as the
copyright line and the licence text stay with it. The licence gives no right to the name Philips Hue.

A sound in `community/sounds/` is under the licence its show's file names for it: MIT like the rest, unless
that file says CC0-1.0 or CC-BY-4.0, and then with the credit given there.

Light of Huedot is an independent app. It is not affiliated with, endorsed by or sponsored by Signify or
Philips. Philips Hue is a trademark of its owner.
