# Several bridges

A home can have more than one Hue Bridge: a bridge takes about fifty lights. The app can be paired with
several, and treats their rooms and zones as one list of places. This is what every app does about it; how
it looks is for each platform to decide. It builds on [`rooms.md`](rooms.md): a show plays in a place, and
several places can play at once.

## 1. The bridges of this device

- The app is paired with one bridge or more. For each it keeps what it kept for the one: the bridge's id,
  its address, its name, and the fingerprint of the certificate it showed at pairing. The key of each
  bridge is in the device's secure store, under the bridge's id. The bridges are kept in the order they
  were paired.
- An app that is updated from a version that knew one bridge keeps that bridge, its key and the place that
  was chosen. Nobody pairs again because of the update.
- The first bridge is paired as before, when the app starts without one. Another is added from Settings:
  "Add a bridge" opens the same search, with the same way to enter an address. A bridge that is already
  paired is shown there as paired and cannot be chosen.
- Disconnecting a bridge removes its key from this device and stops the shows of its places, and only
  those. If the current place was one of its places, the first place of the first bridge that is left
  becomes the current place. Disconnecting the last bridge leads back to the start, as before.
- The name of a bridge is the name the bridge gives itself, read again whenever the app connects to it.
  Two bridges often have the same name, because few people rename them: where two paired bridges have the
  same name, each is written with the last six characters of its id after it, in capitals:
  `Hue Bridge · 1A2B3C`.
- Which bridges a device is paired with belongs to that device and its network. It is not synced and not
  backed up, and a key never leaves the device, all as before.

## 2. Places

- A place belongs to one bridge: a room or a zone of that bridge, or all the lights of that bridge. What
  identifies a place is the bridge's id together with the id the place has on that bridge. An identifier
  kept from before, without a bridge, means that place on the bridge the app was paired with then.
- **With one bridge everything is as it was:** no screen, no answer and no list names the bridge, and the
  place for all its lights is called "Whole home".
- With several bridges:
  - the places are listed bridge by bridge, the bridges in the order they were paired, each under its name;
  - the place for all the lights of a bridge is named after the bridge, not "Whole home";
  - where a place is named by itself (what plays, the system's own surfaces, an answer to a request), the
    bridge's name is added only when another paired bridge has a place of the same name.
- There is one current place, among the places of all bridges.
- No place reaches across bridges. A show for the lights of two bridges is two places playing.

## 3. Each bridge by itself

- Each bridge has its own connection and its own command queue, with the limits of `rooms.md` section 2:
  one command every 125 ms at most, one group command a second at most, three in flight at most, a later
  command for the same light folded into the waiting one. The bridges do not share a budget: two bridges
  carry twice the commands.
- A show paces its fades by the lights that are driven **on its own bridge**, not on all of them.
- Places of different bridges share no light, so a show on one bridge never stops a show on another.
- When a bridge cannot be reached (eight commands in a row to it fail), the shows of its places stop. The
  shows on the other bridges play on. With several bridges paired, the message names the bridge.
- Whether a bridge can be reached, and whether it still accepts the app's key, is known for each bridge.
  A bridge that cannot be reached, or that wants to be paired again, is listed with what is wrong and
  with the way out (try again, pair again); it has no places for as long as that lasts. The other bridges
  are used as usual. A bridge whose address has changed is looked for by its id, as before.
- Refreshing asks every bridge.

## 4. Shows

- The rules of `rooms.md` hold across bridges: at most one show in a place, several places at once
  whichever bridge they are on, lights put back place by place. "Stop all" stops the shows of every bridge.
- A show that follows sound may play in places of several bridges; they follow the same microphone.
- A show's sound ([`show-sound.md`](show-sound.md)) has nothing to do with the bridge. One sound is heard
  at a time, as before.
- A show, its speed and brightness, a custom show, a link and a community show are not tied to a bridge.

## 5. Requests from outside

Siri, Shortcuts, assistants, launcher shortcuts and the watch act on the current place unless they name
one, as before. When they name one:

- by its identifier: that place, on that bridge;
- by its name: the place of that name is looked for on every bridge. If one bridge has it, that is the
  place. If several have it, it is the one on the bridge of the current place, when that bridge has it;
  otherwise the request is refused, and the answer says that several bridges have a place of that name.
  If none has it the request is refused, as before. A request never falls back to another place.
- Where the system offers places to choose from (a field in Shortcuts, a shortcut being set up), each is
  shown with its bridge's name when several bridges are paired.

The Apple Watch lists the places of the iPhone's bridges, grouped the same way. It pairs with nothing.
An Apple TV pairs with its own bridges, by these rules.

## 6. Demo mode

Demo mode is one bridge that is not there, with three places, as in `rooms.md` section 5. That is what a
person sees.

For checks and pictures, demo mode can be started with two bridges: the first has the demo room and the
place with four dots, the second has the place with three dots. Their names come from
`strings/strings.json`.

| Where | How |
|---|---|
| iPhone, iPad, Mac, Apple TV, Vision Pro | launch argument `-demoBridges 2` |
| Android | `--ei demoBridges 2` |
| Windows, Linux | `--demo-bridges 2` |

## 7. What is not part of this

- One show that plays across two bridges as if they were one place.
- Moving lights or rooms between bridges, renaming a bridge, or anything else that changes a bridge.
- Bridges of another network, or reached over the internet.
