# Profile-aware workspace control verification

The Linux GTK/WGPU workflow ran on a private Sway display. The CLI queried
profile definitions, opened a profiled window and targeted a tab and split
in an existing window. The test verified owning window and pane IDs, the
original PTY PID, active selections, default starting directories, and
explicit directory overrides. Filtering by profile retained matching
panes and their owning tabs and windows. The Lua client exercised the same
discovery and targeting operations through the private control socket.

Unknown profiles, unknown windows, and invalid directory arguments left
the existing workspace intact. A rejected on-disk configuration caused a
queued window startup to fail while the running workspace and control
socket stayed usable. The launch profile regression also passed through
the GTK palette, CLI, and workspace templates.

The Hyprland demo opened two windows on workspace 5 of the ThinkPad's
internal display. The control CLI opened a Temp Shell in the existing
Project Shell window with `/var/tmp`, and a separate Temp Shell window
in `/tmp`. Both appeared in the profile-filtered query. Cocoa
accessibility was skipped on Linux.

```sh
make check gtk-host native terminfo
./script/gtk-command-output-e2e --profile-control
./script/gtk-command-output-e2e --profiles
```
