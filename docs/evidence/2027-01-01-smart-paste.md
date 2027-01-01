# Smart paste, 2027-01-01

`src/kiwi/app/paste_protection.lua` decides what to say and which other texts to
offer, `paste_steps.lua` asks and hands out one command per prompt, and
`native/paste_review.swift` is the sheet.

## Checked

- Unit tests: 13 ordinary texts stay silent at a prompt that marks pastes,
  including emoji, Persian, Hindi and a `curl | sh`; each kind of finding asks;
  19 risky commands are found in `careful`; each offered text; the preview.
- Real shells: a three-command paste, one at a time, in zsh, macOS Bash 3.2,
  fish and Nushell. Each command waits for Return. Interrupting one ends the
  rest. Nushell does not report the interruption, so there the key ends it.
- The sheet, drawn offscreen in light and dark:
  `Window.paste_review_picture`.
- Checking a large text looks closely at its first 1 MB, and at commands in the
  first 256 KB, and the sheet says so when it asks.

## Not checked

- `make paste-check` passed without showing windows ([reliability note](2027-01-02-reliability.md)).
- The sheet in a live window: keyboard focus, VoiceOver, and `make
  desktop-workflow-smoke`, whose two paste answers should still work because the
  buttons kept their roles.
- Only Cyrillic and Greek look-alikes are known. Commands are recognised by
  their names, not parsed: `echo 'rm x'` counts, and an alias for `rm` does not.
