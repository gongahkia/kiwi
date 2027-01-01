# Output speed, memory and startup, 2027-01-02

Compared: `main` at `1100f389` and this work, on the M-series MacBook, without a
window. Other work ran on the Mac at the same time, so these are **CPU
instructions and memory footprint** from `proc_pid_rusage`, not wall time. Old and new
took turns, three runs each. The comparison with Ghostty has not been repeated.

## Output

Instructions per byte; the terminal has 182×51 cells.

| Output | Block | Before | After |
| --- | --- | --- | --- |
| Plain | 2 MiB | 15.3 (14.2–15.5) | 14.5 (14.3–14.7) |
| Styled | 2 MiB | 103.5 (102–108) | 48.1 (48–48) |
| Unicode | 2 MiB | 73.8 (73–76) | 73.4 (73–74) |
| Emoji and combining marks | 2 MiB | 3,960 (3,370–4,020) | 78 (77–83) |
| Scroll region | 2 MiB | 3,280 (3,030–3,570) | 30 (29–31) |
| Plain | 64 KiB | 77.4 (77–81) | 76.2 (75–81) |
| Styled | 64 KiB | 208 (206–219) | 109 (103–110) |
| Unicode | 64 KiB | 224 (222–225) | 140 (139–140) |
| A program moving the cursor | 16 KiB | 1,520 (1,480–1,585) | 1,220 (1,200–1,224) |
| The same with Unicode | 16 KiB | 3,150 (3,100–3,560) | 2,160 (1,880–3,250) |

Medians of three, ranges in brackets. The last row is too noisy to rely on.

What changed:

- **The fast lane takes more:** joined characters, scroll regions, the alternate
  screen and blocks from 512 bytes. It also names styles and writes the last
  screenful, which `flood.lua` then puts on the screen.
- **Outside the lane** the parser reads whole control sequences and characters.

The random test compares both screens, history, damage and revisions with the
byte-by-byte path. It found four mistakes while this was built. The last needed seed
1090 of the rewind test: a character that widens on its way was wrapped by the
scan and not by the writer. It also found one from before: reprinting
an unchanged character in the last column redrew a cell for nothing.
`KIWI_FLOOD_SEEDS=N` runs more seeds and
`KIWI_FLOOD_FIRST=N` starts later, so the two together repeat one.

## Memory

Footprint after 269 MiB of styled output, in a process with terminals and no
window. Two runs each.

| | Before | After |
| --- | --- | --- |
| One pane | 40–43 MiB | 32–34 MiB |
| One pane, closed and collected | 39 MiB | 24 MiB |
| Four panes | 125–132 MiB | 91 MiB |
| Four panes, closed and collected | 125–132 MiB | 62–66 MiB |

- **Closed panes stayed in memory.** Compiled code kept the function that learned a
  style, and with it the pane's state. All panes now share one.
- **macOS keeps what `free` gets back,** and `malloc_zone_pressure_relief` returned
  nothing. History and rewind blocks now come from slabs that each pane gives
  back (`native/slabs.c`).
- **LuaJIT keeps its segments too,** so the collector starts when the heap has
  grown by half instead of doubling. That costs about 1% more instructions with 64 KiB blocks.

## Startup

Loading a launch's modules, without the Settings window: 383–403 M instructions on
`main`, 399–415 M now, about 4% or 4 ms more. The mascot and the Settings window
(14 M) load when first wanted. What the other new features add is not split up.

## Not verified

- Anything in a window: the Ghostty comparison, typing delay under load, work per
  turn of the window loop, and memory with the GPU's share.
- Intel Macs.
