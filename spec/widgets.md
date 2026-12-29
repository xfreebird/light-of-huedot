# Widgets

A widget on the home screen of an iPhone, an iPad or an Android phone or tablet: it starts a show and stops
what plays, without opening the app first. What plays *now* is also told by the Live Activity and the
notification (`rooms.md`, section 4); a widget is there when nothing plays as well.

## 1. The two widgets

- **A show** (small): one show. Its picture, its name, and a button that starts it. While it plays in the
  widget's place the button stops it, and the line under the name says where it plays.
- **Light shows** (medium): up to four shows side by side, each with its picture, its name and the same
  button. Above them one line: what plays and where, as the Live Activity words it, with a Stop button; or
  "No show is playing."

Pressing the picture or the name opens that show's screen in the app and starts nothing, like a link.

## 2. What the person chooses

- The show or the four shows, among the built-in ones and their own, and the place: a room or zone of the
  bridge, or "The place chosen in the app", which is what it is until they choose.
- Until they choose, the small widget has Campfire, and the medium one Campfire, Sunset Drift, Ocean Tide
  and Aurora.
- Live Sound is not offered: it needs the microphone, which only the app on the screen may use.
- A show that was deleted leaves the widget's own default in its place. A place that no bridge has any more is
  said to be unknown when its button is pressed, and starts nothing; it never falls back to another place.

## 3. What the buttons do

- **Start** starts the show in the place, as the app's own Play button would, without bringing the app up.
  - iPhone and iPad: the system wakes the app in the background. The app cannot keep playing there, so the
    Hue Bridge carries the show on from the first moment (`on-the-bridge.md`, section 4), without its sound.
    With "Shows go on without the app" switched off, the button opens the app on that show's screen.
  - Android: the app's service starts and plays the show as it is written, with its sound. Where the app may
    not show notifications the system does not let it play without a screen, so the button opens the app,
    which plays the show and asks for the permission.
  - Demo mode on iPhone and iPad: there is no bridge to carry a show on, so the button opens the show's
    screen.
- **Stop** in a tile stops the show in that place; the Stop button over the four stops every show. The
  lights are put back as Settings says.
- No bridge is paired yet, and demo mode is off: the widget says "Open the app to connect to your Hue
  Bridge." and pressing it opens the app.

## 4. Keeping it true

- The app tells its widgets whenever a show starts, stops, pauses, is handed over or gives way, and when the
  list of shows or places changes. A widget asks no bridge by itself and has no timetable.
- What the widget knows is: the person's own shows, the places by name, what plays where, whether a bridge is
  paired. No key, no address and no id of a bridge other than the ids of its places leaves the app's own
  storage. On Apple devices it lies in the app group `group.com.xfreebird.lightofhuedot`; it is not synced.
- When nothing told the widget that a show ended, because the bridge carries it and someone switched the
  lights off, the widget says that it plays until the app has looked again.
- The picture stands still.
