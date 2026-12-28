# The intro: the icon's scene, moving

When an app starts, the scene of its icon comes together: the sphere lights up, the ring appears, and the
four small spheres sweep round the ring, behind the sphere and in front of it, to where the icon has them.
Then the first screen fades in. This is the contract for it. The reference for the numbers is
`tools/intro.py`; the moments every app's tests read are in `spec/intro-vectors.json`. The icon itself is
drawn by `tools/platform_icons.swift` from the same scene.

## 1. The scene

Everything is measured in units of the stage's height, from the middle of the stage, with y upwards. The
stage is a square; the scene is drawn at 0.86 of it, so that the light around the spheres has room.

| Thing | Numbers |
|---|---|
| Sphere | radius 0.212, in the middle |
| Ring | an ellipse 0.405 across and 0.128 along (half sizes), rolled by -16 degrees (clockwise) |
| Small spheres, in the order they set off | blue at 300 degrees, radius 0.040; red at 212, 0.035; violet at 38, 0.036; green at 148, 0.034 |
| Depth | a small sphere's radius is multiplied by `1 + 0.30 × near` |

A point of the ring at angle `a` (0 on the right, counter-clockwise) is at

```
x = 0.405 cos a,  y = 0.128 sin a,  then rolled:  (x cos r - y sin r,  x sin r + y cos r),  r = -16°
near = -sin a          1 at the nearest point of the ring, -1 at the farthest
```

The lower half of the ring is the near one. What is far (`near < 0`) is drawn before the sphere, what is
near after it, the nearest last. That order, and the growing and shrinking, is what gives the scene its
depth; no app needs a 3D engine for it.

The look: light comes from the upper left. Each sphere is brightest a third of its radius up and to the
left of its middle and darkens towards the opposite edge, with a small soft white shine near the bright
spot. The big sphere is amber (near white at the bright spot, through `#FFC854` and `#FA9428`, to `#A04212`
at the dark edge) and glows: a warm light around it that adds to what is under it. The small spheres have
their colour in the middle of that range (blue `#2979FF`, red `#FF2D55`, violet `#8C5CFF`, green
`#00E696`) and a fainter glow of their own. The ring is a thin pale line (`#CED4FF`), thicker and brighter
where it is nearer. The field behind is near black (`#080912`) with a little indigo (`#222454`) in the
middle. An app draws this with what its platform has (gradients on a canvas); it need not match the icon
pixel for pixel, but the shapes, the colours and the order must.

## 2. The motion

`t` is seconds since the intro began. `clamp` keeps a number between 0 and 1.

```
smooth(u)       = u² (3 - 2u)                          after clamp
easeOutCubic(u) = 1 - (1 - u)³                         after clamp
easeOutBack(u)  = 1 + 2.70158 (u - 1)³ + 1.70158 (u - 1)²   after clamp

sphere scale    = 0.55 + 0.45 easeOutBack(t / 0.60)    it swells a little past its size and settles
sphere opacity  = clamp(t / 0.25)
glow            = smooth((t - 0.10) / 0.70)
ring opacity    = smooth((t - 0.30) / 0.50)

small sphere i  (0 blue, 1 red, 2 violet, 3 green)
  start         = 0.25 + 0.09 i
  angle         = rest - (1 - easeOutCubic((t - start) / (1.70 - start))) × (420 + 30 i)   degrees
  opacity       = clamp((t - start) / 0.25)

name opacity    = smooth((t - 1.05) / 0.50)            "Light of Huedot" under the stage
name rise       = 0.03 (1 - name opacity)              it comes up by this much as it appears
```

The intro is 2.2 s long. After that, for as long as the app is not ready to show its first screen, the
scene stays and the glow breathes: `glow × (1 + 0.06 sin(2π (t - 2.2) / 2.4))`. Then the intro fades out
over 0.35 s while the first screen fades in.

When the system asks for less motion nothing moves: the whole scene and the name are at rest and fade in
with `smooth(t / 0.40)`; that intro is 1.0 s long and fades out over 0.25 s.

## 3. What the apps do

- The intro plays once when the app is started, over a field that fills the window, in the dark colours
  above whatever the app's appearance is. It does not play when the app comes back from the background.
- A tap, a click, a key or a press on a remote ends it at once (the fade-out starts), as soon as the first
  screen is ready.
- It ends at once when a show link arrives, so that the question the link asks is not kept waiting.
- It does not play when the app is started for its pictures (`-screen …`, `-storeshots YES` and their
  like on each platform) or with `-intro NO` (`--no-intro` on Linux and on Windows), which tests use.
- Nothing about the app waits for it: the bridge is looked for and the shows are loaded underneath.
- Apple Watch has no intro; a watch app should be on its first screen at once.
- The website shows the same scene on its first page (`docs/assets/intro.js`). There, after the intro, the
  small spheres keep drifting round the ring, and a visitor who asked for less motion sees the still icon.

## 4. The vectors

`spec/intro-vectors.json` holds the scene's numbers, the lengths, and for a list of moments everything
section 2 defines: the sphere's scale and opacity, the glow, the ring's opacity, the name's opacity and
rise, and for each small sphere its angle, its place (`x`, `y`), how near it is, its radius with the depth
applied, and its opacity. `calm` holds the fade for less motion. A test computes the same from its app's
own code and compares with a tolerance of 0.00001.

`python3 tools/intro.py vectors` writes the file, `check` fails when it is out of date, and
`at <seconds>` prints one moment.
