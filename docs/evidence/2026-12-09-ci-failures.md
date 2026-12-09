# CI failures, 2026-12-09

This note investigates the failing GitHub Actions runs on `main` at `04736b74`
(2026-12-07), checked from a MacBook Pro. Nothing was pushed, so no fix below
has run on GitHub yet.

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

## macOS CI: diagnosed, not fixed

Both macOS jobs (Intel and Apple Silicon) failed in **deterministic and PTY
application checks** on `kiwi_ssh_checks_the_tmux_server_generation_for_picker_attachments`.

- **What happens:** the first `--attach-existing 25:1700000000:2` call exits
  non-zero and prints nothing.
- **Locally:** the identical code passes under macOS `/bin/sh` (bash 3.2),
  Homebrew bash 5 (which CI puts first on `PATH`) and dash.
- **Change made:** the test now reports the script's exit status and combined
  output (`7d57dffb`), so the next CI run will show the cause.

Earlier macOS runs failed on different checks:

- `a_window_of_resistant_children_uses_one_shutdown_grace_period` (`make test-pty`)
  failed on 2026-12-05.
- `scroll-framebuffer-smoke` failed once.

These look like timing flakes on hosted runners and have not been reproduced
locally. `make test` (848 tests) passes on this machine.
