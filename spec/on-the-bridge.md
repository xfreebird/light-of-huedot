# A show goes on without the app

A show is started by the app, and it does not end because the app stopped running. While the app runs it
plays the show as it is written, light by light. When the app cannot go on (the phone is locked, the app is
left or quit, the device goes to sleep) the Hue system carries the show on by itself, until someone stops
it. This is what every app does about it. Section 8 lists what a real bridge was seen to do; the rules
below follow from it.

## 1. Two ways a show plays

- **Played by the app.** The app sends every change, as before: the steps, their timing and which light
  does what are exact. This needs the app to be running.
- **Carried on by the bridge.** The lights move through the show's colours by themselves, at the show's
  pace. It needs nothing but the bridge and the lights: not the app, not the device. What the bridge
  cannot do is follow a show's steps: on the bridge a show is **its colours, drifting at its pace, at one
  brightness**. A flash of lightning, a dot that runs along the lights, a beat: these are there only while
  the app plays.
- A show that follows sound (Live Sound) cannot be carried on: it needs the microphone. It pauses when the
  app cannot go on, as before.

## 2. The scene the app keeps in a room

- The app keeps **one scene in each room or zone it has played in**, and keeps it for good: it is made the
  first time a show starts there and used again for every show after that. It is not made and deleted with
  every show, because services linked to the Hue account (Alexa, for one) copy every new scene and tell
  the person about it. Made once, it is announced once.
- The scene (`scene` of the Hue API, version 2):
  - `group`: the room or zone.
  - `metadata.name`: `Light of Huedot`.
  - `metadata.appdata`: `lohd.` and the **mark** of the show that was last put into it: eleven characters
    out of `a`…`z` and `0`…`9`, chosen anew each time a show starts in a place. A scene is the app's own
    when its `appdata` begins with `lohd.`. The app never changes or deletes any other scene.
  - `auto_dynamic`: `false`.
- **Finding it.** The app's scene of a place is the scene of that group whose `appdata` begins with
  `lohd.`. If there is none, the app makes it. If there are several (two devices made one at the same
  moment), the one whose id comes first in order is kept and the others are deleted.
- **Putting a show into it.** When a show starts in a place, after the show's first changes have been
  sent (a show never waits for this), the app writes into the scene, in one request:
  - `actions`: one for each light the show drives: on, the mean brightness of the bridge colours, and
    for light number *k* in the place's order the bridge colour number *k* modulo their count (a light
    without colour gets the brightness alone);
  - `palette.color`: the show's bridge colours (section 3), each with its brightness; `palette.dimming`:
    one entry, the mean brightness; `palette.color_temperature` and `palette.effects`: empty;
  - `speed`: worked out from the show's pace (section 3);
  - `metadata`: the name and the new mark.

  Making the scene for the first time is the same content in a `POST`, with `group`.
- **All the lights of a bridge** have no scene of their own. That place uses the scenes of the bridge's
  rooms, one each, all with the same mark.
- Requests about scenes count as group commands of that bridge's budget ([`bridges.md`](bridges.md)): one
  a second.
- **Disconnecting a bridge** in Settings deletes the app's scenes on it. Nothing else deletes them.

## 3. A show's colours and pace for the bridge

[`bridge-shows.json`](bridge-shows.json) lists, for every built-in show except Live Sound, the colours
(hue 0…360, saturation 0…1, brightness 0…1; nine at most) and a pace (`speed`) from 0.05 to 1. Every app takes them
from its own catalogue and tests that they are the ones in that file.

A show made in the editor, from a link or from the community gallery:

- **Colours:** the colours of its steps in the order they first appear, a colour counting as the same when
  hue, saturation and brightness all round to the same hundredth. If there are more than nine, nine of
  them evenly spread over that list, the first and the last included.
- **Pace:** from the mean length of a step, `s` seconds: `clamp(1 − log2(s) / 5, 0.05, 1)`. One second or
  less is 1; four seconds is 0.6; thirty seconds is 0.05.

The show's own speed setting multiplies the pace (the result is kept between 0.05 and 1); its brightness
setting multiplies every brightness.

**The pace is not what the bridge is given.** Lights that drift at a low `speed` seem to stand still
(section 8), so the scene's `speed` is `0.65 + 0.35 × pace^1.5`, rounded to three places: every show
visibly moves, a calm one still slower than a lively one. The slowest is 0.654, Rainbow Wheel 0.756 and
Disco 1. The same function in every app; the `paces` of the shared cases hold them together.

## 4. Handing over

- The app hands a place over whenever it is about to stop playing there without having been told to stop:
  - iPhone, iPad, Vision Pro: the app leaves the screen or the device is locked, and no show's sound keeps
    the app running ([`show-sound.md`](show-sound.md)). With a sound that is heard, the app plays on and
    nothing is handed over.
  - Mac, Windows, Linux: the app is quit, or the computer goes to sleep. An app that is only in the
    background plays on.
  - Android: the service that plays the shows is being ended. While it runs, the app plays on.
  - Apple TV: the app leaves the screen and no show's sound keeps the app running, as on an iPhone. An app
    that plays no sound is suspended by tvOS within moments, whatever it does.
- **Handing over a place is one request:** its scene is recalled with
  `{"recall": {"action": "dynamic_palette", "duration": 2000}}`, and nothing else in that request. If the
  show has not been put into the scene yet (the app was sent away within the first moments), that is done
  first.
- Every playing place is handed over, each on its own bridge.
- **A place that is all the lights of a bridge is handed over as its rooms**, one recall each, and from
  then on it *is* its rooms: each room is a place of its own that plays that show, with the records of
  its own lights, and is taken over or found over by itself (section 5). A light that is in no room is
  put back as before when the place is handed over, since nothing would carry it.
- A show the person has paused is not handed over. It stays paused, as before.
- A show's sound does not go with it: a sound is played by the app, and ends when the app does. When the
  app takes the show over again, its sound plays again as at any start.
- A show that is **started while the app cannot play** (from a widget, Siri, a shortcut, the watch, while
  no heard sound keeps the app running) is put into the scene and handed over at once.
- The app remembers on the device what it handed over: the place, the show, the mark, when it started,
  and the record of what the lights were before (`rooms.md`, section 3). This is not synced and not
  backed up.
- If the bridge refuses the scene or the recall, or cannot be reached, the place is not handed over: the
  show pauses or stops there as it did before this, and Settings says that this bridge could not take
  the show.
- Where the system shows what plays (Live Activity, notification, menu bar), a place carried on by the
  bridge is shown as playing, with words that say the bridge has it, not as paused. This is written
  before the app stops running.

## 5. Taking over

When the app runs again and finds a place it handed over, it reads that bridge's scenes and lights (two
requests for a bridge, whatever the number of places) and decides, for each place:

1. Its scene carries another mark than the one the app remembered: **over**. Another device has put its
   own show there. Nothing is touched.
2. Its scene's `status.active` is `dynamic_palette`: **playing**.
3. Otherwise (the scene is `inactive` or `static`, or it is gone) someone has used the lights since.
   - Another scene that has one of these lights reports `dynamic_palette`: **over**, nothing is touched.
   - Every light of the place is on, every one that can drift still does (`dynamics.status` is
     `dynamic_palette`), and at least one does: **playing**. This is a room that was switched off and on
     again: the lights went back to drifting, and the show never left.
   - Anything else: **over**. Each light that still drifts is given the colour and the brightness it had
     before the show, without being switched on or off: a light that someone switched off keeps drifting
     inside, and would drift again when switched on. The other lights are left as they are, because they
     are now what someone chose.

- **Playing:** the app plays the show again as written, from the show's beginning, and the screens show
  it as having played all along.
- **Over:** the app forgets the record. Its scene stays.
- The bridge cannot be reached: the place is shown as playing on the bridge, and asked about again later.

[`on-the-bridge-vectors.json`](on-the-bridge-vectors.json) has this decision as cases; every app runs
them.

## 6. Stop, the switch, demo mode

- **Stop** ends a show whoever plays it, the app or the bridge: from the app, a widget, a Live Activity,
  the menu bar, a notification, Siri or a shortcut, the watch. "Stop all" does it for every place.
- Putting the lights back (`rooms.md`, section 3) now always writes each light's colour and brightness,
  also for a light that is off, and only then switches off a light that was off before: writing its
  state is what ends the drift in a light. Deleting or changing the scene does not.
- When putting the lights back is switched off in Settings, stopping a place that the bridge carries
  recalls its scene with `{"recall": {"action": "static"}}`: the drift ends and the lights keep the
  show's colours.
- A place that the bridge carries on counts as playing for everything in `rooms.md`: starting a show in a
  place that shares lights with it stops it first.
- **The switch.** Settings has "Shows go on without the app", on by default. Under it the app says that
  it keeps a scene named Light of Huedot in each room it has played in, and that an assistant linked to
  the Hue account may announce it once. Off: nothing is handed over, no scene is made or written, and a
  show pauses or stops when the app cannot go on, as it did before this. Scenes already made stay.
- **Demo mode.** There is no bridge to carry anything. A show that was playing when the app was left is
  playing when the app is back, from its beginning.

## 7. What this does not do

- It does not make the bridge follow the steps of a show. Nothing an app can give a bridge does that.
- It does not use the lamps' own effects (candle, fire, sparkle and the like) or flashing signals.
- A device that is switched off or loses the network without warning cannot hand over. The lights then
  stay as the last step left them until the app is back.
- One device does not show or stop what another device plays or handed over. It can start a show in that
  place, which takes the lights; the first device then finds its show over (section 5) or gives way
  (section 9).

## 8. What a real bridge did

Checked on 2026-12-28 on a Hue Bridge of the square kind (model BSB002) with three colour lights in one
room, with requests as written above.

- A scene with `palette`, `speed` and `actions` is made in one `POST` (it took 1.3 s). The bridge stores
  the palette as given.
- `recall` with `dynamic_palette`: the scene's `status.active` becomes `dynamic_palette`, and each
  light's `dynamics.status` becomes `dynamic_palette` with the scene's speed. A `duration` in the recall
  is accepted. A light that was off is switched on.
- **The lights do the drifting, not the bridge.** The colour the API reports for a light changes once or
  twice after the recall and then stands still, and the brightness it reports is the one in `actions`:
  how it looks cannot be read back, only whether a light still drifts.
- `speed` written while the scene plays is not used until the next recall. A recall together with
  `speed` in one request is refused (`Recall cannot be combined with modifying 'speed'`).
- Writing another `palette` and `speed` into a playing scene is accepted and makes the scene `inactive`,
  while the lights drift on with the old colours; the next recall starts the new ones.
- A command to one light ends the drift in that light (`dynamics.status` `none`), makes the scene
  `inactive`, and leaves the other lights drifting. A command to every light ends it everywhere.
- Changing the room's brightness through its `grouped_light` changes nothing else: scene and lights go
  on.
- Switching the room off through its `grouped_light` makes the scene `inactive`; the lights are off and
  still report `dynamic_palette`. Switched on again the same way, they still report it. The same holds
  for one light switched off by itself.
- Colour and brightness written to a light that is off, without `on`, end its drift and leave it off.
- Recalling another scene of the room ends the drift in all lights and makes ours `inactive`.
- Deleting a scene while it plays does not stop the lights: they drift on.
- `recall` with `static` ends the drift and makes the scene `static`.
- A service linked to the Hue account (Alexa) announced every scene that was made, within a minute.

Seen in the room by its owner during that check: the colours drift smoothly.

How fast each `speed` looks, checked on 2026-12-30 with two colour lights, the eight colours of Rainbow
Wheel and somebody watching, about 40 seconds each: at 0.45 the lights all but stand still, at 0.55 they
are far too slow, 0.65 is good, 0.75 very good, 1 fast. The `duration` of the recall makes no difference to
it. The bridge says `dynamic_palette` at every speed, so it cannot tell that a show looks frozen.

Not checked on a real bridge: other palettes at these speeds; a palette of fewer than five or of nine colours; writing `metadata` into an existing scene; lights without colour, and lights
that cannot drift; a zone; more than one bridge.

## 9. Two devices, one room

Two devices that play in the same room at the same time both send to its lights, and the room shows a mix
of the two shows. So **the show that was started last has the lights**, and the other device gives way.
The mark in the scene (section 2) is how a device tells the others that it has started a show.

- **Looking.** While the app itself plays a show in a place (not while the bridge carries it), it reads
  that bridge's scenes (`GET /clip/v2/resource/scene`) once the show has been put into its scene, or has
  turned out not to go into one, and then every **3 seconds**, counted from the answer; when the answer
  took longer than three quarters of a second, after four times as long as it took, so that a bridge with
  hundreds of scenes is not kept busy with them. One request for a
  bridge, however many of its places play. It is a read and sends nothing to a light, so it does not take
  the turn of a group command. A look that fails changes nothing; the next one follows 3 seconds later. In
  demo mode there is nothing to look at.
- **What counts.** Of the scenes whose `appdata` begins with `lohd.`: those that share a light with the
  place, by the lights their `actions` name, and the place's own (for all the lights of a bridge, those of
  its rooms) in any case.
- **The first look** remembers the mark of each. If one of the place's own scenes that this start was
  written into already carries another mark than the one written there, the place gives way at once.
- **Every further look** compares. A scene that carries another mark than the one remembered, or that is
  new, belongs to a show that someone started after this one: the place **gives way**. A mark that this
  same run of the app has written, for whichever of its places, never makes a place give way. A scene that
  is gone changes nothing.
- **An old mark is not another device.** A bridge may go on showing the mark a scene had for a moment after a
  new one was written, or say "done" and never take a new mark into a scene that exists (section 8: not
  checked). So the app keeps, for each room or zone, the marks it has itself written over, and reads any of
  them as the one it wrote last: in the looks, before a hand-over, and when it takes a show over again
  (section 5). Before it writes over a scene it knows, it reads the scenes once more, so that it knows what it
  replaces. What was replaced in a scene that is handed over is remembered with the hand-over. Every start
  makes a new mark, so an old one never comes back with another show.
- **Giving way:** the show ends in that place, with its sound. What waits to be sent to its lights is
  dropped, no light is put back and no scene is touched: the lights are the other show's now. The record of
  how they were before is forgotten. The app says once: "Another device started a show in <place>, so this
  one stopped." Off screen Android says it in a quiet notification. The other places play on.
- **A place that is paused**, by the person or because the app could not go on, is looked after in the same
  way while the app runs, and before it carries on.
- **Before a place is handed over** (section 4) its scene is read once more. If it carries another mark, the
  place gives way and is not handed over: the recall would start the wrong show, over the other device's.
- **A show that is not put into a scene because it listens** (Live Sound) still says that it started: when
  the place has the app's scene already, its `metadata` is written with a new mark, and nothing else. No
  scene is made for it.
- **Telling the lights again.** The device that gives way may have sent a last colour after the new show had
  begun. So **once, 8 seconds after a show was started** in a place, the app sends each light what the show
  last told it, complete, fading over what is left of its fade and at least 400 ms. Not for a show that is
  held or carried by then, and not when a show is taken over again (section 5).
- With "Shows go on without the app" switched off no scene is written, so other devices cannot see that this
  one started a show. It still looks, and gives way itself.
- A version of the app from before this rule neither looks nor gives way.

[`two-devices-vectors.json`](two-devices-vectors.json) has the decision as cases; every app runs them.
