# Popular applications and README install, 2026-12-09

Two new gates check what stops a friend from using Kiwi day to day: whether
the README install works on a clean machine, and whether popular terminal
applications work inside Kiwi. See [TESTING.md](../TESTING.md#popular-applications-and-readme-install-gates).

## README install on a clean Fedora 43

- **First run: failed.** The README's Fedora packages installed, then
  `make bootstrap` stopped with `env: 'zsh': No such file or directory`.
  `script/bootstrap` and the other scripts `make run` uses (`build-native`,
  `build-terminfo`, `build-gtk-host`, `check-terminfo-contract`) ran under zsh,
  which the README's package list does not include. CI never noticed because
  its Ubuntu and macOS runners already have zsh.
- **Fix:** those five scripts now run under bash, which every Fedora, Ubuntu
  and macOS system has. `script/homebrew-env`, which they source, works in bash
  and zsh. They were checked with macOS's bash 3.2 as well as bash 5. README.md
  was not changed.
- **Second run, from a clean `fedora:43` container: passed.**
  - The README steps installed and built in 128 s.
  - `make bootstrap` downloaded and checksum-verified wgpu-native.
  - `make run` launched Kiwi under a virtual X display, and the shell inside it
    ran.

  The log was not kept; only the final pass line and exit status were saved.
  Linux CI now repeats this run on every push.
- The macOS recipe has not run on a clean machine yet. Its first run is the new
  macOS CI job.

## Popular applications, Intel MacBook (macOS 15)

`make test-popular-applications`:

| Case | Result | Sequences Kiwi ignored |
| --- | --- | --- |
| htop | passed | none |
| btop | passed | none |
| fzf | passed | none |
| git (log and diff through less) | passed | none |
| man | passed | none |
| Neovim 0.12.4, modern configuration | passed | none |
| starship prompt | passed | none |
| Emacs, Helix, lazygit, yazi | skipped: not installed | not run |

Two first-run failures were test errors, not Kiwi errors. This btop has no
`--utf-force` option. Neovim 0.11 and later hide diagnostic text unless the
configuration enables it.

The cases drive real programs through Kiwi's PTY, parser, terminal state and
input encoders, then replay each recording under several chunk layouts. They
open no window, so rendering, fonts and native keyboard delivery are covered
by other gates.
