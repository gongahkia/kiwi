# Typing under heavy output, and a crash on Intel, 2027-01-01

Both came from the December 31 work and were found in CI runs `52987162550`
(`521f862d`) and `53053894495` (`ce12a837`).

## Replies waited behind the read-ahead

CI's reply time under load (95th percentile, Apple Silicon runner) went from
30–46 ms (`3b4b52cd`) to 79–325 ms once a thread read 2 MiB ahead, and to
268–877 ms once a frame took one large block. The soak then failed its
responsiveness ceiling. A reply waits behind everything already read, and only
one block is processed a frame, so reading further ahead never helped.

The reader now holds at most the next block, which is sized to take about 6 ms.
Blocks are also at least 64 KiB: smaller ones mostly pay for their screenful.

Measured without a window, on a busy M-series MacBook: a child that never stops
printing answers a key, with a 5 ms sleep for drawing (12 ms for the slow Mac,
where processing is also stretched four or eight times). Median reply times:

| | Before | After |
| --- | --- | --- |
| Plain | 8 ms, 107–117 MiB/s | 8–9 ms, 104–120 MiB/s |
| Styled Unicode | 52–56 ms, 34–37 MiB/s | 34–40 ms, 31–38 MiB/s |
| Styled Unicode, 4× slower Mac | 458–1126 ms | 40–47 ms |
| Styled Unicode, 8× slower Mac | 6279 ms, 0.3 MiB/s | 40 ms, 2 MiB/s |

"After" for plain and styled was measured before the 64 KiB minimum, which those
speeds do not reach. Not yet checked: a live window, and CI.

## Rewind crashed on Intel

`make test` ended in a segmentation fault on the Intel runner, in the first test
that compresses a snapshot. Kiwi gave libcompression working memory from
`ffi.new`, which LuaJIT aligns to 8 bytes, never 16 (40 of 40 tries). Intel's
aligned instructions fault on that; ARM does not care, and Rosetta does not
enforce it, so neither could reproduce it. The buffers now come from `malloc`,
with a test of their alignment. The Intel runner confirmed it in run 53070323785: `make test` and the PTY
tests pass there.

Ruled out on the way: the 1,163 unit tests pass with AddressSanitizer on Kiwi's
native code and on LuaJIT, with the compiler on and off.

## Compiled code was thrown away

LuaJIT drops every trace at its limit of 1,000, then compiles them again. Mixed
output (plain, styled, emoji, full-screen edits, alternate screen; 182×51) needs
about 2,000 to 2,500, so it happened 25 to 89 times in 60 rounds, not once as first
thought. With `maxtrace=8000,maxmcode=16384` it does not happen.

Three alternating runs of each on a busy M-series MacBook, without a window;
milliseconds for one round of each kind, lowest and highest median, then the worst round:

| | 1,000 traces, 4 MiB | 8,000 traces, 16 MiB |
| --- | --- | --- |
| Plain | 6.3–14.7, worst 45 | 4.0–4.9, worst 14 |
| Styled | 7.7–17.5, worst 231 | 3.2–4.1, worst 16 |
| Emoji and wide text | 69–250, worst 476 | 51–82, worst 215 |
| Full-screen edits | 26–118, worst 486 | 21–33, worst 102 |
| Memory | 78–81 MiB | 92–102 MiB |

`make test-compiled-code` fails on the old limits (20 flushes) and passes on the new
ones. `KIWI_LOG` now reports a flush. Not measured yet: the app in a window, and
the comparison with Ghostty.

## Leads

- `retained_heap_measures_live_roots_and_discards_temporary_garbage` failed once
  in a full run. It then passed 90 repeats of the suites up to it, growing 1144 to
  1147 KiB where it needs 512. It now prints its numbers.

## Two CI failures after that fix

- Intel, run 53070323785: `make cocoa-smoke` reached its 6-minute limit. Every check that
  ran had passed; each make target compiled the same native library again, about 40 s a
  time there. `script/build-native` now skips the build when the sources, tools and result
  are unchanged (0.5 s here instead of about 30 s). Release builds always compile.
- Apple Silicon, run 53074067784: one of seven resize steps in `desktop-workflow-smoke`
  took 947 ms from frame to frame; the limit is 750. **Unexplained.** The run did not save
  Kiwi's own delay for that step; the check now prints both. The median step went from
  about 220 to 310-460 ms between runs 52888411494 and 52957450100. Kiwi's own delay did
  not rise there (34 and 23 ms), no commit between them touches resizing, and tool versions
  are the same. Compiling also took 45% longer, so slower runners are likely, not proven.

## The run after those (53079246394, `4ac63477`)

The Intel window checks pass, now inside their limit. The slow resize did not return: the
slowest step was 550 ms on Apple Silicon and 585 on Intel, with Kiwi's own delay at most
78 and 74 ms. Two other steps failed:

- **Release, Apple Silicon:** the two builds that must match differed. The linker gives
  `objc_msgSend` two pointer slots and orders them at random: the same objects linked 24
  times gave two results, 11 and 13 times each. It is harmless when running, and earlier
  runs passed by luck. `-objc_stubs_small` leaves one slot: 24 of 24 links and 6 of 6 full
  builds matched here (ld-1267). Not yet run on the CI image's linker.
- **Intel, `daily-driver-compatibility`:** `top` failed without a reason. Replaying real
  `top` output reproduced a failure when it arrives in pieces over 4 KiB: the replay check
  also compared the parser's action count, which the fast lane added on 31 December does
  without. The terminal state was identical. The count is no longer compared. This is the
  likely cause on Intel, not proven, because the run kept no reason; the script now prints one.

Replies under heavy output on Apple Silicon: p95 67 ms (plain), 97 (styled), 92 (threaded)
and 93 (60-second soak). That is far below 268-877 but still above the 30-46 of `3b4b52cd`.
The Intel measurement was skipped after the failure above.

## On the development Mac

`script/bench-interactive --mode saturated`, 20 samples, four trials each, p95 of a reply:

| | `ce12a837` | `4e4f9fb1` | `79800ccb` |
| --- | --- | --- | --- |
| Plain | 138-176 ms | 46-55 ms | 50-53 ms |
| Styled | 445-803 ms | 34-59 ms | 35-48 ms |

`./script/debug compare --trials 3`, medians, Kiwi then Ghostty; runs varied a lot:

| | Kiwi | Ghostty |
| --- | --- | --- |
| Reply when idle, p95 | 0.38 ms | 0.22 ms |
| Long plain / styled / Unicode, MiB/s | 242 / 114 / 136 | 213 / 99 / 227 |
| Short plain / styled / Unicode, MiB/s | 79 / 56 / 81 | 142 / 95 / 144 |
| Memory idle / after output, MiB | 203 / 300 | 157 / 159 |

One `make cocoa-input-e2e` failed when Kiwi stopped being the active app after the paste sheet.
It passed twice afterwards with no change to that code. The cause is not known.

## Typing delay, later on 2027-01-01

CI run 53094804140 (`424d95fa`) passed. In its 60-second soak the reply p95 was still 130 ms on
Apple Silicon and 555 ms on Intel; the shorter runs have four samples each and say little.
Its slowest replies waited behind three to five blocks of 64 KiB, each taking 33 ms (Intel 80-390).
Three causes, all in Kiwi:

1. **Blocks seesawed, on every Mac.** A block that took 5.6 of its 6 ms counted as having time
   to spare, so the next was four times as large and took 24 ms. Growing fourfold now needs half
   the time left, and the fast lane.
2. **The 64 KiB minimum applied to text the fast lane cannot take**, such as scroll regions (both CI
   workloads, editors, `tmux`). A large block saves nothing there. Its minimum is now 8 KiB.
3. **Every scroll inside a region created a function**, which LuaJIT does not compile, so 39% of the
   time ran interpreted. Plain text in a region went from 9-11 to 14-15 MiB/s. The fast
   lane also stops asking after eight refusals in one block.

Without a window, with the benchmark's own child, 7.5 ms of sleep for drawing and 40 samples; p95 of a
reply. "Slowed" stretches processing eight times. Two runs after, one before:

| | Before | After | Slowed, before | Slowed, after |
| --- | --- | --- | --- | --- |
| Plain, region | 57 ms | 28 ms | 120 ms | 39-42 ms |
| Plain, corner repainted | 49 ms | 41-43 ms | 181 ms | 61 ms |
| Styled Unicode, region | 47 ms | 30 ms | 326 ms | 87-118 ms |
| Styled Unicode, corner repainted | 96 ms | 33-34 ms | 333 ms | 123-126 ms |

- **Cost:** smaller blocks mean more frames, so this kind of output moves slower in that test: plain in
  a region 5.8 to 5.7 MiB/s, styled Unicode 2.3 to 1.0-1.5.
- Output the fast lane takes is not slower: `./script/debug output`, two alternating runs, plain 231
  to 230 MiB/s, styled 82 to 89, Unicode 100 to 113.
- In a real window on CI, p95 in run 53094804140 (before) and 53128176710 (after). Only the soak has 20
  samples; the others have 4, and each column is one run, so small differences mean little.

  | Test | Apple Silicon | Intel |
  | --- | --- | --- |
  | Plain | 58 to 41 ms | 90 to 25 ms |
  | Styled Unicode | 57 to 40 ms | 248 to 83 ms |
  | Styled Unicode, threaded reader | 50 to 58 ms | 399 to 134 ms |
  | Styled Unicode, 60 s soak | 130 to 53 ms | 555 to 69 ms |

- Not yet checked: a live window on the development Mac.
- Left: styled Unicode outside the lane runs at about 3.5 MiB/s, with no single hot spot. That is
  what still holds slow Macs above 46 ms.

## The wait after a reply is processed

In the 60 s soak of CI run 53128176710 (Apple Silicon, 20 samples, p95 53 ms) a reply took p50 11 and
p95 35 ms from being processed to being shown, as much again as before it. The slowest, 53 ms, held
six blocks (38 ms) and two frames (9 ms), and next to no waiting for the GPU or the display.

- **Late frames:** a turn read the clock, processed output for 6 ms, then used the old time to ask
  whether a frame was due. One that came due meanwhile waited for another block, so the soak drew 37
  frames a second. The clock is now read after the output.
- **Output read ahead:** outside the fast lane a 6 ms block is always read ahead of the reply. Those
  blocks now aim for 3 ms, two a turn, so less is ahead of it. In the lane they are as before.
- **The benchmark adds some of its own:** its lines scroll the reply marker away and repaint it, and a
  frame between the two counts as not showing it. That was 15-26% of frames, every one of them with the
  marker missing or half painted, and costs the sample a whole frame more. It sets most of the p95 in
  the corner rows below. The benchmark is unchanged, so its numbers stay comparable.

Measured without a window on an Apple M3: the child, PTY, output service, terminal and frame pacer are
real; drawing is a 4.5 ms wait at 60 Hz. 2 alternating runs each, 200 samples a run, p95. The "before"
corner rows match CI's soak (p50 30, p95 53, 37 frames a second).

| | Before | After | MiB/s before | MiB/s after |
| --- | --- | --- | --- | --- |
| Styled Unicode, corner repainted (the soak) | 52-53 ms | 40-42 ms | 4.9-5.2 | 3.9-4.1 |
| Plain, corner repainted | 58-59 ms | 40-49 ms | 13.4-14.2 | 11.1-11.5 |
| Styled Unicode, region | 38-39 ms | 23-28 ms | 3.6-5.6 | 3.5 |
| Plain, region | 33-38 ms | 23 ms | 19.4-21.8 | 20.0-20.4 |

- **Cost:** 45-49 frames a second instead of 36-44, each taking time from processing. The soak's kind
  of output moves about 20% slower. Ordinary output with frames drawn, 4 alternating runs: plain 320 to
  316 MiB/s, styled 208 to 199. `./script/debug output`, which draws none, is unchanged within noise.
- **In a real window**, CI's 60 s soak run on this Mac while other work used it (load 4 to 8), p95: `424d95fa`
  (before either fix) 89 and 112 ms, `0ec4a404` 45 ms, `1100f389` 44 and 43 ms. So the first fix made most of
  the difference, and the second is not told apart from it here. A second run of `0ec4a404` was stopped by the
  mouse moving.
- Not yet checked: CI for the second fix, and displays faster than 60 Hz.
