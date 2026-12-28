# A show goes on without the app

A show is started by the app, and it does not end because the app stopped running. While the app runs it
plays the show as it is written, light by light. When the app cannot go on (the phone is locked, the app is
left or quit, the device goes to sleep) the Hue Bridge carries the show on by itself, until someone stops
it. This is what every app does about it.

## 1. Two ways a show plays

- **Played by the app.** The app sends every change, as before: the steps, their timing and which light
  does what are exact. This needs the app to be running.
- **Carried on by the bridge.** The bridge moves the show's colours across the lights of the place by
  itself, at the show's pace. It needs nothing but the bridge: not the app, not the device. What the bridge
  cannot do is follow a show's steps: on the bridge a show is **its colours, drifting at its pace**. A
  flash of lightning, a dot that runs along the lights, a beat: these are there only while the app plays.
- A show that follows sound (Live Sound) cannot be carried on: it needs the microphone. It pauses when the
  app cannot go on, as before.

## 2. What the bridge is given

- For each place that plays, the app keeps one scene on that place's bridge (`scene` of the Hue API,
  version 2). It is made when a show starts in the place, changed when another show replaces it there, and
  deleted when the place stops.
  - `group`: the room or zone. For all the lights of a bridge, its `bridge_home`.
  - `metadata.name`: `Light of Huedot`. `metadata.appdata`: `lohd` followed by a dot and the first eleven
    characters of the show's id with anything but letters and digits left out (16 characters at most), so
    the app knows its own scenes.
  - `actions`: one for each light of the place the show drives: on, and the first colour of the palette at
    its brightness (for a light without colour, the brightness alone).
  - `palette.color`: the show's bridge colours (section 3), nine at most, each with its brightness.
    `palette.dimming`: the mean brightness, for lights without colour.
  - `speed`: the show's bridge speed (section 3).
- **Handing over** a place is one request: the scene is recalled with `recall.action` = `dynamic_palette`.
- An app only ever changes or deletes scenes whose `appdata` begins with `lohd.`. It never touches another
  scene.
- When it starts, and when it stops a place, the app deletes scenes of its own that belong to no playing
  place (left by a crash, or by another device).

## 3. A show's colours and pace for the bridge

`spec/bridge-shows.json` lists, for every built-in show except Live Sound, the colours (hue 0…360,
saturation 0…1, brightness 0…1; nine at most) and a speed from 0 to 1. Every app takes them from its own
catalogue and tests that they are the ones in that file.

A show made in the editor, from a link or from the community gallery:

- **Colours:** the colours of its steps in the order they first appear, a colour counting as the same when
  hue, saturation and brightness all round to the same hundredth. If there are more than nine, nine of
  them evenly spread over that list, the first and the last included.
- **Speed:** from the mean length of a step, `s` seconds: `clamp(1 − log2(s) / 5, 0.05, 1)`. One second or
  less is 1; four seconds is 0.6; thirty seconds is 0.05.

The show's own speed setting multiplies the speed (the result is kept between 0.05 and 1); its brightness
setting multiplies every brightness.

## 4. When the bridge carries on, and when the app takes over

- The app hands a place over whenever it is about to stop playing there without having been told to stop:
  - iPhone, iPad, Vision Pro: the app leaves the screen or the device is locked, and no show's sound keeps
    the app running ([`show-sound.md`](show-sound.md)). With a sound playing, the app plays on and nothing
    is handed over.
  - Mac, Windows, Linux: the app is quit, or the computer goes to sleep. An app that is only in the
    background plays on.
  - Android: the service that plays the shows is being ended. While it runs, the app plays on.
  - Apple TV: the app leaves the screen.
- Every playing place is handed over, each on its own bridge ([`bridges.md`](bridges.md)).
- The app remembers on the device what it handed over: the place, the show, when it started, and the
  record of what the lights were before (`rooms.md`, section 3). This is not synced and not backed up.
- **Taking over.** When the app runs again and finds a place it handed over, it asks the bridge whether
  its scene there is still playing (`status.active` is `dynamic_palette`).
  - It is: the show is playing in that place. The app plays it again as written, from the show's
    beginning, and the screens show it as playing all along.
  - It is not: someone has changed those lights since. The show is over in that place. The app deletes its
    scene and forgets the record; it does **not** put the lights back, because they are now what someone
    chose.
  - The bridge cannot be reached: the place is shown as playing on the bridge, and asked about again later.
- **Stop** ends a show whoever plays it, the app or the bridge: from the app, from a widget, a Live
  Activity, the menu bar, a notification, Siri or a shortcut, the watch. The lights are put back as
  before and the scene is deleted. "Stop all" does this for every place.
- A place that the bridge carries on counts as playing for everything in `rooms.md`: starting a show in a
  place that shares lights with it stops it first.
- Where the system shows what plays (Live Activity, notification, menu bar), a place carried on by the
  bridge is shown as playing, with words that say the bridge has it, not as paused.

## 5. The switch

Settings has "Shows go on without the app", on by default. Off: nothing is handed over, and a show pauses
or stops when the app cannot go on, as it did before this.

## 6. Demo mode

There is no bridge to carry anything. A show that was playing when the app was left is playing when the
app is back, from its beginning.

## 7. What this does not do

- It does not make the bridge follow the steps of a show. Nothing an app can give a bridge does that.
- It does not use the lamps' own effects (candle, fire, sparkle and the like) or flashing signals.
- A device that is switched off or loses the network without warning cannot hand over. The lights then
  stay as the last step left them until the app is back.
