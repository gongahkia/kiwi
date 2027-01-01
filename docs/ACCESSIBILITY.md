# Accessibility semantic model

`kiwi.accessibility.model` is the platform-neutral terminal-semantic layer for
accessibility adapters. A native NSAccessibility element is built on top of
that model. Kiwi does not yet make an end-to-end
screen-reader compatibility claim.

## Contract

```lua
local Accessibility = require("kiwi.accessibility.model")
local model = Accessibility.new({ max_rows = 256, max_bytes = 65536 })
local snapshot, events = model:poll(terminal_state)
```

`snapshot.version` is `1`. It contains detached plain-data descriptors:

| Field | Content | Boundaries |
| --- | --- | --- |
| `viewport` | active scope, history offset, grid dimensions, exported slice, omitted row count, first/last stable line IDs | at most `max_rows` visible physical rows; no scrollback traversal/materialization |
| `text.rows` | stable line ID, viewport row, full cell-gap range, glyph text, soft-wrap flag, truncation flag | at most `max_bytes` of anchor glyph text; continuation cells are skipped |
| `caret` | scope, stable line ID, cell-gap column, viewport row, visibility | one current cursor only |
| `selection` | active/empty/visible flags, scope, stable start/finish line-ID cell gaps | no reconstructed selection text |

`model:range_at(state, row, column)` converts a visible cell to one
grapheme-safe range. A wide-cell continuation snaps to its anchor and returns
the complete two-cell range; combining code points remain in their anchor
glyph. This keeps the adapter contract aligned with terminal width rather than
with font advances or rendered pixels.

`model:poll(state)` returns the current snapshot and no more than five events,
in this deterministic order: `resize`, `viewport`, `output`, `caret`, then
`selection`. The first call returns one `initial` event. Events contain only
the changed detached descriptor; output contains no text payload because an
adapter reads the bounded snapshot itself. A platform bridge decides how to map
these events to native accessibility notifications and retains no terminal
ownership.

The model never exports parser input, PTY bytes, command-region data, shell
metadata, OSC payloads, hyperlink targets, font/WGPU handles, renderer data,
or unbounded scrollback. It has no native allocation or cleanup responsibility.
Its only retained state is the previous bounded snapshot used for change
comparison.

## Semantic-model procedure

1. Create one model per terminal window and publish its initial snapshot after
   the native accessibility object exists.
2. Poll after terminal output/input processing and after resize, selection, or
   history viewport changes. Translate its events on the platform's required
   UI thread.
3. On accessibility text/range queries, read a fresh snapshot or
   `range_at`; do not reconstruct ranges from glyph pixels or cache text past
   the next poll.
4. Destroy the model with the native window/accessibility object. There are no
   native handles to release.

An adapter must preserve the bounds, keep shell/region data private by default,
and document its platform-specific selection and caret mapping. The semantic
model's unit tests cover Unicode anchors, wide cells, combining text,
selection, resize, history viewports, and bounded scrollback export; they are
not a screen-reader test.

## Native macOS boundary

`native/accessibility_macos.m` acquires GLFW's Cocoa content view on the main
thread and attaches one bounded read-only `NSAccessibilityTextArea` element for
the active Kiwi pane. The element uses the safe terminal title as its label and
the current bounded viewport text as its value. It maps the platform-neutral
Unicode-scalar caret/selection offsets into NSString's UTF-16 offset space,
exposes visible, selected, and insertion ranges, and emits value, selected-text,
and focus notifications when those properties change. Unchanged projections do
not repeat those notifications. It is removed again when Kiwi destroys
the window. The adapter does not expose editable terminal text, styled
attributes, geometry for individual terminal cells, or multiple panes as
separate accessibility elements. Substring and plain attributed-string queries
use checked UTF-16 ranges; requests that split surrogate pairs are rejected.
Line queries use physical viewport LF separators and include the terminating LF
when present. Character-range queries return AppKit composed-character ranges,
including combining sequences and supplementary characters. End-of-text is an
empty range; invalid indices return no range. The native boundary also verifies
that the supplied Unicode-scalar count matches the entire UTF-8 projection.

`make cocoa-smoke` creates this adapter and checks its text-area role,
identifier, label, UTF-8 value, visible/selected ranges, focus state, and
teardown restoration on a real Cocoa view. `make voiceover-validation` runs
that adapter contract explicitly. `make test-cocoa-accessibility`, also part of
`make check`, tests the production text element and update function without a
visible window or accessibility permission. It covers Unicode ranges, malformed
offsets and counts, bounds, empty text, and change-only notification scheduling.
`make accessibility-smoke` runs the
deterministic semantic checks and reports this macOS boundary.

`make cocoa-accessibility-smoke` opens one foreground Kiwi window with a controlled
raw PTY child and queries it from a separate AX client. It verifies UTF-16 counts,
emoji/combining substrings and composed ranges, plain attributed text, physical
line ranges, visible and caret ranges, read-only state preservation under mutation requests, quiet
notifications across unchanged PTY turns, and new text/caret notifications after
actual child output. The child uses raw mode so desktop typing cannot echo into
the expected text. The fixture requests that its owned window join the active
Space; it does not change desktop preferences or read other applications.

The client requires existing macOS accessibility permission. The script checks
permission before opening a window, fails explicitly if it is unavailable, and
never changes settings or starts VoiceOver. It retains JSON diagnostics
and logs beneath `bench/results/cocoa-accessibility*`, stops its child and verifies
application exit and reaping. The native text-contract tests run in `make check`
and macOS CI; this external smoke needs a permitted graphical session and is not
a required hosted-CI step. External AX protocol checks do not establish spoken
output or real VoiceOver navigation. Focus, selection, resize and pane-change
usability still need a VoiceOver session.

On the tested AppKit version, a write to a non-settable AX text attribute can
return transport success while leaving text and selection unchanged. The fixture
records the result and verifies state preservation instead of treating the
transport return code as proof of editability.

## Panels

The panels Kiwi draws itself (inbox, notes, compare, palette, stats, Settings, sheets, notch,
timeline, rewind, find bar, overview and Peek) follow a few rules:

- `kiwiName` names a control. AppKit hands a control's cell to VoiceOver, so a label set only on
  the view can be lost. `kiwiDecoration` marks what sight alone needs.
- A control that Tab cannot reach says in its help which key to press.
- `kiwiSay` announces what changed without the user having gone there; `kiwiSaySoon` waits until it
  stops changing. A list that is one view tells VoiceOver where the keyboard went with `kiwiMoved`.
- Colors and motion ask `KiwiDisplay` (`native/display.swift`). A view that keeps colors in layers
  has `kiwiRestyle`, which runs when a setting changes.

`make test-panels` walks the tree of each panel without a window and fails on what breaks the
rules. It cannot tell whether the words make sense when spoken, nor how VoiceOver moves in a real
window.

## M9 smoke evidence

`make accessibility-smoke` runs the deterministic semantic tests and reports the
adapter's boundary. It does not open a window.

A manual VoiceOver session must still check spoken output changes, navigation,
focus transitions and selection reporting before Kiwi can claim screen-reader
compatibility.

## References

The macOS text-query contract follows Apple’s [NSAccessibility protocol](https://developer.apple.com/documentation/appkit/nsaccessibilityprotocol) and [physical line-range API](https://developer.apple.com/documentation/appkit/nsaccessibilityprotocol/accessibilityrange%28forline%3A%29).
