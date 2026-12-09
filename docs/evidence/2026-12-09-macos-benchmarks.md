# macOS benchmarks, 2026-12-09

These are matched Cocoa/Metal measurements of Kiwi at revision `89715f17`. The
raw reports and per-trial logs are in `.build/bench-2026-12-09/` on the test
machine; they are not committed.

## Machine and conditions

- **Machine:** MacBook Pro with an Intel Core i5-8279U and Intel Iris Plus
  Graphics 655.
- **System:** macOS 15.8.3 (24H241).
- **Display:** only the built-in Retina panel, at 2880×1800 pixels and 60 Hz.
  No external display was connected.
- **Host:** GLFW Cocoa with WGPU/Metal. Layout restore and persistence were off.
- **Load:** the 1-minute load average was between 5 and 13 when each run
  started. Other heavy jobs on the machine were paused while the benchmarks ran.

## Results

All times are in milliseconds.

| Benchmark | Trials | Measure | p50 | p95 | p99 |
| --- | --- | --- | --- | --- | --- |
| Launch and close | 10 | Launch to first frame | 1,203 | 1,959 | 2,276 |
| | | Close | 66 | 73 | 73 |
| Scroll | 5 | Frame interval (893 frames) | 16.7 | 18.1 | 21.9 |
| | | Request to present | 4.8 | 16.8 | 17.1 |
| Resize | 5 | Frame interval (655 frames) | 17.4 | 58.6 | 74.7 |
| | | Request to present | 16.7 | 59.8 | 75.2 |
| Typing, idle terminal | 5 × 40 | Key callback to presented frame | 5.4 | 7.6 | 8.4 |
| | | Launch to first frame | 692 | 797 | 803 |
| Typing under saturating output | 5 × 40 | Key callback to presented frame | 33.2 | 34.7 | 35.6 |
| | | Callback to parse | 17.8 | 21.1 | 25.7 |
| | | Parse to presented frame | 15.5 | 17.1 | 17.6 |

Peak resident memory was about 99 MiB with an idle terminal and about 107 MiB
under saturating output.

Headless CPU benchmarks:

- **`make bench`:** the full CPU pipeline took 2.5 ms (p50) for printable ASCII
  and 35.5 ms (p50) for the mixed captured-style corpus.
- **`make bench-burst`:** the real-PTY burst passed all four cases. The p95
  service time was 2.5–7.6 ms. The worst single service was 105 ms, in the
  1 MiB mixed-ANSI case.

## What the numbers say

- **Typing under heavy output is about twice as fast.** The Dec 7 run measured
  65.8 ms (p50) and 77.5 ms (p95) from key callback to presented frame under
  saturating output. Today's run measured 33.2 ms (p50) and 34.7 ms (p95), and
  callback-to-parse dropped from 50.1 ms to 17.8 ms. That earlier run is
  `.build/macos-resume/interactive-floating.json`. It had 3 trials, not 5, and
  used a floating window, so treat this as a strong indication rather than a
  strictly matched comparison.
- **Scrolling holds 60 Hz.** Only 2 of 893 frame intervals reached 1.5 refresh
  intervals.
- **Live resize is the weak spot.**
  - 162 of 655 frame intervals reached 1.5 refresh intervals.
  - p95 was 58.6 ms, about 3.5 frames.
  - 220 of the 900 scheduled resize steps were never issued, because the
    window could not keep up.

  Each resize reflows the terminal and reconfigures the Metal drawable. This is
  the clearest performance target on this Intel GPU.
- **Launch is about 0.7–1.2 s to the first frame.** The interactive benchmark,
  which uses a smaller window, measured 692 ms (p50). The full-size lifecycle
  benchmark measured 1,203 ms (p50).

## Failures and reruns

The first resize and interactive attempts failed. They are kept in
`attempt1/` and `attempt2/`.

- **Resize, first attempt:** trial 4 exceeded its 20-second deadline.
- **Interactive, first attempt:** it stopped with "visible-window measurement
  interrupted: surface occluded".

Both failures coincided with a Maven build from another project starting at
about 210% CPU. A second rerun was stopped by hand when that build reappeared.
With the machine idle, both benchmarks passed every trial. These are recorded
as interference, not Kiwi failures.

## Not measured

- Displays above 60 Hz. No external monitor was connected.
- Apple Silicon.
- GPU energy and battery use.
- The GTK host. That is Linux-only.
