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
| Emacs, Helix, lazygit, yazi | skipped: not installed here | see Ubuntu below and macOS CI |

Two first-run failures were test errors, not Kiwi errors. This btop has no
`--utf-force` option. Neovim 0.11 and later hide diagnostic text unless the
configuration enables it.

The cases drive real programs through Kiwi's PTY, parser, terminal state and
input encoders, then replay each recording under several chunk layouts. They
open no window, so rendering, fonts and native keyboard delivery are covered
by other gates.

## Popular applications, Ubuntu 24.04 container

The Linux CI build steps ran in an `ubuntu:24.04` container, with each
application from the Ubuntu archive:

| Case | Result |
| --- | --- |
| htop, btop, fzf | passed, no ignored sequences |
| git, with delta as the diff pager | passed, no ignored sequences |
| Neovim 0.9.5, modern configuration | passed, no ignored sequences |
| Emacs 29.3 (`-nw`) | failed, then passed after the terminfo fix below |
| man | skipped: the Docker image strips man pages and replaces `man` with a stub |

Ubuntu 24.04 does not package Helix, lazygit, yazi or starship, so Linux CI runs
the six cases above and macOS CI runs all eleven.

## Kiwi terminfo bugs found through Emacs

Emacs drew its mode line one column off, and sent backgrounds such as
`ESC[48;5;12566463m`. Replaying the recorded bytes through the independent
`pyte` emulator, and reading Kiwi's `xterm-kiwi` entry, showed two errors in
the entry. Kiwi's own behaviour was correct in both cases.

1. **`xenl` was missing.** Kiwi keeps the cursor in the last column after
   filling a line, as xterm does, but the entry did not say so. Emacs therefore
   assumed the cursor had wrapped to the next line and placed later text one
   cell off. The entry now has `xenl`.
2. **`RGB` was set while `setaf`/`setab` stay 256-colour.** In ncurses and
   Emacs, `RGB` means `setaf`/`setab` take 24-bit values, so Emacs packed RGB
   into 256-colour sequences. The entry drops `RGB`, keeps `Tc` with
   `setrgbf`/`setrgbb` for tmux and Neovim, and adds Emacs's
   `setf24`/`setb24`.

After the fix, the Emacs case passes, and so do these on the MacBook:

- `make test`: 853 tests;
- the existing application suite, without fish and Nushell, which are not
  installed here;
- the popular-application suite;
- `make daily-driver-compatibility`.

## Flake

One run of `make daily-driver-compatibility` on the MacBook stopped in its
one-second tmux native recording without a message. The two following runs with
the same entry passed, and so did a run with the previous entry. It is recorded
here as a flake in a short native-window recording, not a terminfo regression.

