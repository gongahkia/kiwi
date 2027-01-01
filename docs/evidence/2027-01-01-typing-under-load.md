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
with a test of their alignment. The Intel runner has not confirmed this yet.

Ruled out on the way: the 1,163 unit tests pass with AddressSanitizer on Kiwi's
native code and on LuaJIT, with the compiler on and off.

## Leads

- LuaJIT drops all compiled code after 1,000 traces, which happens once in the
  app's first burst of output. `maxtrace=8000` avoids it. Whether that is
  faster was not clear: the Mac was busy.
- `retained_heap_measures_live_roots_and_discards_temporary_garbage` failed once
  in a full run. It then passed 90 repeats of the suites up to it, growing 1144 to
  1147 KiB where it needs 512. It now prints its numbers.
