# Sharing a show, and keeping shows across devices

This is the contract every app follows: iOS, macOS, tvOS, visionOS, watchOS, Android, Windows and Linux. The
reference is `tools/show_link.py`; the vectors every app's tests read are `spec/show-link-vectors.json`.

## 1. What is shared

A show made in the editor: its name and its steps. Nothing about the person, the bridge, the rooms or the
lights is in a link. The built-in shows are not shared; everyone has them.

## 2. The token

```
token  = "1" + base64url( raw-DEFLATE( UTF-8( json ) ) )        no "=" padding
json   = {"n": name, "s": [ step, … ]}                          no spaces
step   = [ durationMs, fadeMs, [ colour, … ] ]
colour = [ hue, saturation, brightness ]                        each 0…1
```

- `"1"` is the format version. A decoder refuses any other first character.
- Raw DEFLATE is RFC 1951 with no zlib or gzip wrapper: `Deflater(level, nowrap = true)` on Android,
  `NSData.compressed(using: .zlib)` on Apple platforms, `DeflateStream` in .NET, `deflate-raw` in a browser.
- An encoder writes milliseconds as whole numbers and colours with at most three decimals.
- Two encoders may squeeze the same show into different tokens. Only decoding is compared.

## 3. What a decoder must do

It treats the token as something a stranger wrote.

1. Refuse a token longer than 16 384 characters.
2. Decode base64url (with or without padding), then inflate, and stop with a refusal as soon as the
   output passes 65 536 bytes.
3. Parse the JSON. It must be an object whose `"s"` is a list.
4. Read at most 24 steps. A step must be a list of at least three items: two finite numbers and a list.
   Read at most 6 colours from it; a colour must be a list that starts with three finite numbers.
   Anything else in a step or a colour is skipped, and unknown keys and extra items are ignored.
5. Bring every value into range: duration 300…60 000 ms, fade 0…duration, hue, saturation and
   brightness 0…1. Trim the name and cut it to 30 characters; a missing name is an empty name, which the
   app replaces with its default name for a new show.
6. Drop steps that are left without a colour. Refuse the token if no step is left.

The result goes through the same clean-up as a show from the editor (`CustomShow.sanitized`), so the rule
that keeps abrupt steps under three a second applies to a shared show as well.

## 4. The links

| Form | Looks like | Made by |
|---|---|---|
| Web link | `https://xfreebird.github.io/light-of-huedot/show/#<token>` | Share, in every app |
| App link | `lightofhuedot://import/<token>` | the button on the web page |
| Bare token | `<token>` | nobody on purpose; accepted when pasted |

The token is in the fragment of the web link, so it is never sent to the web server: the page
(`docs/show/index.html`) reads it in the browser, shows what the show looks like and offers to open the
app.

"Add from a link" in an app accepts any of the three forms with other text around it: it looks for
`/show/#` or `import/` followed by a token, and otherwise takes the whole trimmed text as a token.

## 5. What the apps do

**Sharing.** A show the person made has a Share action, on its own screen and in the editor. It hands
the system share sheet one line of text and the web link:

```
“Evening glow”, a light show for Light of Huedot
https://xfreebird.github.io/light-of-huedot/show/#1q1bKU7JS…
```

**Receiving.** An app link that arrives, or a link pasted into "Add from a link" (on Home, beside the
card that starts a new show), opens a confirmation: the name, how many steps and how long the loop is, a
preview on the stage, and two choices, add or cancel.

- Adding makes a new show with a new id made on this device. It never replaces a show.
- If the person already has a show with the same name and the same steps, the app opens that show and
  says so instead of adding a second copy.
- Nothing ever plays because a link arrived. The lights change only when the person presses Play.
- A link that cannot be read gives one plain message and changes nothing.

**Read-only apps.** tvOS and watchOS have no editor and no share or import: shows arrive there through
iCloud (below).

### Texts (`strings/strings.json`)

Use these keys and wordings; add a key if it is not there yet.

| Key | English |
|---|---|
| `share.action` | Share |
| `share.message` | “{name}”, a light show for Light of Huedot |
| `import.action` | Add from a link |
| `import.prompt` | Paste a show link |
| `import.paste` | Paste |
| `import.title` | Add this show? |
| `import.note` | It is added to your shows. Nothing plays until you press Play. |
| `import.add` | Add to my shows |
| `import.invalid` | This link does not hold a show that Light of Huedot can read. |
| `import.already` | You already have this show. |

## 6. Keeping shows across devices

### Apple devices: iCloud

The shows a person made are kept in iCloud's key-value store, so they appear on that person's other
Apple devices signed in to the same iCloud account. The app keeps working without iCloud; the copy on
the device (UserDefaults) stays the one the screens read.

- Entitlement `com.apple.developer.ubiquity-kvstore-identifier` =
  `$(TeamIdentifierPrefix)com.xfreebird.lightofhuedot` in every Apple app, the watch app included, so
  they all see one store.
- One key, `shows.v1`, holding JSON:

  ```
  {"shows": {"<id>": {"m": <modified, ms since 1970>, "show": {"id", "name", "steps": […]}},
             "<id>": {"m": <deleted at, ms since 1970>, "x": true}}}
  ```

  `show` is the same JSON the apps already store. An entry with `"x": true` is a deletion.
- Merging is per show id and the newer `m` wins; on a tie a deletion wins. Deletions are kept for 90 days
  so that a device that was away does not bring a deleted show back.
- The app merges at launch, when it comes to the foreground and when iCloud says the store changed, and
  writes after every save or delete.
- The store holds 1 MB. If the shows do not fit, the app keeps them on the device, stops writing, and
  says so in Settings.
- Settings has a switch, on by default, "Keep my shows in iCloud". Off: the app neither reads nor writes
  the store, and what is on the device stays.
- The bridge key is never synced. Each device pairs with the bridge itself.
- tvOS and watchOS only read: they never write shows or deletions.

| Key | English |
|---|---|
| `sync.title` | iCloud |
| `sync.toggle` | Keep my shows in iCloud |
| `sync.note` | Shows you make appear on your other Apple devices that use the same iCloud account. The bridge key stays on this device. |
| `sync.unavailable` | Sign in to iCloud on this device to use this. |
| `sync.full` | Your shows no longer fit in iCloud. They stay on this device. |

### Android: the device's backup

Android has no store like iCloud's that works without the app running its own sign-in and its own cloud
project. What the system offers to every app is its backup: Google's cloud backup and the cable or
Wi-Fi transfer to a new phone.

- The shows the person made and the settings are in the backup. The bridge key is not: it is encrypted
  with a key that never leaves the device. After a restore the app asks to pair again and the shows are
  there.
- This restores; it does not sync two phones that are both in use. To move a show between them, share it.

| Key | English |
|---|---|
| `backup.note` | Your shows and settings are part of this device's backup when backup is on. The bridge key is not: pair again after restoring. |

### Windows

Shows are kept in the app's roaming-free local data. To move a show, share it.

### Linux

Shows are kept in a file of the person's own (`$XDG_DATA_HOME/lightofhuedot/shows.json`), which a backup
of the home folder takes along. To move a show, share it. A Linux desktop has no share sheet: Share puts
the line of text and the web link on the clipboard and says so (`share.copied`).
