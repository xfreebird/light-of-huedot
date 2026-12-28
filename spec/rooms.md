# Several places at once

A show plays in a place: a room, a zone, or the whole home. More than one place can play at the same time,
each with its own show. This is what every app does about it; how it looks is for each platform to decide.
An app paired with several bridges follows this for each bridge: [`bridges.md`](bridges.md) says how.

## 1. Places and their shows

- At most one show plays in a place. Starting a show in a place where one plays replaces it there, without
  putting the lights back in between.
- Each playing place has its own show, its own start time and its own pause state. Speed and brightness
  stay a setting of the show (as before), so a show that plays in two places has the same speed in both.
- **A light is driven by one show at most.** Two places can share lights (a zone inside a room, the whole
  home and any room). Starting a show in a place stops the show of every other place that shares a light
  with it, first. The lights of a stopped place that are not in the new place are put back as described
  in section 3.
- The place the screens act on (the one chosen in the place picker) is the *current place*. Play starts the
  show there. Choosing another place never stops anything.
- Stop ends the show of one place. "Stop all" ends every show. Leaving demo mode and quitting stop all;
  disconnecting a bridge stops the shows of its places.
- A show that follows sound (Live Sound) may play in several places; they all follow the same microphone.

## 2. One bridge, one budget

The bridge passes on about ten light commands a second however many places play. There is still one
command queue for the bridge, with the limits it had: one command every 125 ms at most, one group command
a second at most, three in flight at most, and a later command for the same light folded into the waiting
one, which keeps its place in line. Several bridges have a queue each, and this section holds for each
bridge by itself (`bridges.md`, section 3).

- Because a waiting command keeps its place and every light has at most one, the lights of all places take
  turns: no place can starve another.
- A show paces its fades by how many lights are being driven. With several places playing that number is
  **all the lights of all playing places**, not only its own: with twice the lights each one is reached
  half as often, and its fades are twice as long.
- Starting or stopping a show in one place drops only the waiting commands for that place's lights and its
  group. The commands of the other places stay in line.
- When the bridge cannot be reached (eight commands in a row fail), every show on that bridge stops.

## 3. Putting the lights back

- The state of a place's lights is recorded when the first show starts there, and put back when the show
  of that place stops (unless that is switched off in Settings). Replacing the show keeps the record.
- When a show is stopped because another place took some of its lights, only the lights the new place did
  not take are put back. The lights it took keep the record of their original state: it moves to the new
  place, so that stopping there puts them back to what they were before any show.
- How a light is put back so that it also stops drifting when the bridge carried the show, and what Stop
  does when putting back is switched off: [`on-the-bridge.md`](on-the-bridge.md), section 6.

## 4. Outside the app's screens

- What is told to the system (Live Activity, menu bar item, notification, taskbar, the watch) is the list of
  playing places, each with its show, in the order they were started. Where the system has room for one
  only, it is the one started last, with the number of the others.
- Each place can be stopped from there where the platform allows a button for each; otherwise there is one
  button that stops all.
- Requests from outside (Siri, Shortcuts, assistants, launcher shortcuts, links, the watch) act on the
  current place unless they name one. "Stop" without a place stops all.
- A request that names a place no bridge has is refused; it never falls back to another place.

## 5. Demo mode

Demo mode has three places, so that this can be tried without a bridge: the demo room with six dots, as
before, and two more with four and three dots. They share no dots. The names come from `strings/strings.json`.

## 6. What does not change

- A link never starts a show.
- The intro, the editor, sharing and iCloud are as they were: a show is not tied to a place.
- Apple TV plays in several places too; Apple Watch shows and stops what the iPhone plays.
