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

