# Linux performance after the session and graphics parity pass

The main Linux latency gap was resize. Pixel scrolling met the requested
cadence in all 900 application slots in the GLFW series. Sustained output
added about two 60 Hz frame intervals to the input acknowledgment tail.
Two matched full-history series favored the inline PTY reader at p95.

## Host and timing boundaries

- ThinkPad E14, Core i7-1355U, 12 logical CPUs, Iris Xe RPL-U, Mesa 26.3.1,
  Linux 7.3.6-11-omarchy, Sway 1.12, GTK 4.24.2, GLFW 3.5.1, wgpu-native
  29.0.1.1, and LuaJIT 2.1.1795877850. WGPU reported the Intel Vulkan
  adapter. Tests ran on AC with the performance power profile and Linux
  `powersave` frequency governor. CPU affinity was 0–11.
- Hyprland reported only `eDP-1`, 1920 × 1200 at 60.001 Hz, with scale
  1.5. The external 125 Hz display was absent. Sway IPC verified the
  private test output at 1280 × 720, scale 1, 60.000 Hz. A 60 Hz interval
  is 16.67 ms. A 125 Hz interval would be 8 ms.
- Lifecycle timing starts before fresh process creation with normal OS
  and driver caches. Shell readiness is the first successful present
  return with a matching real Bash prompt. Close timing ends when a
  blocking parent wait observes the process exit. Bash uses a controlled
  temporary startup file.
- Input uses a synthetic callback, the real PTY, a numbered child
  acknowledgment, and a successful WGPU present return. Pacing counts
  matching application frames. `wp_presentation` in the GLFW series adds
  compositor timestamps. The headless output supplied zero refresh
  sequence and hardware-completion flags, leaving missed physical
  refresh intervals, physical input, and panel scan-out unmeasured.
- Workloads ran serially in owned headless compositors with detached
  input seats. Ordinary processes on the laptop were still active.
  Numbers are local point estimates. Inputs within a process are
  correlated, and the tails of 12 or 25 launches are descriptive.

## Launch and close

All durations are milliseconds, shown as p50 / p95 / p99.

| Measurement | GLFW/WGPU | GTK/WGPU |
| --- | ---: | ---: |
| Fresh launch to first application present | 165.52 / 195.42 / 205.32 | 176.09 / 187.67 / 190.27 |
| Fresh launch to visible Bash prompt | 165.52 / 195.42 / 205.32 | 176.09 / 187.67 / 190.27 |
| Close request to process exit | 22.26 / 24.49 / 25.37 | 24.52 / 27.07 / 27.41 |

Each column uses 25 independent processes. In these runs the shell prompt
can be present in the first frame. Twelve additional GLFW observer runs
reported 177.84 / 198.14 / 211.28 ms to the first simulated compositor
presentation.

## Input under output load

The first two rows use five fresh processes per mode, 60 measured inputs
and eight warmup inputs per process, with a 16 KiB service budget. The
4 KiB experiment used three processes per mode. The output fixture emits styled Unicode into a scrolling region. Each value
is callback to acknowledged WGPU present return.

| WGPU host | Idle p50 / p95 / p99 (ms) | Sustained output p50 / p95 / p99 (ms) |
| --- | ---: | ---: |
| GTK, 16 KiB | 1.37 / 2.21 / 2.82 | 32.60 / 32.84 / 32.91 |
| GLFW, 16 KiB | 1.51 / 2.17 / 3.04 | 32.55 / 32.84 / 32.95 |
| GTK, 4 KiB | 1.35 / 2.19 / 2.74 | 81.71 / 98.13 / 98.32 |

At 16 KiB, GTK saturated input p95 split into 19.37 ms callback-to-parse
and 15.23 ms parse-to-present. These component percentiles describe
separate distributions.

## Full-history matched reader trials

GTK/WGPU used the same 71 × 17 grid, 16 KiB service budget, styled
Unicode, 10,000 retained rows, 20 warmup inputs, and 61 measured
callbacks across at least 60 seconds per trial. Order was inline,
threaded, threaded, inline. All four passed the existing duration,
full-capacity eviction, retention, memory, and two-second acknowledgment
gates.

| Trial | p50 / p95 / p99 (ms) | Rows evicted | Output after readiness | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Inline A | 16.36 / 32.78 / 76.93 | 609,143 | 74.92 MB | 497.76 MiB |
| Threaded A | 33.72 / 50.33 / 71.28 | 633,380 | 77.85 MB | 496.45 MiB |
| Threaded B | 32.70 / 60.80 / 110.70 | 623,394 | 76.64 MB | 497.42 MiB |
| Inline B | 16.32 / 32.93 / 75.83 | 616,556 | 75.82 MB | 495.93 MiB |

Output totals include warmup. Post-collection Lua heap grew by 0.23–0.30
MiB. Slow input samples spent 37–71 ms parsing and 23–50 ms preparing
frames. Reading the available PTY bytes took at most 1.12 ms in these
slow samples. In a separate inline sampling run, 62% of LuaJIT samples
were compiled code and 28% were garbage collection. Unicode property
lookup led the compiled group. Cell packing, visual layout, and parser
allocations led the GC group. These observations favor keeping the
inline reader as the default. The separately profiled run is excluded
from the matched timing table.

## Pixel scrolling and resize

The scroll fixture fills terminal history and requests a precise
one-pixel scroll at each of 180 scheduled updates per process.

| Workload | Interval p50 / p95 / p99 (ms) | Matched slots | App gaps ≥ 25 ms |
| --- | ---: | ---: | ---: |
| GLFW scroll, application present | 16.66 / 17.44 / 20.08 | 900 / 900 | 3 |
| GLFW scroll, Sway timestamps | 16.35 / 17.16 / 19.70 | 181 observer events in each trial | — |
| GTK scroll, application present | 16.60 / 17.95 / 19.97 | 900 / 900 | 1 |
| GTK resize, intermediate application present | 31.08 / 52.14 / 61.57 | 494 / 900 | 328 |
| GLFW resize before optimization, application present | 18.16 / 222.88 / 231.81 | 222 / 900 | 80 |
| GLFW resize before optimization, Sway timestamps | 32.36 / 252.23 / 436.19 | 159 observer events in five trials | — |

The GTK scroll request-to-present percentiles were 1.17 / 3.42 / 4.57 ms.
The GLFW scroll series measured 1.18 / 3.42 / 4.89 ms. During GTK resize,
a request is matched to the resulting drawable size. An unmatched slot
may reflect size coalescing, delayed configure handling, or a drawn size
that can no longer be associated with that slot. The application gap
column counts intervals between matched returns at least 1.5 times the
scheduled interval.

## Resize investigation and change

The initial GLFW resize profile had a 26.71 ms primary reflow p95 and a
10.37 ms submit/present p95. Kiwi now reuses a marked packed history row
when its text fits the changed width. It discovers packed rows at resize
time, retains the existing coordinate and wide-character handling, and
uses the known content width when the row has to wrap. The steady-state
scroll path still uses the original packing and allocation code.

The CPU fixture started a fresh 144 × 39 terminal, emitted 2,100 mixed
Unicode lines, then resized 2,000 retained rows to 38 screen rows. It
collected garbage before timing and kept 32 samples per case after four
warmups. Values are process CPU time for the resize.

| Destination width | Control p50 / p95 / p99 (ms) | Final p50 / p95 / p99 (ms) |
| --- | ---: | ---: |
| 80 columns, content fits | 10.91 / 11.45 / 11.82 | 7.57 / 8.39 / 8.88 |
| 40 columns, content wraps | 10.26 / 10.61 / 10.69 | 10.62 / 11.47 / 11.92 |

The final paired GTK/WGPU resize run used three processes per revision.
The control was `9f800313`, which adds GTK benchmark wiring to the
`1047de47` baseline. The final run used `08b9cc68`. Raw measurements
from the initial GTK lifecycle, scroll, and 4 KiB series use
`be110536`, before moving packed-row discovery out of the scroll path.

| GTK resize measurement | Control | Final |
| --- | ---: | ---: |
| Application frame interval p50 / p95 / p99 (ms) | 30.45 / 190.70 / 224.15 | 29.22 / 62.23 / 218.70 |
| Matched size requests / scheduled | 216 / 540 | 256 / 540 |
| Matched request to present p50 / p95 / p99 (ms) | 25.93 / 66.81 / 223.66 | 22.23 / 48.35 / 210.22 |
| Primary reflow p50 / p95 / p99 (ms) | 9.13 / 36.66 / 38.90 | 6.78 / 30.64 / 33.70 |
| WGPU submit/present p50 / p95 / p99 (ms) | 1.13 / 10.61 / 193.40 | 0.90 / 10.77 / 189.08 |

Earlier three-process GTK control series put frame-interval p95 at 53.36
and 64.97 ms. Intermediate candidate series put it at 55.26 and 53.82
ms. The final pair shows a p95 improvement under its specific run
conditions, with individual near-200 ms stalls still present. A separate six-process
GLFW comparison of the intermediate implementation left application
frame-interval p95 around 222–224 ms and Sway timestamp p95 around 252 ms.
Its matched counts fell from 367 to 296 out of 1,080 scheduled geometry
changes. The CPU result for rows that fit is the clearer improvement.
Very narrow rewrap cost and long submit/present stalls remain worth
tracking.

One follow-up inline full-history run on the intermediate implementation
returned 56.58 / 73.48 / 81.85 ms. Kiwi moved the extra metadata discovery
out of the scroll hot path. In the final consecutive candidate/control
pair, p50 / p95 / p99 was 53.10 / 75.81 / 78.47 ms for the candidate and
46.81 / 65.15 / 68.06 ms for the control. Both retained exactly 10,000
rows and completed their eviction and memory gates. The later control
also had a substantially heavier tail than either initial control, so
one pair leaves the size of any steady-state performance change
unresolved.

The ancillary parser, real-PTY burst, shaping, and long-run workloads
also completed. The printable 1 MiB burst measured 8.83 ms p95 and the
mixed ANSI burst 15.89 ms p95 service turns. The long-run fixture reached
4,096 retained history rows, completed 51 resizes, and measured 8.46 ms
batch p95, 3.39 ms input p95 and 1.29 ms navigation p95 in its CPU-only
workload.

The final `make check gtk-host-check` passed 808 LuaJIT tests, 30 real
PTY tests across Bash, Zsh, Fish and Nushell, and the GTK host ABI check.
Relative placements passed GPU framebuffer probes under isolated Wayland
and X11. The combined tmux/Zellij GTK workflow passed in workspace 5 of
a private Sway compositor. Cocoa accessibility was skipped on Linux.

## Reproduction

Build the host and terminfo, then set up a directory for local reports.

```sh
make native gtk-host terminfo
export WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128
out="$PWD/.build/dec07-followup/bench"
mkdir -p "$out"

for host in gtk glfw; do
  ./script/bench-nested-wayland --headless --desktop lifecycle --host "$host" \
    --refresh 60 --trials 25 --report "$out/lifecycle-$host.json"
  KIWI_HOST="$host" ./script/bench-nested-wayland --headless --mode both \
    --traffic styled-unicode --trials 5 --samples 60 --warmup 8 \
    --pty-reader inline --report "$out/interactive-$host.json"
  ./script/bench-nested-wayland --headless --desktop scroll --host "$host" \
    --refresh 60 --trials 5 --report "$out/scroll-$host.json"
  ./script/bench-nested-wayland --headless --desktop resize --host "$host" \
    --refresh 60 --trials 5 --resize-driver ./script/bench-sway-resize \
    --profile-resize --report "$out/resize-$host.json"
done
```

For GLFW compositor feedback, add `--wayland-output HEADLESS-1` and
choose a separate report path. The additional lifecycle observer used 12
trials. For the 4 KiB GTK experiment add `--read-budget 4096` to the
interactive command and use three processes per mode. The source default
is 16 KiB per window turn with up to 4 KiB per chunk and an 8 ms service
target checked after each chunk.

```sh
for trial in inline-a threaded-a threaded-b inline-b; do
  KIWI_HOST=gtk ./script/bench-nested-wayland --headless --mode saturated \
    --traffic styled-unicode --scroll-mode history --scrollback-limit 10000 \
    --trials 1 --samples 61 --warmup 20 --soak-seconds 60 \
    --heap-measurement retained --pty-reader "${trial%-*}" \
    --report "$out/history-$trial.json"
done
```

For a separate sampling run, point `LUAJIT` at an executable wrapper
running `exec /usr/bin/luajit -jp=vl "$@"` and repeat one inline run with
its own report path. The phase counters are part of the interactive
harness. Linux `perf` was unavailable on this installation.

For the CPU resize cases, run the following with the same two revisions,
setting `LUA_PATH='src/?.lua;src/?/init.lua;;'` and using 80 and 40 as
the script argument. The calls to `os.clock()` bracket only resize.

```lua
local Terminal = require("kiwi.session.terminal")
local Json = require("kiwi.bench.json")
local lines, samples = {}, {}
local text = "CJK: 漢字  combining: é  emoji: 🙂  terminal history resize probe"
for i = 1, 2100 do
  lines[i] = ("\27[36m%04d\27[0m %s\r\n"):format(i, text)
end
local stream = table.concat(lines)
for i = 1, 36 do
  local terminal = Terminal.new({
    columns = 144, rows = 39, state_options = { scrollback_limit = 2000 },
  })
  terminal:write(stream)
  collectgarbage("collect")
  local start = os.clock()
  terminal:resize(assert(tonumber(arg[1])), 38)
  local elapsed = (os.clock() - start) * 1000
  if i > 4 then samples[#samples + 1] = elapsed end
end
print(Json.encode(samples))
```

Raw reports, including intermediate runs, stay under the ignored
`.build/dec07-followup/bench/` directory. Some early interactive reports
mark the detached baseline dirty because its two top-level dependency
symlinks were seen as untracked. No tracked code differed from the named
revision. Later runs link the generated libraries inside ignored
directories.
