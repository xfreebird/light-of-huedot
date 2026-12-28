# The apps with a keyboard alone

Every app can be used from start to end without a pointer or a finger: with a keyboard on the Mac, on
Windows, on Linux, on an iPad or an Android device that has one, and on the website. Apple TV's remote and
Vision Pro's eyes are the system's own and are not this contract's matter.

## What must hold on every screen

- **Everything that can be pressed can be reached and pressed.** Tab and Shift-Tab go through the controls
  in reading order; in a grid or a list the arrow keys move between its items; Return or Space presses
  what has the focus. Nothing works by pointer only: not a tile, not a row's Stop, not a colour of a step.
- **The focus is always seen.** What has it shows the system's focus ring or the lighter edge of
  `spec/tiles.md`, in light and dark.
- **Escape goes back:** it closes a sheet, a dialog, a picker or a menu, and nothing else happens. A dialog
  that asks before deleting has Cancel on Escape, and Return does not delete.
- **The focus is never lost or caught.** A sheet that opens takes it; when it closes, the focus is back
  where it was. No screen holds it so that Tab cannot leave a field.
- **Sliders, switches and pickers** answer the keys the system gives them (arrows for a slider, Space for a
  switch).
- **What is done by dragging has a way by keys:** moving a step of a custom show earlier or later, and
  anything else that is dragged.
- **Typing in a field types.** No shortcut without a modifier works while a text field has the focus.

## Shortcuts

With Command on Apple's systems and Control elsewhere. An app keeps the shortcuts it already has; where one
clashes with this list, this list wins.

| Keys | What |
|---|---|
| Command or Control + , | Settings |
| Command or Control + N | A new show of one's own |
| Command or Control + Return | Play the show on screen, or stop it if it plays here |
| Command or Control + . | Stop every show |
| Command or Control + F | The search field, where a screen has one |

On the Mac every one of them is also a menu command, so that it is found. A shortcut the system keeps for
itself on a platform is left out there, and the app's README says so.

## How it is checked

By going through every screen in demo mode with the keyboard alone: home, the place picker, a show's
screen with its sound, the editor of a custom show, importing a show from a link, Settings, pairing up to
the point where a bridge would be asked. What cannot be reached, cannot be seen or does not come back is a
bug and is fixed or named.
