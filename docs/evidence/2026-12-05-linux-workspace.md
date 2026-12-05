# Linux workspace drag and automation validation

The ThinkPad E14 drove the ASUS VY279HGE on `HDMI-A-1` at 1920×1080,
scale 1, and 60.000 Hz with VRR disabled. The refresh interval was 16.67 ms.
All accepted live workflows used workspace 22, the second workspace on that
external monitor. The terminal used WGPU Vulkan on Intel Iris Xe with Mesa.
The outer compositor was Hyprland 0.56.2.

## Workspace and input

Two GTK 4.24.1 Kiwi windows ran on a private Sway 1.12 compositor whose
Wayland output window was placed on workspace 22. A Wayland virtual pointer
sent Ctrl+Alt, press, motion across the windows, and release. The log recorded
a native `wl_data_device.start_drag`, entry into the other window, and drop.

The destination split retained the same pane ID, Bash PID, title, and OSC 7
directory. A subsequent command read the original shell's environment and
working directory, and verified exact text through an external Wayland
clipboard owner. IBus 1.5.34-rc2/libpinyin committed `你好` into the moved
shell. Kiwi selected the moved pane on drop. Sway retained toplevel keyboard
focus in the source, so the test explicitly focused the destination before
typing, pasting, and composing. GTK requests native window activation and the
compositor applies its own focus policy.

The Lua client observed exit status 7 from a shell command and the later
pane-close event on the same pane ID. It also created a tab, focused an
existing pane, renamed a pane, and closed the instance. A separate GLFW/WGPU
run exercised the socket wake path, workspace actions, protocol-version
rejection, malformed JSON, oversized packets, and socket cleanup on exit.

Wayland protocol traces exposed two prerequisites for dragging. The Vulkan
child surface needed an empty input region so GTK received pointer events.
With an opaque child, Sway withheld the GTK parent's frame callbacks, and
GDK queued motion until button release. An alpha-capable swapchain kept
the GTK parent's frame callbacks available in the successful trials.

To repeat the GTK workflow, expose two windows from one process on the same
Wayland workspace. Run the first line in one shell and the client commands
in another:

```sh
export LUA_PATH='src/?.lua;src/?/init.lua;;'
GDK_BACKEND=wayland KIWI_HOST=gtk luajit src/kiwi/app/main.lua \
  --no-restore-layout --control workspace-probe

luajit src/kiwi/app/main.lua ctl workspace-probe list
luajit src/kiwi/app/main.lua ctl workspace-probe split 1 right
luajit src/kiwi/app/main.lua ctl workspace-probe new-window /tmp
luajit src/kiwi/app/main.lua ctl workspace-probe list
```

In the source split, change directory and set a shell variable. Drag it to
an edge in the destination with Ctrl+Alt held. Compare `list` before and
after, focus the destination and read the variable, and test clipboard and
IME input. Set `WAYLAND_DEBUG=client` when starting the app to observe the
native drag exchange. Use an isolated input-method session for automated
IBus testing.

```sh
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check
```

This passed 750 LuaJIT tests and 29 real PTY tests, including all four
requested shells. The macOS accessibility contract was skipped on Linux.
The [GTK split-drag follow-up](2026-12-05-gtk-split-drag.md) covers X11 and
mixed-scale nested Wayland outputs.

## Resize pacing at 60 Hz

Each trial used the existing GLFW/WGPU resize workload, a floating window
starting at 1600×960, 2,000 rows of mixed Unicode history, and 180 scheduled
resize slots. Run once per compositor launch rule so each fresh process
receives the rule. Confirm workspace placement and active output before
accepting a trial:

```sh
hyprctl -j monitors
hyprctl -j clients
./script/bench-desktop-timing resize --refresh 60 --trials 1 \
  --wayland-output HDMI-A-1 --report .build/workspace-validation/resize-1.json
```

The following pooled results are in milliseconds, from a resize request
through successful WGPU present return. Frame intervals are between
successive matched application frames.

| Workspace conditions | Trials | Matched slots | Frame interval p50 / p95 / p99 | Request to present p50 / p95 / p99 |
| --- | ---: | ---: | ---: | ---: |
| Idle nested compositor window present | 3 | 363 / 540 | 18.58 / 56.35 / 93.44 | 13.43 / 47.96 / 93.02 |
| Benchmark window alone | 2 | 180 / 360 | 28.40 / 83.52 / 117.16 | 24.70 / 83.22 / 116.64 |

The first series skipped 126 scheduled updates and issued 51 that did not
match an application present. The second skipped 170 and issued 10
unmatched updates. An initial run was interrupted by desktop input, and a
later trial was excluded after a workspace change. The two series were run
sequentially on an active desktop and measure repeatability under those
conditions.

There was one compositor presentation sample per accepted trial, each with
a hardware completion flag. That sample count is insufficient for
compositor interval percentiles or missed refresh counts. Optical panel
response remains unmeasured. See the earlier
[Linux presentation follow-up](2026-12-05-linux-presentation.md) for trials
with enough compositor feedback to characterize the resize tail. Raw logs
and JSON reports are local under `.build/workspace-validation/`.
