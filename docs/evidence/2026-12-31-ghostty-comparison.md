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

## Next

Processing cost per line, the frame-long wait before a query is answered, and
memory. `make bench-burst` had not shown the problem because it feeds the
parser directly.
