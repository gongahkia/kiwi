# Native look and feel, 2027-01-01

A review of every interface picture from the window checks and of the code
behind them, then fixes. No window was opened for it: the Mac was in use.

## Findings, by how much a user would notice

| # | Finding | State |
| --- | --- | --- |
| 1 | Every tab showed the same path, cut off at the end that differs | Fixed: tabs show the folder's name, with parents only to tell two apart |
| 2 | No visible progress in a window with one tab. Claude Code reports OSC 7501 to Kiwi instead of OSC 9;4, so a bar for 9;4 alone would have stayed empty | Fixed: a line along the top of each pane, for both |
| 3 | The title was the whole path and never the running command | Fixed: the command, or the folder's last three parts at the prompt |
| 4 | Every split had a solid cursor, so nothing showed which one takes the keys | Fixed: an outline in the others |
| 5 | Windows could be joined only through a tab bar that is hidden with one tab | Added: drag to merge, below |
| 6 | Command Blocks and Compose were light over a dark terminal | Fixed: they follow the window |
| 7 | Command Blocks gave the exit status the wide column and cut off the command | Fixed |
| 8 | Text sits against the window's edge: `window-padding` is 0 by default | Open, needs a decision |
| 9 | The "Copied" message appeared and vanished at once | Fixed: it fades |
| 10 | Secure entry shows an emoji lock and key modes show `[name]` in the title | Open: a titlebar symbol would look native, but live checks read the title |
| 11 | Corners: 7 to 19 points, some circular instead of the system's curve | Curve fixed in the message, find bar and notch sample. Sizes left alone, they fit their parts |
| 12 | The inbox drew its "more" button as text | Fixed: system symbol |
| 13 | Notch buttons react to the pointer but not to being pressed; overview cards showed no hover | Open |
| 14 | A program that sets a title and exits without clearing it, such as an editor, probably leaves it there | Open, not tested |
| 15 | Small text: "1 of 1 rows" in Command Blocks | Open |

## Drag to merge

Hold Shift while dragging a window over another (`drag-to-merge = shift`, or
`pause`, or `never`). Within 28% of a pane's side it splits that pane, elsewhere
it adds the window's tabs. macOS 26 draws it as system glass that is pulled out
of a drop at the pointer; older systems get a blur, and Reduce Transparency a
plain tint. Reduce Motion removes the springs.

- The split uses the same transfer as moving a pane, which puts the program back
  if the other window refuses it. A tab is a window that macOS regroups.
- Only a window with one tab and one pane can become a split. More would need
  moving a whole pane tree in one step that can be undone.
- Not offered for the quick terminal, full screen, a window with a sheet open,
  or more than 16 tabs together.

## Checked

- Unit tests, the native build, and pictures drawn offscreen of the progress
  line, the command panels and the merge preview without transparency. Cursor
  shapes were drawn on the GPU at both scales.

## Not verified

- **Anything in a real window.** `./script/desktop-workflow-smoke --merge-only`
  was written for drag to merge and has never run. It stands in for the mouse,
  so a real drag still needs a hand: that macOS reports the window's moves while
  it is dragged, that Escape is seen then, and that dragging tabs still works.
- How the glass looks and moves; it does not draw offscreen.
- The progress line beside splits, the command map and tabs; the outline cursor
  on focus changes; panel themes; the fading message; VoiceOver.
- The build with CI's Xcode, which may not have the glass classes. They are
  behind a compiler check.
