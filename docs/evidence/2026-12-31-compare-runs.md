# Compare With Previous Run (2026-12-31)

`compare-command-output` (id 82) opens the output pager on a line diff between a
command and its previous completed run in the same pane.

## Choices

- Two runs match on the exact command line when the shell sent it for both, and
  on the block label otherwise. Blocks labelled only `#N` never match.
- Bash is left on the echoed line. `PS0` is not given the command, and
  `history 1` names the wrong command when `HISTCONTROL` or `HISTIGNORE` skips
  the one just typed.
- A bare `12:34` is not treated as a time: ESLint and others print line:column
  that way. `12:34:56`, `12:34 PM` and ISO dates are.
- A test is named only when both runs printed a clear pass or fail for it, so
  runs that list failures only (plain `pytest`, plain `go test`) get the diff
  without names. A name that both passes and fails in one run is ignored.
- A previous run in another directory is still compared, and the summary says
  where it was.
- Nushell already sends its own markers. Kiwi's hook sends `C` with the command
  just before, so each Nushell command counts one repeated marker.

## Checks

- Unit suites: `tests.test_line_diff` (including 500 random pairs checked
  against a longest-common-subsequence table), `tests.test_command_compare`,
  and new cases in `tests.test_command_panel`, `tests.test_command_regions`,
  `tests.test_shell_integration` and `tests.test_shell_scripts`.
- `KIWI_PTY_TESTS=compares make test-pty` on this Mac: real zsh, fish 4.10 and
  Nushell 0.118 with a prompt that changes every time (zsh), one command run
  twice with another between, and the exact comparison text.
- Diffing 20,000 lines with 240 changes took 0.26 s in one run on this Mac.

## Not verified

- Nothing has been seen in a window. `script/desktop-workflow-smoke` has a step
  (`exercise_compare`, also under `--native-find-only`) that has not been run:
  the palette entry, the heading in the AppKit bar and the colours need it.
- fish older than 4 was only checked by turning off fish 4's own markers.
- The test-name formats were checked against sample lines, not real runners.
