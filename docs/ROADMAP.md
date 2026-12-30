# Kiwi roadmap

The daily-driver compatibility ledger is Kiwi's release contract. This roadmap
records the work sequence toward a dependable everyday terminal. The
[product parity assessment](PRODUCT_PARITY.md) compares the reference products,
identifies current gaps and ranks their engineering complexity. The standalone
terminal SDK has been removed; the application is the product.

**Direction (2026-12-30): macOS only for now.** Kiwi supports and is developed
for macOS alone. The Linux hosts were removed; the last commit that contains
them is `e8597116`. See [ADR 0052](adr/0052-macos-only.md).

Feature parity and reliability on macOS take priority over new ports.
The [implementation tracker](IMPLEMENTATION_TRACKER.md#feature-parity-on-current-platforms)
records concrete work and verification gates.

## Foundations — complete

M0 through M2.5 delivered the renderer laboratory, PTY-backed terminal kernel,
measured pipeline, Unicode 17 text foundation, and write-path hardening.

The former M3–M7 scope is substantially implemented: semantic render passes
and a bounded extension API, text-backend experiments, selection/search/links,
shell integration and command regions, configuration/reload, bounded Kitty
PNG/APNG/GIF graphics, replay/diagnostics, reproducible local artifacts, and
macOS platform seams. Their remaining gaps are tracked below rather than
declared complete.

## R1 — reliable release baseline

- Keep `make native`, `make test`, `make check`, and `make release-check`
  runnable from a clean supported host.
- Publish source-backed macOS arm64 artifacts from version-matched Git tags.
- Retain explicit platform, signing, and manual-qualification limits.

## R2 — native hosts

- The internal host facade and host-owned WGPU surface contract are complete.
- The GLFW Cocoa route already has bounded AppKit-owned `New Tab`/`Next Tab`
  containers, explicitly separate native windows, menu, searchable command
  palette, action-only AppleScript bridge, text-input, accessibility, and
  pasteboard bridges. It is not an AppKit host: GLFW still owns the terminal
  surface and split content, and replacing that custom split workspace remains
  a separate, gated product decision.
- Keep terminal state, PTY policy, and renderer ownership free of platform UI
  handles. See [NATIVE_HOSTS.md](NATIVE_HOSTS.md).

## R3 — daily-driver desktop contract

Implemented in the application pass: explicit launch/cwd precedence, previous
tab and directional/cyclic pane focus, bounded divider resizing, equalization,
pane zoom, runtime font sizing, macOS Command shortcuts, menu/palette text
operations, history-only erase, padding-aware copy, event-driven PTY wakeups,
and headless/native regression gates. See [TESTING.md](TESTING.md) for evidence.


- Qualify tabs, splits, windows, recovery, clipboard, IME, accessibility,
  configuration, themes, and system appearance on macOS.
- Replace fixed GLFW workspace chrome with native host behavior only after the
  matching host passes the compatibility ledger.

## R4 — application-led VT compatibility

- Triage real application failures through the daily-driver corpus.
- Add deterministic fixtures, PTY/input coverage, native evidence, and an
  explicit conformance entry before advertising a capability.
- Widen terminfo only after the complete behavior is verified. See
  [DAILY_DRIVER_CORPUS.md](DAILY_DRIVER_CORPUS.md).

## R5 — measured capability expansion

- Evaluate bidi/line breaking, colour emoji, atlas evolution, graphics
  protocols, and richer input only from demonstrated daily-driver demand.
- Preserve resource bounds, host security policy, and replayable evidence.
