# Linux resize and presentation follow-up

The ThinkPad and ASUS VY279HGE were unchanged from the
[laptop baseline](2026-12-05-laptop-desktop.md). The external `HDMI-A-1`
output was 1920×1080 at 60.000 Hz with VRR inactive. The test path was
Hyprland 0.56.2, GLFW 3.5.1, and WGPU Vulkan on Intel Iris Xe with Mesa
26.2.5. The laptop was on AC with the `powersave` governor. Desktop load
and thermals were uncontrolled.

The control was `8ffe0f05` in a separate checkout with the same benchmark
observer as the candidate. The first candidate at `4d730fe4` changed
reflow and row lookup during shaping. The final candidate at `caaa8b8d`
also removed transient Unicode paint tables and decoration closures.
Hyprland used a single-launch rule for each
trial, placing it on the workspace currently visible on `HDMI-A-1`
without stealing focus. A workspace change during preflight had produced
background-window samples, which were excluded. The first candidate and
control ran in alternating order. The final candidate repeated pacing
against the same control data.

## Resize and scroll

The LuaJIT resize profile attributed 40% of samples to compiled Lua and
28% to garbage collection. The reflow flush accounted for 27% of compiled
samples and ran at 42% of GC samples. Reflow now maps gaps in a dense,
normalized row using its retained length and transfers packed history
anchors that keep their width. The staging path retains independent cell
storage. Wrapped and wide rows keep the same logical position mapping.

| Full-history resize CPU p95 at 2,000 rows | Control | Candidate |
| --- | ---: | ---: |
| 80 → 65 columns, one line repetition | 50.33 ms | 43.83 ms |
| 80 → 34 columns, three repetitions | 33.93 ms | 20.18 ms |

The native pacing probe issued up to 180 updates per trial at the
display's 60 Hz cadence. The comparison pooled three trials per mode and
revision. Scroll injected one precise pixel through the controller into
a 922×1030 drawable. Resize used floating windows starting at 1600×960,
with the same 2,000-row mixed Unicode history and 20-size sequence.

| Matched-frame interval | Control p50 / p95 / p99 (ms) | Candidate p50 / p95 / p99 (ms) |
| --- | ---: | ---: |
| Scroll, application present return | 16.64 / 21.07 / 28.25 | 16.65 / 19.49 / 27.13 |
| Resize, application present return | 22.91 / 71.92 / 99.35 | 18.14 / 52.48 / 68.68 |
| Scroll, Wayland presentation | 16.67 / 16.68 / 33.34 | 16.67 / 16.67 / 33.33 |
| Resize, Wayland presentation | 16.67 / 283.34 / 305.00 | 33.33 / 200.00 / 240.34 |

The uninstrumented runs matched 537 of 540 scheduled application slots
in scroll on both revisions and 310 → 384 in resize. These timings end at the
application's successful presentation return.

The independent Wayland observer registered feedback on the GLFW window
surface. Mesa's swapchain-specific feedback supplied scrolling samples but
did not survive repeated swapchain replacement during the resize workload.
The independent probe retained the compositor-reported 16,666,666 ns
refresh period and selected the named output using `sync_output`. The
observed timestamps carried `VSYNC`, `HW_CLOCK` and `HW_COMPLETION`.
The scope is window presentation on that output, through the compositor's
reported hardware timestamps. Optical panel response and physical input
delivery are outside this measurement. [Wayland presentation-time protocol](https://wayland.app/protocols/presentation-time)

| Workload | Control feedback events per trial | Candidate feedback events per trial | Sequence gaps, control → candidate |
| --- | --- | --- | --- |
| Scroll | 176, 175, 148 | 151, 178, 175 | 38 → 32 total |
| Resize | 1, 47, 41 | 65, 60, 58 | 126–132 → 111–116 per measurable trial |

A sequence gap counts refresh intervals between successive observations
without an intervening observed Kiwi presentation. The first and last
partial intervals are outside the count. One control resize trial
had a single observation and contributes no interval or gap estimate.
The resize tail remains well above one refresh interval, and the
observed physical pacing benefit varies by trial.

## Input under load

Text shaping now resolves the current row and its palette once per row,
then reuses its cells for glyphs and decorations. Run bookkeeping
accumulates a scalar count of codepoints instead of making a duplicate
array for statistics. Existing history and viewport tests and the new
palette-aware shaping test cover the shared path.

The short input trials below used the first candidate, three fresh
processes per mode, 40 acknowledgments per process, and an 82×42 grid.
Acknowledgments within a process are correlated.

| Callback to acknowledged present return | Samples per revision | Control p50 / p95 / p99 (ms) | Candidate p50 / p95 / p99 (ms) |
| --- | ---: | ---: | ---: |
| Idle | 120 | 2.81 / 7.12 / 8.30 | 3.84 / 7.03 / 10.92 |
| Styled Unicode, scrolling region | 120 | 38.09 / 66.48 / 73.87 | 35.98 / 65.03 / 87.00 |

The short input trials show no consistent improvement in tail input
latency on the shared desktop. The full-history work used the ordinary
inline reader with 10,000 rows retained, 31 measured acknowledgments and
60 or more measured seconds per revision.

| Full-history callback to acknowledged return | p50 | p95 | p99 | Rows evicted |
| --- | ---: | ---: | ---: | ---: |
| Control | 51.39 ms | 240.50 ms | 274.18 ms | 230,582 |
| First candidate | 52.91 ms | 270.97 ms | 319.99 ms | 201,486 |
| Final candidate | 34.93 ms | 213.78 ms | 257.41 ms | 504,218 |

The final candidate extends the existing direct cell paint path to Unicode
anchors and appends decorations without creating a closure per cell.
The measurements use the existing inline reader and scheduler.
All three full-history trials passed their retention, eviction and
memory gates. The final trial processed 62.2 MB of output, compared with
29.1 MB for the control, over 64.54 and 65.30 measured seconds respectively.
One full-history trial per revision leaves run-to-run variability unresolved.

In an allocation diagnostic, 40,000 writes alternated `é` and `ö` at one
cell after 4,000 warmup writes. With JIT disabled and GC stopped for the
measured writes, the allocated Lua heap delta was 16,250.96 KiB on the
control and 0.96 KiB on the final code. The `3f7ac16e` compatibility
follow-up preserved ASCII array identity for subsequent combining marks.
The display and soak results above precede that targeted fix.

## Process lifecycle with Wayland feedback

Five observer runs per revision measured from opening a new process.
Both the application and feedback timestamps were monotonic. The
measurement window included observer initialization. The candidate in
this sample was `4d730fe4`.

| Startup and close | Control p50 / p95 / p99 (ms) | Candidate p50 / p95 / p99 (ms) |
| --- | ---: | ---: |
| First application present return | 426.96 / 610.85 / 639.87 | 435.34 / 542.25 / 561.87 |
| First compositor presentation | 444.50 / 638.77 / 668.65 | 456.03 / 562.37 / 581.26 |
| Close request to process exit | 49.38 / 61.32 / 63.06 | 42.54 / 50.12 / 51.46 |

## Reproduction

```sh
out=.build/linux-performance
mkdir -p "$out"
nu --version
hyprctl -j monitors
modetest -M i915 -p
make check
make interaction-smoke pty-wake-smoke scroll-framebuffer-smoke

./script/bench-desktop-timing scroll --refresh 60 --trials 3 --report "$out/scroll.json"
./script/bench-desktop-timing resize --refresh 60 --trials 3 --report "$out/resize.json"
./script/bench-desktop-timing scroll --refresh 60 --trials 3 --wayland-output HDMI-A-1 --report "$out/scroll-wayland.json"
./script/bench-desktop-timing resize --refresh 60 --trials 3 --wayland-output HDMI-A-1 --report "$out/resize-wayland.json"
./script/bench-desktop-timing lifecycle --refresh 60 --trials 5 --wayland-output HDMI-A-1 --report "$out/lifecycle-wayland.json"
./script/bench-interactive --traffic styled-unicode --trials 3 --samples 40 --report "$out/interactive.json"
./script/bench-interactive --mode saturated --traffic styled-unicode \
  --scroll-mode history --scrollback-limit 10000 --trials 1 --samples 31 \
  --warmup 12 --soak-seconds 60 --heap-measurement retained --pty-reader inline \
  --report "$out/history-inline.json"

for scenario in fit wrap; do
  narrow=65
  repetitions=1
  if [ "$scenario" = wrap ]; then narrow=34; repetitions=3; fi
  KIWI_LONGRUN_COLUMNS=80 KIWI_LONGRUN_NARROW_COLUMNS="$narrow" \
    KIWI_LONGRUN_LINE_REPETITIONS="$repetitions" KIWI_LONGRUN_BATCH_LINES=128 \
    KIWI_LONGRUN_HISTORY_LIMIT=2000 KIWI_LONGRUN_HISTORY_LINES=5000 \
    KIWI_LONGRUN_MAX_RSS_KIB=786432 make bench-longrun
done
```

Use a floating window for the resize requests and verify placement on the
target output. The Wayland observer uses the compositor's monotonic clock
and needs a C compiler, `pkg-config`, `wayland-scanner`, GLFW headers, and
the Wayland client and protocol packages. Builds, raw reports, profiles,
and logs remain local under `.build/linux-performance/`.

## Linux verification

Nushell 0.116.1 was installed under `~/.local/opt/kiwi-nushell-0.116.1`
with `nu` on the user-local PATH. The Arch package was verified against
the distribution keyring before extraction. The real Nushell PTY case
inserted and ran a multiline command and captured its output.

`make check` passed 743 Lua tests and 29 real PTY integration tests.
Cocoa accessibility was skipped on Linux. The GLFW interaction, finite
and indefinite PTY wake, fractional-scroll framebuffer, GTK Wayland WGPU,
and GTK Wayland GL smoke targets passed.

An initial `make test-applications` run timed out waiting for restored
modes after Neovim in the combined workflow. The immediate retry passed
all 11 cases with the same Vim and Nushell installations. Replaying the
failed run and the retry on both revisions produced byte-identical
canonical snapshots with chunk-invariance checks. The live timeout's
cause remains unverified.
