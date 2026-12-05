# GTK session picker verification

The GTK/WGPU workflow ran on the ThinkPad E14 with Hyprland 0.56.2, GTK
4.24.1, and an ASUS VY279HGE connected as `HDMI-A-1`. The active mode was
1920×1080 at 60 Hz, scale 1. Keyboard input went to the test instance on
external workspace 22. The harness verifies window ownership and focus
before injecting input and restores the previous workspace after closing.

The test opened the native command palette, filtered for **Reconnect to
Session**, and navigated the host and session choices. It covered an empty
server, cancellation, disappearance of a selected session, an unreachable
SSH port, and a stalled SSH handshake during which the application still
answered the workspace control socket. It attached to existing local and
SSH-backed tmux sessions in new tabs. Neovim reported the same process ID
and current directory before and after attachment and accepted keyboard
input in each attached tab. The test also checked remote terminfo setup,
client detachment on tab close, and a second reconnect to the same Neovim
process. The original Kiwi pane kept its child process.

The harness uses temporary tmux sockets, a loopback OpenSSH server with
ephemeral keys, and a private desktop bus. It requires `hyprctl`, `wtype`,
`tmux`, `nvim`, OpenSSH, and an empty test workspace. Raw logs remain local.

```sh
make gtk-host native terminfo
./script/gtk-session-picker-e2e --output HDMI-A-1 --workspace 22
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check test-ssh-applications gtk-host-check gtk-gl-renderer-check release-check
```
