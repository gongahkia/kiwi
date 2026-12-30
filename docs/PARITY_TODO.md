# Terminal parity backlog

Work through the Linux desktop and protocol tasks first. Preserve ordinary
shell and terminal application behavior and use measured Linux performance
when deciding whether to adopt implementation changes by default.

## Next on a Linux laptop

Work that needs a real Linux desktop, in suggested order. CI covers what it
can; these need a physical display, a real compositor or a real remote
host. The laptop can be short on memory: run one GUI check at a time, and
prefer GitHub CI (free for this public repository) for anything headless.
Check `gh run list` first. As of 2026-12-16 both new checks, live GTK
events and hooks and the remote picker attach, pass in CI; the linked
evidence notes give the runs.

1. **Tab strip after the placement removal.** Left, right and bottom tab
   placements were removed on 2026-12-15 (`1e350925`); tabs are always at
   the top. CI compiles the GTK strip but no CI check looks at it. Open
   several tabs and check the strip, reordering, range selection, dragging a
   tab to a new window, scrolling a long strip, and the clipboard toast
   position. `tab-bar-position = left` must report a configuration error.
2. **Events and Lua hooks in a live window.** CI runs
   `./script/gtk-command-output-e2e --events-and-hooks` under headless Sway
   and it passes. Repeat it on the real compositor, and check that opening a
   second window reports `window-focused` there too (CI found and fixed a bug
   in exactly that). Then by hand: put `script = hooks.lua`
   in the configuration, edit the script while Kiwi runs and check that it
   reloads, and that a broken edit keeps the old script and shows an error.
   [Notes](evidence/2026-12-12-scripting-audit.md)
3. **Session picker end to end.** `./script/gtk-session-picker-e2e` is not in
   CI. Also try the picker against a real remote host listed with
   `session-ssh-host`: attach, and check what happens when the session is
   killed before attaching (today the tab closes with tmux's message).
   [Notes](evidence/2026-12-07-session-recovery.md)
4. **Resize latency tail** (open item below). Measure on the real display,
   ideally a high-refresh one, before changing code. The 2026-12-07 traces
   show FIFO presents blocking about 190 ms near Sway's resize transaction
   timeout; Mailbox did not reliably help.
   [Measurements and commands](evidence/2026-12-07-linux-latency-followup.md)
5. **Split dragging on physical mixed-scale outputs** and **stock Yazi inside
   tmux** (open items below).

Done on 2026-12-16 from the
[Rex audit](evidence/2026-12-16-rex-audit.md): pane zoom, directional focus
and resize in the control API; OSC 9;4 progress and OSC 7501 program status
(revision 0.4) as tab marks, `list` fields and events; key modes; and undo
close. Linux CI's live GTK check covers each with real key input. Pane swap
followed on 2026-12-30 ([notes](evidence/2026-12-30-pane-swap.md)): it passes
live on macOS, and the GTK check passed in Linux CI on `c395fd42`. Still open
from the audit, not started: sounds, notifications and a Dock badge
for program status; and the smaller CLI items it lists. The macOS title marks,
`[MODE]` prefix and pane `⇧⌘T` passed live on 2026-12-30, which also fixed a
blank tab after closing one; the notes list what is still unverified
([notes](evidence/2026-12-30-macos-status-marks.md)).

Deferred, not for the next session unless asked: Kitty OSC 72 drag and drop
on Linux (implemented on macOS only), and a native Windows build. The
MacBook items further down need the MacBook.

## Linux desktop and terminal compatibility

- [x] Profile populated scrollback and measure 60 Hz native Wayland resize
  using compositor presentation feedback. [Results and commands](evidence/2026-12-05-linux-resize.md)
- [ ] Keep the native resize workload in regression checks and reduce its
  remaining tail latency. Repeat on a verified high-refresh output when
  available. [Native timing and reproduction](evidence/2026-12-07-linux-latency-followup.md)
- [x] Qualify GTK/WGPU split dragging across windows on mixed-scale nested
  Wayland outputs and X11, including focus, typing, and clipboard after
  the drop. [Live verification](evidence/2026-12-05-gtk-split-drag.md)
- [ ] Repeat GTK split dragging across physical mixed-scale outputs and
  other desktop focus policies. Compare the gesture and drop feedback with
  Ghostty's GTK split handles.
- [x] Settle the Ghostty-style quick terminal audit item. Exclude it from
  active parity scope and disable it on all platforms after intermittent
  redraw stalls in manual Linux testing.
  [Evaluation](evidence/2026-12-05-gtk-quick-terminal.md)
- [x] Implement bounded Kitty OSC 5522 reads, writes, format enumeration,
  and aliases on GTK. [Live Wayland verification](evidence/2026-12-05-gtk-mime-clipboard.md)
- [x] Qualify MIME clipboard transfers on GTK/X11.
  [Live verification](evidence/2026-12-05-gtk-mime-clipboard.md#x11)
- [x] Support Kitty paste-event mode with a user-initiated, single-use
  permission grant on GTK/WGPU. [Linux verification](evidence/2026-12-07-gtk-paste-events.md)
- [x] Qualify inline Kitty graphics with stock `kitten icat` and Chafa.
  Implement transmit-and-display and verify real client pixels.
  [Linux verification](evidence/2026-12-07-kitty-graphics-clients.md)
- [x] Qualify stock Yazi previews on Linux. Support cropped image tiles,
  larger raw previews, preview replacement, and cleanup on exit.
  [Live verification](evidence/2026-12-07-terminal-image-apps.md)
- [x] Support Kitty Unicode placeholders and qualify `icat` through tmux,
  including clearing and restoring previews when tmux redraws its windows.
  [Live verification](evidence/2026-12-07-terminal-image-apps.md)
- [x] Support relative Kitty image placements with bounded chains, signed
  offsets and ordinary or virtual parents.
  [Linux framebuffer verification](evidence/2026-12-07-terminal-image-apps.md#relative-placements)
- [x] Qualify a capability-based Yazi adapter patch in tmux.
  [Patch and reproduction](../integrations/yazi/README.md)
- [ ] Verify stock Yazi's automatic Kitty adapter selection inside tmux when
  it recognizes Kiwi or probes for placeholders.

## Everyday workflow

- [x] Add a WezTerm-style session picker for available local tmux sessions
  and explicitly configured remote hosts. Reuse Kiwi's tmux attach flow
  and qualify reconnection, stale entries, and SSH failure handling.
  [Linux GTK verification](evidence/2026-12-05-gtk-session-picker.md)
- [x] Add Warp-style search and filtering within one command block and a
  sticky command header while inspecting long output.
  [Linux GTK verification](evidence/2026-12-06-command-output.md)
- [x] Add a palette action that saves the current workspace as a reusable
  launch template. Let users review the commands and working directories
  included in the template. [Linux GTK verification](evidence/2026-12-06-command-output.md#clipboard-feedback-and-workspace-template)
- [x] Show a native GTK tab bar with animated open and close, drag reorder,
  and configurable placement on any edge.
- [x] Select tab ranges and preview their order during a drag. Move
  individual GTK tabs between windows in the same instance or tear one
  out into a new window. [Linux live verification](evidence/2026-12-06-command-output.md#live-tab-dragging)
- [x] Add opt-in command-block and scrollback restoration, with bounded
  retention and explicit controls for what is persisted. Compare recovery
  behavior to Rex and keep the saved text separate from live PTY state.
- [x] Add Alacritty-style configuration imports with relative resolution,
  cycle detection, and transactional reload across imported files.
  [Linux live verification](evidence/2026-12-06-command-output.md#workspace-history-and-configuration-imports)
- [x] Add configurable regex hints for paths, issue IDs, and other common
  patterns. Reuse the current hints, copy, and open actions.
  [Linux live verification](evidence/2026-12-07-regex-hints.md)
- [x] Add Windows Terminal-style named profiles for shells and SSH hosts.
  Allow a profile to set the launch command, directory, appearance, and
  label. Make profiles available to the palette, templates, and CLI.
  [Linux live verification](evidence/2026-12-07-launch-profiles.md)

## Automation and sessions

- [x] Add profile-aware window targeting and richer workspace queries to
  the Linux control CLI, informed by Windows Terminal's `wt --window`,
  Kitty's `kitten @`, and Alacritty's live-instance controls.
  [Linux live verification](evidence/2026-12-07-profile-control.md)
- [x] Extend the versioned Lua API with tab/window events and workspace
  actions where real scripts require them. Compare event lifecycles with
  WezTerm and Rex and keep render extensions independent.
  [Linux live verification](evidence/2026-12-07-workspace-lua.md)
- [x] Send text to and read text from a pane over the control socket
  (`send-text`, `get-text`), matching `wezterm cli` and Rex's `send` and
  `capture`. [Audit](evidence/2026-12-12-scripting-audit.md). The live macOS
  round trip runs in the on-demand "Cocoa workspace automation" workflow;
  GTK has not been run live.
- [x] Remaining scripting gaps from the audit: a pushed event stream
  (waiting `events` reads and `kiwi ctl NAME subscribe`) with focus, pane,
  title, directory, bell, process and command events; OSC 1337 user
  variables; a self-describing API (`api list|describe|call`, JSON Schema);
  and in-app Lua hooks (`script = PATH`) whose actions keys and palette
  entries reach as `lua:NAME`, which covers keys that send text or run
  commands. [Follow-up](evidence/2026-12-12-scripting-audit.md#follow-up-2026-12-15).
  The live macOS check passed in the "Cocoa workspace automation" workflow;
  GTK has not been run live.
- [x] Evaluate a first-class local and remote multiplexer after qualifying
  the tmux picker and recovery workflows. Compare WezTerm's domains and
  Rex's session server, including stable identity, reattachment, and
  restart behavior for shells and foreground TUI applications.
  [Evaluation and Linux verification](evidence/2026-12-07-multiplexer-evaluation.md)
- [x] Add opt-in local Zellij reconnect and explicit resurrection, and
  checkpoint local tmux window/split layouts for recovery with fresh shells.
  [Linux verification](evidence/2026-12-07-session-recovery.md)
- [ ] Qualify a native Windows build with ConPTY after Linux workflows and
  terminal compatibility have stable release gates. Include Windows
  Terminal-style profile behavior and existing-window targeting.

## Desktop platform coverage

The Linux column describes the default GTK/WGPU presenter. Native controls
in this table are separate from the shared terminal, search, and workspace
models.

| Feature | Linux GTK/WGPU | macOS Cocoa/WGPU |
| --- | --- | --- |
| Command palette | Native GTK dialog | Native AppKit panel |
| Scrollback Find and per-block Command Output controls | Native GTK entry and toolbar | Native AppKit search field and controls over WGPU output. Kiwi-drawn controls in tight panes |
| Compose Command, Browse Command Blocks, Result Table | Native GTK editor and tables | Native AppKit editor and tables |
| URL hints, scrollback scrollbar and split dividers | Native GTK badge buttons, scrollbar and divider controls | AppKit badges, scrollbar and divider handles using the shared pane model. Live verification pending |
| Font zoom | Ctrl+Plus/Minus and Ctrl+Scroll per window | Command+Plus/Minus and Command+Scroll per native tab. Live verification pending |
| Copy and paste feedback | Animated native toast with live configuration toggle | Native AppKit confirmation with live configuration toggle |
| Reusable workspace launch templates | Native pane review and save, plus CLI launch | Native AppKit pane review and save, plus CLI launch |
| Tabs and live pane moves | Native GTK tab bar at the top, animated open and close, range selection and live reorder previews. Individual tabs can move between windows or open a new window. Native cross-window split drag | Native AppKit tab groups with drag reorder and detach. Cross-window split drag implemented, live verification pending. Tabs are always at the top on both platforms |
| Reconnect to Session | Searchable native picker for local tmux and Zellij and configured SSH tmux. Explicit restart recovery for local sessions | Searchable AppKit picker wired to local tmux and Zellij and configured SSH tmux. Zellij reattach and explicit saved-layout restore verified through real PTYs ([evidence](evidence/2026-12-08-zellij-restore-macos.md)). Live picker verification pending |
| Named launch profiles | Native palette picker, CLI launch and template references verified | AppKit profile picker and explicit native tab launch. Live verification pending |
| Lua workspace automation | Local control socket with profile targeting, tab and window events, and live tab actions | Native AppleScript and a same-user control socket. AppKit tab actions and group metadata implemented. Live verification pending |
| Kitty OSC 5522 | Native multi-format clipboard and one-use rich paste on Wayland and X11 | Bounded AppKit MIME transfers and one-use rich paste. Live verification pending |
| Kitty OSC 72 drops | Not implemented | Programs receive drag position, drop and `text/uri-list` or `text/plain` data. Protocol tested headlessly; live drag pending. A crash this bridge caused when a second window opened was found by the live workspace check and fixed in `5f99e4ad`. Starting drags and remote files not implemented |
| Drop-down quick terminal | Disabled | Disabled |

## macOS parity pass

After the active reference parity work, use the table above to port the missing
GTK controls and desktop flows to AppKit. Recheck the full parity backlog on
macOS at that point, including features added after this table was written.

- [x] Port native scrollback Find and Command Output controls using the shared search and command models.
- [x] Port native Compose Command.
- [x] Port native Command Blocks and Result Table controls.
- [x] Port workspace template review and save.
- [x] Port clipboard feedback.

  [Native command tools, clipboard feedback and template evidence](evidence/2026-12-07-cocoa-command-tools.md)
- [x] Verify native tab reordering, detach, and close with split tabs
  ([desktop qualification](evidence/2026-12-09-cocoa-takeover-desktop.md)).
- [x] Review adjustable tab bar placement for AppKit. AppKit tabs are
  Apple's native window tabs, which only appear at the top, so tabs stay
  at the top on both platforms and GTK's left, right and bottom
  placements were removed (2026-12-15).
- [x] Port interactive URL badges, the scrollback scrollbar and split dividers.
- [ ] Verify Cocoa pane controls, modifier-wheel zoom, selection, and keyboard focus live.
- [x] Port the session and profile pickers to the AppKit palette.
- [x] Add the same-user control socket and connect workspace automation to AppKit tab actions.
- [x] Verify native automation, font zoom, configuration imports, regex hints,
  and opt-in history restoration with `make cocoa-workspace-e2e`.
- [x] Qualify native pane movement and the session picker with `make cocoa-parity-e2e`.
- [x] Bridge OSC 5522 multi-format transfers and paste events to the macOS pasteboard.
- [x] Verify rich transfers and a one-use paste event through a headless PTY and private Cocoa pasteboard.
- [x] Verify the paste action in a live AppKit window with `make cocoa-parity-e2e`.
- [x] Verify Kitty graphics through Metal with `make cocoa-graphics-e2e`. Stock
  `kitten icat` and `chafa` were not installed and were skipped.
- [ ] Run the corresponding live workflows on a MacBook, including Cocoa
  keyboard input, input methods, clipboard, tab groups, splits and physical
  multi-display behavior. Record results by feature and host.

## MacBook verification on resume

The Linux runs through `4b1a5fb4` skipped the native Cocoa accessibility
contract. On the next MacBook session, record the revision, macOS version,
and architecture, then run the pending checks on that hardware.

- [x] Run `make check` and confirm that `test-cocoa-accessibility` passes.
- [x] Run `make desktop-workflow-smoke scroll-framebuffer-smoke` in a
  graphical session.
- [ ] Run the external accessibility client in the active Space with an
  existing macOS Accessibility grant. After the native build, run
  `./script/cocoa-accessibility-smoke --report .build/macos-resume/cocoa-accessibility.json`.
- [ ] Run `make voiceover-validation` and manually verify VoiceOver
  navigation, reading the terminal, and focus when switching tabs and panes.
  Record the manual results separately from the adapter smoke.

See the [Cocoa accessibility evidence](evidence/2026-10-27-cocoa-accessibility.md)
for the previous Mac run and what each accessibility check covers. The
[AppKit Find and Command Output pass](evidence/2026-12-07-macos-find-output.md)
records the MacBook reruns, remaining desktop checks, and timing baseline.

Keep the bounded threaded PTY reader experimental until matched
full-history trials and profiling establish a repeatable latency benefit.
Record reproducible commands and findings in the repository and keep raw
machine-specific logs local.
