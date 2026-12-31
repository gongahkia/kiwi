# Command map and command timer (2026-12-31)

Features 2 and 9 of [the plan](../NEXT_FEATURES.md).

## Choices

- **One source.** `src/kiwi/terminal/command_status.lua` turns command regions
  into the running command, elapsed time, estimate, last failure and mark
  positions. It draws nothing and is given the time, so folding, the pane
  overview and a menu bar item can use it.
- **The map is a native view**, a sibling of the scroll bar. A mark, tooltip or
  pointer change repaints only that strip and never the Metal surface, and AppKit supplies
  tooltips and the pointing hand. In the renderer it would need room inside the
  pane's drawing area, a new pass and its own hit testing.
- **Room.** The map keeps 8 points right after the text, before a scroll bar
  that stays visible. With the default 6 points of padding the window's edge
  loses at most one column; a pane with a neighbour to its right loses
  one more. The room stays without marks, so the grid never shifts under a program.
- **Collisions.** Marks snap to 4 point steps. A failure wins its step, and the
  running command moves a failure up a step instead of hiding it.
- **Cost.** Nothing is computed until a marker arrives or the history moves.
  While output streams, marks move at most ten times a second.
  Placing 256 commands took about 0.05 ms on this Mac.
- **The timer is the window's subtitle.** It never covers output, also works
  with several panes, and is not part of the tab's name. A label over the pane
  would hide text, and the grid has no spare row. It shows the active pane only.
- **Waking.** Kiwi wakes once a second only while a timed command runs in a visible tab,
  every ten seconds behind other windows, and once a minute after an hour. No
  wake asks for a terminal frame.
- **Command text.** Zsh and fish now report the typed line in the standard
  `cmdline_url` option. Read off the screen it includes the prompt,
  and a prompt with a clock would never match an earlier run.

## Checks

- Unit tests: outcomes, names, estimates, bounds, timer texts and wake times,
  mark positions, collisions, eviction, the alternate screen, click to scroll, room beside
  the scroll bar, and the throttle.
- The strip was drawn into a bitmap without a window, over the dark and light
  theme backgrounds: red, blue and gray marks are distinct on both.
- `./script/desktop-workflow-smoke --command-map-only` covers both features in a
  live window with screenshots 16 to 20. It was written but **not run**.

## Not verified

- Anything in a live window: where macOS puts the subtitle in the compact
  toolbar and how it shortens it, tooltips, clicks, and marks near
  the window's resize edge and rounded corner.
- That a timer tick draws no frame. The live step prints frame counts.
- Bash and Nushell estimates with a prompt that changes: they will not match.

## Left open

- Interrupting a command with Control-C exits 130 and counts as a failure.
- Earlier times are lost when Kiwi quits. Keeping them would make estimates
  useful from the first run of the day, but it writes command lines to disk, so
  it should be a separate, opt-in decision.
