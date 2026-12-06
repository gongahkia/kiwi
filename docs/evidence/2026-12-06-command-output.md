# Command-output search and filtering

The live fixture ran GTK 4.24.2 and WGPU/Vulkan on a ThinkPad E14 with an
Intel Core i7-1355U and Iris Xe graphics. Hyprland reported only the internal
1920×1200 display at 60 Hz. The fixture ran on workspace 5 of an isolated Sway
Wayland session, with a 1600×1000 virtual output resized to 1280×800.

The test sends keyboard input to integrated Bash and uses compositor
screenshots to verify that the pager opens the right command. An 840-line log
contains four occurrences on three lines, including two on the same line. The
test checks forward and backward navigation and wraparound, the pinned header
after scrolling and resizing, the no-match view, and return to the shell.
The Wayland clipboard must return the exact complete log with filtering active.
The command-tools smoke also checks the rendered pager on GTK/Wayland and
GTK/X11. The macOS accessibility contract was skipped on Linux.

One `make bench-command-tools` sample searched a 224,015-byte block in 15.3 ms
and advanced the match, toggled filtering, and updated the viewport in 6.5 ms.
These samples end at the in-memory viewport and exclude GPU presentation and
display latency.

```sh
make gtk-host native terminfo
./script/gtk-command-output-e2e
KIWI_HOST=gtk make command-tools-smoke
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check gtk-gl-renderer-check
make bench-command-tools
```

## Native GTK toolbar

The GTK/WGPU pager now keeps the command header and search controls in a
GTK popover above the Vulkan surface. The log still uses the existing text
renderer and bounded output snapshot. The pane stays attached to its shell
while the toolbar and log are open.

The Wayland workflow also checks Ctrl+A and replacement in the GTK entry,
query focus after opening the pager, and the pinned controls after resize.
A separate live split check verified the toolbar stayed within the active
right pane and both shells remained usable. An isolated X11 session with
Openbox and Xvfb exercised Find, filtering and return to the live shell.
Xvfb emitted EGL/DRI3 and GDK frame-timing warnings. The Wayland and X11
checks used virtual displays because the external monitor was disconnected.

## Native scrollback Find

GTK/WGPU shares the native popover between the scrollback Find bar and the
command-output pager. Scrollback Find still uses the terminal's bounded
literal and regex search, and the renderer still highlights the matching
cells. GTK provides the entry, regex toggle, navigation and close controls.

The private Wayland workflow checks clipboard paste into Find, matches in an
840-line Bash log, keyboard navigation after submitting the query, and return
to Bash before exercising the command-output pager. The isolated X11 check
opens Find, submits a regex, dismisses it, and opens the pager in the same
window. No physical-display measurements were taken.
