# Smart folding and pinned commands (2026-12-31)

Features 10 and 8 of [the plan](../NEXT_FEATURES.md).

## Folding: choices

- **One row map**, `src/kiwi/terminal/folds.lua`, between document rows (every
  retained line) and view rows (a folded output is one). `history_offset` stays
  in document rows, so search, copy, compare, command views and the command map
  keep reading the history as it is. Only drawing, scrolling, the scroll bar and
  pointer positions go through the map.
- **Nothing folded costs nothing:** each entry point first checks a count. The
  live view, with nothing scrolled up, never reads the map.
- **Only history folds.** Programs address the rows of the active screen by
  number, so hiding one would misplace what they draw next. Output still on
  screen folds as it scrolls off, and a message says so.
- **The fold is a mark on the command region.** Reflow, eviction and
  configuration reload already carry regions, so folds survive them. When a region is
  dropped (256 are kept) its output shows again.
- **Copy takes the whole output.** The line that stands for it is not in the
  history, so copying that line would lose text without saying so.
- **Manual by default.** `fold-long-output` turns on folding of earlier
  successes only, and only at an idle prompt view.

## Pins: choices

- **The pane is a normal PTY pane** running `src/kiwi/app/pin_runner.lua`
  (`kiwi pin`, internal). It runs the command on a PTY of its own and marks each run
  for shell integration, so compare, fold, copy and command views work there too.
  Closing the pane ends the runner, which ends the command.
- **Nothing runs on pinning.** The pane starts with the output there was.
- **FSEvents** (`native/tree_watch.c`) watches the whole folder with one
  descriptor. `file_watch.lua` uses kqueue, which needs an open file for each
  folder and suits only the configuration files.
- **Loops.** A change during a run or within a second of its end counts as the
  command's own. Three such reruns in a row pause the pin and name a file.
- **Risky commands** come from the keys that command views mark as needing
  confirmation, so there is one list.
- **A saved pin** is `{ version, command, directory, automatic }`:
  `Pin.definition`, `Pin.validate` and `Pin.saved` in `src/kiwi/app/pin.lua`. A
  pane that shows one has it in `session.pin`, and `panel.open_pin(definition)` in
  the host opens one. Without earlier output it runs at once unless the command is risky or
  the pin is paused, so whoever restores pins must first ask, or pass a last result.

## Measurements

Output speed, `feed.lua` with 1,024 KiB, base `d1d26d20` and this work run in turn on
this Mac (medians of 7, 5 and 5 runs, MiB/s; the runs overlap):

| Output | Before | After |
| --- | --- | --- |
| Plain | 17.9 | 17.8 |
| Styled | 10.7 | 11.5 |
| Unicode | 4.6 | 4.7 |

Reading every cell of a 200x60 view took 0.18 ms live, 0.09 ms scrolled up with
nothing folded, and 0.37 ms with folds in view. A pin's runner used 18 MB.

## Checks

- `test_folds`: 18 tests. One builds random histories, folds, scrolls, resizes
  and reflows, and compares search, selection, copy and every row position with
  the same history unfolded. `KIWI_FOLD_ROUNDS` sets the rounds; 2,000 passed once.
- `test_pin`: definitions, risk, ignored paths, the schedule, the first screen
  and the command-view key. `make test-tree-watch` covers the watcher, also with
  ASan and UBSan.
- PTY tests named `pin_` run the real runner with zsh and real file events:
  rerun, exit status, startup noise, ignored files, pause, a command that
  triggers itself, a risky one, and closing during a run that ignores SIGTERM.
- `./script/desktop-workflow-smoke --folds-and-pins-only` covers both in a live
  window with screenshots 50 to 54 (pins) and 55 to 59 (folds). It was written but **not run**.

## Live check

`--folds-and-pins-only` and `--projects-only` pass on an Apple Silicon Mac
(2026-12-31), and their pictures were looked at. They found three faults, now fixed:

- One click anywhere left an empty selection, which stopped automatic folding.
- The pin's messages were cut off in a pane 40 columns wide.
- A pin reopened with its project closed at once: its runner started in the
  project's folder instead of Kiwi's.

A pin that comes back with a project shows its command and runs nothing until a
file changes or `r` is pressed. A risky one still asks first.

## Not verified

- By hand in a window: the pointing hand over a fold and the right-click items.
- VoiceOver on a fold line.
- Pins with fish and Nushell, or on a network folder, where FSEvents may
  report nothing.
- A folder with very many changes at once, such as a branch switch in a large repository.
- `test_configuration_retention` failed twice in 14 full runs here and not in 12
  on `main`. It depends on what LuaJIT happens to compile: over 120 JIT settings
  it failed 37 times here and 36 on `main`. Not fixed.

## Left open

- Layouts and templates reopen a pin as a shell in its folder. Projects bring the pin back.
- Bash does not report the exact command, so it cannot be pinned.
- A failed pin run counts as a recent failure in the menu bar item.
