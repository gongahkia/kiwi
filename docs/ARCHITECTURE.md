# Kiwi M2 architecture

Kiwi retains M0's renderer-first boundary while replacing the normal synthetic producer with a real terminal kernel and native text path. The synthetic model and renderer benchmark remain available through `make demo` and `make bench`; M2 native-text measurements are separate under `make bench-text`.

## Live pipeline

```text
GLFW keyboard / text callbacks
             |
             v
      input/keyboard.lua
             |
             v
PTY master <---------------- terminal responses (DSR/DA)
  nonblocking, 4 KiB/tick read budget        ^
             |                              |
             v                              |
  terminal/parser.lua -- actions/direct print --> terminal/state.lua
        streaming UTF-8                  |
                       Unicode 17 EGC/width +-- screen rows: cluster anchors/continuations
                                      +-- modes/cursor/attributes
                                      +-- bounded scrollback
                                      +-- title/responses/diagnostics
                                             |
                                             v
                         logical damage + text-damage invalidation
                                             |
                                             v
text/layout.lua -> HarfBuzz glyph IDs -> bounded alpha atlas
                                             |
                                             v
workspace layout -> one shared frame compositor -> pane viewport/scissor -> renderer: background -> negative-z images -> selection -> search -> shaped glyph + hyperlink underline -> zero/positive-z images -> cursor -> wgpu-native -> Vulkan (Linux) / Metal (macOS)
```

The parser recognizes syntax only. Callback mode emits semantic print, execute, ESC, CSI, OSC, and ignored-string action tables; it remains the conformance and syntax-test boundary. The production state sink receives print codepoints directly while all non-print semantics remain actions, avoiding one transient action table per glyph without allowing the renderer to depend on parser state. `terminal/state.lua` is the only component that mutates screen cells or decides sequence semantics. The renderer consumes the same renderer-facing interface as M0: `columns`, `rows`, `cells`, `cursor`, `damage`, `position`, and `mark_all_dirty`.

`session/terminal.lua` is an internal application module. It owns incremental
parser writes, terminal state, queued responses, and host effects. It does not
import PTY, window, GPU, font, clipboard, or network implementations. The app
consumes its state through the existing renderer and input boundaries. There
is no standalone terminal SDK, public Lua facade, or C terminal ABI.

## PTY and process boundary

`process/pty.lua` owns a `forkpty` child lifecycle. It validates argv/environment values, establishes the initial winsize, uses a nonblocking PTY master, reads output through a cooperative service capped by `KIWI_PTY_READ_BUDGET` (16 KiB per window turn by default, in chunks no larger than 4 KiB), queues partial writes, observes exit with `waitpid(WNOHANG)`, and performs bounded HUP → TERM → KILL shutdown/reap on window close. The budget leaves event polling, terminal responses, and presentation opportunities between a busy child's chunks; no bytes are discarded. A terminal with an already-open Kitty graphics transfer receives an additional bounded, fairly divided `KIWI_KITTY_TRANSFER_READ_BUDGET` (256 KiB by default) and a 1 ms poll cap until the transfer closes, so a complete image becomes eligible for decode and presentation without making ordinary bulk output monopolize the loop. It builds a child-only environment vector before the fork and calls the native `kiwi_execvpe` bridge: Linux delegates to `execvpe`, while macOS searches the child-only `PATH` and calls `execve`. The live child receives `TERM=xterm-kiwi`, the source or installed `TERMINFO`, and `COLORTERM=truecolor`, matching Kiwi's 256-colour/direct-RGB terminfo contract. The default command is an absolute `$SHELL` or `/bin/sh`; `-- command args...` bypasses shell selection.

The WGPU host sets both cell and text-area pixel dimensions in the PTY
winsize at launch and when the pane grid or font metrics change. A client
can obtain the same geometry through `TIOCGWINSZ` and the terminal's text-area
size report.

`process/shell_integration.lua` recognizes only that initial default command's
`bash`, `zsh`, `fish`, or `nu` basename. In the default `auto` mode it stages the
corresponding versioned integration without writing user configuration: Bash
sources the normal `.bashrc` before its hook, Zsh restores the user's
`ZDOTDIR` before `.zshrc`, fish runs its init command after normal config, and
Nushell sources the asset through its `--execute` interactive-startup option.
`shell-integration = none`, an explicit command, a shell transition, an
unsupported basename, or missing resources leaves injection off. The separate
`kiwi-ssh` launcher transfers only the compiled terminfo entry to a remote
per-user cache, and never becomes a parser or PTY dependency.

LuaJIT owns the application lifecycle policy and terminal logic. The app's
small C bridge wraps ABI-sensitive `TIOCSWINSZ` and nonblocking-fd operations,
alongside the GLFW/wgpu surface bridge; it contains no parser or terminal
state.

`session/workspace.lua` is host-neutral topology state: a bounded ordered tab
set whose active tab is a binary vertical/horizontal split tree of pane IDs. A
pane owns one terminal/PTY session, never a native surface. The live app maps
the active tree into a whole-window cell grid, resizes each visible terminal
and its child PTY to that pane rectangle, and keeps inactive-tab PTYs serviced
without rendering them. `renderer/compositor.lua` acquires the WGPU surface
once, creates one command encoder, and asks each visible pane renderer to
encode into its exact viewport and scissor rectangle. The first pane clears the
shared target; all following pane background passes load the existing target,
so panes cannot erase one another. Pointer presses hit-test this same cell
layout before selecting a pane and translating coordinates to its local grid.

`app/product_action_dispatcher.lua` owns the application-level product action
contract. Cocoa and GTK menus, the searchable palette, Cocoa's bounded
Apple-event actions, and the bounded local
keybinding trie dispatch the same named intent through a host-neutral context
for workspace mutation, window/session ownership, configuration reload, and
the text-configuration opener. It returns both whether an action was handled
and whether it changed persisted workspace topology, so a host cannot mark
layout state dirty merely because it displayed a palette or opened Settings.
The dispatcher imports no terminal, renderer, or native-window implementation.
The macOS adapter exposes fixed window/layout/configuration actions. Linux
workspace control uses the same dispatcher for opening windows and tabs,
splitting, and closing panes. The live controller exposes read-only workspace
data and explicit pane focus and title operations to the control adapter.

On GTK/WGPU the session picker uses the native searchable palette for host and
session selection. One bounded discovery PTY per window participates in the
readiness loop, with a deadline and an output cap. Discovery sends a fixed
listing command to the selected local or SSH host. The picker rechecks the
server and session IDs before opening a tab. The child attaches to that session
only, so a disappeared session cannot turn into a new shell with the same name.

An explicitly named Linux instance owns a local Unix sequenced-packet socket
in the user's private runtime directory. The client and server verify the
peer's user ID. GLib wakes the application for socket activity and queues
bounded requests. The window manager executes those requests between event
dispatch and window-controller execution. Each request and reply is one
versioned JSON packet. A 256-event history carries pane closure and paired
shell command completion metadata. Lua clients run in their own process and
poll for events by cursor.

## Parser and state

Kitty APC-G reaches a bounded terminal transfer model for direct inline PNG,
APNG, and GIF data and a separate line-ID placement model. The transfer model validates and decodes
into a CPU cache, while the placement model follows scoped terminal rows through
scrollback, alternate screens, resize, clear, and deletion. The renderer gets
only stable upload and viewport-placement descriptors and native GPU handles
remain renderer-owned. It uploads only visible image IDs, releases textures when
their last viewport placement disappears, and preserves the documented negative
and non-negative z-index composition layers without marking terminal cells
dirty. The exact subset,
limits, failure codes, and ownership boundary are in
[KITTY_GRAPHICS.md](KITTY_GRAPHICS.md) and
[ADR 0033](adr/0033-kitty-graphics-parser-state-foundation.md).

`terminal/parser.lua` is incremental over arbitrary byte chunks. It bounds CSI parameters/intermediates and control-string payloads, accepts OSC BEL/ST termination, emits a separate action for bounded APC-G and the documented DECRQSS DCS subset while discarding other DCS/APC/PM/SOS payloads until ST, and uses the streaming decoder in `terminal/utf8.lua`. Invalid or truncated UTF-8 emits U+FFFD deterministically. The parser's outputs are intentionally plain action tables to keep syntax testing independent from semantic state testing.

`terminal/state.lua` holds primary and alternate `Screen` values. A screen is an array of stable-ID row objects; full-width scrolling moves row references and replaces only entering rows, while VT420 DECLRMM/DECSLRM scrolling copies only the selected cell rectangle. Full-screen primary upward scrolling offers ejected rows to a fixed-size ring scrollback. Alternate-screen scrolling never enters primary history. A width-only primary resize uses the full stable-ID reflow map except when it can prove every retained primary row is unwrapped and already fits, no selection/shell/command/kitty-placement position requires remapping, and the cursor has no pending wrap; that identity case resizes rows directly while materializing growth cells in scrollback. Any row-count change uses full reflow so rows move between the viewport and scrollback correctly. State owns cursor/margins/autowrap/xterm reverse-wrap/origin/insert/application-cursor/bracketed-paste/cursor-style/synchronized-output/mouse tracking and encoding/focus modes, SGR attributes, saved cursor, tab stops, title, configured palette defaults plus bounded runtime overrides from OSC 4/10/11/12 and the transactional numeric-palette/foreground/background/cursor subset of Kitty OSC 21, bounded OSC 22 CSS pointer-name state, terminal responses, bounded OSC 8 hyperlink identity, bounded OSC 7/133 shell metadata, bounded derived command-region records, and bounded grapheme-aware selection endpoints. Link cells retain only an internal ID; URI targets stay in bounded terminal state. Shell records retain scope, stable row ID, cursor column, current-directory ID, optional exit status, and a logical event timestamp; directory URI text remains outside snapshots, diagnostics, and renderer resources. Command regions retain opaque identity, role positions, state, and recovery/interruption facts; each row carries at most eight opaque IDs that move with scrollback but never pin retention. Region coverage becomes retained/partial/evicted/truncated rather than leaving a dangling row reference, and no region reaches renderer ABI v1. `selection_view()` returns detached normalized gap endpoints for later rendering and clipboard consumers; its row IDs survive ordinary scrollback movement but clear when retention drops a selected row.

```text
normal scroll inside full primary screen
  row references shift upward
  -> ejected row enters bounded scrollback ring
  -> one new blank row is allocated
  -> damage marks the affected rectangle
```

Ordinary PTY output is serviced cooperatively before rendering. A window shares
one byte allowance (16 KiB by default) across its panes, using chunks of at most
4 KiB and checking an 8 ms elapsed-time target after each parse. The next deferred
PTY retains priority across pane reordering; a closed PTY does not leave a stale
array cursor. Input flushes precede output parsing, and deferred output requests
an immediate next event-loop turn. The time target cannot preempt a single parser
chunk. GTK GL pages use the same service within their existing per-page lifecycle.
Kitty image transfers retain their separate bounded fast path.

Retained history cells use dense array storage behind named field access. Active
screen cells remain ordinary tables to avoid adding metamethod overhead to each
parser mutation. `terminal/cell.lua` owns packing, expansion and copying; code
must not use `pairs` or `rawget` to inspect a history cell's named fields. Reflow
keeps independent compact copies of history cells while rewrapping, expands
only the rows selected for the new visible screen, and packs any remaining
ordinary cells in retained history.
Configuration transactions preserve the representation and copy mutable cells
while sharing immutable codepoint arrays. Snapshot/replay formats remain named
records independent of this internal storage.

This supersedes the M0 synthetic scrolling object's per-cell reconstruction without changing the M0 benchmark, which deliberately continues measuring its old synthetic workload.

## Resize and presentation

On framebuffer resize, the live app calculates `floor(drawable pixels / font cell pixels)`, rejects zero-sized drawables, then maps the active workspace tree into that whole-window grid. Before rendering it also compares the actual drawable dimensions with the configured surface, because AppKit tab changes can resize a Cocoa window without delivering a GLFW resize callback. For each visible pane it applies its rectangle's dimensions in this order:

```text
terminal state resize -> PTY TIOCSWINSZ -> pane renderer buffer recreation -> one shared-frame present
```

Resizing preserves the selected screen's overlapping cells, resets margins to the full new screen, marks all logical cells dirty, and updates the child foreground process group through the kernel's normal winsize mechanism. The renderer is recreated because its storage-buffer capacity equals grid capacity.

The app also polls GLFW content scale. A scale transition recreates the primary face, HarfBuzz/FreeType resources, glyph cache, layout, renderer, and cell dimensions before the next frame. This prevents glyph bitmaps from one physical scale being reused at another; terminal cell width still comes from the configured primary font rather than fallback fonts. Renderer construction also creates a `kiwi.text.backend` adapter: normal startup selects the established `atlas` adapter, while the explicit `KIWI_TEXT_LAB=1` laboratory route may request a candidate that reports a deterministic atlas fallback without changing terminal semantics or exposing native handles.

DEC synchronized output leaves terminal mutation and renderer invalidation
intact but defers presentation while `?2026h` is active. `?2026l` presents the
latest bounded model; the terminal does not retain a second output queue or
frame history for this feature. A visible blinking DECSCUSR cursor schedules a
single 0.5-second cursor redraw deadline after a successful present; steady,
hidden, and synchronized-output cursors do not schedule one.

The live loop waits at most 50 ms while visible so the same thread can poll the
nonblocking PTY and GLFW events; this is a bounded responsiveness tradeoff, not
an energy measurement. Terminal, input, resize, local interaction, and
configuration changes coalesce into one invalidation. A GLFW iconify callback
marks the window minimized: pending work remains intact, but the renderer does
not acquire/present a surface and the loop's maximum wait becomes 250 ms. A
restore marks the surface resized and renders the latest state. GLFW has no
portable compositor-occlusion callback, so Kiwi records iconification but marks
occlusion unavailable. Extension animation requests use the existing bounded
deadline scheduler and are neither run nor caught up while minimized.

## Input, output, and responses

GLFW codepoints are UTF-8 encoded for the active pane's PTY unless `input/search.lua` owns an active `Ctrl+Shift+F` title-bar query. `Enter` submits it, `Escape` clears it, and `Ctrl+Shift+G/R` moves the bounded exact-match set forward/backward; all four actions remain local under Kitty keyboard disambiguation. `Ctrl+Shift+T` creates a tab, `Ctrl+Tab` switches tabs, `Ctrl+Shift+Enter` and `Ctrl+Shift+J` create vertical and horizontal splits, and `Ctrl+Shift+W` closes the active pane or its final-pane tab. These workspace bindings are disabled when Kitty keyboard mode owns application-reserved input. `Ctrl+Shift+C/V` are likewise reserved explicit local copy/paste actions; the former reconstructs the visible normalized selection and the latter validates the GLFW clipboard before enqueuing exact or bracketed input. `Ctrl+Shift+O` and `Ctrl+primary-click` are explicit local OSC 8 actions, which revalidate the cursor/pointer target then pass allowed URI schemes as one argv element to detached `xdg-open`; they never send terminal input. `Ctrl+Alt+P/C/O` and Shift-forward variants navigate resolved prompt/command/output positions through primary history only; they remain local and report gated/no-target states when search editing, Kitty keyboard mode, alternate screen, or retention prevents a move. Other physical keys encode CR, DEL, TAB, ESC, Ctrl-letter controls, normal/application arrows, navigation keys, and Alt-letter escape prefixes. Pointer callbacks hit-test the active workspace rectangle, then map GLFW logical coordinates through current content scale and that pane's local cell dimensions. With application mouse tracking enabled, `input/mouse.lua` retains only supported button/cell state and emits bounded reports for the child; SGR-Pixels derives 1-origin physical coordinates from the same pane-local point and clamps them to the pane's clipped physical viewport, while GLFW horizontal scroll becomes xterm wheel button 6/7. With no application mouse tracking, `input/scrollback_wheel.lua` maps primary-screen vertical deltas to bounded local history moves and xterm alternate-scroll sends a bounded normal Up/Down control only on the alternate screen. The wheel policy keeps a per-session fractional remainder, resets it on a mode or direction change, and activates an inactive custom-workspace pane before it can scroll. Otherwise `input/selection_pointer.lua` owns primary-button drag, double-click word, and triple-click row gestures, passing grapheme-safe gaps to terminal state and requesting a selection-only redraw when that range changes. `renderer/selection.lua` and `renderer/search.lua` map their ranges into the current viewport; their alpha passes sit between background and glyph rendering, while `renderer/hyperlink.lua` publishes only a bounded visible-cell count and underline color for the glyph pass. Scroll and focus callbacks continue through the mouse boundary. `Shift+PageUp/Down` is terminal-local history navigation unless the negotiated keyboard mode owns that key. Parser output feeds terminal state; pending DSR/DA and keyboard-query response bytes are queued back to the PTY in the same nonblocking write path.

`input/composition.lua` promotes the bounded preedit/commit/done state machine
into both host adapters. On the default GLFW Cocoa route, an
`NSTextInputClient` overlay remains the first responder over GLFW's Cocoa view,
forwards non-text keys back to GLFW, routes commits through the existing PTY
input boundary, and keeps preedit transient: it is shaped and underlined by
`text/layout.lua` without changing terminal cells, replay, clipboard, or
diagnostics. The active pane's logical cursor is converted to a Cocoa screen
rectangle for AppKit's candidate window. The separate GTK4 host attaches a
`GtkIMMulticontext` to its terminal widget and supplies the equivalent bounded
preedit/commit, focus-reset, and cursor-rectangle boundary. The default GLFW
Linux route still has no Wayland text-input lifecycle. See
[ADR 0025](adr/0025-wayland-ime-and-window-stack.md) for that GLFW-specific
limitation and [NATIVE_HOSTS.md](NATIVE_HOSTS.md) for the host matrix.

## Unicode grid, shaping, and glyph fallback

The parser remains syntax-only and the state remains the sole mutator, but state now stores one Unicode 17 UAX #29 extended grapheme cluster at an anchor cell plus a continuation for every two-column footprint. It retains raw code points and applies a versioned terminal-width policy independently of font metrics. Incoming chunks are not normalized; combining/ZWJ extensions join the prior adjacent cluster when valid. All destructive grid operations normalize anchors and continuations.

`terminal/state.lua` maintains separate logical and text-damage streams. Cursor movement and cursor visibility can invalidate logical cell/cursor presentation without reshaping text; content mutation, scroll, reset, resize, history movement, and screen changes invalidate text rows. `text/layout.lua` consumes text damage once per update, builds same-face runs, shapes with HarfBuzz monotone grapheme clusters and explicit LTR direction, then maps glyphs back to terminal columns. Fontconfig resolves primary/fallback faces; FreeType rasterizes resulting glyph IDs. Font face, fallback, glyph, and atlas resources have fixed bounds and failures render `?` or omit a glyph safely. The alpha atlas is one 1024×1024 grayscale page; M2 does not claim color-emoji or bidi rendering.

`accessibility/model.lua` is a detached terminal-semantic observer. It exports
a bounded current viewport, stable line-ID and cell-gap caret/selection ranges,
and ordered change events without pixel scraping, native handles, shell
metadata, or full-scrollback materialization. Linux `native/accessibility.c`
uses that contract to export one AT-SPI Application root and one Text terminal
child for the active pane through the dedicated accessibility bus.
`native/accessibility_macos.m` instead attaches one bounded read-only
NSAccessibility text area to GLFW's Cocoa content view, translating scalar
offsets into NSString UTF-16 ranges for caret and selection. Both leave terminal
state platform neutral. The Linux bridge is protocol-tested and the macOS
adapter has a real-Cocoa contract smoke; neither adapter has an end-to-end
screen-reader result. Windows still needs an adapter.

The native bridge shares WGPU and POSIX PTY operations, then chooses a platform
surface and backend at the boundary: GLFW Wayland/X11 with Vulkan on Linux, or
GLFW Cocoa's `NSView` with a main-thread `CAMetalLayer` and Metal on macOS. A
Windows route needs a separate HWND DX12 surface implementation and a
ConPTY-backed process-session adapter rather than conditionally compiling those
APIs into terminal state. The scoped seam and unverified native test matrix are
in [ADR 0038](adr/0038-windows-native-feasibility.md). macOS implementation
evidence and remaining gaps are in [ADR 0039](adr/0039-macos-native-feasibility.md).

The legacy `KiwiGlyphInstance` remains a 40-byte cell/background record for M0/M1.5 code. M2 adds a separate 48-byte `KiwiTextGlyphInstance` for glyph geometry/UVs/color/glyph ID/cluster column. GPU bindings keep background cells, shaped glyphs, alpha atlas texture, sampler, and frame data distinct. Selection and the current search result use fixed-size viewport-relative ranges in the frame uniform; neither allocates text or a per-cell buffer. `terminal.search` also exposes all bounded visible match descriptors as plain data for semantic consumers, without query text. `terminal.hyperlinks` exposes only active state, RGBA underline color, and bounded visible-cell count: never targets, IDs, text, or native opener state. `terminal.scrollbar` is a similarly plain primary-screen history descriptor: active state, normalized thumb geometry, viewport/history counts, and RGBA presentation colour only. It contains no retained rows, terminal text, host handles, or input state. All of these passes remain semantic presentation, rather than part of a terminal bitmap.

`native/kiwi_render_model.h` and `renderer/render_model.lua` define the v2
byte layout for those packed records. WGPU and the experimental GTK
`GtkGLArea` consumer use the same layout. The header is internal and versioned
for coordinated source changes; it does not guarantee binary compatibility.

M3's versioned semantic pass/resource ABI is recorded in [ADR 0016](adr/0016-semantic-render-pass-resource-abi.md). The built-in order is background, optional images, selection, search, optional command regions, glyphs, optional images, cursor, then the alpha-blended scrollbar overlay. The overlay reads only `terminal.scrollbar`, `frame.viewport`, and `frame.timing`; it does not expose native WGPU handles to Lua passes.

The initial trusted-local registration surface is [Renderer pass API v1](RENDERER_API.md). It validates declaration version, semantic resources, and lifecycle callbacks before pass activation, gives callbacks only cloned resource descriptors, and reuses the deterministic pass graph for initialization, encoding, resize, and shutdown.

`terminal.command_regions` is a read-only renderer resource derived from the
active viewport. It contains at most 32 `{ row, column, role }` boundaries and
omits IDs, text, CWD data, status, timestamps, and offscreen history. A visible
descriptor change requests a distinct `command_regions` invalidation.
`KIWI_COMMAND_REGIONS=1` adds the built-in alpha-blended separator pass between
search and glyphs; extensions can observe the descriptor but API v1 cannot
draw with it.

Optional extensions are local-module configuration only: `KIWI_RENDER_EXTENSIONS` names trusted modules, while `--no-extensions` bypasses discovery before loading any module. Kiwi preflights each registration in isolation, retains bounded structured diagnostics, and disables a failing optional pass for the active renderer lifetime; it does not treat this as a sandbox for untrusted Lua or native code.

`renderer/samples/damage_observer.lua` is the maintained API-v1 reference
module. It observes only semantic damage/timing descriptors and requests one
coalesced follow-up deadline after damage; it has no overlay because v1 does
not expose command encoders, shaders, or extension-owned GPU allocation.

API v1 enforces a bounded optional-pass count and a maximum extension animation rate before graph activation or redraw scheduling. It exposes no extension-owned GPU allocation or shader capability, so those limits are explicit zero-capability states; the pinned native binding also has no GPU-memory budget query. Future allocation, shader, or memory-budget support must be versioned rather than bypassing this boundary.

Passes may additionally declare opt-in advisory CPU, GPU-tick, allocation, and
cadence budgets. The renderer retains only each declaration's bounded rolling
window and structured warnings. GPU data remains delayed/optional, allocation
accounting is unavailable for API v1 extensions, and no warning changes the
pass lifecycle or terminal output.

## Replay and diagnostics

Recording happens between PTY/input and parser/state: versioned JSONL records resize events and base64 byte events. Headless replay applies only the deterministic resize/output stream to a new state and emits canonical JSON snapshots. OSC 7/133 data, command-region lifecycle, and bounded row references are derived again from that output with monotonic logical timestamps; snapshots retain only opaque shell/region IDs and positions, not directory URI data. Snapshot `v: 1` is observation-only and has no decoder; replay JSONL v1 remains the version-checked restore boundary. Replay has no PTY, GPU, or wall-clock dependency.

F4 diagnostics remain rate-limited to one report per second and combine M0 upload/frame data with PTY byte counters, the most recent PTY read byte/count, parser counters, terminal mutations, scrollback, active screen, grid size, child state, and unknown CSI/ESC/OSC counts. M2 adds Unicode version, font/fallback selection, EGC bound count, shaping invalidation/cache metrics, glyph-buffer uploads/drops, and alpha-atlas cache metrics. Unsupported sequence samples are bounded and structured; OSC payloads are never printed. `--inspect` explains the cursor cell's original code points, anchor, width, fallback choice, and resolved face.

## References and intentional boundary

M1 behavior follows the current [XTerm Control Sequences](https://invisible-island.net/xterm/ctlseqs/ctlseqs.html), [ECMA-48](https://ecma-international.org/publications-and-standards/standards/ecma-48/), [ncurses terminfo](https://invisible-island.net/ncurses/man/terminfo.5.html), and Linux [`TIOCSWINSZ`](https://www.man7.org/linux/man-pages/man2/TIOCSWINSZ.2const.html) documentation. Kiwi deliberately implements only the matrix in [CONFORMANCE.md](CONFORMANCE.md), not complete xterm behavior.
