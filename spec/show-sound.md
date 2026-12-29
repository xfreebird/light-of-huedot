# A sound for a show

A show can have a sound: an audio file that plays, in a loop, for as long as the show plays. This is what
every app does about it.

## 1. The sound of a show

- Any show can have one sound, a built-in show as well as one made in the editor. The person picks an audio
  file; the app **copies** it into its own storage and plays that copy, so the original can be moved or
  deleted. Removing the sound deletes the copy. Deleting a show deletes its sound.
- A built-in show comes with a sound of its own, and sounds can be switched off altogether: section 5.
- What can be picked is what the platform plays without extra software (at least MP3, AAC/M4A and WAV). A
  file the platform cannot play, or one larger than 100 MB, is refused with a message, and nothing changes.
- The show keeps, next to its speed and brightness: whether it has a sound, the name the file had (shown on
  the show's screen), and a volume from 0 to 1 (1 by default). The file itself is kept beside the app's
  other data under the show's id; the name is only for showing.
- **Where the sound is kept.** The file is kept on the device. It is not part of a show link and not part
  of a backup that leaves the device, and a show added from a link has no sound, unless it is a community
  show that comes with one ([`community-sound.md`](community-sound.md)). On Apple devices a show's sound
  follows the show to the person's other Apple devices through their own iCloud (section 4). Apple TV has
  no way to pick a file: it has the sounds that iCloud brings.

## 2. Playing

- The sound starts with the show and stops with it. It loops without a gap where the platform can do that,
  and fades in over half a second and out over half a second so that it never clicks.
- Pausing the show pauses the sound; carrying on carries it on from where it was.
- Changing the volume acts at once. A show's own speed does not change its sound.
- **One sound at a time.** When several places play (spec/rooms.md), the sound is that of the show started
  last among those that have one. When that show stops, the sound of the one started before it comes back,
  from its beginning.
- Live Sound never has a sound of its own: it listens, and would hear itself.
- In demo mode the sound plays as it would with a bridge.
- A sound that cannot be played any more (the copy is gone or damaged) does not stop the show from playing:
  the show plays silently and its screen says that the sound is missing.

## 3. Where it is heard

- The sound plays through the device's own output, as music does, and goes on with the screen locked.
- **iPhone, iPad, Mac:** the show's screen has an AirPlay button for choosing speakers. **Vision Pro** has
  none: visionOS gives apps no such button, and the speakers are chosen in its Control Centre. On all four
  the system's own controls (Control Centre, the Lock Screen) show the show's name and can pause and stop
  it; pausing there pauses the show in that place, and the show's screen has a button to carry on.
- **iPhone, iPad, Vision Pro, Apple TV:** while a show's sound plays, the system lets the app keep running
  with the screen locked, or on Apple TV behind other apps, so the lights carry on too. A show without a sound still pauses when the app leaves the
  screen, as before, and the Live Activity says so. A sound turned down to nothing is not playing, and
  keeps nothing running: an app may not stay awake on silence.
- **Android:** the sound belongs to the show's ongoing notification, as media, so the notification and
  the lock screen show the show's name and can pause and stop it. The system's output chooser is used, from
  the notification and from the show's screen: the device's speaker, and wired and Bluetooth headphones and
  speakers. There is no AirPlay on Android, and no Cast: a Cast device fetches what it plays over the
  network, and the sound is a file that stays on the device. With several places playing, the notification
  names the show that is heard rather than the one started last (spec/rooms.md, section 4), because its
  pause button acts on that show.
- **Windows, Linux:** the sound plays on the default output, and the system's volume mixer has it under
  the app's name.
- Another app that starts to play does what the platform expects: the sound stops and the show carries on.
  A phone call pauses the sound and it comes back afterwards.

## 4. Apple devices: sounds in iCloud

A show's sound goes where the show goes: to the person's other Apple devices on the same iCloud account,
an Apple TV included. It uses the switch the shows have, "Keep my shows in iCloud"
([`show-link.md`](show-link.md), section 6): off, or without an iCloud account, a sound stays on the device
it was added on, as before.

- **What is where.** The key-value store says which shows have a sound; the file itself is in the person's
  private iCloud database, which only that person's devices can read.
  - Key `sounds.v1` in the key-value store, holding JSON:

    ```
    {"sounds": {"<show id>": {"m": <modified, ms since 1970>, "name": "…", "volume": 0…1, "size": <bytes>, "sum": "<sha256>"},
                "<show id>": {"m": <removed at, ms since 1970>, "x": true}}}
    ```

    It is merged as the shows are: by show id, the newer `m` wins, on a tie a removal wins, and removals
    are kept for 90 days. A built-in show's sound has an entry like any other.
  - Container `iCloud.com.xfreebird.lightofhuedot`, private database, default zone: one record of type
    `ShowSound` for each show that has a sound. Its name is the show's id; it has `file` (the audio, as an
    asset) and `sum` (its SHA-256, as text). Records are fetched and saved by name only: no queries, no
    zones of the app's own, no subscriptions and no push.
- **Adding, replacing, removing.** A device that gives a show a sound saves the record first and writes the
  entry after it. Changing only the volume writes only the entry. Removing a sound, or deleting its show,
  writes a removal and deletes the record.
- **Fetching.** When the app merges (at launch, when it comes to the foreground, when iCloud says the store
  changed), a device that has no file for an entry, or a file with another `sum`, fetches the record. It
  keeps the file only if its SHA-256 is the entry's `sum`; a record that does not match yet is asked for
  again at the next merge. A fetched sound is a show's sound like any other, with the entry's name and
  volume.
- **Room in iCloud.** The file counts against the person's own iCloud storage. When iCloud has no room for
  it, or the file is larger than iCloud takes, the sound stays on this device and Settings says so. Nothing
  else changes.
- **Apple TV** keeps fetched sounds where tvOS lets an app keep files, which tvOS may empty. A sound that
  is gone is fetched again at the next merge and when its show starts; the show does not wait for it, and
  the sound joins when it is there. The TV plays a sound by section 2, through the TV's own output, at the
  volume the entry gives. It adds, changes and removes nothing.
- **Apple Watch** has no sounds: it is a remote for the iPhone.
- The entitlements are `com.apple.developer.icloud-container-identifiers` with that container and
  `com.apple.developer.icloud-services` with `CloudKit`, in the iPhone and iPad app, the Mac app, the Apple
  TV app and the Vision Pro app.
- A sound fetched for a community show is synced like one that was picked.
- Android, Windows and Linux have nothing like this: there a sound stays on the device.

## 5. The sounds that come with the app, and silence

- **Every built-in show except Live Sound comes with a sound**, made for it and carried inside the app:
  `sounds/builtin/<show id>.mp3`, listed in `sounds/builtin/sounds.json`. It is the show's sound unless the
  person changes that, and it plays like any other sound (section 2), at volume 1.
- For a built-in show the person can:
  - switch its sound off, and on again;
  - pick a file of their own in its place (section 1), and go back to the sound that came with the app,
    which deletes their copy.
- A show made in the editor, from a link or from the community has no sound until it is given one, as
  before.
- **Sounds can be switched off for the whole app.** Settings has "Play sounds with shows", on by default.
  Off: no show makes a sound, whichever it has, and every show's sound is left as it is for when the
  switch is on again. The switch belongs to the device: it is not synced.
- Where a show's sound keeps an app running with the screen locked (section 3), only a sound that is
  really heard does: with sounds switched off, or a show's sound off or at volume 0, the app is not kept
  running, and the bridge carries the show on instead ([`on-the-bridge.md`](on-the-bridge.md)).
- A sound that came with the app is never sent anywhere: every device has it. In iCloud (section 4) a
  built-in show has an entry only when the person changed something: `"x": true` when its sound is
  switched off, a full entry when they picked a file of their own (then there is a record, as for any
  show), and `{"m": …, "b": true}` when they went back to the sound that came with the app, which also
  deletes the record. Without an entry, a built-in show has the sound that came with the app.
- Apple TV has these sounds too, and the switch in its settings. A show's screen there has a switch
  "Play this show's sound" for every show that has one, built in or not. It belongs to that Apple TV: it is
  not synced, and the show's sound is left as it is.
- Where the system's controls (section 3) have room for a picture they show the show's own.
