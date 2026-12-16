# Local multiplexer recovery on Linux

Kiwi continues to use tmux for persistent sessions by default and accepts
Zellij as a local backend. A Kiwi-owned server would also own PTY lifetimes,
client routing, local/remote session identity, checkpoint data and migration.
It would need separate tests for frontend restarts, abrupt server exits,
disconnect races and supported foreground programs. In-memory recovery after
server loss also depends on the foreground program or a lower-level process
checkpoint facility. [Multiplexer evaluation](2026-12-07-multiplexer-evaluation.md)

Tested with tmux 3.8, Zellij 0.46.1, GTK 4.24.2 and Kiwi WGPU on Linux
7.3.6. The workflow owns a private headless Sway compositor, session bus,
local tmux socket, loopback SSH server, and Zellij sockets and cache. The
laptop's external monitor was disconnected.

```sh
make native terminfo gtk-host
./script/gtk-session-picker-e2e --isolated --zellij
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check
```

The tmux workflow shows that a server restart invalidates the previous
picker selection even when the replacement has the same name and numeric
ID. A checkpoint of two windows and four panes reopened with the saved
window names, indices, exact nested split dimensions, active window,
active pane and current directories. An existing checkpoint or running
target returned an error before replacing anything. A missing directory
failed validation. A marker from the old foreground command showed that
restore did not execute that command again. The local and loopback SSH
reattach tests also verify Neovim PID, directory and unsaved buffer while
the original tmux servers remain alive.

The Zellij workflow creates a named session, detaches, reconnects in a
GTK tab, then stops the server. The picker rejects the now-stale running
selection. The refresh identifies the saved layout and opens it in a
new tab. The previously running fixture command is held after resurrection.
Its marker is written once, before the server exit. Zellij owns the
saved layout and optional history settings. Kiwi's Zellij discovery
uses the CLI's name and running/exited status. Session identity is
weaker than the tmux picker, which also verifies its server lifetime
and numeric ID. Configured remote picker entries still use tmux.

The Cocoa accessibility contract and the equivalent native macOS
desktop workflow remain on the MacBook resume checklist.

## Hardening follow-up (2026-12-15)

An audit of the tmux and Zellij paths found that Zellij was never
installed in CI, so its test skipped everywhere, and that the picker and
checkpoint had no unit tests. Fixed and tested:

- tmux replaced non-ASCII session and window names with `_` because
  discovery runs under `LC_ALL=C`. Kiwi now passes `-u`.
- Restore passed window names to `-n`, where tmux expands `#{...}`. Names
  are now escaped.
- `kiwi --list-sessions` for tmux exited 1 with no server, and followed an
  inherited `$TMUX`. It now shares the picker's discovery.
- A choice made while the picker's listing ran leaked the old child.
- Zellij's listing could fail on leftover colour codes or warnings.
- Layout files of the current schema were renamed without an fsync, and a
  stale temporary file from a crashed process blocked saving.

Tests:

- `src/tests/test_tmux_checkpoint.lua` checks split inference and the layout
  string against one tmux 3.8 accepted, plus validation.
- `src/tests/test_session_picker.lua` runs the picker against a fake PTY.
- A new PTY test saves a real split tmux session with `#{...}`, `##` and
  non-ASCII names and a directory with spaces under `LC_ALL=C`, kills it and
  restores it. It passes locally with tmux 3.8 and fails if either tmux fix
  is reverted.
- Linux and macOS CI install Zellij 0.45.1 (checksum pinned) and set
  `KIWI_REQUIRE_MULTIPLEXERS=tmux,zellij`, so a skip fails the run.
- `script/test-ssh-applications` (in Linux and macOS CI) now runs the
  picker's remote path over a real loopback SSH server: it lists with the
  picker's own command, attaches with `kiwi-ssh --attach-existing` to the
  exact listed session, and checks that a restarted server with the same
  session name is refused. Added on 2026-12-16. It passed on Linux at
  `5fc88ea5` (run `49706427905`) and on Linux and macOS at `555f643b`
  (runs `49706903782` and `49706903711`). Its first two runs failed on
  mistakes in the check itself, not in Kiwi.

Still not covered automatically:

- The GTK picker e2e (`script/gtk-session-picker-e2e`) and the AppKit
  picker live path.
- A session killed between the picker's check and attach closes the new
  tab with tmux's own message rather than returning to the picker.
- SSH errors are reported generically rather than with SSH's own message.
- `-N` on remote attach needs tmux 3.2 or later; Kiwi does not check the
  version. Ubuntu 24.04 and Homebrew ship newer releases.
