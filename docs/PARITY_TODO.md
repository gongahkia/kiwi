# Terminal parity backlog

Kiwi is macOS only for now ([ADR 0052](adr/0052-macos-only.md)). Preserve
ordinary shell and terminal application behavior, and use measured performance
when deciding whether to adopt implementation changes by default.

## Next

The agreed new features, their order and the reasoning are in
[Next features](NEXT_FEATURES.md). The rest, in suggested order:

1. **Desktop behavior that needs a person.** A real Chinese, Japanese or Korean
   input method, trackpad gestures, and moving windows between two displays.
   The rest is covered by `make cocoa-input-e2e` ([notes](evidence/2026-12-30-macos-input.md)).
2. **Scroll bar and key modes by hand.** Hover the scroll bar thumb, try a
   light theme, and change the system scroll bar setting while Kiwi is open
   ([notes](evidence/2026-12-30-macos-scroll-bar.md)). Try an input method
   inside a key mode.
3. **Accessibility.** The external client needs an existing Accessibility
   grant, and VoiceOver needs a person, also for the panels
   ([what to listen for](evidence/2027-01-02-panels-and-display-settings.md)). Commands are under
   [MacBook verification](#macbook-verification-on-resume).
4. **Smaller CLI items** from the [Rex audit](evidence/2026-12-16-rex-audit.md):
   distinct exit statuses, shell completion, and sending a named key.
5. **Session picker against a real remote host** listed with
   `session-ssh-host`: attach, and see what happens when the session is killed
   before attaching. [Notes](evidence/2026-12-07-session-recovery.md)
6. **Stock Yazi inside tmux** (open item below).

7. **Large pastes that are echoed.** 256 KiB into a program that echoes it
   takes 1.3 to 2.1 s, down from over 3 s; without an echo it takes about
   0.5 s. The rest is host work per turn. See the
   [paste note](evidence/2026-12-30-large-paste.md).

8. **Flaky `popular-lazygit` in macOS CI.** lazygit 0.68.0 exited with an error
   on `a806fd59` and `81ed1697` and passed on the runs between. The cause is
   unknown; a failure now prints the exit status and last screen.

9. **Native look and feel, live.** Drag to merge, the progress line, outline
   cursor, tab names and the glass have not been seen in a window yet. Run
   `./script/desktop-workflow-smoke --merge-only` first, then drag by hand. See
   the [polish note](evidence/2027-01-01-native-polish.md) for what is open.

   Also unseen: ambient mode drifting, and the mascot in a pane, the title bar and the
   notch ([note](evidence/2027-01-01-ambient-and-mascot.md)).

10. **Search in very long history.** The fixed work limit stops a literal search
   after about 45,000 lines of 180 characters, and complex regexes sooner. See
   the [compact history note](evidence/2026-12-31-compact-history.md).

10. **Notes and comparing texts in a live window.** Run `make notes-check`, which was
    written without being run. By hand: dragging, find, spelling, VoiceOver and input
    methods ([note](evidence/2027-01-01-notes-and-compare.md)).
11. **The browser preview in a live window.** Run `make browser-check` again: its steps for find, errors,
    before and after, signing in and projects have not been run. By hand: dragging its edge, a second
    display, signing in to a real site, also through its own window, the slider, VoiceOver and the packaged app
    ([note](evidence/2027-01-01-browser-preview.md#not-verified)).

12. **Everyday features in a live window.** Run `make feature-checks`; all nine passed without
    showing windows. What is left is in the
    [reliability note](evidence/2027-01-02-reliability.md#still-open).

### Closer to Ghostty on macOS

From comparing Ghostty's [settings](https://ghostty.org/docs/config/reference)
and [key actions](https://ghostty.org/docs/config/keybind/reference) with
Kiwi's code on 2026-12-31. Option as Alt, paste protection, secure keyboard
entry, copy and paste, and cursor, contrast, padding and font settings are done
([notes](evidence/2026-12-31-input-and-safety.md)). In order:

1. **Quick terminal**: built and passing its live check. The steps by hand are
   in the [notes](evidence/2026-12-31-quick-terminal.md#not-verified).
2. **Menu bar item and project spaces**: built and passing their live checks.
   The steps by hand are in the [notes](evidence/2026-12-31-menu-bar-and-projects.md#not-verified).
3. **Pane overview and peek**: built and passing their live check. The steps by
   hand are in the [notes](evidence/2026-12-31-overview-and-peek.md#not-verified).
4. **Folding and pinned commands**: built and checked in a window. The
   [open checks](evidence/2026-12-31-folds-and-pins.md#not-verified) remain.
5. **Mac app behavior.** Stay open after the last window closes, reopen from the
   Dock, and a Dock menu. Recheck the
   [December 9 audit](evidence/2026-12-09-macos-native-audit.md) first.
6. **Looks.** Background blur, a background image, and a full-screen action.
7. **Output speed and memory.** Ghostty is the minimum
   ([comparison](evidence/2026-12-31-ghostty-comparison.md#after-the-fixes), from before
   the [January 2 work](evidence/2027-01-02-speed-and-memory.md)). Repeat it on a quiet
   Mac first: `script/debug compare --trials 5`. Known to be left:
   - Short prints: a screenful costs about 3.7 M instructions, mostly to encode rows that
     leave the screen and to clear them. Rows unchanged since the lane showed
     them could be copied to history, if every write to a row is sure to be noticed.
   - LuaJIT rarely gives memory back to macOS, so a pane's peak stays until Kiwi quits.
   - Loading Lua source is about half of startup's module cost. Bytecode would take a
     sixth of that, but is tied to the LuaJIT version, which Homebrew changes.
   - Speed must not cost reply time under load: CI's saturated `bench-interactive` runs show it.
8. **A signed, notarized app and automatic updates.** Needs a paid Apple
   Developer account.
9. **A rare stall in the browser preview.** Kiwi sometimes stops answering after Command-Option-O in a page's own
   window; see the end of `docs/evidence/2027-01-01-browser-preview.md`. Read `*.no-answer.txt` when it happens again.

Done from the Rex audit: pane zoom, directional focus and resize in the
control API; OSC 9;4 progress and OSC 7501 program status (revision 0.4) as
tab marks, `list` fields and events, with a Dock badge and optional
notifications and sound ([notes](evidence/2026-12-30-program-status-alerts.md)); key modes; undo close; and pane swap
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
- [ ] Ghostty-style quick terminal. Built for macOS; live check passes, a real
  key and full-screen apps untested. [Design and open checks](evidence/2026-12-31-quick-terminal.md)

- [ ] Rewind: built and passing its live check.
  [Design and open checks](evidence/2026-12-31-rewind.md#not-verified)
- [ ] A theme change shows default-coloured inverted text on screen (and in
  history) uninverted: `refresh_palette_cell` in `state.lua` and `resolved` in
  `history_codec.lua` ignore the inverse flag. Found while building rewind.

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
- [x] Compare a command's output with its previous run in the same pane, and
  record the exact command line from zsh, fish and Nushell. Bash still uses the
  echoed line. The live window step is written but has not run.
  [Notes](evidence/2026-12-31-compare-runs.md)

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
- [x] Clickable output: list the files, commits and other items in any
  command's output, with keys to act on them, built-in lists for git and common
  tools, and `kiwi.view` in hooks. The step in `make cocoa-input-e2e` has not
  been run yet. [Notes](evidence/2026-12-31-command-views.md)
- [x] Every setting applies live and every feature is reachable from scripts, with
  permissions, Lua extensions and MCP. [Notes](evidence/2027-01-01-programmable.md)
- [ ] See the parts of it that need a window: script lines in the right-click menu, script text in the
  title, `notify`, and `show` for each part of Kiwi.
- [x] Menus of their own for scripts, `run-command` and `send-keys`, and a control socket that survives
  broken and abandoned requests. Tried with Claude Code and Codex. [Notes](evidence/2027-01-02-agents-and-control.md)
- [x] AppleScript objects and commands from the control API. [Notes](evidence/2027-01-02-agents-and-control.md#applescript)
- [ ] Script Kiwi from another app, such as Script Editor or Shortcuts, in a real window: macOS's question
  and its answer have not been seen.
- [ ] A setting for `--control NAME`, so that a Kiwi opened from the Dock can listen. Off by default; the
  owner decides, because every program of the same user could then use it.
- [ ] Command views: match on the exact command line. Zsh can send it with the
  OSC 133 `C` mark; Kiwi drops it and reads the command from the screen.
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
| Drop-down quick terminal | AppKit panel with a global key, kept warm while hidden. Needs live verification |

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
- [x] Verify Cocoa pane controls, modifier-wheel zoom, selection, and keyboard focus live
  with `make cocoa-input-e2e` ([notes](evidence/2026-12-30-macos-input.md)).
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
- [x] Run the live workflows on a MacBook for Cocoa keyboard input, clipboard,
  tab groups and splits ([notes](evidence/2026-12-30-macos-input.md)).
- [ ] Try a real input method and physical multi-display behavior by hand.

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
