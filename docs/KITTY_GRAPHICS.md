# Kitty graphics protocol transfer and cache

Kiwi implements direct inline RGB, RGBA, PNG, APNG, and GIF transfers through
Kitty graphics APC-G. Decoded pixels enter a bounded CPU RGBA cache and can be
placed over explicit terminal cells for composition through a WGPU texture cache.

## Framing and accepted subset

The parser recognizes Kitty's `ESC _ G control ; payload ESC \\` APC framing
(and its C1 APC/ST equivalent). Kitty packets allow up to 256 bytes of
controls and 128 KiB of Base64 data per packet. The direct stream accepts
the larger chunks emitted by `icat`. Other APC families retain their own
parser limits.

Controls are ASCII, case-sensitive one-character `key=value` pairs, comma-separated,
with no duplicate or unknown keys. The only accepted actions are:

| Action | Required fields | Effect |
| --- | --- | --- |
| `a=t` | `i`, plus `s` and `v` for raw pixels | Transfer inline image bytes and cache bounded RGBA frames after final validation. |
| `a=q` | the same transfer fields | Validate and decode without caching. Reply `OK` or a bounded error code. |
| `a=T` | `s` and `v` for raw pixels. Optional `i`, `p`, `c`, `r`, `C`, `U`, `X`, `Y`, and `z` | Transfer and display at the cursor after the final chunk. `U=1` defines a virtual placement for a named image. |
| `a=p` | `i`, `p`, `c`, `r`, `C=1` for fixed-cell placement. Optional `x`, `y`, `w`, `h`, and `z` | Place a stored image or a cropped tile in a stationary cell rectangle. `U=1` defines a virtual placement with `i` and optional `p`, `c`, `r`, `C`, and `z`. |
| `a=d` | `d=a`/`d=A`, or `d=i`/`d=I` with `i`. Optional `p` for `d=i`/`d=I` | Clear visible placements, soft-delete placements, or delete image data and placements. |

`m=1` starts or continues one transfer. Continuations can set `m` and `q`
and repeat the transfer action. A first or final chunk can contain only
the header. `q=1` suppresses success replies and `q=2` suppresses all replies.
Named image IDs are non-zero unsigned 32-bit integers. Kiwi assigns anonymous
images a private cache key and sends no acknowledgement for them. Kiwi
accepts direct data with `t=d`, the default. `f=24` takes exactly three RGB
bytes per pixel and expands each pixel with opaque alpha. `f=32`, the default,
takes exactly four RGBA bytes per pixel. `f=100` accepts PNG and also accepts
APNG or GIF as Kiwi extensions. Compressed image dimensions can be inferred
from the media header. An optional `S` declares the decoded transfer byte
count for direct data. With `a=T`, Kiwi uses the source pixel dimensions or
fits the image into the requested cell span while preserving aspect ratio.
It applies `X` and `Y` pixel offsets, clips at the pane edge, and advances to
the last image row by default. `C=1` keeps the cursor stationary. The earlier
`a=p` fixed-cell path retains its explicit geometry and `C=1` requirement.
Its optional source rectangle clips to the source image before sampling.
Zlib compression, filesystem media and shared-memory media remain outside this subset.

## Relative placements

A physical placement created with `a=p` or `a=T` can use `P` and `Q` to
refer to an existing image ID and placement ID. `H` and `V` give signed
cell offsets from its parent's top-left cell. The relative placement keeps
the cursor stationary. Negative offsets and partial clipping preserve
source coordinates. Parents can be physical placements on the same screen
or virtual placements. For a virtual parent Kiwi uses the minimum column
and row of its visible placeholder cells.

Kiwi supports eight links in a chain. Invalid references, cycles, and
over-depth chains return `ENOPARENT`, `ECYCLE`, and `ETOODEEP`.
Descendants follow parent replacement on the same screen and disappear
when that parent is deleted or evicted. A descendant's image data is
released when it has no remaining placements. Primary-screen width
reflow releases fixed placement anchors as before. A virtual placement
can anchor children and has no relative position of its own.

## Unicode placeholders

With `a=T,U=1` or `a=p,U=1`, a named image gets a virtual placement and
keeps the cursor stationary. The WGPU renderer draws visible U+10EEEE
cells using the placement geometry. Indexed or RGB foreground carries the
image ID, an optional third diacritic carries its high byte, and underline
colour can select a placement ID. Row and column diacritics select a tile.
Omitted coordinates use the preceding cell's matching attributes, following
Kitty's inheritance rules. The placeholder cells follow ordinary scrollback,
reflow, overwrite, and terminal redraw. Kiwi groups adjacent image tiles in
each row for rendering. ID-based delete and cache eviction remove the virtual
placement. Erasing the cells hides the image while its virtual placement is
still cached.

The feature probe `a=q,i=31,e=T,U=1` reports `U=1` on the WGPU path. A probe
can be sent while a transfer is in progress. Stock `icat` passthrough works
in tmux. Stock Yazi 26.9.1 selects cropped tiles directly in Kiwi and does
not yet auto-select Unicode placeholders through tmux. An optional Yazi
source patch enables automatic selection after a successful placeholder
capability probe. [Patch and build commands](../integrations/yazi/README.md)

The tmux and Yazi runs were on Linux, before
[ADR 0052](adr/0052-macos-only.md); they have not been repeated on macOS.

## Explicit HTTPS URL helper

Kiwi does not fetch image URLs while parsing terminal output. The optional
`kiwi-image` client is an explicit user action that downloads one HTTPS URL
with `curl`, validates it as a bounded PNG/APNG or GIF, then emits Kiwi's
direct-image APC-G stream. It accepts HTTPS redirects only, uses connection and
total timeouts, limits downloaded image data to 720 KiB, validates the PNG/APNG
IHDR or GIF logical-screen dimensions, and keeps the encoded transfer below
Kiwi's 1 MiB limit. It does not accept `http`, `file`, other non-HTTPS
protocols, WebP, or video.

From a source checkout, run this inside a Kiwi shell:

```sh
./script/kiwi-image https://images.example/kiwi.gif
```

The release artifact installs the same helper as `kiwi-image`.
Use `--file path.png`, `--file path.apng`, or `--file path.gif` for a local
direct-image transfer, `--columns N` and
`--rows N` to set the terminal-cell rectangle, and `--z N` to choose its
composition layer. By default, the helper waits for and consumes the placement
acknowledgement, then starts subsequent output at the first column below the
image rectangle. This keeps the shell prompt and ordinary terminal text out of
the placed image. `--no-cursor-advance` retains the stationary placement used
by composition fixtures.

## Bounds and validation order

The default limits are 256 control bytes and 128 KiB of Base64 per Kitty
packet, 1 MiB encoded PNG, GIF, or APNG data, 6 MiB encoded raw pixel data, 2,048
transfer chunks, one in-flight transfer, 64 image IDs, dimensions from 1 to
8,192 pixels, 16 MiB pixels per canvas, 64 MiB decoded RGBA per static image,
256 retained animation frames, 32 MiB retained composited RGBA bytes per
animation, 64 MiB total CPU cache, and 64 MiB accounted GPU cache. The
animation-byte cap derives from a lower configured CPU cap, so focused tiny-cache
tests remain valid. All limits are constructor options; production uses these
defaults.

Kiwi parses and bounds controls before retaining transfer bytes. It validates
the strict Base64 shape, declared dimensions, pixel count, and RGBA byte count.
Raw transfers require the exact byte length for the declared pixel format.
PNG, APNG, and GIF transfers also validate the detected-media header. Static PNG
uses libpng's simplified in-memory read API. APNG validates chunk bounds, CRCs,
sequence numbers, frame controls, blend/disposal operations, and declared frame
count before reconstructing and compositing each retained frame through libpng.
GIF uses giflib to decode indexed frames, including local/global palettes,
transparency, interlace, disposal, and loop metadata. Malformed or failed
commands clear their in-flight transfer and do not alter terminal cells, cursor,
scrollback, or an existing cached image.

During a raw transfer Kiwi decodes each packet and retains bounded RGBA chunks
plus at most three partial Base64 bytes. PNG, GIF, and APNG Base64 chunks are
concatenated at completion and then decoded. The staged chunks are discarded
after the completed image is stored or the transfer is rejected.
The retained image record owns only static RGBA pixels or bounded composited
animation frames plus metadata; it never retains the source payload.

## Placement lifecycle

`terminal/kitty_placements.lua` stores at most 4,096 fixed-cell placements,
each spanning at most 256 terminal rows, and up to 256 virtual placements.
A fixed-cell placement is uniquely keyed by `{image_id,
placement_id}`; a new command with the same pair replaces its prior cell
anchors. It records the current screen scope, starting column, cell width,
z-index, and the stable line IDs of the covered rows. Viewport descriptors map
those line IDs back to current rows and sort by z-index, image ID, and placement
ID. This keeps placement state independent of pixels and rendering.

Full-screen primary scrolling moves anchors into scrollback with their text.
History navigation maps the same anchors back into the viewport. When a
scrollback row is evicted, a margin scroll discards a row, or a fixed-grid
resize removes a row, that row reference is clipped; the placement is released
only when no row references remain. A primary-screen column resize instead
reflows text and releases every primary placement anchor before rebuilding the
grid: the placement's fixed rectangle cannot be translated safely through text
reflow. The decoded image cache remains available for a later placement. An
alternate-screen or same-column resize clips the cell width or releases an
anchor that no longer intersects the grid. `CSI 2 J` clears visible placement anchors;
other erase commands leave graphics unchanged. Entering a fresh `1049`
alternate screen clears alternate placements, while ordinary primary/alternate
switching keeps each scope separate. A terminal reset clears all placements and
cached image data.

`a=d,d=a` clears visible placement anchors in the active viewport. `d=A`
also frees images that have no remaining placements. `a=d,d=i`
removes every matching placement (or the exact matching `p`) while retaining the
image cache; `d=I` additionally releases the decoded image and creates any
needed renderer GPU-release work. Unknown image placement replies with a
bounded `ENOENT:unknown-image`; invalid selected controls reply with
`EINVAL:<reason>`.

## CPU, GPU, and composition ownership

`terminal/kitty_graphics.lua` owns CPU decoded allocations. The cache uses a
monotonic-use LRU policy, breaking ties by lower image ID, for deterministic
replacement when the image-count or CPU-byte bound would be exceeded. Replacing
an ID releases its prior record before the replacement becomes visible.

The terminal model does not own a WGPU texture or any other native handle. The
renderer obtains a stable `{ id, generation, width, height, frame_bytes,
frame_revision, pixels }` upload descriptor, reserves logical GPU bytes for one
canvas, then creates and owns the texture, view, and bind group through the
renderer resource registry. An animated frame rewrite updates that resident
texture in place; it does not retain a GPU texture per frame. A generation
mismatch, cache eviction, deletion, reset, renderer recreation, or placement
leaving the viewport releases the native objects and logical byte accounting
together. GPU cache eviction uses the same deterministic ordering and returns
release descriptors for the renderer to destroy. This keeps terminal snapshots,
diagnostics, replay, scrollback, and extension resources free of pixels and
native handles.

`terminal.kitty_images` is a typed, plain-data renderer resource. It reports
bounded counts for visible instances, under/over layers, resident textures, and
uploads, plus at most 256 visible fixed-cell placement summaries. A summary contains its
image/placement IDs, cell span, first/last visible row, visible-row count,
z-index, and layer; it contains no pixel pointer or native object. The renderer
uploads one bounded storage-buffer instance per visible anchored row, using that
row's source-row index to sample its vertical slice of the image. It does not
mark terminal cells or text dirty for placement-only changes.

Composition order is fixed:

```text
background -> negative-z images -> selection -> search -> command separators
-> glyphs -> zero/positive-z images -> cursor
```

Thus negative z-index images remain behind text and selection, zero or positive
z-index images can cover glyphs, and the cursor remains visible above both.
Within either image layer, terminal placement order (z-index, image ID,
placement ID) is retained. Animated images schedule their next bounded frame
deadline only while they have a visible placement; GIF/APNG playback pauses
while hidden and does not allocate another texture. Arbitrary transforms,
clipping shapes, source rectangles, image editing, video, and an unbounded
texture cache remain out of scope.

The currently exposed model view/snapshot contains only image IDs, dimensions,
byte totals, generation numbers, cache state, configured limits, and counters.
It excludes Base64, decoded bytes, pixel pointers, source paths, shared-memory
names, file descriptors, and native GPU handles.

## Failures, responses, and fixture coverage

Failures record a fixed bounded reason such as `encoded-limit`,
`invalid-base64`, `raw-pixel-length`, `png-header`, `png-dimensions`, `png-decode`, `gif-decode`,
`apng-frame-control`, `animation-frame-limit`, `animation-byte-limit`, or
`cpu-cache-limit`. They are surfaced in the graphics cache counters and F4
diagnostics without logging protocol data. The cache-only `a=t` action is
silent. A valid `a=q` responds `ESC _ Gi=<id>;OK ESC \\` when enabled by `q`.
A named `a=T` responds after validation and placement. A failed query with
recognized controls and a valid image ID returns the same framing with a
bounded `ERR:<reason>` code. The standard 1×1 direct RGB probe can be followed
by a device-attributes query and receives its graphics reply first.

`src/tests/fixtures/vt/kitty_graphics.lua`,
`src/tests/fixtures/vt/kitty_graphics_actions.lua`, and
`src/tests/fixtures/vt/kitty_graphics_composition.lua` use one reviewable 1×1
PNG Base64 literal. Together they cover transfer, query, placement, visible
negative/positive z composition input, clear, soft delete, and hard delete.
`src/tests/fixtures/replay/kitty-placement.jsonl` verifies replay. Focused tests
cover complete and chunked transfers, every parser split boundary, malformed and
over-limit input, static PNG diagnostics, GIF/APNG frame decoding and playback,
GIF background disposal, animation frame/byte limits, frame-texture rewrites,
deterministic CPU/GPU accounting eviction, placement replacement/z-order,
viewport/history movement, alternate screen/reset/clear/delete behavior, resize
clipping, image-pass ordering, per-row source slicing, offscreen texture release,
and cleanup.

Run `make kitty-graphics-smoke` in a graphical session for the static PNG
composition client, or `make kitty-animation-smoke` for the self-contained
GIF/APNG playback client. On an adapter with timestamp-query support both report their
Kitty image pass samples; then run `make conformance-evidence` to record/replay
the static stream alongside the other native conformance probes. The
[real-client runs](evidence/2026-12-07-kitty-graphics-clients.md) cover
stock `kitten icat` and Chafa. They were made on Linux, before
[ADR 0052](adr/0052-macos-only.md).

`make kitty-framebuffer-smoke` is the stronger visual complement: it enables
an opt-in, 32 MiB-bounded GPU surface readback queue, then asserts pixels from
the composed framebuffer. Its PNG fixture must contain a large red image
region; its separate GIF and APNG fixtures must each expose red and blue frames
with distinct framebuffer hashes. This validates decoding, texture upload,
placement, composition order, presentation-target copying, and animation at a
pixel-observable boundary. It does not claim colour-managed screenshot parity
or arbitrary third-party image compatibility.

## Sources

- [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/)
- [Kitty minimal chunked example](https://sw.kovidgoyal.net/kitty/graphics-protocol/#a-minimal-example)
- [giflib](https://sourceforge.net/projects/giflib/)
- [libpng simplified API](https://www.libpng.org/pub/png/libpng-manual.html)
