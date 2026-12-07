# ADR 0012: bounded PTY service turns

## Context

The M1 PTY reader drained until `EAGAIN` before returning to GLFW event polling. A continuously writable child could therefore make one outer-loop turn arbitrarily large, delaying input, terminal-generated responses, and rendering.

## Decision

`Pty:read_available` accepts an optional byte budget. The initial implementation used 4 KiB per service turn. The current controllers default to 16 KiB per window turn via `KIWI_PTY_READ_BUDGET`, serve chunks of at most 4 KiB, and check an 8 ms time target after each chunk. Once the terminal parser has opened a Kitty graphics transfer, that pane may additionally read from the bounded and fairly divided `KIWI_KITTY_TRANSFER_READ_BUDGET` (256 KiB by default) in the same turn and caps its event wait at 1 ms until the transfer closes. This exception is limited to an already-recognized image transfer, so ordinary bulk output retains the 4 KiB fairness bound; incomplete transfer chunks also do not request redundant presentation. The reader preserves ordering and returns the remaining bytes on later polls. The real-PTY burst harness enforces the ordinary budget and checks a 250 ms maximum service-turn and 64 MiB retained-heap limit by default.

## Consequences

Bulk output is spread across more loop turns, favoring responsiveness over maximum single-turn throughput. No background reader, thread, queue, terminal library, or native parser is introduced. The headless harness measures scheduling opportunities rather than presented frames; native GPU presentation remains covered separately by `make smoke`.
