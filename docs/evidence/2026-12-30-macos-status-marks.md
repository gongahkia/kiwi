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
- The live check passes even when a tab is blank; only its optional
  screenshots show it.
- Real key presses, a held key, and an input method composing while a key mode
  is on. The check sends single synthetic key presses.
- Undoing a closed macOS tab. From the code, each AppKit tab is its own window
  and windows are not kept, so `⇧⌘T` should bring back panes only.
