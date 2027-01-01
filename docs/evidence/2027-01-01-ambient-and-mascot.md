# Ambient mode and the mascot

Measured on an Apple Silicon MacBook, macOS 26, 1 January 2027, without a window.

## Ambient mode

- Sunrise and sunset are within 4 minutes of published times for Greenwich, New York and
  Sydney, in June and December. Tromso has neither in June or December, as it should.
- Every pair of built-in themes was stepped through in 40 steps: no text color falls below
  the contrast of its own theme, or 4.5:1 if that is higher, by more than rounding (0.12).
- The background moves by at most 2 of 255 per channel between two of the 1,200 steps.

| Cost (LuaJIT, 200x60 pane) | Mean | Worst |
| --- | --- | --- |
| At rest: work out the moment, every 5 minutes | 0.03 ms | 0.14 ms |
| Drifting: work out the colors, every 3 s for a 60 minute drift | 0.07 ms | 1.7 ms |
| Drifting: recolor a pane's cells | 0.16 ms | 0.9 ms |

About 720 of the 1,200 steps of a light to dark drift change a color, and each of those
draws the visible panes once. At rest nothing is drawn.

Limits:

- Between light and dark, either the text color jumps once or the text is unreadable for a
  while. Kiwi lets it jump, at the background where white and black read equally well.
- Several colors of `light` start below 4.5:1 on their own background. Ambient mode keeps
  that; `minimum-contrast` raises it.
- Not checked in a live window: the redraw while drifting, the title bar turning dark, and
  macOS switching between light and dark with `ambient-schedule = macos`.
