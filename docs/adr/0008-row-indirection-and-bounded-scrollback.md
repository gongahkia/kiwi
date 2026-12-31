# ADR 0008: row indirection and compact bounded scrollback

Revised 2026-12-31. History was a ring of row objects, which cost about 17 MiB
of Lua heap per 1,000 lines of 110 columns and limited the default to 2,000.

## Decision

The screen is an array of mutable row objects, and scrolling moves row
references. A row leaving the top of the primary screen is encoded into a
compact chunk, and its object becomes the blank row at the bottom.

- A chunk holds up to 256 rows or 64 KiB: an index of line ids and flags, a
  table of distinct styles, and per row its style runs and UTF-8 text. Default
  blanks at the end of a row are not stored. Full chunks are immutable,
  reference-counted `malloc` memory, outside the Lua heap.
- `scrollback-limit` bounds the lines and `scrollback-memory` the bytes. The
  oldest rows go first. Memory is freed on eviction, clear and pane close.
- `peek` returns a decoded row that must not be changed. `get` returns a row
  that may be changed until 128 later rows have been fetched; changes are
  written back beside the chunk.
- Colours that came from the palette keep their slot and resolve when read.
- A fork (configuration reload) shares chunks, so staging copies no history.
- Resizing shares chunks whose rows still fit and rewraps the others from
  their stored form, newest first, skipping rows that would be dropped.
- A row the format cannot represent keeps its object, and a history holding
  one is reflowed cell by cell. Terminal output does not produce such rows.

## Rationale

Real terminal scrolling needs a path whose normal cost is one row, not the
grid. Encoding runs rather than cells made that path faster as well as smaller.
Compression was not adopted: ordinary rows already take 69 to 156 bytes, zlib
would have to be loaded into the terminal core, and every read and resize would
pay for it.

## Consequences

Margins and alternate screens do not add to history. Row identity, command
region ids and image references survive encoding; region eviction is defined by
ADR 0029. Code must not keep a history row beyond the 128-row window and then
change it. Output that restyles every cell takes about 3.7 KiB per row, so the
byte bound keeps about 14,000 such lines.

[Measurements](../evidence/2026-12-31-compact-history.md)
