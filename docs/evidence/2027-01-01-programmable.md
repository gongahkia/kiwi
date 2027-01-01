# Live settings and the control API, 2027-01-01

## Settings

`tests.test_config_keys` changes every setting in `src/kiwi/config_keys.lua` in a loaded
configuration. Before this, three settings refused a live change and one could be
turned on but not off:

| Setting | Before | Now |
| --- | --- | --- |
| `scrollback-limit`, `scrollback-memory`, `ambiguous-width` | The whole file was refused until a restart | Apply in open panes |
| `diagnostics-report` | Stayed on | Turns off again |
| `shell-integration` | New shells only | The same: a running shell has read its files. The guide and the Settings window say so |
| `tab-bar-position` | Accepted, does nothing | The same: macOS decides |

A reload in the middle of a command no longer loses that command's start time. A
mistake in an imported file names the file, and one in the script names the line; the
old settings and script stay.

## Control API

| Part of Kiwi | Before | Added |
| --- | --- | --- |
| Windows, tabs, panes, text, events | yes | Events for zoom, names, folds, widgets, notes, shown parts, waiting work, settings and scripts |
| Settings, themes, reload | no | yes |
| Everything a key can do | no | `run-action`, except 3 with a stated reason |
| Command output, folds, comparing, history, stats, search, rewind | no | yes |
| Inbox, answers, notch, menu bar, overview, quick terminal, notes, pins, projects, widgets | no | yes |
| Waiting for a prompt, a command, text or an exit | only through events | `wait` |
| AppleScript | 8 fixed commands | unchanged; Shortcuts can run `kiwi ctl` in a shell step |

Requests may now be 64 KiB instead of 4, and `send-text` 24,576 bytes instead of 3,072.

## Checked

- `make test-control-api`: real socket, CLI, zsh, files and the shipped control code; AppKit
  and the window controller are stand-ins (`src/tests/fixtures/headless_kiwi.lua`). It runs
  the examples, MCP, a read-only Kiwi, and one with `state,settings,control`.
- `tests.test_control_features`: every product action has a permission or a reason; access is
  checked before anything runs; the reference is current; limits of the Lua additions.
- It found one mistake: hiding the inbox or notes while the keyboard was elsewhere
  would have moved the keyboard there instead.

## Flaky

- The PTY test `foreground tells the folder of a program started after cd on the same line`
  failed once in a full `make check`. Found and fixed in the test: see the
  [reliability note](2027-01-02-reliability.md).

## Not checked

- `make scripting-check` passed without showing windows ([reliability note](2027-01-02-reliability.md)).
- Nothing was looked at in a window: script lines in the right-click menu, script text in the
  title, notifications, pins opened by `pin`, and `show`.
- MCP was driven by a test client, not by Claude Code or another real one.
- `osascript` was not run again; its code did not change.
