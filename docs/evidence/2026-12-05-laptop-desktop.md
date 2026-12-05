# ThinkPad desktop timing, 2026-12-05

Baseline source was clean `main` at `8ed771b5`. The benchmark ran on a
ThinkPad E14 Gen 5 with an Intel Core i7-1355U, Iris Xe (RPL-U), Omarchy
x86_64 kernel 7.2.15-4, Hyprland 0.56.2, GLFW 3.5.1, LuaJIT 2.1.1792588164,
and the pinned wgpu-native v29.0.1.1. WGPU selected Intel Vulkan with Mesa
26.2.5-arch1.1. The laptop was on AC, the CPU governor reported
`powersave`, and the desktop was shared. Load and thermals were uncontrolled.

The external ASUS VY279HGE on `HDMI-A-1` was running 1920×1080 at
60.000 Hz, scale 1, with VRR inactive. Hyprland and the active i915 CRTC
agreed. The advertised 1080p modes included 120 and 144 Hz. The reported
125 Hz mode did not appear in either inventory. The measurements use a
16.67 ms reference interval. The built-in 1920×1200 panel reported
60.001 Hz at 1.5× scale.

```sh
hyprctl -j monitors all
modetest -M i915 -c -p
make check
make interaction-smoke pty-wake-smoke scroll-framebuffer-smoke
```

## Startup, close, input, and pacing

All latencies are milliseconds on `CLOCK_MONOTONIC`. The lifecycle probe
times fresh LuaJIT processes with normal filesystem and driver caches. A
controlled interactive Bash loads a minimal startup file and writes a
known prompt. Readiness requires that prompt's text in the presented
model. In this sample the first presentation already contained it. The
close marker is immediately before Kiwi's window close request. The
endpoint is the parent observing the process exit. This covers PTY and
native teardown with a waiting Bash child, and excludes dispatch from
window-manager chrome. The parent uses a blocking process wait with an
independent watchdog. A preflight using Python's timed wait was discarded
after inspection showed polling could add up to 50 ms to exit detection.

| Application measurement | Samples | p50 | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| Launch → first successful present return | 20 | 260.83 | 336.42 | 341.60 |
| Launch → first Bash prompt present return | 20 | 260.83 | 336.42 | 341.60 |
| Close request → process exit | 20 | 29.91 | 34.80 | 36.18 |
| Idle callback → acknowledged present return | 400 | 2.65 | 5.03 | 6.32 |
| Styled-Unicode saturation callback → acknowledged present return | 400 | 33.16 | 37.43 | 48.80 |
| Pixel scroll present-return interval | 536 | 16.65 | 19.06 | 24.63 |
| Pixel scroll request → matched present return | 539 | 2.81 | 7.48 | 14.78 |
| Resize present-return interval | 308 | 21.80 | 72.64 | 92.04 |
| Resize request → matched present return | 311 | 18.16 | 69.68 | 90.65 |

The input benchmark used ten processes per mode, forty measured inputs per
process and an 82×42 grid with 11×24-pixel cells. The callback delivers one
synthetic key, then waits for the numbered PTY reply to appear in a
successful frame. Saturation uses styled Unicode and a scrolling region.
Pooled input percentiles include correlated measurements within each process.

The pacing probe requested 180 updates at 60 Hz per process over three
processes per mode. Scroll injects one pixel through the controller's
precise wheel callback with a retained history of up to 2,000 rows. This
exercises the fractional WGPU viewport on Linux with synthetic wheel
events. The native GLFW Linux wheel callback supplies discrete deltas.
Resize starts from a floating 1600×960 drawable and cycles through sizes
from 720×450 to 872×507 with the same styled history fixture. The scroll
windows were tiled at 922×1030 drawable pixels.

| Pacing counts | Pixel scroll | Resize |
| --- | ---: | ---: |
| Scheduled slots | 540 | 540 |
| Issued requests | 539 | 339 |
| Requests with a matching successful frame | 539 | 311 |
| Scheduled slots without a matching successful frame | 1 | 229 |
| Matched-frame gaps of 25 ms or more | 5 | 136 |

The resize fixture left 201 slots unissued. Another 28 requests had no
matching return before replacement or close. The counters are application
cadence measures, ending at a successful WGPU present return. GPU
completion, compositor presentation, panel scan-out, input-to-photon
latency and physical missed refresh intervals are unavailable. The 25 ms gap
threshold is 1.5 times the observed 60 Hz mode interval.

```sh
out=.build/laptop-baseline
mkdir -p "$out"
export KIWI_BENCH_DISPLAY_SCOPE='Hyprland HDMI-A-1 1920x1080@60.000Hz scale=1'
./script/bench-interactive --traffic styled-unicode --trials 10 --samples 40 --report "$out/interactive.json"
./script/bench-desktop-timing lifecycle --refresh 60 --trials 20 --report "$out/lifecycle.json"
./script/bench-desktop-timing scroll --refresh 60 --report "$out/scroll.json"
./script/bench-desktop-timing resize --refresh 60 --report "$out/resize.json"
```

Launch the test from the target output and confirm placement with
`hyprctl -j clients`. Use floating windows for the size requests. For this
run Hyprland applied a per-launch rule to open each single-trial process on
the external workspace without stealing focus. Fresh-process startup
includes initial compositor negotiation. The probes sample shared desktop
conditions with an explicit shell and a fixed history fixture.

An earlier input run recorded an untracked local profiler output in its
source provenance. The input percentiles above come from the clean rerun.

## Full-history reader comparison

One completed run per reader on the external output used the same 82×42
grid, 16 KiB output budget, styled-Unicode stream, 10,000-row ring, and
60-second minimum interval. There were 12 warmup inputs and 31 measured
inputs per run. The retained-heap checkpoints used explicit collections
outside the latency samples. The 4 KiB figure in the architecture
overview describes an individual read chunk on the current service path.

| Reader | Input p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | Rows evicted | Peak RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Inline | 29.46 | 137.38 | 144.26 | 145.70 | 540,879 | 537.40 |
| Threaded | 52.79 | 292.41 | 368.96 | 396.27 | 463,529 | 530.95 |

Both runs passed the benchmark's duration, latency, retained-history,
eviction, and memory gates. Retained Lua heap changed by −8.23 MiB inline
and +0.36 MiB threaded. Sampled RSS growth was −6.80 and −2.38 MiB.
An earlier valid threaded run at the same external geometry had 177.05 ms
p95. The direct inline trials interrupted by pointer and key input are
excluded. One threaded run launched on the internal panel and used a
different grid. The isolated Sway launcher failed at IPC setup before
starting Kiwi, so the matched pair used native Hyprland with PID-based
window placement before the fixture's first input.

The unprofiled slowest inline acknowledgment recorded 61.76 ms parsing and
67.56 ms preparing frames, with 0.43 ms reading and 5.55 ms inside render.
The threaded run recorded 136.48 ms parsing and 224.19 ms preparing, with
0.22 ms reading and 17.14 ms inside render. These are accumulated wall times
across loop iterations while one acknowledgment was outstanding. A separate
interrupted inline trial had a 583.64 ms maximum single render call. That
wall-time sample establishes a stall in the render phase, with no more
specific attribution.

The complete inline `luajit -jp=vf` run sampled 50% compiled Lua, 23%
garbage collection, 20% interpreted Lua and 7% C code. Within GC samples,
24% occurred at `shape_run` and 19% at `pack_row`. Compiled samples
included `pack_row`, grapheme property lookup and run construction. The
complete threaded profile sampled 54% compiled Lua, 26% garbage collection,
12% interpreted Lua and 8% C code. Its leading GC sites were also
`shape_run` (25%) and `pack_row` (18%). The first threaded profile was
interrupted by pointer input during warmup. The profiled retry used the
same external grid and replaced 479,371 rows. These are sampled Lua VM
states and call sites. GC call-site percentages describe where collections
ran, and native worker CPU time is outside the Lua profile.

[Inference] Parsing, history packing and frame preparation are the first
places to investigate for the common tail. The experiment supports keeping
the inline default on this machine. The run count, shared desktop load and
variation across runs leave the size of the reader difference uncertain.

```sh
out=.build/laptop-baseline
for reader in inline threaded; do
  ./script/bench-interactive --mode saturated --traffic styled-unicode \
    --scroll-mode history --scrollback-limit 10000 --trials 1 --samples 31 \
    --warmup 12 --soak-seconds 60 --heap-measurement retained \
    --pty-reader "$reader" --report "$out/history-$reader.json"
done

cat > "$out/profile-luajit" <<'EOF'
#!/bin/sh
exec luajit -jp=vf "$@"
EOF
chmod +x "$out/profile-luajit"
for reader in threaded inline; do
  LUAJIT="$PWD/$out/profile-luajit" LUAJIT_PROFILEFILE="$PWD/$out/profile-$reader.txt" \
    ./script/bench-interactive --mode saturated --traffic styled-unicode \
    --scroll-mode history --scrollback-limit 10000 --trials 1 --samples 31 \
    --warmup 12 --soak-seconds 60 --heap-measurement retained \
    --pty-reader "$reader" --report "$out/profile-$reader.json"
done
```

## Verification

`make check` passed 741 deterministic Lua tests across 136 suites, 28
real PTY tests, and the native checks for PTY and child readiness, file and
GLib watches, benchmark lifecycle, and terminfo. The Nushell cases skipped
because the executable was unavailable. Cocoa accessibility and the macOS
desktop workflow were skipped on Linux.

The live GLFW/WGPU interaction and configuration rollback checks passed.
PTY wake passed with finite and indefinite waits. Framebuffer readback
verified the clipped 5- and 15-pixel scroll strips, whole-row movement and
return to live output. A separate smoke run through the checked-in desktop
probe completed all three modes.

All eleven cases in `make test-applications` passed. The first run stopped
at the missing Vim prerequisite. The retry used `KIWI_INTERACTIVE_VIM`
and `VIMRUNTIME` pointing to a local extraction of the cached Arch Vim
9.2.1178 binary and runtime packages. Raw measurements, logs and sampler
output are local under `.build/laptop-baseline/`.
