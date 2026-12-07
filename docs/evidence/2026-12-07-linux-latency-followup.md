# Linux resize and sustained-output follow-up

The control revision was `8cba1e34`. The hardware was the same ThinkPad
E14 with a Core i7-1355U and Iris Xe as the [earlier Linux performance
pass](2026-12-07-linux-parity-performance.md), with Mesa 26.3.1,
Sway 1.12, GTK 4.24.2, wgpu-native 29.0.1.1, Linux 7.3.6-11-omarchy and
LuaJIT 2.1.1795877850. Linux reported the built-in eDP panel as the only
connected display. The desktop benchmarks used an isolated 1280 × 720,
60 Hz headless Sway GLES2 output. The laptop was on battery during the
matched series, and other local processes competed for CPU time.

Resize intervals measure time between matching WGPU present returns.
Scroll slots match the requested pixel offset. Unmatched slots can
include native resize coalescing and applications missing their scheduled
update. GTK's Vulkan subsurface did not give the benchmark compositor
presentation feedback. Physical input, scan-out, and actual missed
refresh counts remain unmeasured.

## WGPU presentation modes

Two diagnostic runs per mode verified that Kiwi configured the expected
WGPU surface mode. Each trace contains a full trial, including startup.
The two longest FIFO calls spent 180.81 and 190.89 ms inside
`wgpuSurfacePresent`. The maximum Mailbox calls were 1.29 and 1.31 ms.
Queue submission, WGPU configuration and terminal layout are separate
stages in the trace. Mesa's Wayland WSI can wait for a frame callback
when presenting in FIFO mode. [Mesa WSI source](https://chromium.googlesource.com/external/gitlab.freedesktop.org/mesa/mesa/%2B/7215c4ef5fba349dbd5debb6c8fd336f1e3fef48/src/vulkan/wsi/wsi_common_wayland.c)

A later FIFO trace took 187.23 ms inside the native present call.
Aligning the monotonic timestamps approximately put Sway's transaction
timeout inside that call, near its return. The overlap warrants tracing
the surface commits and frame callbacks for that transaction directly.
[Sway transaction code](https://github.com/swaywm/sway/blob/1.12/sway/desktop/transaction.c)

Trace-free trials ran in FIFO, Mailbox, Mailbox, FIFO order. Each series
scheduled 540 geometry changes. The ability to shorten the native
present call did not consistently improve the timing of complete resize
frames.

| Mode and order | Frame intervals p50 / p95 / p99 (ms) | Matched geometry changes | Submit and present p99 (ms) |
| --- | ---: | ---: | ---: |
| FIFO A | 32.97 / 78.35 / 216.40 | 217 / 540 | 186.22 |
| Mailbox A | 60.67 / 210.23 / 324.92 | 106 / 540 | 12.89 |
| Mailbox B | 34.77 / 87.40 / 105.27 | 229 / 540 | 3.51 |
| FIFO B | 56.86 / 126.99 / 186.07 | 131 / 540 | 9.66 |

Pixel scroll matched 537/540 FIFO slots and 538/540 Mailbox slots. The
frame-interval p95 was 21.36 ms and 22.71 ms respectively. The default
remains FIFO. `KIWI_WGPU_PRESENT_MODE=mailbox` is available for
diagnostics and falls back to FIFO when WGPU does not report Mailbox.
[WGPU surface configuration reference](https://docs.rs/wgpu-types/latest/src/wgpu_types/surface.rs.html)

## Output service budget

The first short sustained-output trials used GTK and the inline reader,
three fresh processes per byte budget and 60 measured inputs each.
Each sample measures a synthetic input callback through a real PTY and
child acknowledgment to WGPU present return.

| Bytes allowed per turn | Input p50 / p95 / p99 (ms) |
| --- | ---: |
| 16 KiB | 32.46 / 32.64 / 32.83 |
| 32 KiB | 16.21 / 32.47 / 32.61 |
| 64 KiB | 33.30 / 70.69 / 98.68 |

The small sweep gave little evidence of a tail improvement at 32 KiB
and a worse tail at 64 KiB. Kiwi keeps the 16 KiB service budget and
the inline reader as defaults.

## Terminal CPU changes

Kiwi now indexes the existing Unicode property ranges in pages of 256
code points, reuses the grapheme-break class already known to the live
terminal, and uses a direct emoji-presentation path for single code
points. The styled parser CPU median fell from 12.97–14.21 ms across
the two controls to 9.30–11.36 ms across the two candidates. Its p95
ranged from 16.01–19.85 ms on the controls and 11.77–20.27 ms on the
candidates. Plain ASCII control timings also varied, so the size of
the parser gain remains approximate.

An experiment deferred blank-screen allocation until after primary
reflow. A separate 28-sample interleaved comparison, with the same
parsed terminal data and only the reflow method switched, gave these
process CPU results.

| Destination width | Control p50 / p95 / p99 (ms) | Deferred allocation p50 / p95 / p99 (ms) |
| --- | ---: | ---: |
| 80 columns, content fits | 11.72 / 16.94 / 19.49 | 11.65 / 15.79 / 17.68 |
| 40 columns, content wraps | 18.15 / 23.12 / 25.92 | 18.44 / 28.11 / 36.88 |

The narrow rewrap tail also regressed in the separate-process CPU
comparison. Kiwi dropped deferred allocation and retained the existing
reflow path.

The final GTK build completed three short trials per mode with 60
measured inputs in each process. Callback-to-acknowledged-present p50,
p95 and p99 were 1.28 / 2.09 / 2.97 ms idle and 32.55 / 32.84 / 33.42 ms
under styled output. This short run returned to the timing range of
the initial measurements in this pass.

## Full-history input

The candidate soaks used the Unicode changes and the experimental
reflow build at `730bac0a`. The input fixture requires stable geometry
after warmup. All trials use the
inline reader, FIFO, 10,000 rows of retained history, 61 measured inputs
and 20 warmups. Each row describes one process. Peak RSS is the highest
sampled resident memory. Output includes warmup.

| Trial | Input p50 / p95 / p99 (ms) | Rows evicted | Output after readiness | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Control A | 32.46 / 199.60 / 324.03 | 454,839 | 56.25 MB | 498.10 MiB |
| Candidate A | 35.60 / 182.15 / 216.11 | 359,721 | 44.74 MB | 498.68 MiB |
| Candidate B | 32.90 / 189.58 / 250.13 | 425,236 | 52.67 MB | 497.93 MiB |
| Control B | 32.72 / 164.77 / 225.82 | 404,186 | 50.12 MB | 498.09 MiB |

All four trials passed the duration, retention, eviction and resource
gates. Each finished with exactly 10,000 retained rows. Post-collection
Lua heap growth was 0.26–0.32 MiB. Candidate input p95 landed between
the two controls, and candidate throughput varied. This series leaves
the end-to-end latency effect unresolved.

The slowest acknowledgments in the two candidate processes spent
107–139 ms parsing and 106–139 ms preparing frames across several
turns. Reads took 0.65–2.30 ms, and the first buffered input write
completed within 0.57 ms. With the benchmark's threaded reader, Kiwi
would still perform the measured parser and frame preparation work on
the main thread.

## Verification

`KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check`
passed on the final build with 811 LuaJIT tests, 30 real PTY tests,
and the GTK host ABI check. The initial check exposed a synchronization
race in the Bash test fixture, which could attempt a second composer
submission before Bash re-enabled bracketed paste. The fixed fixture
waits for that mode together with the next prompt. The macOS Cocoa
accessibility check was skipped on Linux.

Private Wayland and Xvfb X11 tests passed startup and same-process
multi-window smoke checks. The Wayland scroll framebuffer probe passed
with clipped pixel strips and return to live output. A real GTK/WGPU
launch wrote a mode-0600 trace containing input enqueue, the native PTY
write and output, and successful surface presentation. The captured
trace excluded the fixture text and the synthetic input string.

The additional IBus smoke passed terminal composition, cancellation,
and Kitty keyboard encoding. It timed out waiting to observe preedit
in native Find on both the final build and control `8cba1e34`. Both
snapshots showed that the completed query reached Find. Later scenarios
in that smoke script remain unverified.

## Reproduction

```sh
make native gtk-host terminfo
export WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128
export KIWI_HOST=gtk
out="$PWD/.build/linux-latency-followup"
mkdir -p "$out"

for series in fifo-a mailbox-a mailbox-b fifo-b; do
  KIWI_WGPU_PRESENT_MODE="${series%-?}" ./script/bench-nested-wayland --headless \
    --desktop resize --host gtk --refresh 60 --trials 3 \
    --resize-driver ./script/bench-sway-resize --profile-resize \
    --report "$out/resize-$series.json"
done

KIWI_WGPU_PRESENT_MODE=fifo ./script/bench-nested-wayland --headless \
  --compositor-log "$out/fifo-sway.log" --desktop resize --host gtk \
  --refresh 60 --trials 1 --resize-driver ./script/bench-sway-resize \
  --application-trace --report "$out/diagnostic.json"
./script/inspect-performance-trace "$out/diagnostic-1-performance.json" --phase surface-present

for budget in 16384 32768 65536; do
  ./script/bench-nested-wayland --headless --mode saturated --traffic styled-unicode \
    --read-budget "$budget" --trials 3 --samples 60 --warmup 8 \
    --report "$out/budget-$budget.json"
done
```

For the experimental revision comparison, use checkouts of `8cba1e34`
and `730bac0a`. Build the native code and terminfo in each. Run from
each checkout root in control, candidate, candidate, control order,
using distinct report filenames. Point `fixture` at the absolute path
to `src/kiwi/bench/terminal_latency.lua` in the newer checkout.

```sh
LUA_PATH='src/?.lua;src/?/init.lua;;' taskset -c 2 luajit "$fixture" > "$out/cpu-$series.json"
./script/bench-nested-wayland --headless --mode both --traffic styled-unicode \
  --trials 3 --samples 60 --warmup 8 --report "$out/input-$series.json"
./script/bench-nested-wayland --headless --mode saturated --traffic styled-unicode \
  --scroll-mode history --trials 1 --samples 61 --warmup 20 --soak-seconds 60 \
  --scrollback-limit 10000 --pty-reader inline --heap-measurement retained \
  --report "$out/history-$series.json"
```

Use the GTK resize command from the first block with FIFO for both
revisions and distinct reports. The CPU fixture measures process CPU
time for 400 lines through the production parser and for terminal
resize with 2,000 populated history rows. It uses 40 parser samples
and 32 resize samples after six warmups per workload. Setup and explicit
garbage collection precede each timed operation. CPU 2 is one logical
CPU on a performance core of this machine. Select the same available
CPU for both revisions when reproducing on another system.

For the interleaved reflow comparison, run from the experimental
checkout and pass the control checkout's state module to the same
fixture. The current process supplies the parser and both runs keep
the same terminal setup.

```sh
LUA_PATH='src/?.lua;src/?/init.lua;;' taskset -c 2 luajit "$fixture" \
  "$control/src/kiwi/terminal/state.lua" > "$out/paired-reflow.json"
```

See [local performance traces](../BENCHMARKS.md#local-performance-traces)
for capturing a hitch while running Kiwi normally. Debug logs and raw
trial reports stay in the ignored local build directory.
