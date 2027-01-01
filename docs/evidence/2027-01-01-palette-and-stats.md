# Command palette and Command Stats, 2027-01-01

- Unit tests cover what is listed and in which order, what each choice reaches, the privacy rules
  (a leading space, 21 commands with a secret, 18 harmless ones that look close), the file (mode 0600,
  folder 0700, two Kiwis writing to one file, age, size, a damaged file left alone, clearing) and the sums.
- In real zsh, fish and Nushell: commands, times, folders and exit statuses are noted exactly;
  ones after a space or with a token never reach the file; a recent one appears at the prompt and does not run.
- `make test-palette`, with 5,084 entries on this Mac (Apple Silicon): filled in 18 ms, slowest search 15 ms. Preparing
  the list took another 10 to 20 ms. The first opening in a launch also pays for AppKit making the panel.
- The palette, Command Stats and the Settings page were drawn to images, dark and light, and looked at.
- The palette replaces the Objective-C one, so sessions, profiles, projects and windows are chosen in it too.
- **Not verified:** anything in a window on screen: the keyboard, the mouse, the material behind the
  palette, VoiceOver, going to a tab, the sheet before clearing, and `make cocoa-palette-smoke`,
  `cocoa-smoke` and `cocoa-workspace-e2e`, which use the palette.
- **Flake:** `integrated_zsh_inserts_runs_and_captures_multiline_output` failed once in `make check`, waiting for the
  cursor after a click. It then passed 12 of 12 alone, here and on the commit before this work. Cause not looked for.
- **Limits:** Bash does not report its commands, so they are not noted. Clearing in one Kiwi leaves what another
  one already read in its memory. Whether a command holds a secret is a guess from its text.
