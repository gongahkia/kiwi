# Removing the Linux code: checks and timing (2026-12-30)

macOS 26.5.2, arm64. Old code is `e8597116`; new code is the tree after the
removal ([ADR 0052](../adr/0052-macos-only.md)). Runs alternated between the
two, because other programs kept the load average near 11 throughout.

**Result: no measurable speedup.** Most of the removed code was never loaded
on macOS, and the parser, terminal state and renderer files were not changed.

| Median of 3 pairs | Old | New |
| --- | --- | --- |
| Launch to first frame | 769 ms | 740 ms |
| Key to frame, idle, p50 | 12.3 ms | 12.2 ms |
| Key to frame, idle, p95 | 13.5 ms | 13.1 ms |
| Key to frame, busy output, p50 | 16.9 ms | 14.0 ms |
| Key to frame, busy output, p95 | 35.7 ms | 39.2 ms |
| Close | 48 ms | 51 ms |
| Peak memory, idle | 146 MiB | 147 MiB |

These differences are within run-to-run noise, and three pairs are few. Eight
were planned; the others were interrupted by someone using the Mac, on both
versions, and are left out. `make bench` and `make bench-write`, best of four
runs per case, had median new/old ratios of 1.04 and 0.98, with single cases
from 0.79 to 1.29. The same code varied by more than that between runs.

What did shrink: about 19,700 lines of code, scripts and build files, plus
the Linux documents and raw measurements.

## Checks

- `make check` and `make release-check` pass.
- `make cocoa-workspace-e2e`, `make desktop-workflow-smoke` (three times) and
  the framebuffer, search, hints, vi, selection, reload and window smokes pass.
- `make pty-wake-smoke` fails on this Mac, on old and new code alike: 256 KiB
  of input takes about 4 s to arrive and the check allows 1.5 s. Fixed since;
  see the [paste note](2026-12-30-large-paste.md).
- `desktop-workflow-smoke` failed in macOS CI on `e8597116` and `02fc8daa`,
  waiting for the first prompt. The scroll bar change caused it; see the
  [scroll bar note](2026-12-30-macos-scroll-bar.md).

- The sanitizer runs of the native watchers, which moved from Linux CI to
  macOS CI, pass here.

On Intel, CI passed `make check` and the application tests on `02fc8daa`, then
failed at the same scroll bar bug. The Intel steps after it have not run.
