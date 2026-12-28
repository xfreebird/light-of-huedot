# A show's tile under a pointer

The tiles of the shows on the home screen (and the cards of the community gallery on the website) answer
a pointer: a mouse, a trackpad, a pen that hovers, the eyes on Vision Pro. Touch is unchanged.

- **Over a tile:** it rises a little and lights up: it grows to 1.03 of its size, its edge gets lighter
  and its shadow deeper, within 150 ms, easing out. Leaving it undoes that in the same time.
- **Pressed:** it sinks to 0.98 for as long as it is held.
- **Reduced motion** (the system's setting): no growing and no sinking; the lighter edge alone.
- **Keyboard focus** shows the same lighter edge, so that hovering and focus look alike.
- Where the system has its own answer for this, the app uses it and adds nothing of its own: the pointer
  effects of iPadOS, the gaze highlight of Vision Pro, the focus of Apple TV.
- The cards of the gallery on the website are large and hold buttons of their own: they rise by three
  pixels instead of growing, and do not sink when pressed.
- A tile that cannot be opened (there is none today) would not answer.
- Hovering starts nothing: no show, no sound, no request to a bridge.
