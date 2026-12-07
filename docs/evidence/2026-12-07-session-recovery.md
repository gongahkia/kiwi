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
