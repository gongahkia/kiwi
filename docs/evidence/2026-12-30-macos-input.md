# Mouse, keyboard and composition on macOS, 2026-12-30

Host: Apple Silicon, macOS 26.5.2, one built-in Retina display, ABC input
source. Revision `037cf37c` plus the changes described here. Run with
`make cocoa-input-e2e`, which sends AppKit events to a live window.

## Bugs found and fixed

- **One click turned off input methods and accents.** GLFW's view took the
  keyboard on every click, and when Find or a command panel closed. Kiwi's
  text-input view then received nothing, so marked text and dead keys such as
  Option-E stopped working. Focus meant for the terminal now goes to the
  text-input view (`native/ime_macos.m`). Composition and accents worked
  before a click and failed after one; both now work after clicks and Find.
- **The cursor covered composed text.** It stayed at the start of the marked
  text. It now sits at the insertion point the input method reports.

## Results

| Behavior | Result |
| --- | --- |
| Drag, word, line, wide-character and full selection; copy; Command-V | Pass |
| Command-wheel zoom, plain wheel scrolling | Pass |
| Scroll bar thumb drag, divider drag, Command-Option pane drag | Pass |
| Focus after a click and after Find | Pass |
| Marked text and commit, Option-E accent | Pass after the fix |
| Held keys, at the prompt and in a key mode | Pass |
| Tab and window keys | Pass |

The full, tools, workspace and parity live workflows also pass with the fix.

## Not verified

- A real Chinese, Japanese or Korean input method. None is enabled on this Mac;
  the check sends the marked and committed text such a method would send.
- An input method inside a key mode.
- Moving windows between displays. This Mac has one.
- Physical trackpad gestures and hovering over the scroll bar thumb.
- Focus after a command panel closes was not checked for composition itself;
  it goes through the same path as Find.
- `make cocoa-input-e2e` is part of macOS CI's graphical checks but has not run
  there yet. Locally it passes with scroll bars that fade and that stay visible.
