# Terminal application parity

Kiwi's product is an experimental desktop terminal for Linux and macOS. The
terminal state machine, parser, process sessions, shaping stack and GPU renderer
are internal implementation components. The standalone libkiwi-vt header,
shared-library target, Lua facade, launcher, distribution and SDK tests have
been removed. There is no replacement public terminal SDK or C ABI commitment.

The GitHub description is:

> Cross-platform Terminal with GPU Acceleration

This assessment was updated on 2026-12-05. Implementation, local automated
verification, and desktop qualification are separate claims. The
[daily-driver ledger](DAILY_DRIVER_COMPATIBILITY.md) remains the release contract.
This change set improves the application; it does not establish complete parity.

Desktop performance qualification resumed with a measured
[Linux laptop baseline](evidence/2026-12-05-laptop-desktop.md). Deferred work includes real macOS
IME qualification, VoiceOver usability, physical monitor/scaling and system
sleep/resume checks, the macOS endurance run, and the default Linux Wayland IME
gap. Windows implementation and macOS signing remain deferred too. Existing
limitations and future product work below remain documented, not marked complete.
The latest completed increment is [external Cocoa text accessibility qualification](evidence/2026-10-27-cocoa-accessibility.md).

## What the reference products establish

[Ghostty's action reference](https://ghostty.org/docs/config/keybind/reference)
provides a useful baseline for font sizing, pane navigation/resizing/zoom,
selection, history navigation and search. Its
[platform description](https://ghostty.org/docs/about) covers native macOS and
Linux applications. Windows should not be inferred from that comparison.

[WezTerm's feature list](https://wezterm.org/features.html) includes Windows,
macOS and Linux, local/remote multiplexing, searchable history, font fallback,
ligatures, colour emoji, richer text attributes, hot configuration reload,
SSH, serial connections and several image protocols. Matching that whole
product is substantially broader than building a dependable local terminal.

[Kitty's extended clipboard protocol](https://sw.kovidgoyal.net/kitty/clipboard/)
provides the MIME-aware reference for advertising and transferring multiple
representations in a clipboard operation. GTK supports direct OSC 5522
requests alongside the text clipboard and OSC 52. GTK/WGPU also supports
DEC 5522 paste events with a one-use read grant.

[Alacritty's README](https://github.com/alacritty/alacritty#readme) includes
Windows, macOS and Linux, and deliberately delegates tabs and splits to other
programs. Its [configuration reference](https://alacritty.org/config-alacritty.html)
covers working directories, live reload, font sizing, history/search and a vi
navigation mode. Kiwi does not need the union of all three products' features
to offer useful everyday terminal behavior.

## Warp terminal workflows

| Workflow | Kiwi | What Kiwi can learn from Warp |
| --- | --- | --- |
| Find or reuse a previous command's output | OSC 133 regions supply a searchable block browser and a pager with per-block Find, matching-line filtering, a pinned command header, and full-output copy. | Warp treats each command and its output as a unit users can navigate, filter, copy, and bookmark. [Warp Blocks](https://docs.warp.dev/terminal/blocks/) |
| Edit a command | Kiwi provides a multiline editor that submits to the active shell prompt. The shell still supplies its own interactive completions. | Warp makes multiline editing, soft wrapping, and click-to-place discoverable through its input editor. These are useful workflow benchmarks when assessing shell integration. [Warp input editor](https://docs.warp.dev/terminal/editor/) |
| Start or restore a workspace | Kiwi saves separate named layouts, launches explicit startup templates, and lists and reattaches to live tmux or Zellij sessions. Local restart recovery uses tmux checkpoints with fresh shells or Zellij layout resurrection. | Warp offers named reusable tab setups with directories and startup commands, plus local restoration of recent Blocks. Kiwi keeps workspace templates and live process reattachment as distinct actions. [Warp Tab Configs](https://docs.warp.dev/terminal/windows/tab-configs/) · [Warp session restoration](https://docs.warp.dev/terminal/sessions/session-restoration) |
| Work over SSH | Kiwi's SSH helper provisions private terminfo and can list or attach to persistent remote tmux sessions. | Warp carries its editor, completion, and Block workflow into supported SSH sessions and prompts before installing a remote extension. Kiwi can improve setup diagnostics, reuse, and remote shell metadata within its existing OpenSSH workflow. [Warp SSH integration](https://docs.warp.dev/terminal/warpify/ssh/) |

This implementation comparison uses documented terminal functionality.
Performance would require a matched benchmark on the same machine.

## Settled audit items

The Ghostty-style drop-down quick terminal was evaluated and is outside
the active parity scope. Kiwi ships it disabled on all platforms after
manual Linux testing showed intermittent delays of about three seconds
in visible redraw. [Quick terminal evaluation](evidence/2026-12-05-gtk-quick-terminal.md)

The backlog tracks the native controls available on each platform and the
AppKit work scheduled after the active parity items. [Desktop platform coverage](PARITY_TODO.md#desktop-platform-coverage)

## Current application baseline

| User need | Kiwi implementation | Evidence and remaining gap |
| --- | --- | --- |
| Start a shell or explicit program | POSIX PTYs, arguments, absolute working directory, headless help/version; explicit commands/directories bypass saved layouts | Options and real PTY tests. Failed `chdir` exits before executing the command. Windows ConPTY is absent. |
| Tabs, splits, windows | Bounded workspace tree, independent PTYs, same-process windows, session movement, saved topology with fresh shells, explicit tmux attach/create, and a searchable GTK/WGPU tmux session picker | Model/manager tests, Cocoa smokes, and [live GTK session reconnection](evidence/2026-12-05-gtk-session-picker.md). Linux native tab chrome remains experimental. |
| Navigate and arrange panes | Previous tab, cyclic/directional pane focus, neighbor swap, nearest-divider resize, equalize and temporary zoom | Nested-layout tests and `interaction-smoke`; minimum geometry is checked before spawning another shell. Dragging native dividers and Linux desktop qualification remain open. |
| Comfortable font size | Ctrl/Command plus and minus, Ctrl/Command scroll, and reset on WGPU | GTK zoom applies to the window and its tabs. Cocoa zoom applies to the current native tab. Reset restores the configured size. |
| Copy, paste, history | Unicode selection, bracketed paste, select all, oldest/live history, clear history while retaining visible text | Clipboard/state tests, alternate-screen isolation, private Cocoa pasteboard smoke. X11 and GTK/Wayland PRIMARY checks cover pointer/keyboard paste and completed vi publication. GTK Wayland external-client transfers and real PTY input pass on isolated Sway; GLFW/Wayland support and physical-desktop qualification remain open. [Contract and limits](adr/0048-gtk-wayland-primary-selection.md). |
| Search | Bounded literal/regex retained-text search, cancellation, next/previous result, palette/menu/shortcut routing | Model tests and a raw-PTY native controller fixture. Indexing remains absent; bounded vi navigation/selection and keyboard URL hints are implemented with native fixtures. |
| Responsive output | Bounded PTY reads, immediate continuation after budget exhaustion, expired-deadline handling, one-shot host readiness notifications | Real PTY tests, sanitizer-tested C watcher, native host-wake smoke, and numbered callback/PTY/presentation baselines under idle/saturated output. Physical display latency and comparative performance remain unqualified. |
| Configuration and discoverability | Bounded text config, themes, transactional automatic/manual reload on WGPU, title-bar errors, 48 built-in palette entries, Edit/View/Window menu actions | Parser, debounce/dependency tests, native file-watch lifecycle tests on Linux/macOS, allocation-failure tests and live Cocoa reload checks. Isolated Linux graphical reload and rollback also pass on WGPU and GL/native tabs. Worst-case reload memory/latency and physical desktop qualification remain work. |
| Unicode and rendering | Unicode 17 grapheme/width handling, HarfBuzz shaping, styled FreeType/Fontconfig faces with synthesis, reclaimable bounded glyph storage, five underline styles/colours, bitmap colour emoji, primary-screen reflow | Text, bitmap, cache-churn, renderer suites and native underline readback. COLRv1 colour glyphs are drawn from FreeType's paint graph and checked against Google's COLRv1 test font. Bidi, OpenType SVG and visual quality on every GPU remain incomplete. |
| Terminal protocols | Documented VT subset, terminfo, true colour, mouse/focus, keyboard protocols, OSC metadata, bounded Kitty images | Conformance/fuzz tests; [11 real-program PTY workflows](evidence/2026-10-27-cluster-pool-applications.json) passed on Linux, including combined shell/editor/pager/tmux sessions, saved-file assertions and chunked replay. [All twelve extended local cases](evidence/2026-10-27-macos-applications.md) passed on Intel macOS, including fish and Nushell. Native input/rendering and broader application/version coverage remain separate. |
| Shell and remote use | Reversible Bash/Zsh/fish/Nushell integrations, OSC directory/command metadata, explicit terminfo SSH helper | Script tests, interactive shells and [six real loopback SSH workflows](evidence/2026-10-26-combined-workflows.md) passed on Linux/macOS, including combined direct and tmux sessions. Nushell was exercised on macOS only in the recorded October run. Named remote sessions use tmux via the SSH helper. Remote OS/network differences and the transfer helper need further qualification. |
| Desktop integration | Cocoa menus/tabs/pasteboard/IME/accessibility bridges; GTK adapters and experimental GL presenter | Local Intel Cocoa evidence and isolated GTK/Wayland IBus/libpinyin workflows. Stock Ubuntu 24.04 IBus has a documented preedit dependency bug; see the [IME contract](adr/0049-gtk-input-method-key-ownership.md). Default GLFW/Wayland still lacks a composition bridge. Isolated Sway scale/output transitions pass on WGPU and GL after [drawable/allocation fixes](adr/0050-gtk-drawable-scaling.md). [External AT-SPI checks](evidence/2026-10-27-gtk-atspi.md) pass for both GTK presenters, including Unicode text, selection, events and command-palette focus. [Orca reading commands](evidence/2026-10-27-orca.md) also pass on private X11 desktops for both presenters, including generated Unicode speech and exact selection. Audible output, braille, flat review, other input methods, daily screen-reader usability, physical monitor changes and system sleep require qualification. |
| Distribution | Linux/macOS build paths, local archives, checksums, development/release app launchers | Reproducibility gate exists. Signing/notarization, clean-machine dependency experience and Windows distribution remain separate deliverables. |

The supported application path for the new workspace actions is the WGPU
controller. The GTK GL prototype still has a narrower feature set and must not
be described as equivalent merely because it shares a command catalogue.

## Engineering work, in priority order

Effort bands describe the scope of code and validation, not delivery promises:
small = one existing subsystem; medium = several interacting subsystems;
large = native lifecycle or rendering changes; very large = a platform port or
new persistent service.

| Priority | Work | Complexity | Acceptance criterion |
| --- | --- | --- | --- |
| P0 | Keep launch, selection, workspace and scheduler regressions covered | Medium, ongoing | Headless/full/PTY checks pass; live actions and host wake pass on each released host. |
| P0 | Qualify real terminal applications | Large | tmux, Neovim, Vim, shells, SSH and full-screen tools pass the existing daily-driver corpus without unsupported-sequence failures being hidden. |
| P0 | Validate Linux desktop behavior | Large | Run both available Wayland/X11 paths, input/clipboard/IME, fractional scale, resize/minimize, GPU recovery and new interaction/wake gates. |
| P1 | Finish text presentation | Large | Bold/italic faces, bounded glyph recovery and underline variants/colours are implemented. [Bitmap colour emoji, fallback and cache-churn readback](evidence/2026-10-26-color-glyphs.md) pass on macOS and the three Linux renderer paths. Broader visual qualification across DPI, selection, wide/combining text and hardware GPUs remains required; COLRv1 colour glyphs are implemented; OpenType SVG and bidi remain unsupported. |
| P1 | Qualify configuration reload under load | Medium/large | Transactional, debounced automatic reload and visible errors are implemented on WGPU and GTK GL, including native tabs. Discarded snapshot retention is fixed and regression-tested. Compact cell storage further reduces reload allocation. The October macOS 10,000-line benchmark measured font-change staging at 922 ms wall p95 and 563 MiB sampled process RSS. A [2026-12-12 rerun](evidence/2026-10-26-compact-cells.md#2026-12-12-rerun) on the same class of Intel Mac measured 167 ms wall p95 and 323 MiB, retaining 44 KiB beyond the warmed heap baseline; palette staging was 10 ms. GPU work is excluded, and the cost is per pane. Memory improved consistently, but reload timing varied substantially. [Raw macOS/Linux evidence](evidence/2026-10-26-compact-cells.md). Font-change pauses and simultaneous old/new history memory remain concerns. Linux native watcher and graphical Xvfb reload tests pass, including GTK GL rollback and native palette readback; actual-desktop and large-history qualification remain open. |
| P1 | Improve everyday discoverability | Medium | Visible search feedback, keyboard-only selection, useful pane/tab titles, consistent shortcuts, unsaved-running-process close policy, accessibility validation. |
| P1 | Windows, if all-three-platform delivery is required | Very large; release blocker | ConPTY lifecycle, HWND/DX12 surface, font discovery, native input/clipboard/IME/accessibility, packaging and actual Windows CI/desktop evidence. Follow [ADR 0038](adr/0038-windows-native-feasibility.md). |
| P2 | Expand search and desktop conveniences | Medium | Tested configuration migration and desktop qualification remain open. Bounded regex, vi navigation/selection, keyboard URL hints and X11 pointer-primary selection are implemented. |
| P2 | Measure performance and idle cost | Medium/large | Fresh-process startup and acknowledged callback/PTY/presentation baselines cover macOS and Linux WGPU under idle/saturated output, with bounded native ASCII and styled-Unicode CI checks. Earlier PTY input delivery improves the measured Mac p95; Linux results remain variable. [Baseline](evidence/2026-10-26-interactive-timing.md), [input-order comparison and limits](evidence/2026-10-26-early-input.md). Strict relative regression budgets are implemented, but [same-revision repeatability](evidence/2026-10-26-sustained-load.md) crosses them on the shared host; no fixed-runner baseline is approved. Native scrolling-region soaks pass on Linux. Earlier [full-history runs](evidence/2026-10-27-full-history.md) retain their failures. A [600-second GTK/WGPU trial with explicit retained-heap measurement](evidence/2026-10-27-native-retention.md) now passes: 120 measured inputs, p95 231 ms, maximum 263 ms, retained-heap growth 604 KiB and RSS growth 40.1 MiB. This mode collects only at live measurement boundaries; the earlier sampled-heap failure remains unchanged. [macOS visible-window follow-up](evidence/2026-10-27-macos-interactive-lifecycle.md) exposed early child exit, external-input interference and startup occlusion; diagnostics and input guards are now tested, but no ten-minute macOS pass is established. Cold-cache and physical-display qualification also remain open. |
| P3 | Kiwi-owned persistent multiplexing, serial ports, additional graphics protocols | Very large | Explicit product demand and independent session/protocol contracts before implementation. |

Building a new terminal from scratch would still require these process,
rendering, Unicode, input and qualification layers. Retaining Kiwi's existing
application and reducing its public SDK surface keeps the work concentrated on
user-visible behavior. A GPU backend alone establishes neither speed nor parity.

The [terminal parity backlog](PARITY_TODO.md) tracks follow-up work across the reference terminals.

## Scheduler ownership and limits

On WGPU, applications can query or subscribe to terminal visibility with
DEC mode 2033. Kiwi uses selected tabs, displayed panes, and minimized
windows. The native macOS desktop regression tests the visible → hidden →
visible transition through a real PTY. Full occlusion and suspended Wayland
surfaces are additional visibility sources to qualify.

The macOS WGPU path now draws precise scrollback movement by pixel. The
benchmark supports an independently drained, bounded PTY reader as an
experimental comparison path. GTK/WGPU supports live cross-window pane
drops on Wayland and X11. The [GTK drag evidence](evidence/2026-12-05-gtk-split-drag.md)
records mixed-scale and focus-policy checks. Linux WGPU exposes opt-in
workspace commands and a Lua client with pane-close and shell
command-finish events. See the [user guide](USER_GUIDE.md#local-workspace-automation-on-linux)
for the interface. GTK and Cocoa support direct MIME clipboard transfers over
Kitty OSC 5522 under Kiwi's clipboard permissions. [Linux validation](evidence/2026-12-05-gtk-mime-clipboard.md)
covers both presenters on Wayland and X11. [Rich paste validation](evidence/2026-12-07-gtk-paste-events.md)
covers GTK/WGPU on both display protocols. Physical high-refresh display
timing remains open.

The [Linux presentation follow-up](evidence/2026-12-05-linux-presentation.md)
measures compositor feedback on a real 60 Hz external output and reduces
scrollback reflow and text-layout work. Continuous resize still has
presentation gaps spanning multiple refresh intervals.

Each live native window owns one readiness worker watching up to 64 PTYs,
64 child-exit descriptors and one configuration event descriptor. The
worker polls read/close readiness, plus write readiness for buffered input,
and posts a host event once per arm.
It never reads terminal bytes, runs Lua, accesses terminal state or touches GPU
objects. The UI thread rearms it before waiting, drains bounded output, parses
and renders. Destruction joins the worker before native host termination.

A closed or replaced descriptor can produce a harmless stale wake; the UI
thread rechecks its current sessions. EOF PTYs are excluded on the next arm.
Live sessions now wait for events or explicit deadlines, including indefinitely
when quiet. A child without native exit-watch support retains a 50 ms visible /
250 ms minimized reaping fallback. Linux GLFW bridges GLib readiness and timers,
with a 50 ms fallback for unsupported descriptor sets; GTK waits on its main
context. Quiet-window and indefinite-wait regressions run in CI. This establishes
event-driven scheduling, not an idle-energy or latency advantage; see
[ADR 0045](adr/0045-event-driven-host-waits.md) and its recorded limitations.

The native watcher tests cover one-shot behavior, rearming unread output,
replacement, EOF, invalid bounds and repeated shutdown. The host smoke supplies
a deliberately delayed child and a two-second event-loop timeout; it verifies
that output interrupts the wait. It is not a display-latency benchmark.

## Appearance and direct tab selection

Command+1–9 now selects native macOS tabs by visible order, and
Command+Shift+P opens the palette. `background-opacity` and `custom-shader`
are user-facing WGPU settings, with watched WGSL files and transactional reload
recovery. Native macOS GPU readback covers transparency, opaque text, shader
output and resizing. Linux software Vulkan also passes shader readback, resize and live reload checks.
GLFW 3.4's X11 Vulkan window path has an opaque visual, so X11 transparency is
currently unsupported. Wayland desktop qualification remains outstanding.
The GTK GL prototype, window blur, shader chains and direct Ghostty GLSL shader
compatibility remain gaps. See the [configuration guide](USER_GUIDE.md#custom-shaders).
