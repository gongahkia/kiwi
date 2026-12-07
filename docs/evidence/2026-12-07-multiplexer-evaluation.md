# Local and remote multiplexer evaluation

Keep tmux as Kiwi's persistence backend for now. It holds local and remote
PTYs while Kiwi is closed, and the existing SSH path uses the user's
OpenSSH authentication and host trust. A Kiwi-owned server would let Kiwi
expose persistent native windows, tabs, splits, and terminal history from
one shared model. It would also require a session protocol, lifecycle
management and remote compatibility work.

| Workflow | Kiwi with tmux | Reference behavior |
| --- | --- | --- |
| Session identity | Picker uses the selected host, server PID and start time, and tmux session ID. The ID stays valid after a rename on the running server. | WezTerm connects to named multiplexing domains over Unix sockets, SSH, or TLS. [WezTerm multiplexing](https://wezterm.org/multiplexing.html) |
| Frontend disconnect or restart | The tmux server retains its layout and foreground processes. Reconnect attaches a new Kiwi tab. Kiwi's separate workspace restore reopens native topology with fresh shells. | Rex keeps running terminal state and history on its server between app connections. WezTerm documents automatic reconnection for TLS domains. [Rex overview](https://www.superlogical.com/rex/docs/what-is-rex) · [WezTerm TLS reconnection](https://wezterm.org/multiplexing.html#connecting) |
| Server restart | The old tmux sessions end. The picker rejects a stale selection if a replacement server reuses the name and ID. `--attach-session` requires a running server and an exact name. | Rex saves session layout and directories, opens fresh shells, and can resume supported programs through trust rules. [Rex session restore](https://www.superlogical.com/rex/docs/features/session-restore) |

Linux verification ran on the ThinkPad E14 with tmux 3.8, a private Sway
display, and a real loopback OpenSSH server. A local and a remote Neovim
session each kept its PID, working directory, and unsaved buffer after
Kiwi exited and relaunched. The test also reused the old name of each
renamed session before selecting it from the picker. The new session
kept the name and the picker attached to the originally selected editor.
After restarting the private local tmux server, the old foreground
editor exited and a replacement session acquired the former name and ID.
Kiwi rejected the old picker entry. The real PTY test exercised a running
shell and verified that its variable survived detachment and exact-name
reattachment.

The isolated desktop test also exercised `kiwi --attach-session` with
no running server and with a tmux configuration that would create a
session on startup. Kiwi returned a failure status and the server stayed
stopped. Over SSH, an existing exact name attached to the same Neovim,
and a matching prefix returned a failure status. This run covers local
PTYs and loopback SSH, with no wide-area network or reboot timing.
Cocoa accessibility was skipped on Linux.

```sh
make check gtk-host native terminfo
./script/gtk-session-picker-e2e --isolated
```
