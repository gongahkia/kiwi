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

## First CI run of the new gates (`2dc1e0a1`)

- **Linux CI passed:** the clean Fedora 43 README install, and the six popular
  cases on Ubuntu 24.04.
- **macOS README install passed on a clean Apple Silicon runner.**
- **macOS popular applications:** htop, btop, fzf, git, man, modern Neovim,
  starship, Emacs and Helix passed. Two failed:
  - **lazygit** stopped at its first-run welcome popup. This was a test issue:
    the case now presses Enter when the popup appears.
  - **yazi** opened the repository instead of its test folder. This was a real
    Kiwi bug. `Pty.spawn` changed into the requested working directory but left
    the inherited `PWD`, so a program started directly, rather than through a
    shell, saw Kiwi's own launch folder. That covers `--working-directory`, new
    tabs inheriting a directory and restored layouts. bash and zsh repair `PWD`,
    so shells hid it. `Pty.spawn` now sets `PWD` to the working directory unless
    the caller gives one. A new PTY test reads `PWD` with `printenv` and fails
    without the fix.
- **Intel `cocoa-smoke`** failed once: "same-process multi-window smoke did not
  retain two native windows". The previous three Intel runs passed it, and none
  of these changes touch windows. It is recorded as unexplained, pending the
  next run.

## Other CI observations

- The docs-only run `08b665aa`, same code as the green `1f021f3f`:
  - **Apple Silicon `desktop-workflow-smoke`** timed out waiting for a 964×627
    window, because the runner's display was 1024×684 and AppKit limited the
    window to the visible frame. The grouped-resize steps now reserve room for the
    largest of their eight sizes. This was a test fix and has not yet run on
    a short display.
  - **The Intel job** waited about 1.5 hours in the Homebrew install step. It
    was cancelled as a runner stall.

## Second CI run (`80a1b977`)

- **Linux CI passed:** both new gates, and every existing check.
- **macOS CI:** Apple Silicon check, Intel compatibility (including
  `cocoa-smoke`) and the release artifact passed. The Intel multi-window failure
  did not recur, and the `PWD` fix and the lazygit popup handling held.
- **yazi now opens its test folder,** and the gate named three sequences
  Kiwi does not understand:
  - `CSI ?5522h` and `CSI ?5522l` are kitty's clipboard paste-events mode
    ([kitty docs](https://sw.kovidgoyal.net/kitty/clipboard/)). yazi asks with
    `CSI ?5522$p` first, and Kiwi replies `CSI ?5522;0$y`, "not recognised",
    so yazi keeps to bracketed paste.
  - `OSC 72`, four times, is kitty's drag-and-drop protocol
    ([kitty docs](https://sw.kovidgoyal.net/kitty/dnd-protocol/)). yazi offers
    drags and accepts `text/uri-list` drops, so dragging files into yazi does
    nothing in Kiwi.

  Both are listed with these reasons in `popular_known_gaps.lua`, the first
  entries there.

  **Correction (2026-12-12):** paste-events mode is not a Kiwi gap. The macOS
  and GTK hosts support it (`clipboard_paste_supported` follows the window's
  clipboard hooks in `host_controller.lua`). The popular-applications harness
  runs a terminal with no clipboard attached, so it answers "not recognised"
  there only. Drag-and-drop (`OSC 72`) is the one real yazi gap.

## Third CI run (`9e70660c`)

Everything passed except lazygit. yazi passed with its two listed gaps.
lazygit had passed in the second run but timed out here, behind its welcome
popup. The panels sometimes draw before the popup appears, so the case saw the
panels and never pressed Enter. The case now dismisses the popup whenever it is
on screen.

## Result

At `8811a2e8`, every job in Linux CI and macOS CI passed:

- the README install on a clean Fedora 43 container and on a clean Apple
  Silicon runner;
- all eleven popular cases on macOS, and the six available on Ubuntu 24.04;
- every existing gate.

