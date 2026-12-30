# Program status marks, key modes and undo close on macOS (2026-12-30)

macOS 26.5.2, arm64, uncommitted changes over `c395fd42`.
`make cocoa-workspace-e2e` now has a section for these, with keys sent as
`NSEvent`s through `NSApplication`. The whole check passes, and screenshots
show the marks, the `[panes]` prefix and the restored pane.

## Bugs found and fixed

- **Crash on a blocked question.** With a control socket active, a program
  printing `OSC 7501;state=blocked:kind=question` ended Kiwi with "unknown
  Kiwi event kind": the report's `kind` replaced the event's own. Events now
  carry it as `blocked_kind`, and program fields cannot replace an event's
  kind, window or pane.
- **Blank tab after closing one.** After closing a tab, the next new tab never
  drew, through output, a resize and reselection. Reproduced on a clean
  `c395fd42`. Closing cleared the Metal layer's contents (`4a25d681`), and the
  layer pool gave that layer to the next window, where it never showed another
  frame. `KIWI_GPU_LAYER_POOL=0` or `KIWI_GPU_CLOSE_FLUSH=0` each avoided it.
  Closing now presents a 1x1 frame instead (`tiny`), which the
  [soak](2026-12-10-daily-use-soak.md) measured at 0.031 MiB per tab against
  0.005 for clearing and 2.054 for neither. That soak could not see the blank
  tabs.
- **Key modes typed into the shell.** The Cocoa text-input view turned a key
  into text before Kiwi's bindings saw it, so letters in a key mode, and
  `ctrl+alt+m`, were typed. The view now offers each key to `on_pre_key`
  first, as GTK does, unless an input method is composing.

Linux CI passed on `ec29e131` (run `52701109505`), including the GTK check's new
blocked-question step.

`make check` passed (949 deterministic and 37 PTY tests) before the one-line
change of close mode; the deterministic tests and the live check passed after.

## Not verified

- Whether the small growth left in the [soak](2026-12-10-daily-use-soak.md) with
  `tiny` (0.042 MiB per tab, run `52701426047`) levels off in a longer run.
- Real key presses, a held key, and an input method composing while a key mode
  is on. The check sends single synthetic key presses.

## Follow-up: undo for a closed tab

`⇧⌘T` now reopens a tab closed with `⌘W`. The application keeps the closed
tab's layout and shells, and any tab left in its group can bring it back.
`make cocoa-workspace-e2e` closes the middle of three tabs and reopens it with
real key events: same position, shell process, pane ID, text and shell
variable. Unit tests cover splits, expiry, order, busy shells and the window
limit. The control API's `close` kept panes for undo although the guide said
it did not; it no longer does.

Not verified live: closing with the tab's own close button, a reopened tab
that has splits, and undo from another window's tab group.

## Follow-up: detecting a blank tab

`make cocoa-workspace-e2e` now captures what macOS shows for five new or
reopened tabs and requires text pixels in the first three rows. Healthy tabs
showed 330 or more against a minimum of 60. With the old bug switched on
(`KIWI_GPU_CLOSE_FLUSH=contents`) the tab opened after closing one showed 0 and
the check failed. It has only run on one Mac, at 2x display scale. The check is
part of the on-demand "Cocoa workspace automation" workflow, not of every push.
