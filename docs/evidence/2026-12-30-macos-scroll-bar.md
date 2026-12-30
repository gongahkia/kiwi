# Scroll bar over text on macOS (2026-12-30)

macOS 26.5.2, arm64, uncommitted changes over `ec29e131`.

- **Overlay bars** ("When scrolling"): for about a second after new output,
  AppKit filled the bar's track with opaque white over the last columns. The
  bar now draws only a translucent gray thumb.
- **Bars that stay visible** ("Always"): the bar permanently covered the last
  columns. The grid now leaves 14 points for it at the window's right edge,
  and panes with a neighbour to their right give up the columns it needs. The
  room is kept even without history, so the grid does not change when output
  first scrolls. `scrollbar = never` keeps no room.

Checked with screenshots of a split window in both styles and an unsplit one
with bars always visible, setting `-AppleShowScrollBars Always` for the test
process only. `make check` (950 deterministic, 37 PTY) passed before the last
repaint fix in `native/cocoa_workspace_chrome.m`; `make cocoa-workspace-e2e`
passed after it.

Not verified: changing the setting while Kiwi runs, dragging or hovering over
the new thumb, and a light terminal theme. The GTK bar still lies over the
last columns whenever there is history, with a translucent track; it was not
changed.

## Follow-up: first prompt in CI

With "Show scroll bars" on Automatic and a mouse attached, AppKit answers
"overlay" at first and corrects itself 10 to 20 ms later, once the event loop
runs. The shell started at the wider size and the grid then shrank, which left
zsh's `%` marker on the first line and failed `desktop-workflow-smoke` in CI.
Kiwi now waits up to 50 ms, once per process and only on Automatic, for the
settled answer. A test program linked to the native library got the settled
answer first in all three Automatic runs. A Mac with only a trackpad pays the
full 50 ms at launch.

The mouse had disconnected by the time of the live runs, so a shim in the test
process reported "overlay" and then switched. A switch after 60 or 80 ms, past
the wait, reproduced the CI failure exactly. A switch after 12 ms passed the
full `desktop-workflow-smoke` twice, as did this Mac's own setting once. The
other targets in CI's "graphical interaction checks" step pass with bars
always visible.

The divider drag in `desktop-workflow-smoke` assumed the divider was midway
between the panes' text, which the reserved room breaks; the fixture now finds
it from the second pane.

CI passed with this on `a806fd59` and failed again on `52509259` with the same
`%`, so 50 ms is not always enough. Kiwi now keeps the bar's room free until
AppKit answers, for up to a second, because a grid that grows under a new shell
does no harm. A Mac whose bars do fade widens its first shell once, a second
after its first launch; the `KiwiScrollBarsFade` default then remembers that,
and is cleared if a mouse turns up. `desktop-workflow-smoke` passes with the
simulated switch after 80 ms, 300 ms and never. One gap is left: on a
remembered Mac, a mouse attached since and found after more than 50 ms can
still leave the `%` for one launch.
