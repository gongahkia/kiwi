# Kiwi and Ghostty 1.4.0 side by side (2026-12-31)

Apple Silicon, macOS 26.5.2, the same Python child in each terminal, both with
default settings apart from a 13 pt font in Kiwi. Every measurement ends with
the terminal answering a cursor query, so output counts only once processed.

**Not a controlled comparison yet:** Kiwi's window was 182x51 cells and
Ghostty's 100x30, there were few runs, and Ghostty was started through `open`.

| | Kiwi before | Kiwi after | Ghostty |
| --- | --- | --- | --- |
| Plain output, MiB/s | 0.09 | 1.03 | 162 to 218 |
| Styled output, MiB/s | 0.10 | 1.01 | 97 to 99 |
| Unicode output, MiB/s | 0.09 | 0.67 | 166 to 218 |
| Answer to a query, p50 ms | 9.8 | 9.2 | 0.14 to 0.17 |
| Launch to a window on screen, ms | 388 | 380 | 409 to 440 |
| Memory, idle, MiB | 216 | 215 | 112 |
| Memory after 10 MiB of output, MiB | 425 | 430 | 112 |

"Before" has one complete run of four: the other three hit the 90 s limit,
which is itself the result. "After" is one run.

## Why output was so slow

macOS hands over about 1 KiB of output at a time. Kiwi took a short read to
mean the program had finished, so it drew a frame after every 1 KiB. It now
keeps reading for up to 8 ms while a program is still printing. Typing and
finished programs are not waited for.

A reader thread with a 256 KiB buffer was tried on top and added about 25%
(1.27, 1.32 and 0.85 MiB/s, one run). It is not used: what remains is the cost
of processing each line.

## Plain text a row at a time

Text was written one character at a time, resolving the style and marking
damage for each. It is now written a run at a time. One live run then gave
2.26 plain, 1.37 styled and 0.83 Unicode MiB/s. A profile without a window
puts most of the rest in packing lines into history, which the compact history
work replaces.

## Compact history

With history stored compactly, live runs gave 5.9 to 8.8 plain, 2.0 to 5.1
styled and 1.3 to 2.4 Unicode MiB/s, and 260 MiB after 10 MiB of output instead
of 430. Single runs vary a lot.

## Answers to queries: 9.3 ms to 0.4 ms

Kiwi's reader thread noticed output at once and woke the main thread in
0.05 ms, but the wake was an event posted to AppKit, and AppKit held it for
about 9 ms (a minimal program without Kiwi's window got it in 0.45 ms; why Kiwi
differs is unknown). Kiwi now waits on the main run loop and is woken by a run
loop source. It also answers queries while reading instead of after drawing.
Three runs gave a p50 of 0.36 to 0.46 ms and a p95 of 0.8 to 1.2 ms. Idle CPU is
unchanged: 0.43 to 0.49 s over 20 s, against 0.47 to 0.49 s before. Echo of
typed keys takes the same path, but typing latency was not measured.

## Output written straight into history

Rows that would only scroll past are now written into history by native code
(`native/flood.c`, `src/kiwi/terminal/flood.lua`). The last screenful, and any
sequence the lane does not know, still go through the ordinary Lua path. The
lane needs large blocks, so a pane that keeps filling its reads gets a reader
thread and blocks of up to 256 KiB, which shrink again if one takes over 3 ms.

Checked by comparing the lane with the ordinary path on random output (2,500
seeds, then 400 after the last change) and by replaying it through rewind (400
seeds). That found one difference, now fixed: repeating the last character
(`CSI b`) after a screenful of blank lines did nothing.

## Matched comparison

Five runs each, alternating, both windows 182x51, medians with the range.
Ghostty was still started through `open`, so launch times are not comparable.

| | Kiwi | Ghostty |
| --- | --- | --- |
| Plain, about 3 MiB, MiB/s | 71 (58 to 80) | 227 (220 to 234) |
| Styled, short, MiB/s | 55 (49 to 70) | 98 (96 to 102) |
| Unicode, short, MiB/s | 78 (42 to 83) | 224 (209 to 232) |
| Plain, 15 times longer, MiB/s | 179 (54 to 192) | 365 (362 to 366) |
| Styled, long, MiB/s | 101 (85 to 108) | 122 (120 to 122) |
| Unicode, long, MiB/s | 130 (122 to 136) | 351 (347 to 353) |
| Answer to a query, p50 ms | 0.33 | 0.19 |
| Answer to a query, p95 ms | 0.75 | 0.35 |
| Memory, idle, MiB | 219 | 157 |
| Memory after the output, MiB | 284 | 158 |

The short runs are slower because the first two turns still read small blocks.
One plain long run was an outlier at 54 MiB/s; the cause is unknown.

## Why Kiwi is still slower

This is the diagnosis; [the next section](#after-the-fixes) says what was fixed. Measured with separate probes for
each layer, then with an instrumented copy of Kiwi in a live window.

- **Reading.** macOS returns 1 KiB per read. Kiwi's reader thread calls `poll`
  before each one and gets 144 to 252 MiB/s. Small C readers got 255 to 274 with
  `poll`, 314 to 366 with blocking reads and 482 to 526 when they retried up to
  200 times before `poll`. The CPU cost of retrying was not measured.
- **Work repeated for every block.** The last screenful of each block goes
  through the Lua path (6 to 45 MiB/s), and the old screen is packed into
  history. Without a window, with 256 KiB blocks, the two take about 67% of
  processing time for plain text, 45% for Unicode and 25% for styled text. A
  live turn handles about eight blocks and draws once, so most of it is unseen.
- **Styles.** History chunks hold up to 256 rows, and each asks Lua again what
  every style means: 176 MiB/s with 8 shades, 129 with 256.
- **Start of a burst.** The first two turns handled only 60 to 350 KiB and took
  about 30 ms, most of a short run. About 13 ms of it falls between the turns;
  its cause was not traced.
- **Drawing and other work between turns** took 15 to 41% of long runs.

**Memory.** Merging render passes would not remove the 2 MB driver blocks: there
were 44 whether Kiwi drew eight passes or one. Six of the eight passes draw
nothing in an idle window, and skipping them brought idle memory from 219 to
204 MiB. What the driver blocks are for is unknown.

## After the fixes

Same method as the matched comparison: five runs each, 182×51 cells, on the
M-series MacBook, commit `68577a6e`. Medians, with ranges in brackets.

| | Kiwi | Ghostty |
| --- | --- | --- |
| Plain, long | 312 MiB/s (306–342) | 365 (346–367) |
| Styled, long | 126 (125–130) | 123 (120–123) |
| Unicode, long | 172 (167–176) | 346 (345–348) |
| Plain, short | 92 (63–112) | 222 (212–232) |
| Styled, short | 65 (59–71) | 99 (96–100) |
| Unicode, short | 92 (44–118) | 215 (193–222) |
| Plain, short, after a pause | 71 (69–85) | 101 (98–102) |
| Styled, short, after a pause | 46 (44–49) | 60 (58–61) |
| Unicode, short, after a pause | 43 (40–47) | 73 (70–73) |
| Reply, median | 0.39 ms (0.38–0.42) | 0.22 (0.17–0.23) |
| Reply, 95th percentile | 0.90 ms (0.74–1.23) | 0.37 (0.33–0.45) |
| Idle memory | 203 MiB (203–204) | 157 (157–158) |
| Memory after output | 281 MiB (276–305) | 158 (158–158) |
| Time to a window | 249 ms (243–563) | 304 (292–313) |

What changed:

- **Reading:** the reader retries a full 1 KiB read before it sleeps. Alone it
  went from 145–250 to about 410–425 MiB/s.
- **Blocks:** a streaming pane's output is handled as one block a frame, up to
  2 MiB, so the per-block work is done once. Bursts reach large blocks sooner.
- **Styles:** what a style means is remembered between history chunks.
- **A lost wake-up.** Output that arrived while Kiwi was looking for window
  events did not wake it, so it could sleep up to 40 ms with output waiting. This
  was a bug, and explains the untraced time at the start of a burst. After the
  fix, no wake was missed in about 730 waits over five runs.
- **Memory:** render passes that draw nothing are skipped. The first version of
  that check never took effect, and only this comparison showed it; it now has a
  test.

Still behind, with what is known: short prints spend their time in the last
screenful (Lua) and in `model-update` steps of 12 to 21 ms; Unicode costs about
twice as much as plain text in the native lane. Why memory stays high after
output was not investigated.
