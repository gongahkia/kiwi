# Command views (2026-12-31)

**View Command Output** turns a finished command's output into rows with keys.
Built in: ten lists for git, ten for other tools, and a general one for every
other command. Hooks add more with `kiwi.view`. Usage is in the
[user guide](../USER_GUIDE.md#command-views).

## How it stays safe

- Commands are templates with every value quoted, and `--` where git accepts
  it. Git expands wildcards in paths, so a file named `*.txt` is passed as
  `:(literal)*.txt`; without that, staging it stages every text file.
- A key that can lose work types the command without Return. A unit test reads
  every built-in key and fails if one outside a short list of reading and
  reversible commands would run at once.
- Nothing runs if the shell reports another folder, if the prompt changed, or
  if something is typed at it. If the folder is unknown, the command is only
  typed.
- A table row that does not line up with its header gets no keys. A wrong cell
  would be the wrong container or process.
- Hook callbacks run while a key is handled, with the usual 50 ms budget, and
  cannot call Kiwi.

## Pagers

Git sets `LESS=FRX` when `LESS` is unset, so a short log stays on the screen
and a long one leaves the page that was read. With another `LESS`, the pager
uses the alternate screen and leaves nothing. The list explains this and offers
`git --no-pager` with `-n 200`, or `| head -n 5000` for commands without such
an option.

## Checks

- Unit tests run the git installed here (2.98.0) in temporary repositories and
  parse what it prints: names with spaces, quotes, a leading dash, a line
  break, wildcards, backslashes, `$(...)` and non-ASCII letters, renames,
  conflicts, a repository without commits, subfolders, and `diff.noprefix` and
  `diff.mnemonicPrefix`. Each stage and unstage command is then run, and only
  the named file may change.
- Quoting is checked by running `/bin/sh`, Bash, zsh and, if installed, fish.
- Real PTY, zsh: stage files through a list and read the new status back, check
  that a discard waits for Return, refuse after `cd`, and reload a log after a
  pager with and without the alternate screen (`KIWI_PTY_TESTS=command_view`).
- Tried by hand without a window on real output from `ls`, eza, `rg`, `grep`,
  `find`, `ps`, `lsof`, Homebrew, clang, cargo, Python, Node.js and LuaJIT.
- **Samples only:** `docker ps`, `docker images`, `kubectl get` and
  `npm outdated` are parsed from samples written to those tools' layout. No
  Docker daemon or cluster was running.
- Reading the largest list took 16 to 130 ms on this Mac (3,000 lines in,
  2,048 rows out).

## Not verified

- Anything in a window: opening from the palette, drawing, clicks and
  double-clicks, letters not reaching the shell, and the list opening again
  after a command. `make cocoa-input-e2e` has a step for these; it was written
  but not run.
- Pressing letter keys while a Chinese, Japanese or Korean input method is on.
- The lists in fish, Bash and Nushell sessions. Only quoting was checked there.

## Known limits

- The command is read from the screen, up to 96 columns of one row. `clear`,
  shell aliases such as `gst`, and prompts that end in none of the usual
  symbols can hide it. The general list is used then.
- Git output in another language is not recognised by the status list.
- Trailing spaces in a file name are lost, because the screen has no record of
  them.
- Left out: `docker compose ps`, `pnpm outdated` (box-drawing table), `gh` and
  `tmux` lists. `find`, `fd`, cargo, make and test runners use the general list.
