# Compositor-driven Linux resize at 60 Hz

The ThinkPad E14 drove the ASUS VY279HGE on `HDMI-A-1` at 1920×1080,
60.000 Hz, scale 1, and with VRR disabled. The GLFW 3.5.1/WGPU Vulkan probe
ran in Hyprland 0.56.2 on Intel Iris Xe and Mesa 26.2.5. A 60 Hz refresh
interval was 16.67 ms. All accepted windows stayed on external workspace 22.
The laptop used its `powersave` governor and ordinary desktop load.

The GLFW-driven probe reproduced the single-timestamp result from the
[workspace validation](2026-12-05-linux-workspace.md). The Wayland trace
showed client geometry and buffer sizes changing while Hyprland reported a
1600×960 toplevel. The compositor-driven workload sends the same dimensions
via Hyprland's window resize dispatcher and receives native Wayland configure
events. The observer records completed presentations on the named output.
It uses the monotonic clock and retains the compositor's sequence number
and flags. [Wayland presentation-time protocol](https://wayland.app/protocols/presentation-time)

## Matched results

The control was `059a3146` with the same benchmark harness as candidate
`89bed53d`. Three fresh-process pairs alternated candidate and control. Each
started with a floating 1600×960 window, 2,000 retained rows of mixed Unicode
history, and 180 scheduled resize slots over three seconds. Application
intervals use every successful present that changed drawable size. The
request latency uses updates matched by size to an outstanding request.
Statistics pool intervals within trials. Reflow and configure are wall time
per invocation, in milliseconds, and may include CPU scheduling delays.

| Measurement | Control p50 / p95 / p99 (ms) | Candidate p50 / p95 / p99 (ms) |
| --- | ---: | ---: |
| Application drawable resize interval | 17.51 / 53.07 / 65.50 | 17.72 / 44.95 / 56.99 |
| Resize request to application present return | 12.48 / 40.72 / 56.63 | 11.33 / 36.94 / 50.53 |
| Wayland presentation interval | 16.67 / 83.33 / 116.67 | 16.67 / 66.66 / 116.67 |
| Primary scrollback reflow | 11.27 / 37.94 / 50.36 | 9.47 / 32.31 / 45.98 |
| Surface configuration | 1.91 / 2.63 / 3.57 | 1.93 / 2.71 / 3.26 |

The control matched 396 of 540 scheduled slots and the candidate matched
416. The compositor returned 109, 51, and 134 distinct timestamps for the
control and 120, 115, and 133 for the candidate. Every timestamp carried
`HW_COMPLETION`. Within each trial's observed presentation window, Wayland
sequence gaps counted 68, 125, and 44 refresh intervals without an observed
Kiwi presentation for the control, and 57, 62, and 45 for the candidate.
Those counts exclude the interval before the first timestamp and after the
last. This measures compositor-reported output timing. Optical panel response
remains unmeasured.

Live reflow keeps an already-packed history row when the complete logical
line fits at the new width. It reuses the row's line ID and remaps trailing
positions, adjusting only the padding. Freshly reflowed history records the
palette generation it already uses, so the next resize skips redundant
palette resolution. Wrapped lines still reflow and staged configuration
changes retain independent storage.

A separate test of copying aligned packed fragments in bulk showed mixed
results across two paired trials and was dropped. The retained change improves
the measured resize tail, which still spans several refresh intervals. The
compositor p99 remained about seven refresh intervals.

## Reproduction and checks

Launch one fresh process per desktop placement rule. Keep its floating
window visible on the target workspace and verify output and placement
before accepting the run. On other Wayland compositors, provide an
executable resize driver that reads `PID WIDTH HEIGHT` lines from standard
input and resizes the corresponding window.

```sh
hyprctl -j monitors
hyprctl -j clients
./script/bench-desktop-timing resize --refresh 60 --trials 1 \
  --wayland-output HDMI-A-1 --resize-driver ./script/bench-hyprland-resize \
  --profile-resize --report .build/resize-followup/resize-1.json
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check
```

The check passed 751 LuaJIT tests, 29 real PTY tests covering the four
required shells, and the GTK ABI check. The Cocoa accessibility test was
skipped on Linux. A separate live pixel-scroll check matched 180 scheduled
application updates and captured 178 compositor presentations on the same
output. Raw reports and the protocol trace remain local under
`.build/resize-followup/`.
