# 2026-12-09 visible-pane output throughput and frame pacing

Machine: Intel i5-8279U MacBook Pro, macOS 15.8.3, Cocoa/Metal at 60 Hz
(same as the [2026-12-09 macOS benchmarks](2026-12-09-macos-benchmarks.md)).
Raw traces and logs stay in `.build/bench-2026-12-09/plasma/` and
`.build/bench-2026-12-09/pacer*/`; they are not committed.

## Symptom

The demo reel's animated plasma pane (about 22 KB of truecolor half-block
output per frame, written at 30 fps) only reached about 3-7 fps whenever the
pane was visible. A probe program that writes 150 such frames and times
itself measured:

| Case | fps | KB/s |
| --- | --- | --- |
| single visible pane | 2.8 | 60 |
| visible split pane | 2.7 | 60 |
| occluded window (control) | 42.5 | 924 |

Focus was not the cause: the "fast" case was fast only because the window was
not being drawn.

## Cause

`KIWI_PERFORMANCE_TRACE` showed one render per PTY drain, each drain reading
about 1 KiB (macOS PTYs return roughly 1 KiB per read), with
`surface-acquire` p50 11.5 ms. The main loop set its wait deadline to "now"
whenever a pane needed rendering, so after every small drain it rendered
and then blocked on the next vsync drawable. Output throughput was capped
near 1 KiB per refresh, about 60 KB/s.

## Change

`kiwi.app.frame_pacer` holds a render until 75% of a refresh interval has
passed since the last present. The interval comes from the Cocoa display's
maximum refresh rate when available, else 60 Hz. While a render is held the
loop keeps waiting on PTY readiness and draining, so a burst coalesces into
one frame. A render after an idle gap (a keystroke echo) is never delayed,
and resizes bypass the pacer.

The same investigation found that `KIWI_PERFORMANCE_TRACE` could fail to
write its report on quit ("JSON cannot encode non-finite numbers") when an
event wait had no deadline. Unbounded waits now omit `requested_ms`, and
`script/inspect-performance-trace` treats a missing value as "no limit".

## Results

Plasma probe, visible split pane, three runs after the change: 38.9-47.9 fps,
845-1041 KB/s (about 14x). During output, renders ran at 53-55 per second
and `surface-acquire` p50 fell to about 0.05 ms.

The rest of the suite was compared as an interleaved A/B under the same
background load, using a temporary switch that disabled the pacer. A Docker
VM kept the load average at 5-35 throughout, so these numbers are only
comparative:

| Measure | pacer off | pacer on |
| --- | --- | --- |
| typing, idle, p50 / p95 ms | 5.1-5.2 / 7.0-9.1 | 3.4-3.6 / 5.7-6.2 |
| typing, saturated, p50 / p95 ms | 13.4-13.7 / 18.5-18.9 | 12.5-13.4 / 17.1-21.6 |
| scroll frame interval p50 / p95 ms | 16.70 / 21.15 | 17.25 / 21.72 |
| scroll late intervals | 10 / 517 | 9 / 502 |

Not verified:

- Several A/B trials in both arms failed under that load with the usual
  "desktop timing exceeded its deadline" or interactive 30 s readiness
  errors; they are excluded rather than counted.
- Resize was not compared, because a resize request bypasses the pacer.
- A run without the A/B switch earlier on the same afternoon showed worse
  resize and launch figures, but launch time cannot be affected by the
  pacer and the load average rose from 4 to 30 during that run, so it is
  attributed to load.
- Linux/GTK and ProMotion displays were not measured. Without Cocoa display
  timing the pacer assumes 60 Hz.
