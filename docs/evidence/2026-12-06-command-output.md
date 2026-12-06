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
