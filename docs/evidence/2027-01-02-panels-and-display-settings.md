# Panels for VoiceOver, the keyboard and the Mac's display settings (2027-01-02)

Every panel Kiwi draws itself was gone through: notes, compare, palette, Command Stats, inbox,
overview, Settings, paste sheet, project and reply sheets, notch, menu bar samples, timeline,
rewind, find bar, command tools, Peek, toasts and the chrome around panes.

## How it was checked

`make test-panels` draws each panel without a window and walks what VoiceOver would find. It
fails on a control without a name or a key, and on text that is on screen but not in the tree.
The first run found 161 problems in 51 panels; now there are none. It is part of `make check`.
The pictures in light, dark and high contrast were looked at.

## What was wrong

- Names set only on a view were lost, because AppKit hands the control's cell to VoiceOver.
- The inbox, compare window and timeline were one unnamed picture, and had no keyboard.
- The notch panel could not be reached by keyboard at all. **Focus Notch** does that.
- Failed and waiting parts differed by color alone in charts, timelines and progress lines.
- Increase Contrast and the accent color reached layers only after a restart.
- `background-opacity` ignored Reduce Transparency.
- The signs in the compare window touched the line numbers at large text sizes.

## Not checked

- What VoiceOver says and in what order it moves: nobody has listened yet.
- The focus ring, and Tab from panel to terminal and back, in a real window.
- Each display setting being switched while Kiwi runs. The checks pretend the setting instead, and
  the settings of the Mac were not touched. Whether `NSEvent.doubleClickInterval` changes in an
  app that is already running is not known.
- Reduce Transparency and the steady cursor in the terminal itself, which need a window.
- The tables of blocks and results draw without rows when there is no window, though their rows
  are in the tree. Blur materials are plain colors in the pictures.
- The color wells of Settings with the system's color panel.
