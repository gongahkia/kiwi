# CI failures, 2026-12-09

This note investigates the failing GitHub Actions runs on `main` at `04736b74`
(2026-12-07), checked from a MacBook Pro. Nothing was pushed, so no fix below
has run on GitHub yet. Everything was pushed later the same day; see below.

## Linux CI: fixed locally

The **test without native graphics libraries** step stopped in `make test-core`
on `regex_path_hints_use_the_local_file_opener_with_the_pane_directory`.

- **Cause:** `Hyperlink:activate_path` loaded the native PTY bridge
  (`kiwi.process.pty`) just to resolve the pane's local directory. The core
  runner forbids native loading.
- **Fix:** the hostname and local-path helpers moved to the native-free
  `kiwi.process.local_directory` (`3783a9da`).
- **Locally:** `make test-core`, `test-regex-oracle`, `test-interactive-bench`
  and `test-interactive-budget` now pass. That covers all of the first Linux
  step.
- **Not verified:** the later Linux steps. GTK, Wayland/X11, the sanitizer
  watchers and software Vulkan cannot run on macOS. They may have their own
  failures, hidden until now because the first step stopped the job.

## kiwi-ssh picker attachment: fixed

After the Linux fix, Linux and both macOS jobs failed on
`kiwi_ssh_checks_the_tmux_server_generation_for_picker_attachments`. The added
diagnostics (`7d57dffb`) showed `--attach-existing` exiting 1 with no output.

- **Cause:** under `set -e`, `kiwi-ssh` looked up the compiled terminfo with
  `terminfo_entry=$(find ...)`. When the directory did not exist yet, `find`
  failed and the script exited silently, even with `--no-terminfo`. CI runs
  these checks before `make terminfo`; this MacBook already had
  `.build/terminfo`, so the check passed locally.
- **Fix:** a missing terminfo directory is no longer fatal. Setup still reports
  "missing compiled terminfo" when it needs the entry. The test now points
  `KIWI_TERMINFO` at a missing directory, and it fails without the fix.

Earlier macOS runs failed on different checks:

- `a_window_of_resistant_children_uses_one_shutdown_grace_period` (`make test-pty`)
  failed on 2026-12-05.
- `scroll-framebuffer-smoke` failed once.

These look like timing flakes on hosted runners and have not been reproduced
locally. `make test` (848 tests) passes on this machine.

## After the first push

With the `kiwi-ssh` fix, Apple Silicon passed. Two failures remained:

- **Linux `integrated_zsh_inserts_runs_and_captures_multiline_output`:** this
  check was reached for the first time. Ubuntu's `/etc/zsh/zshrc` runs
  `compinit`, which stopped at "insecure directories" on the runner. The test
  shell now sets `skip_global_compinit=1`, Debian's opt-out, since the test
  needs no completion.
- **Intel `scroll-framebuffer-smoke`:** this is the earlier flake again. No
  frame was captured within 5 s, while the GUI smokes before it passed. The
  readback deadline is now 20 s, and a timeout reports the render count, the
  last render result and the number of samples. It passes locally; the
  runner's cause is unconfirmed.

## After the second push

- **Linux `primary-selection-smoke` (GLFW/X11):** this step last ran on 22 Nov.
  Since the pane-insets change (`9a6907cf`, 4 Dec), terminal content starts
  inside an inset, but the smoke still clicked at pixels measured from the window
  corner. Its drag began in the inset, so no selection was published. The smoke
  now measures from the projected pane viewport. This is not verified locally,
  because the smoke needs Linux and Xvfb.
- **Intel `scroll-framebuffer-smoke`:** the new diagnostics showed 531 renders,
  all "surface occluded", with no frame presented. The same smoke failed the
  same way on 5 Dec. The bare test window is never activated, unlike Kiwi's own
  windows, so the smoke now asks for focus while the surface stays occluded.
- **Apple Silicon `desktop-workflow-smoke`:** Kiwi quit with status 1 while the
  smoke restored the window. It passed on the previous push and twice locally.
  CI does not upload Kiwi's log, so the smoke now prints the end of that log
  whenever Kiwi quits with an error.

## After the third push

- **Apple Silicon soak, RSS growth 130.9 MiB over a 64 MiB budget:** RSS rose
  steadily for the whole 60 s soak, while scrollback stayed at its limit and
  the Lua heap was flat. A local `heap` diff under styled Unicode output showed
  about 3,000 new ~9 KiB `CFString`s and 16,000 `NSValue`s in 30 s.
  `kiwi_accessibility_update` copied the visible text and ranges into
  autoreleased objects on every update, and `kiwi_cocoa_notification_take_click`
  built an autoreleased key on every loop turn. Lua calls both outside any
  AppKit event dispatch, so no pool ever drained them. Each now has its own
  `@autoreleasepool`. Local malloc growth fell from about 31 MB per 30 s to
  about 2 MB per 40 s; the rest is Metal resource lists. The leak predates the
  frame pacer: the 21 Nov soak grew 19 MiB for 4.4 MB of output. The pacer
  multiplied soak throughput, so the same leak per byte now exceeds the budget.
- **Intel `scroll-framebuffer-smoke`:** still "surface occluded" for all 584
  renders, even with focus requests.
- **Linux `gtk-atspi-smoke`:** under sway, the child never redrew its multiline
  fixture after the `r` key. This check has not run since 22 Nov.

## After the fourth push

- **macOS CI is green on Intel and Apple Silicon** at `30feaa68`. That run
  includes the autorelease fix and the 60 s soak, and the moved Intel scroll
  smoke window was no longer occluded.
- **Local `make cocoa-smoke` on this MacBook:** every smoke passed until
  `script/cocoa-automation-smoke`. That script validates `Kiwi.sdef` with
  `sdp`, which needs full Xcode, and this machine has only the Command Line
  Tools. This is an unsupported local dependency, not a failure; hosted macOS
  runners have Xcode. `script/release-check` needs `sdp` too.
- **Linux `gtk-atspi-smoke` under sway:** after `r`, the exposed text was still
  only `kiwi-atspi-ready`, the fixture's title. Either the key did not reach the
  child or the redraw did not reach AT-SPI.

### Reproduced in an Ubuntu 24.04 container (sway headless, wtype)

Docker on this Mac ran the CI package set, built GLFW and the GTK host, and
reproduced the timeout. There were three separate causes, all from GTK
changes made on 5 to 7 Dec after this smoke last ran:

1. **The smoke found the wrong node.** The native tab bar labels each tab with
   the window title, so the first accessible node named `kiwi-atspi-ready` was
   the tab label, not the terminal. The child did receive `r`; the smoke was
   reading the label. The smoke now also requires the terminal's text role.
2. **Tree walks hit their bound.** Native tab, palette and Find widgets add
   hundreds of accessible nodes, so the walks now allow 4,096 nodes instead of
   256.
3. **A real bug: the command palette closed on the first keystroke under
   Wayland.** Each `wtype` call adds a new virtual keyboard, and sway briefly
   takes focus away from the palette while it does. The palette closed itself on
   any focus loss. It now waits 200 ms and closes only if focus has not come
   back. An input method switch can move focus the same way, so this could hit
   real users too.

With those fixes the wgpu and GL variants pass in the container. The two X11
Orca variants were not run locally because Orca is not installed there.

## After the fifth push

- All four AT-SPI smokes passed in CI, including both X11 Orca variants.
- **`gtk-ime-wayland-smoke` failed at "Find composition produced no
  preedit".** Find became a native GTK search entry on 6 Dec (`04743771`). The
  entry has its own input context, so an engine's preedit now stays inside the
  entry and never reaches Kiwi's terminal preedit state, which is what the
  fixture reported. The Find phase now asserts what crosses into Kiwi:
  - the query never holds the raw pinyin letters;
  - the commit gives `你好`;
  - Escape during a later composition leaves Find open with its query intact;
  - nothing reaches the PTY.

  The Ubuntu 24.04 container passed all four CI variants of this smoke: wgpu,
  GL, and GL with native tabs, all three with the fixed IBus 1.5.31 client and
  `IBUS_ENABLE_SYNC_MODE=1`, plus the hybrid variant with the system client.
- Without `IBUS_ENABLE_SYNC_MODE` and with Ubuntu's IBus 1.5.29 client, the
  smoke stops at "Escape did not cancel preedit". That is the known upstream
  bug `script/build-ci-ibus-client` works around (ibus/ibus#2596), and CI does
  not run that combination.

## Result

At `1f021f3f`, Linux CI and macOS CI passed every job: Linux core, check and
release artifact; macOS Apple Silicon check, Intel daily-driver compatibility
and the Apple Silicon release artifact. The Ubuntu container also passed
`make release-check` before that run.
