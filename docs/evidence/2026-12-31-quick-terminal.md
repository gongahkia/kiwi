# Quick terminal, 2026-12-31

The quick terminal was dropped in `ac84e7cb` after redraw stalls on Linux. It
is back for macOS as an AppKit panel. No live run has happened yet: everything
below is from reading code, unit tests and headless measurements.

## Why it stalled, and why it cannot here

Nothing of the Linux code is left, so its cause was not found. Kiwi on macOS had
its own way to stall: wgpu refuses to draw into a window that macOS reports as
hidden, and Kiwi then waits 250 ms before it tries again
([sustained load](2026-10-26-sustained-load.md)). A window that was just ordered
in is still reported hidden for a moment, so its first frame could come a
quarter of a second late.

- The Metal layer keeps its last frame while the window is hidden, so showing
  it needs no drawing. If that frame is out of date, one new frame is drawn
  first.
- At most one frame is drawn each time it is hidden. The layer has three
  drawables: one on screen, one drawn, one free. More would leave none, and
  asking for another blocks for up to a second.
- For half a second after showing, the panel reports itself visible to wgpu, so
  the first frames are not refused.
- Showing never waits for drawing: if no frame can be drawn, the last one shows.

## From key press to screen

1. macOS delivers the key to Kiwi's event loop. The handler only notes the time.
2. The window manager takes it right after the event wait, before any window runs.
3. If the last frame is out of date, the hidden window gets one turn to draw.
4. The panel is ordered in with the keyboard, then Kiwi is made the active app.
5. A fresh frame follows in the same turn.

No window, font, shell, GPU context or pipeline is created on this path. They
are made about a second after launch, once the user has not typed or clicked for
0.3 s (or after 10 s), and the first frame is drawn while hidden. A hidden
window has no timers, so it does not wake Kiwi unless its programs print. Without
a key or a use of the action, the module is not even loaded.

`KIWI_PERFORMANCE_TRACE` records three phases, all from the press:

| Phase | Ends when |
| --- | --- |
| `quick-terminal-show` | The window is ordered in. `drawn` says whether step 3 drew, `prewarmed` whether the first frame was ready. |
| `quick-terminal-frame` | The first frame drawn after that was handed to Metal. |
| `quick-terminal-visible` | `visible_ms`: macOS first reported the window visible. |

The time a real key spends inside macOS before Kiwi's queue is not included.

## Choices

- **Swift.** `native/quick_terminal.swift` is Kiwi's first Swift file.
  `script/build-native` compiles it for the macOS version the C objects were
  built for. A build with `MACOSX_DEPLOYMENT_TARGET=14.0` had 14.0 in both, and
  two release archives were identical. A small Swift library took about 0.3 ms
  to load from LuaJIT once cached, on macOS 26.5.
- **GLFW's window becomes a panel** by changing its class, because only a
  nonactivating panel can appear over another app's full-screen Space and GLFW
  makes plain windows. If GLFW's window class is ever not the size expected, Kiwi
  reports it and has no quick terminal.
- **Instant by default.** An animation delays the first full view. When one is
  set, Core Animation slides the content inside a window that does not move, so
  it costs Kiwi no frames and stays off the neighbouring display.
- **No tabs.** Kiwi's tabs are AppKit's, which need a title bar.
- **Kiwi stays open** after its last window closes while a key is set. The last
  window's layout is kept.
- **A failing shell** is started three times, then only when asked for.

## Checks

- `tests.test_quick_terminal` runs the window manager on a pretend clock:
  placement, warming up, sleeping while hidden, the order of drawing and
  showing, focus, shell exit, quitting, layouts and key errors.
- `make quick-terminal-check` passes all 12 steps on an Apple Silicon Mac
  (2026-12-31): warming up, showing over Finder, 40 repeated shows, output while
  hidden, 20 s hidden, focus loss, the menu item, splits, secure entry, risky
  paste, shell exit, and staying after the last window.

| Milliseconds after the press | Count | p50 | p95 | Max |
|---|---:|---:|---:|---:|
| Ordered in, last frame current | 50 | 1.51 | 5.28 | 8.82 |
| Ordered in, drawn first | 5 | 4.98 | 8.52 | 8.52 |
| First fresh frame | 55 | 3.46 | 16.88 | 17.65 |
| Reported visible by macOS | 55 | 26.40 | 39.82 | 40.60 |

The press is simulated inside Kiwi, so the time from the key to Kiwi is not
included. No show stalled; the check fails above 200 ms.

The live runs found two faults:

- **A crash when the quick terminal's shell ended.** Kiwi changed the class of
  GLFW's finished window to a panel. AppKit files key-value observers under the
  class of that moment, so freeing the window raised `NSRangeException`. GLFW
  now allocates a panel from the start.
- **The test harness ran out of LuaJIT C types**, because it declared them again
  on every poll and frame. Kiwi's own count stayed flat over 9 s of heavy output.

## Not verified

Run `make quick-terminal-check` once with `--animation 0.15` and
once with each `--position`. It needs a person for the rest:

- `./script/quick-terminal-check --real-key`, also over a full-screen app. This
  covers the real key, the panel over full-screen Spaces, and the keyboard
  arriving there.
- A second display with another scale: the first frame there may be the old one,
  scaled, until the font is made again.
- A system shortcut and one held by another app as `quick-terminal-key`.
- Launch time with and without a key, and idle CPU with the window hidden.
- The command palette, Find and Compose Command above the floating panel.
- Activating Kiwi must not switch to the Space with its other windows.
- Quit in the Dock while a key is set.

Known limits: clicking Kiwi in the Dock with no window open does nothing; use
File > New Window. Two copies of Kiwi cannot share a key.
