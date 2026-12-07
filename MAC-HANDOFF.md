# Kiwi MacBook handoff prompt

You are the coding agent resuming my work on Kiwi, my native-feeling terminal
emulator at https://github.com/gongahkia/kiwi. The next milestone is to bring
the macOS Cocoa/WGPU host up to the everyday feature coverage we implemented
on Linux GTK/WGPU and verify it on this MacBook.

**Wait for my explicit go-ahead.** You can inspect the checkout and read the
project docs now. In your first reply, confirm which revision you have and
summarize the first macOS milestone. Start edits, dependency installation,
live desktop tests, and commits once I say to proceed.

## Checkout and reading order

- Use `main` containing the Linux handoff baseline
  `d200ceb92b23e9470e7008f1a96fa920e7ff7c3b` and this handoff file. The
  original starting point for the earlier work was `8ed771b5`. At handoff,
  the baseline was local and ahead of the tracked `origin/main`. A fresh
  clone may need the newer history from my Linux checkout. Check
  `git status --short --branch`, `git log -5 --oneline`, and
  `git merge-base --is-ancestor d200ceb9 HEAD`. If the baseline is missing,
  tell me before starting. Preserve any local edits.
- Read [README.md](README.md), [ARCHITECTURE.md](docs/ARCHITECTURE.md),
  [PRODUCT_PARITY.md](docs/PRODUCT_PARITY.md), and
  [BENCHMARKS.md](docs/BENCHMARKS.md) before editing. Use the
  [parity backlog and platform table](docs/PARITY_TODO.md) for the latest
  feature status. Older baseline tables describe earlier revisions.
- Read [MACOS.md](docs/MACOS.md), [NATIVE_HOSTS.md](docs/NATIVE_HOSTS.md),
  [TESTING.md](docs/TESTING.md), and the relevant sections of the
  [user guide](docs/USER_GUIDE.md). Follow any applicable `AGENTS.md`.

## What we already built

The aim is fast launch and close, responsive input under heavy output, smooth
pixel scrolling, polished native tabs and splits, and compatibility with
ordinary shells and terminal apps. We used Ghostty, WezTerm, Warp, Rex,
Alacritty, Kitty, and Windows Terminal as references for specific everyday
workflows. The Linux work used the default GTK/WGPU host.

The existing Mac host uses GLFW/Cocoa, an Objective-C AppKit bridge, and
WGPU/Metal. It already has a native command palette, AppKit tab groups,
menus and toolbar actions, a bounded accessibility text projection,
an IME bridge, and pixel-precise trackpad scrollback. Use those paths
and verify them again on this hardware. The terminal state, shaping,
renderer, and workspace models are shared.

- **Workspace and native UI.** Linux has native Find, Command Output controls,
  Compose Command, Browse Command Blocks, Result Table, clipboard feedback
  with a settings toggle, and workspace template review and save. Native URL
  hints, scrollback scrollbars, split dividers, and font zoom are in place.
  The GTK tab bar supports four placements, animated open and close, Shift-click
  range selection, live drag reordering, individual tab transfers between
  windows, and tear-out. Cross-window split dragging was tested on X11 and
  mixed-scale nested Wayland. The [command tools evidence](docs/evidence/2026-12-06-command-output.md)
  and [split drag evidence](docs/evidence/2026-12-05-gtk-split-drag.md) cover
  the behavior to reproduce.
- **Sessions and recovery.** The Linux palette can reconnect to local tmux
  and Zellij and explicitly configured remote tmux over SSH. A live
  multiplexer keeps its foreground process across Kiwi restarts. After a
  tmux server restart, Kiwi's opt-in checkpoint can reopen the layout and
  directories with fresh shells. Zellij owns layout resurrection and can
  hold restored commands. Workspace restore and opt-in command-block and
  scrollback restore are also available. Keep tmux and Zellij as the
  persistence backends. The Kiwi-owned multiplexer is deferred.
  [Session recovery](docs/evidence/2026-12-07-session-recovery.md) ·
  [Multiplexer evaluation](docs/evidence/2026-12-07-multiplexer-evaluation.md)
- **Configuration and automation.** Linux has configuration imports,
  configurable regex hints, named launch profiles, an opt-in local control
  CLI, and a versioned Lua workspace API with tab and window events and
  actions. On the Mac, the existing bounded AppleScript bridge and the
  shared launch/profile code give you a starting point. Check actual
  macOS control socket and automation coverage before marking it complete.
  [Profile targeting](docs/evidence/2026-12-07-profile-control.md) ·
  [Lua workspace API](docs/evidence/2026-12-07-workspace-lua.md)
- **Protocols.** GTK supports Kitty OSC 5522 multi-format clipboard
  transfers and one-use rich paste after a user paste gesture. Shared Kitty
  graphics include cropped, virtual, and relative placements. Linux verified
  `kitten icat`, Chafa, Yazi previews, and `icat` through tmux. A patched
  Yazi adapter was tested in tmux. Automatic Kitty selection by stock Yazi
  inside tmux remains open. [Clipboard and paste](docs/evidence/2026-12-07-gtk-paste-events.md) ·
  [Graphics workflows](docs/evidence/2026-12-07-terminal-image-apps.md)

Keep the Ghostty-style drop-down quick terminal disabled on every host. We
settled that audit item after manual Linux testing showed intermittent
redraw delays of about three seconds. Native Windows and ConPTY work is
deferred. Linux follow-ups also include resize and sustained-output tails,
physical mixed-scale split dragging, and the existing IBus smoke timeout
observing native Find preedit. The composed query reached Find in both the
Linux baseline and final builds.

At `d200ceb9`, the Linux check passed 811 LuaJIT tests and 30 real PTY
tests. GTK host ABI, Wayland and X11 window smokes, and a pixel-scroll
framebuffer readback also passed. Cocoa accessibility and physical
display timing remained unverified in that pass.

## First work after my go-ahead

1. **Establish a Cocoa baseline before editing.** Verify the actual
   macOS version, hardware model, CPU architecture, active display mode,
   and refresh rate. Use the documented Homebrew prerequisites and
   project-local builds. Record which tests ran in a real graphical
   session and the revision that ran them. Start with these commands.

   ```sh
   mkdir -p .build/macos-resume
   make native terminfo
   make check
   make desktop-workflow-smoke scroll-framebuffer-smoke
   ./script/cocoa-accessibility-smoke --report .build/macos-resume/cocoa-accessibility.json
   make voiceover-validation
   ```

   Confirm that `test-cocoa-accessibility` actually passes inside
   `make check`. Linux skipped it. The external accessibility client needs
   an existing macOS Accessibility grant and an active Space. The
   VoiceOver target tests the adapter. Verify actual VoiceOver reading,
   navigation, and tab/pane focus manually with me when needed. Record
   permission, display, Xcode, shell, or other dependency blockers
   separately. Run the PTY suite with Bash, Zsh, Fish, and Nushell
   required when those four are installed
   (`KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check`). Prior Intel Mac
   evidence is in the [Cocoa accessibility report](docs/evidence/2026-10-27-cocoa-accessibility.md).

2. **Port native scrollback Find and Command Output first.** Reuse the
   shared models and product actions in `src/kiwi/app/find_bar.lua`,
   `src/kiwi/app/command_panel.lua`, and `src/kiwi/app/host_controller.lua`.
   The GTK reference is in `native/gtk_host.c` and
   `native/gtk_command_tools.c`. Trace the existing Cocoa palette and
   window bridges in `native/surface_macos.m` and
   `src/kiwi/platform/window.lua`. Use native AppKit entries and controls
   with GPU-rendered terminal text and output. Scrollback Find searches the
   active pane's history. Command Output isolates one command block and
   keeps its command visible while scrolling. Preserve per-block filtering,
   match navigation, matching-lines mode, copy, Escape, and focus restoration.
   Verify actual typing, selection, pasting and IME commit in both views
   and check that local editing leaves the PTY input untouched. Then port
   native Compose Command, Browse Command Blocks, and Result Table with
   the same model and action routing. Exercise Command+F in the active
   pane and in Command Output, multiline insertion and submission through
   a real shell, block filtering and output opening, and table field and
   row copy. Verify keyboard and mouse paths with a second pane open.

3. **Continue through the platform checklist.** Port clipboard toasts and
   template review/save, and qualify profiles, config imports, history
   restore, regex hints, and workspace automation on the Mac. Verify native
   tab grouping, split focus and live movement, tab reorder and detach,
   terminal zoom by Command-plus/minus and Command-scroll, and native hints,
   scrollbar, and dividers. Review adjustable tab bar placement against
   AppKit's existing tab behavior. Port the reconnect picker and verify
   local tmux/Zellij recovery and configured SSH tmux. Add OSC 5522
   multi-format clipboard and paste events through the macOS pasteboard
   with the existing permission behavior. Run graphics fixtures and real
   clients to qualify the shared Kitty implementation on Metal. Update
   the [platform table](docs/PARITY_TODO.md#desktop-platform-coverage)
   as each workflow is implemented and verified.

## Performance and working expectations

- Keep the inline PTY reader and FIFO presentation defaults. The bounded
  threaded reader is benchmark-only. The final short Linux GTK input
  measurements were 2.09 ms p95 idle and 32.84 ms p95 under styled output.
  Full-history results varied with load. Most of the slow input samples
  spent their time parsing and preparing frames. Mailbox shortened a
  blocked native present call on Linux, with mixed whole-frame results.
  Use the [latency follow-up](docs/evidence/2026-12-07-linux-latency-followup.md)
  and the [prior full performance pass](docs/evidence/2026-12-07-linux-parity-performance.md)
  for the scope, commands, and measurements.
- Use the existing desktop and interactive benchmark scripts for fresh
  launch to first frame and shell readiness, close request to process
  exit, idle and loaded input, and pixel-scroll and resize pacing. Use
  matched runs for optimization decisions. Record p50/p95/p99 and missed
  intervals where the tooling supports them. The Linux follow-up used
  private 60 Hz Sway with the external monitor absent. Verify the Mac's
  actual display settings. A verified 125 Hz mode has an 8 ms interval.
  WGPU present return is application timing. Report compositor, hardware,
  and physical input/display timing only when separately measured.
- For triage, set `KIWI_PERFORMANCE_TRACE` to a new absolute filename in
  an existing local build directory and inspect the exit report with
  `script/inspect-performance-trace`. This timing trace excludes terminal
  and clipboard contents. Use trace-free runs for comparisons. Keep raw
  machine-specific reports local and commit the reproducible commands,
  hardware, and findings. [Trace instructions](docs/BENCHMARKS.md#local-performance-traces)
- Preserve ordinary shell and terminal app behavior. Use controlled
  fixtures, test windows, and a test Space for live workflows where possible.
  On the Linux laptop I preferred the external monitor's workspace 5. On
  this MacBook, use the display and Space I designate, subject to the
  active-Space requirement of the accessibility client. Verify real
  behavior and report skipped, failed, or flaky checks. Keep changes
  focused, make atomic Git commits, and keep remote pushes under my control.
  After live passes, give me the exact controls and a small fixture I can
  use to try the new UI.
