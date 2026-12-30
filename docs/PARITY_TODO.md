# Terminal parity backlog

Kiwi is macOS only for now ([ADR 0052](adr/0052-macos-only.md)). Preserve
ordinary shell and terminal application behavior, and use measured performance
when deciding whether to adopt implementation changes by default.

## Next

In suggested order. The first two came from the live checks on 2026-12-30.

1. **Undo close for a tab.** Reading the code suggests `⇧⌘T` only brings back
   split panes: each tab is its own window, and Kiwi does not keep closed
   windows. Confirm it live, then decide how to keep a closed tab.
2. **Detect a blank tab.** The live workspace check cannot tell that a tab
   draws nothing; only its screenshots show it. Add a pixel or presentation
   assertion. [Notes](evidence/2026-12-30-macos-status-marks.md)
3. **Unchecked desktop behavior.** Pane controls, modifier-wheel zoom,
   selection and keyboard focus; then input methods, clipboard, tab groups and
   physical multi-display use.
4. **Scroll bar and key modes by hand.** Drag and hover the scroll bar thumb,
   try a light theme, and change the system scroll bar setting while Kiwi is
   open ([notes](evidence/2026-12-30-macos-scroll-bar.md)). Try held keys and
   an input method inside a key mode.
5. **Accessibility.** The external client needs an existing Accessibility
   grant, and VoiceOver needs a person. Commands are under
   [MacBook verification](#macbook-verification-on-resume).
6. **Program status.** Sounds, notifications and a Dock badge, then the
   smaller CLI items, from the [Rex audit](evidence/2026-12-16-rex-audit.md).
7. **Session picker against a real remote host** listed with
   `session-ssh-host`: attach, and see what happens when the session is killed
   before attaching. [Notes](evidence/2026-12-07-session-recovery.md)
8. **Stock Yazi inside tmux** (open item below).

9. **Slow input under backpressure.** `make pty-wake-smoke` fails on the arm64
   Mac: a child that reads 256 KiB of input gets it in about 4 s, and the
   check allows 1.5 s. It is not a hang, `e8597116` fails the same way, and it
   passes in CI. Find out whether a large paste is really this slow.

Done from the Rex audit: pane zoom, directional focus and resize in the
control API; OSC 9;4 progress and OSC 7501 program status (revision 0.4) as
tab marks, `list` fields and events; key modes; undo close; and pane swap
([notes](evidence/2026-12-30-pane-swap.md)).

Deferred unless asked: a native Windows build, and Linux.

## Terminal compatibility

- [x] Support bounded Kitty OSC 5522 reads, writes, format enumeration and
  aliases, and paste-event mode with a user-initiated, single-use grant.
- [x] Qualify inline Kitty graphics with stock `kitten icat` and Chafa.
  [Verification, on Linux](evidence/2026-12-07-kitty-graphics-clients.md)
- [x] Support cropped image tiles, Unicode placeholders through tmux, and
  relative placements. The real-client runs were on Linux.
- [x] Qualify a capability-based Yazi adapter patch in tmux.
  [Patch and reproduction](../integrations/yazi/README.md)
- [ ] Verify stock Yazi previews on macOS, and its automatic Kitty adapter
  selection inside tmux when it recognizes Kiwi or probes for placeholders.
- [x] Settle the Ghostty-style quick terminal. It is out of active scope and
  disabled after intermittent redraw stalls in manual testing on Linux.

## Everyday workflow

- [x] Add a WezTerm-style session picker for available local tmux sessions
  and explicitly configured remote hosts. Reuse Kiwi's tmux attach flow
  and qualify reconnection, stale entries, and SSH failure handling.
  `make cocoa-parity-e2e` covers a local tmux reconnect.
- [x] Add Warp-style search and filtering within one command block and a
  sticky command header while inspecting long output.
  [Verification, on Linux](evidence/2026-12-06-command-output.md)
- [x] Add a palette action that saves the current workspace as a reusable
  launch template. Let users review the commands and working directories
  included in the template. [Verification, on Linux](evidence/2026-12-06-command-output.md#clipboard-feedback-and-workspace-template)
- [x] Add opt-in command-block and scrollback restoration, with bounded
  retention and explicit controls for what is persisted. Compare recovery
  behavior to Rex and keep the saved text separate from live PTY state.
- [x] Add Alacritty-style configuration imports with relative resolution,
  cycle detection, and transactional reload across imported files.
  [Verification, on Linux](evidence/2026-12-06-command-output.md#workspace-history-and-configuration-imports)
- [x] Add configurable regex hints for paths, issue IDs, and other common
  patterns. Reuse the current hints, copy, and open actions.
  [Verification, on Linux](evidence/2026-12-07-regex-hints.md)
- [x] Add Windows Terminal-style named profiles for shells and SSH hosts.
  Allow a profile to set the launch command, directory, appearance, and
  label. Make profiles available to the palette, templates, and CLI.
  [Verification, on Linux](evidence/2026-12-07-launch-profiles.md)

## Automation and sessions

- [x] Add profile-aware window targeting and richer workspace queries to
  the control CLI, informed by Windows Terminal's `wt --window`,
  Kitty's `kitten @`, and Alacritty's live-instance controls.
  [Verification, on Linux](evidence/2026-12-07-profile-control.md)
- [x] Extend the versioned Lua API with tab/window events and workspace
  actions where real scripts require them. Compare event lifecycles with
  WezTerm and Rex and keep render extensions independent.
  [Verification, on Linux](evidence/2026-12-07-workspace-lua.md)
- [x] Send text to and read text from a pane over the control socket
  (`send-text`, `get-text`), matching `wezterm cli` and Rex's `send` and
  `capture`. [Audit](evidence/2026-12-12-scripting-audit.md). The live macOS
  round trip runs in the on-demand "Cocoa workspace automation" workflow.
- [x] Remaining scripting gaps from the audit: a pushed event stream
  (waiting `events` reads and `kiwi ctl NAME subscribe`) with focus, pane,
  title, directory, bell, process and command events; OSC 1337 user
  variables; a self-describing API (`api list|describe|call`, JSON Schema);
  and in-app Lua hooks (`script = PATH`) whose actions keys and palette
  entries reach as `lua:NAME`, which covers keys that send text or run
  commands. [Follow-up](evidence/2026-12-12-scripting-audit.md#follow-up-2026-12-15).
  The live macOS check passed in the "Cocoa workspace automation" workflow.
- [x] Evaluate a first-class local and remote multiplexer after qualifying
  the tmux picker and recovery workflows. Compare WezTerm's domains and
  Rex's session server, including stable identity, reattachment, and
  restart behavior for shells and foreground TUI applications.
  [Evaluation and verification, on Linux](evidence/2026-12-07-multiplexer-evaluation.md)
- [x] Add opt-in local Zellij reconnect and explicit resurrection, and
  checkpoint local tmux window/split layouts for recovery with fresh shells.
  [Verification, on Linux](evidence/2026-12-07-session-recovery.md)
## Desktop platform coverage

| Feature | Current state |
| --- | --- |
| Command palette | Native AppKit panel |
| Scrollback Find and per-block Command Output controls | Native AppKit search field and controls over WGPU output. Kiwi-drawn controls in tight panes |
| Compose Command, Browse Command Blocks, Result Table | Native AppKit editor and tables |
| URL hints, scrollback scrollbar and split dividers | AppKit badges, scrollbar and divider handles using the shared pane model. The scroll bar was checked from screenshots; the rest needs live verification |
| Font zoom | Command+Plus/Minus and Command+Scroll per native tab. Command+Scroll needs live verification |
| Copy and paste feedback | Native AppKit confirmation with live configuration toggle |
| Reusable workspace launch templates | Native AppKit pane review and save, plus CLI launch |
| Tabs and live pane moves | Native AppKit tab groups at the top with drag reorder and detach. Physical drags need verification |
| Reconnect to Session | Searchable AppKit picker for local tmux and Zellij and configured SSH tmux. Zellij reattach and explicit saved-layout restore verified through real PTYs ([evidence](evidence/2026-12-08-zellij-restore-macos.md)); a real remote host is untested |
| Named launch profiles | AppKit profile picker and explicit native tab launch |
| Lua workspace automation | AppleScript and a same-user control socket, with AppKit tab actions and group metadata |
| Kitty OSC 5522 | Bounded AppKit MIME transfers and one-use rich paste |
| Kitty OSC 72 drops | Programs receive drag position, drop and `text/uri-list` or `text/plain` data. Protocol tested headlessly; live drag pending. A crash this bridge caused when a second window opened was found by the live workspace check and fixed in `5f99e4ad`. Starting drags and remote files not implemented |
| Drop-down quick terminal | Disabled |

## macOS parity pass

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
  at the top (2026-12-15).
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

On the next MacBook session, record the revision, macOS version,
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
