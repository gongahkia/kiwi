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

- Physical non-US keyboards, and a password manager or other key watcher being
  refused while secure input is on.
- Releasing secure input when another app comes to the front: the automated
  check cannot switch apps.
