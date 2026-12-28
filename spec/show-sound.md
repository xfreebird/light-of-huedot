# A sound for a show

A show can have a sound: an audio file that plays, in a loop, for as long as the show plays. This is what
every app does about it.

## 1. The sound of a show

- Any show can have one sound, a built-in show as well as one made in the editor. The person picks an audio
  file; the app **copies** it into its own storage and plays that copy, so the original can be moved or
  deleted. Removing the sound deletes the copy. Deleting a show deletes its sound.
- What can be picked is what the platform plays without extra software (at least MP3, AAC/M4A and WAV). A
  file the platform cannot play, or one larger than 100 MB, is refused with a message, and nothing changes.
- The show keeps, next to its speed and brightness: whether it has a sound, the name the file had (shown on
  the show's screen), and a volume from 0 to 1 (1 by default). The file itself is kept beside the app's
  other data under the show's id; the name is only for showing.
- **The sound stays on the device.** It is not part of a show link, it is not sent through iCloud or a
  backup that leaves the device, and a show added from a link has no sound. Apple TV, which has no way to
  pick a file, has no sounds.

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
- **iPhone, iPad, Vision Pro:** while a show's sound plays, the system lets the app keep running with the
  screen locked, so the lights carry on too. A show without a sound still pauses when the app leaves the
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
