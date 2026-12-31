# Input and safety settings, 2026-12-31

Three gaps against Ghostty's documented macOS settings, added together.

- **`macos-option-as-alt`** (off by default). The chosen Option key skips the
  macOS input method, which would turn it into an accent. Kiwi's encoder then
  sends Escape and the key's own character, or the Kitty or modifyOtherKeys
  form when a program asked for one.
- **`clipboard-paste-protection`** (on by default). A paste is confirmed when it
  has a line break and the program does not mark pasted text, or when it holds
  the end-of-paste marker. Before this, a marker in the clipboard could end a
  marked paste early and run what followed.
- **`macos-auto-secure-input`** (on by default) and `toggle-secure-input`. A
  password prompt is a terminal with line input on and echo off. Secure input is
  held only while Kiwi is the active app.

## Keys that never reached ordinary programs

Reading the encoder for Option as Alt showed that, without the Kitty protocol,
F1 to F12 sent nothing, Shift+Tab sent a plain Tab, and arrows, Home and End
lost their modifiers. Terminfo did not list the keys. They now use xterm's
forms, except Option+Left and Option+Right, which send Meta-b and Meta-f as
Terminal and Ghostty do. F6 no longer reloads the configuration
(Command+Shift+comma does), and the development F2 to F5 toggles need Command.
`make terminfo` now fails if a listed key differs from what the keyboard sends.

## Copying and pasting

Reading the pointer code found: a drag stopped at the window edge; its start
was a screen position, so output during a drag moved it; double- and
triple-clicks could not be dragged, stopped at soft wraps, and split paths at
punctuation; and unmarked pastes sent line feeds where Return sends a carriage
return, which editors such as nano treat as a different key. All are fixed,
with Shift-click, Option-drag, trimmed row padding, and opt-in copy on select.
Copies and pastes over 1 MiB failed with only a line on stderr, and one of
nearly 1 MiB, or typing while a program was not reading, could overflow the
input queue and stop Kiwi. The limit is now 16 MiB, failures show in the
window, and a full queue drops the input with a message. Programs keep their
1 MiB clipboard limit. Copying 10,000 rows of 176 characters took 0.11 s.
Typing or pasting while scrolled up now returns to live output.

Copying a selection also plays a shine across it, after
[Rex's](https://www.superlogical.com/rex/docs/reference/mac-settings) "Play
animation on copy". Rex documents the effect but not its speed or shape, so
those are Kiwi's own.

## Checks

- Unit tests cover the encodings, which pastes ask, the preview text and the
  settings. A real-PTY test tells `stty -echo` from an ordinary read and from
  raw input.
- `make cocoa-input-e2e` types with each Option key under each setting, answers
  the paste sheet both ways, and watches secure input turn on and off around
  `read -s` and the menu action.

## Limits

- Password prompts on a remote host or inside tmux cannot be seen, nor can ones
  that print a mark for each key. The menu switch covers them.
- Kiwi's windows do not update while the paste question is open.

## Not verified

- The live window checks have not passed on this work yet. A first run on
  2026-12-31 found that no window could open (fixed) and two faults in the
  checks themselves (fixed).
- The cursor, contrast, padding, pointer-hiding and font settings in a live
  window. Unit tests cover them.
- Physical non-US keyboards, and a password manager or other key watcher being
  refused while secure input is on.
- Releasing secure input when another app comes to the front: the automated
  check cannot switch apps.
