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
