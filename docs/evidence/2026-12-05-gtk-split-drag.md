# GTK split dragging on Wayland and X11

The ThinkPad E14 drove the external ASUS VY279HGE at 1920×1080 and
60.000 Hz. Hyprland 0.56.2 hosted the private test desktops on workspace 22
of `HDMI-A-1`, the external monitor's second workspace. The app used
GTK 4.24.1 and the WGPU presenter.

## Wayland

Sway 1.12 ran with two nested outputs at scales 1 and 1.5. A virtual
pointer dragged a running Bash pane in both directions between those
outputs. Both drops preserved the pane ID, Bash PID, and working directory.
Images captured with `grim` while hovering showed the shaded preview on
the left half of the destination at both scales. The right interior was
pixel-identical before the drag and during hover.

With `focus_on_window_activation smart` and `focus_follows_mouse no`,
the focused window changed on the drop. Typing, pasting from a separate
`wl-copy` process, and IBus/libpinyin committing `你好` reached the
original Bash session without a destination click. Under Sway's default
`urgent` policy the drop still moved the pane and the compositor kept
keyboard focus in the source. The GTK activation request used the serial
that started the drag in both cases. Sway applies its configured policy.
[Sway configuration manual](https://man.archlinux.org/man/sway.5.en)

Repeat in a nested Sway desktop with `WLR_BACKENDS=wayland` and
`WLR_WL_OUTPUTS=2`. Place the two non-overlapping nested outputs with
`swaymsg output WL-1 scale 1` and `swaymsg output WL-2 scale 1.5`.
Disable focus-follows-mouse inside the test compositor. Start Kiwi and
create the panes as in the [workspace workflow](2026-12-05-linux-workspace.md#workspace-and-input).
Move one window to each output. Drag from the right split to the left
edge of the other window with Ctrl+Alt held, then check the pane ID and
PID with `ctl list`. Repeat with the source and destination outputs
reversed. Use `WAYLAND_DEBUG=client` to trace drag and activation and
`swaymsg -t get_tree` to verify focus before typing in the moved pane.

## X11

The baseline could start an XDND drag, but the drop had no allowed action.
GDK's X11 backend interprets Ctrl as the copy modifier. Kiwi now uses
that XDND action to carry its private in-process payload while moving the
live pane in the workspace. Escape cancels the GDK drag before it can
deliver a drop. After a successful cross-window move, GTK focuses the
destination terminal widget and requests toplevel activation using the
drop event timestamp.

The focused X11 regression ran with Openbox 3.6.1 on Xephyr 21.1.25.
It cancelled a drop with Escape, then split the active tab of the
destination window, checked the moved pane's ID, Bash PID, title and
directory, and verified that the other tab kept its pane. It checked X11
keyboard focus, exact text from an external clipboard owner, and GTK
Compose committing `é` into the original PTY before closing the session.
X11 IBus qualification remains open after libpinyin engine-switch failures
in the private session.

Use a private X11 display for the input and clipboard tests. For example,
use an unused display number such as `:93` and launch the Xephyr
window on the test workspace:

```sh
Xephyr :93 -screen 1120x760 -no-host-grab -nolisten tcp
# Run these in separate shells after the Xephyr window appears.
DISPLAY=:93 openbox --sm-disable
make gtk-split-drag-x11-smoke ARGS='--display :93'
make gtk-clipboard-mime-smoke ARGS='--x11-display :93'
```

The smoke targets require `xdotool` and `xclip`. Mixed-scale Wayland
exercise used nested outputs on one physical monitor. A drag between
physical monitors, including a scale change while the drag is active,
remains to be verified.

```sh
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check test-gtk-primary
```

This passed 757 LuaJIT tests, 29 real PTY tests, the GTK host ABI check,
and the native GTK PRIMARY tests. Linux skipped the Cocoa accessibility
contract. See the [MacBook verification checklist](../PARITY_TODO.md#macbook-verification-on-resume).
