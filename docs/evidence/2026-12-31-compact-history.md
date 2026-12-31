# Compact history (2026-12-31)

Apple M3, LuaJIT 2.1.1795877850, one run each unless noted, other work running
on the machine. "Before" is main at `4605c930`; both sides have its faster
plain-text writer. Nothing here opened a window.

## Memory, one 110-column pane

| | Before | After |
| --- | ---: | ---: |
| Plain, 2,000 lines, Lua heap + native | 33.2 MiB | 2.8 MiB |
| Styled, 2,000 lines | 33.6 MiB | 3.6 MiB |
| Plain, 50,000 lines | 781 MiB | 6.3 MiB |
| Styled, 50,000 lines | 781 MiB | 11.0 MiB |
| Accented, CJK and emoji text, 50,000 lines | not measured | 7.8 MiB |
| New colour in every cell | not measured | 54.7 MiB, 13,979 lines kept |

About 2.8 MiB of each "after" figure is the terminal without history. History
alone takes 69 KiB per 1,000 plain lines, 156 KiB styled and 3.7 MiB when every
cell has its own colour. RSS grew by 10 MiB (plain) and 19 MiB (styled) at
50,000 lines, from 838 and 1,084 MiB.

## Output

A 182x51 pane fed 2 MiB in 1 KiB writes, three runs, MiB/s:

| | Before | After |
| --- | ---: | ---: |
| Plain | 5.4 to 5.7 | 17.4 to 18.9 |
| Styled | 3.6 to 3.7 | 11.1 to 11.9 |
| Unicode | 1.8 to 1.9 | 4.5 to 5.0 |

With history disabled the same runs give 24.2, 12.2 and 4.9, so history now
costs about a quarter of plain output and nothing measurable otherwise.
`make bench`, `bench-write` and `bench-burst`, two runs each, show no
regression outside noise; `bench-burst` service means fell from 0.18 to 0.65 ms
to 0.06 ms for printable text and from 0.8 to 1.5 ms to 0.19 ms for mixed ANSI.

## Resize, search and reload at 50,000 lines

| | Before | After |
| --- | ---: | ---: |
| Resize, plain, 110 to 100, 60, 110 columns | 29, 150, 82 ms | 1, 20, 10 ms |
| Resize, styled | 32, 160, 80 ms | 1, 20, 23 ms |
| Resize, every line full width | not measured | 59 to 94 ms |
| Resize, new colour in every cell (14,000 lines) | not measured | 112 to 254 ms |
| Literal search, no match | 488 ms | 520 ms |
| Longest search step | 0.5 ms | 0.9 ms |
| Read all text | 80 ms | 70 to 88 ms |
| Palette reload | not measured | 1.3 ms |
| Font-size reload with resize | not measured | 6 to 15 ms |

`make bench-configuration-reload` at 10,000 lines: font resize p95 53.6 to
13.2 ms and peak heap 131 to 8.6 MiB. Reading every row through `get` is slower
(13.6 to 697 ms for 10,000 rows) because each row is checked for changes; the
application reads history in bulk through `peek`.

## Checks

- Random styled output, edits, resizes, reloads, selections and searches give
  the same rows, text, results and snapshots as object rows
  (`tests.test_history`, 60 seeds). A scratch comparison against the old source
  tree passed several hundred further cases, some with an early JIT threshold.
- Unit tests count live chunks through eviction, resize, aborted reload, clear
  and close; all are freed.
- `make test`, `make test-pty`, `make fuzz` and `./script/check` pass.

## Notes

- LuaJIT compiled two numeric `for` loops in the decoder so that the first
  iteration repeated forever. Only the running program showed it, not a reduced
  case. They are `while` loops now; do not turn them back.
- Search has a fixed work limit. A literal search covers 50,000 lines of 110
  characters (22.6 of 33.6 million units) but ends with `work-limit` after
  45,777 lines of 180. The nested-repetition regex in `bench/search.lua` hits
  it before the end of 50,000 lines.
- Copying is still bounded by its own byte limit, so selecting a whole long
  history can report `over-limit`.
- Not checked: a real window, frame timing while scrolling through long
  history, and memory of the running application.
