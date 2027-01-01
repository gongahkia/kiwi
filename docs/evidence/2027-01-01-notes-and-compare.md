# Notes and comparing texts, 2027-01-01

## Notes

- **A sidebar, not a split pane.** A split is a cell grid with a program behind it, and the
  workspace, saved layouts, the overview, rewind and the control API all rely on that. Notes
  have no program, and native undo, spelling, find and dragging need a real AppKit text view.
  So they work like the inbox, on the other side: `PaneLayout.right_sidebar` is taken off the
  width, and programs are told their new size.
- `src/kiwi/app/notes.lua` decides which file a window shows. `native/notes.swift` holds the
  text. All windows with the same file share one text storage, so they cannot differ.
- **Saving:** a new file is written and flushed beside the old one, then the two are swapped in
  one step (`renamex_np`). What comes back is compared with what Kiwi last saw. Another
  program's version is kept as "other version" instead of being lost, even if it was written in
  the last moment. Disks that cannot swap get a check and a rename.
- A crash can lose what was typed since the last save: 0.6 s after a pause, 2 s at most.
- Changes by other programs are noticed when the window or the notes get the keyboard, not at once.
- Text for the prompt loses control characters. Several lines are refused if the program does not
  mark pastes, whatever `clipboard-paste-protection` says.

## Comparing

- `native/text_compare.swift` does the work on its own queue. `line_diff.lua` runs on Kiwi's only
  Lua thread and gives up after 500 changes, so it stays what it was made for: runs of a command.
  400 random texts give the same number of changes in both.
- It uses Myers' algorithm up to 2,000 changes. Beyond that it splits the texts at lines that occur
  once on both sides, and a stretch without such lines counts as changed.
- Only the rows in view are drawn, and words are compared as they come into view.

200,000 lines a side, one run on this Mac, no window (`script/test-text-tools`):

| Texts | Main thread, start + show | Result after |
| --- | --- | --- |
| 7.3 MB, every 50th line changed | 3 + 7 ms | 263 ms |
| 7.3 MB, nothing alike | 3 + 42 ms | 321 ms |
| 0.4 MB, five kinds of lines at random | 2 + 29 ms | 125 ms |

## Checked

- `make test-text-tools` and `tests.test_notes`.
- Both drawn without a window in light and dark and looked at.

## Not checked

- Anything in a live window. `make notes-check` is written but has not been run.
- Dragging, the find bar, spelling marks, the file chooser, the width handle, VoiceOver and input methods.
- Notes folders on network disks or in iCloud Drive.
