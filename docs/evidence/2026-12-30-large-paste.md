# Large pastes were slow (2026-12-30)

macOS 26.5.2, arm64, uncommitted changes over `02fc8daa`, load average 9 to 13.

`make pty-wake-smoke` failed here: 256 KiB of input took about 4 s and the
check allows 1.5 s. A macOS PTY passes about 1 KiB each way at a time, and
Kiwi wrote one piece per event-loop turn. A program that echoes the paste also
reads no more until its echo is drained, which waited for the same turn.

A turn now alternates writing input and draining output for up to 4 ms while a
program is taking input. A program that has stopped reading is not waited for.

| 256 KiB into a live window | Before | After |
| --- | --- | --- |
| Program reads it | over 4 s (3 runs) | 0.5 to 0.8 s (4 runs) |
| Program echoes it | 3.2 s, and two runs over 4 s | 1.3 to 2.1 s (4 runs) |

Both cases checked the received bytes, and all eight final runs matched. The
floor without Kiwi, in a small C program, is about 50 ms.

One run of an earlier, discarded version of the fix reported shifted input
from the first read. It did not recur in 16 later runs of the two cases, and
the cause was not found; a key pressed in the test window would look the same.

`pty-wake-smoke` had its own copy of the loop, one write per wake-up, so it
missed the fix. It now runs the exchange the app uses, with the same 1.5 s
limit, and takes 0.27 to 0.34 s (6 runs). The live window check passes.
