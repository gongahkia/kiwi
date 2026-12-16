# Testing Kiwi

Run from the repository root. The product is the terminal application; tests
exercise internal models, native boundaries and user-visible behavior.

| Command | Dependencies | What it verifies |
| --- | --- | --- |
| `make test-core` | LuaJIT, standard shell utilities | Headless core suites plus CLI help/version/error paths. The runner disables `ffi.load` so installed graphics libraries cannot hide an accidental dependency. |
| `make check` | Documented native build dependencies and C compiler | Complete Lua suite, seeded parser fuzzing, real PTYs, C readiness watcher, terminfo contract, CLI behavior and syntax of every Lua file. |
| `make desktop-transition-smoke` | Linux GTK, Sway, wtype, D-Bus, Vulkan/GL drivers | Isolated virtual-output scaling/movement/removal/power and process-resume checks on WGPU and GL, with real keyboard/PTY and acknowledged frame geometry. Does not simulate physical hotplug or system sleep. |
| `./script/suspend-smoke --host glfw --report /tmp/suspend.json` | Linux, the laptop's live Wayland session and user-initiated system sleep | Opens a real WGPU window, acknowledges a fixed PTY token, waits for the user to suspend and resume the laptop, then requires a fresh PTY reply/presentation with matching child/grid/drawable/font geometry within two seconds of the observer noticing resume. Add `--host gtk` for GTK/WGPU. Uses the CLOCK_BOOTTIME minus CLOCK_MONOTONIC change to distinguish system sleep from a process pause. It never initiates sleep; no sleep before the deadline is a failure. Excludes panel readback and external monitors. |
| `./script/gtk-atspi-smoke --report /tmp/atspi.json` | Linux GTK, Sway, wtype, Python GI/AT-SPI and D-Bus | External text/range/caret/selection queries, event behavior, keyboard input and command-palette focus. Add `--presenter gl` for the GL path. |
| `./script/gtk-ime-wayland-smoke --report /tmp/ime.json` | Linux GTK, Sway, wtype, IBus/libpinyin and D-Bus | Real composition/commit/cancel, Kitty encoding, Find and focus-return checks with exact PTY bytes. Add `--presenter gl` for GL. Uses the unmodified system engine resource, owns its service process group and cleans up only its private portal mounts. |
| `./script/gtk-atspi-smoke --backend x11 --orca --report /tmp/orca.json` | Above Python/native dependencies, Orca 46 or 51, Xvfb, xauth, Openbox and xdotool | Real Orca reading commands and generated speech for a Unicode terminal line, palette focus and exact vi selection, on a private X11 desktop. Detects the supported Orca CLI and configures a private profile. Add `--presenter gl` for GL. Excludes audio, braille, flat-review geometry and physical keyboard qualification. |
| `make test-applications` | Native build, Python 3, Bash, Zsh, fish, Vim, Neovim, tmux, less, system top | Eleven real-program workflows, independent saved-file assertions, job control, resize, parser diagnostics and chunk-invariant replay. Optional explicit Nushell case; no display is needed. |
| `make test-popular-applications` | Native build, Python 3, and any of htop, btop, fzf, git (delta optional), man, Neovim, starship, Emacs, Helix, lazygit and yazi | Eleven workflows with popular terminal applications, each used as a person would: open, act, resize where relevant, save or select, then quit. Every escape sequence Kiwi does not understand is named; any not explained in `src/kiwi/compatibility/popular_known_gaps.lua` fails the case. Missing programs are reported as skipped, or fail with `KIWI_POPULAR_REQUIRE=1`. No display is needed. |
| `KIWI_FRESH_INSTALL=1 ./script/readme-install-test` | A disposable machine or container: clean Fedora 43, or macOS with Homebrew | Follows the README install recipe for the platform exactly as written, then launches Kiwi with `make run` and requires the shell inside it to run. Refuses to run without `KIWI_FRESH_INSTALL=1` because it installs system packages. |
| `make test-ssh-applications` | Native build, Python 3, OpenSSH client/server/keygen, Bash, Neovim, tmux, less | Real authenticated loopback SSH, remote shell/editor input, resize through SSH/tmux, disconnect/HUP cleanup, replay, and reattachment to the same shell through `kiwi-ssh --no-terminfo --session`. |
| `make test-pty` | Native build, terminfo, Python 3, Bash/Zsh/fish/Nushell and tmux/Zellij optional | Real PTY lifecycle, resize, terminal replies, command editing and output capture. Verifies shell state on reattach with installed multiplexers. On macOS, a headless PTY verifies rich paste through a private Cocoa pasteboard. |
| `make test-cocoa-pasteboard` | macOS, Objective-C compiler and AppKit | Private pasteboard format mapping, binary bytes, change counts and transfer bounds. Opens no windows. |
| `make test-cocoa-control` | macOS, native build, Python 3 | Real CLI and local control listener, packet bounds, incomplete-client timeout, duplicate names and socket cleanup. Opens no windows. |
| `./script/gtk-command-output-e2e --events-and-hooks` | GTK/WGPU build, terminfo, Bash, Sway, wtype, D-Bus | A live GTK window on private headless Sway: waiting event reads, subscriptions, user variables, Lua hooks, a `lua:` key binding, directory, command, pane, process-exit and window-focus events, OSC 7501 program status and OSC 9;4 progress, pane zoom, directional focus and resize by ID, a key mode entered and left by key, and undo close by key and by API. Needs no screenshots or OCR; Linux CI runs it. |
| `make test-control-events` | Linux or macOS, native build, Python 3 | Real control socket and CLI: API description, schema rejection, waiting event reads, deadline expiry, `subscribe`, the waiting-client cap and a client leaving while it waits. Opens no windows. |
| `make test-cocoa-pane-gesture` | C17 compiler | Drag threshold, reversal, cancellation and release. Opens no windows. |
| `./script/cocoa-qualification --output DIR` | macOS, prerequisites for `make check` | Runs the headless gate and writes its log, source revision, architecture, and macOS version. Add `--compatibility` for headless application and loopback SSH workflows, or `--desktop` for the live workflows. Use `--plan` to print the commands. |
| `make command-tools-smoke` | Native WGPU host and desktop | Presents the inline block browser, result table and editor through the GPU renderer. Also exercises command-output search and return to the original pane. Reports first presentation and teardown timing. |
| `./script/gtk-command-output-e2e` | GTK/WGPU build, terminfo, Bash, Sway, wtype, D-Bus, grim, Tesseract with English data, wl-clipboard | Exercises native Compose insert, run and cancel, streaming Result Table filtering and copy, scrollback Find and regex, and command block selection. Checks the command pager through resize and exact full-output copy using an 840-line Bash log on private Wayland workspace 5. |
| `make desktop-workflow-smoke` | macOS GUI session, Python 3, native build | AppKit Find and Command Output with a live split and PTYs, native composer and tables, pane swap/cancel and divider input, live tab detach and reattach, palette dispatch, and relaunch into two tab groups and a detached window. Saves programmatic resize and presentation evidence under `.build/desktop-workflow`. |
| `make cocoa-command-tools-e2e` | macOS GUI session, Python 3, native build | Drives AppKit controls with live split PTYs. Verifies multiline Compose insertion and execution, block and streaming result tables, private clipboard feedback and reload, and reopening a saved split template in a fresh Kiwi process. |
| `make cocoa-parity-e2e` | macOS GUI session, Python 3, tmux, native build | Drives AppKit pane controls, an isolated tmux reconnect and named profile, rich one-use paste through a real PTY, AppKit tab reorder and detach/reattach, and moving a live split pane into its own window. |
| `make cocoa-workspace-e2e` | macOS GUI session, Python 3, native build | Drives the CLI and a Lua client against AppKit tabs and live PTYs. Checks zoom, imported configuration reload and recovery, regex hint copying, saved scrollback and command blocks, and history opt-out. Types into one split pane while its sibling floods styled Unicode, then closes the split tab and requires both shells to exit. Records those latencies. Reports in `.build/cocoa-workspace-e2e/`. |
| `make cocoa-graphics-e2e` | macOS GUI session, Python 3, native build, optional `kitten` and Chafa | Metal framebuffer pixel checks for PNG, GIF, APNG and relative Kitty placements. Also checks installed graphics clients using a generated red fixture. Logs in `.build/cocoa-graphics-e2e/`. Set `KIWI_REQUIRE_GRAPHICS_CLIENTS=1` to require both clients. |
| `make scroll-framebuffer-smoke` | Native WGPU host and desktop | Compositor readback of clipped 5- and 15-pixel history strips, a whole-row reveal, and return to live output. |
| `make bench-command-tools` | Native clock and fonts | Measures result streaming, command-output search and filtering, time to the first in-memory view, retained Lua heap, and scroll layout CPU with and without row reuse. |
| `make test-pty-watch` | C17 compiler, POSIX pthreads | One-shot notifications, no byte consumption, rearm, descriptor replacement, EOF and worker shutdown. |
| `make interaction-smoke` | Native build and a graphical desktop | Live splits, directional focus, divider resize, zoom, font reset, search and close through native action dispatch. |
| `make pty-wake-smoke` | Native build and a graphical desktop | Readable child output wakes the host before a deliberately long event timeout. |
| `make cocoa-smoke` | macOS desktop and native build | Private pasteboard, IME/accessibility bridges, menus, tabs, multi-window session movement, layout restore and development app launch. |
| `make release-check` | Packaging tools and native environment | Reproducible archives, checksums, metadata, extracted launcher and macOS app launch. |

Individual suites can be run without loading unrelated tests:

```sh
LUA_PATH='src/?.lua;src/?/init.lua;;' luajit src/kiwi/test.lua workspace interaction_actions
CFLAGS='-fsanitize=address,undefined -fno-omit-frame-pointer' make test-pty-watch
CFLAGS='-fsanitize=thread -fno-omit-frame-pointer' make test-pty-watch
CFLAGS='-fsanitize=address,undefined -fno-omit-frame-pointer' make test-file-watch
make configuration-reload-smoke
```

The runner sorts test names for repeatable failure order. A failed test stops
the run and returns nonzero. Unknown suite names are errors. The core target
is a fast subset; image decoding, font shaping and native hosts still require
the complete suite.

Shell-script and PTY tests report explicit skips for missing optional shells.
Linux CI requires Bash, Zsh and fish through `KIWI_REQUIRE_SHELLS`, and both
Linux and Apple Silicon CI require tmux and Zellij through
`KIWI_REQUIRE_MULTIPLEXERS`; `script/install-ci-zellij` installs the pinned
Zellij release. Both macOS
jobs also require Nushell, run the bracketed-paste test with Homebrew Bash, and
exercise the guard with the system's older Bash. A required missing shell fails.
Test subprocesses record and validate exit status independently of LuaJIT's
`io.popen():close()` behavior.
SSH helper tests use explicit local stubs and cannot fall back to the user's real
SSH client.

The command composer PTY tests launch each supported shell through Kiwi's normal
shell integration in an isolated configuration directory. They paste a Unicode
multiline draft, verify it stays unexecuted until Enter, check the resulting file
byte for byte, and read the completed command region. Bash before 4.4 exercises
the guard for shells without bracketed paste. The Zsh case also checks that a
foreground `less` session prevents submission and that quitting restores the
prompt. A separate PTY case streams `kiwi --table` through the terminal parser.
The image helper case uploads a multi-chunk PNG via `kiwi-image`, requires the
terminal's placement reply, and reuses that image at a second grid position.
A shutdown case uses a separate foreground process group and a second live
PTY to verify that the job receives HUP and that sibling input still succeeds
before the resistant shell is reaped.
With Zellij installed, the PTY suite creates a private running session, verifies
CLI discovery, and reconnects to the same shell PID and environment after
detaching the original client. It checks that the saved layout marks a command
as suspended after server exit, and that Kiwi rejects a regular attach to the
saved layout. It then restores the layout with `--restore-session` and requires
both panes without rerunning the shell or the suspended command. The fixture
owns its sockets and cache and passes its configuration through
`ZELLIJ_CONFIG_DIR`. Zellij 0.45.1 ignores layouts when the configuration comes
from `ZELLIJ_CONFIG_FILE` or `--config`. See the
[restore evidence](evidence/2026-12-08-zellij-restore-macos.md). Set
`KIWI_PTY_TESTS` to a Lua pattern, for example `KIWI_PTY_TESTS=zellij`, to run
only the matching PTY tests.

Run `./script/desktop-workflow-smoke --native-find-only --report .build/macos-resume/native-find.json`
for the focused AppKit workflow after building with `make native terminfo`.
Set `KIWI_DESKTOP_SCREENSHOTS` to a directory to save a window capture at
each reviewed step (Find, command output, composer, command blocks, URL hints,
split divider and pane-drag target). Capture needs Screen Recording permission
for the process that runs the script; without it the script prints
`screenshot NAME unavailable` and continues.
The Cocoa desktop workflow sends process-local AppKit key and pointer
events, commits marked text through the field editor, and uses a private
pasteboard for query paste. It checks selection, search results, output
filtering and copy, pane focus restoration, and that native editing adds no PTY
input. This exercises AppKit's field editor without driving a system IME or
changing the user's clipboard. Run `make cocoa-command-tools-e2e` for the
complete focused workflows. It writes a pass or failure JSON report, an
application log per launch, and a JSON-lines timeline with window IDs,
operation names and timings in `.build/cocoa-command-tools-e2e/`. The
timeline omits draft, clipboard, and fixture command payloads.

Run `make cocoa-parity-e2e` from an active macOS desktop to exercise the pane
controls and session workflows. The fixture uses a private pasteboard and
isolated tmux server. Its report and event log are in `.build/cocoa-parity-e2e/`.
For resize and tab transitions, the desktop fixture records the requested
logical size, presented geometry, AppKit content and backing sizes, and window
selection and focus state. Tab reorder and tear-out use process-local AppKit
operations. Physical drag gestures and changes between displays require manual
verification.

Keep Kiwi frontmost during the Cocoa desktop workflows. If another
application takes activation, a covered Kiwi window receives no Metal
drawable and stops presenting, so cross-window steps time out. Failure
states record `appkit.active` and `key` for this reason.

Graphical smokes are bounded and use controlled workloads. The new interaction
smoke disables saved-layout restore and persistence. The layout-restore smoke
uses a temporary layout path and a temporary default shell; explicit command
launches intentionally do not restore saved layouts. The host-wake smoke creates
one temporary window and does not touch the user's clipboard or workspace file.
The configuration-reload smoke owns temporary configuration/theme files and
drives automatic save, error/recovery and opt-out/manual-retry paths through a
real WGPU window, retaining the child output across reflow.

Linux graphical checks are in the existing self-hosted desktop qualification
workflow. Adding those gates is not evidence that they have run. The macOS
workflow includes interaction and host-wake gates on Intel and Apple Silicon.

Ubuntu 24.04 CI builds checksum-pinned GLFW 3.4 in a private prefix, with both
X11 and Wayland enabled. Its `PKG_CONFIG_PATH` and `LD_LIBRARY_PATH` are shared
by subsequent build/test/package steps. The distribution's GLFW 3.3 cannot
provide Kiwi's runtime platform-selection API. The README describes the same
setup for local builds; the helper does not upgrade the system library.

## Interactive application regression gate

`make test-applications` starts programs in a temporary working/configuration
directory with isolated editor settings and dedicated tmux sockets. It fails
when a requested application is unavailable; there are no implicit skips.
For focused debugging after building native/terminfo dependencies:

```sh
KIWI_INTERACTIVE_APPS=vim,tmux-nvim ./script/test-applications
KIWI_INTERACTIVE_APPS=fish,nu ./script/test-applications
KIWI_INTERACTIVE_ARTIFACTS="$PWD/.build/application-trial" ./script/test-applications
```

The default eleven workflows exercise Bash/Zsh/fish line editing, Unicode paste,
resize and foreground-job interruption; Vim/Neovim Unicode insertion and
saved-file contents; Neovim inside tmux; tmux split/resize/zoom/close; less
search/page navigation; and system top filtered to its own process. When
macOS installs `/usr/bin/top` setuid, that fixture uses `TERM=xterm-256color`
because privileged curses ignores the project-local terminfo directory.
Special keys and paste pass through the application's encoders. Readiness is observed
from terminal output, saved files and foreground process groups, with bounded
deadlines. Vim runs in normal Vim mode (`-N`) with user configuration disabled.
Its version must identify Vim: on Linux the runner selects `vim.basic` if the
system `vim` alternative invokes another editor. Set `KIWI_INTERACTIVE_VIM` to
an explicit executable when needed. Substituting Neovim fails the Vim case.
The explicit `nu` case exercises the same shell workflow with Nushell. The
foreground job uses `/bin/sleep` so shells with different builtin sleep syntax
all exercise external process-group interruption.

The `workflow` case keeps one Bash PTY alive through Neovim, less, Vim and
less again; `tmux-workflow` runs the Neovim/pager sequence inside a persistent
tmux shell. Each editor saves exact Unicode text and observes SIGWINCH, and each
pager searches, resizes and pages before returning to the shell. After each
application the test checks screen selection and keyboard, mouse, focus,
synchronized-output and bracketed-paste modes against the initial shell state,
then executes a fresh pasted shell command. Screen selection is compared
semantically because resize may replace its backing storage. Readiness markers
are assembled by the editor, so echoed shell commands cannot satisfy them.

A bounded Python child then queries cursor position and device attributes through
the same PTY. Direct sessions push/query Kitty flags 1/2/8/16, receive encoded
committed text, and pop back to the shell's mode. tmux sessions use legacy text
and tmux's query responses; they do not claim Kitty passthrough. Probe JSON is an
independent child-side oracle, retained with the terminal recordings. Vim's two
known negative probes are permitted only while that editor is active.

Each case retains bounded input/output/resize JSONL, text checkpoints and a
machine-readable report in `.build/application-evidence`. Successful captures
must replay identically as whole chunks, individual bytes and eight seeded
chunkings, and match the live final state. Editor files provide an independent
input oracle. Reports include application versions, source revision/state,
byte counts, checkpoint counts and parser diagnostics. Elapsed time includes
replay verification and is not a terminal latency benchmark.

Vim's exact `DCS zz ST` and `CSI 0 % m` negative probes are explicitly counted
and retained as rejected controls, with at most one of each per case. Their
cursor/attribute preservation has deterministic split-boundary tests. Other
parser errors, ignored strings and unknown controls fail the gate. See the
[Vim probe source](https://github.com/vim/vim/blob/v9.1.1752/src/term.c#L4148).

CI installs the applications, runs the gate on Linux and both macOS
architectures, and uploads reports and controlled recordings even on failure.
Captures contain only these test sessions; they may include timestamps, process
IDs and temporary paths. This does not exercise physical keyboard layouts,
native input routing, IME, clipboard ownership or visual rendering. Those remain
independent qualification requirements. Nushell is required in macOS CI; it
must be explicitly selected and installed for a local or Linux run.

`make test-ssh-applications` adds six workflows using a real OpenSSH server
bound to `127.0.0.1` on an ephemeral port. It creates temporary host/client
keys and a pinned known-hosts file in a private temporary directory under the
account's real home (required by OpenSSH `StrictModes`), uses only that client identity, and leaves
the user's SSH configuration and system SSH service unchanged. The server
allows the current user and forces the controlled shell/editor/lifecycle
fixtures. Test configurations and keys stay in a private temporary directory
and are removed after child/session cleanup; they are never uploaded. Failures
print the bounded tail of the isolated server's authentication/session log.

The two `ssh-workflow` and `ssh-tmux-workflow` cases also run the combined
editor/pager/query sequence across SSH. The workflows edit shell commands and save Unicode text in Neovim, resize
Neovim directly and inside remote tmux, and close the local PTY while a remote
process waits. The last case requires that the remote process receive HUP and
write its termination marker. `.build/ssh-application-evidence` contains the
same bounded recordings/replay reports as the local suite. CI runs both suites
and uploads only evidence directories. This is loopback TCP/authentication and
remote-PTY evidence; it does not qualify high-latency networks, remote OS
differences or the `kiwi-ssh` terminfo-transfer helper.

## Popular applications and README install gates

`make test-popular-applications` reuses the interactive harness above with
programs people commonly run in a terminal. Each case does a short real task:

- htop and btop draw their meters and redraw after a resize;
- fzf filters a Unicode list and returns the chosen line;
- git shows a coloured log and a diff through a pager (delta when installed);
- man opens a page and searches it;
- Neovim runs a configuration in the style of popular distributions, without
  network plugins: true colour, undercurl diagnostics with virtual text, a
  bordered floating window, statusline glyphs, mouse and cursor shapes. It
  then saves an edit;
- a starship prompt renders and runs a command;
- Emacs (`-nw -Q`), Helix and the git UI lazygit edit or browse and quit;
- yazi lists a directory and quits.

The harness records the name of each escape sequence Kiwi ignored, for example
`CSI ?1034h`. The report lists them per case in
`.build/popular-application-evidence/report.json`. A case fails on any ignored
sequence that `src/kiwi/compatibility/popular_known_gaps.lua` does not list with
a reason, so new gaps show up instead of passing unnoticed. Programs that are not
installed are reported as skipped; CI sets `KIWI_POPULAR_REQUIRE=1` so a missing
program fails there.

`script/readme-install-test` reads the install recipe from `README.md` at run
time and runs it verbatim on a disposable machine. The only additions are
harness preparation a person at a desktop would not need, and the script prints
them: answering dnf's confirmation prompt and, without a desktop session, a
virtual X display. It then launches Kiwi through the recipe's own `make run`,
bounded by `KIWI_MAX_SECONDS`, and requires a shell command inside Kiwi to run.
Linux CI runs it in a clean `fedora:43` container and macOS CI on a fresh
Apple Silicon runner.

## Daily-use soak

`make daily-use-soak` (`script/daily-use-soak`, macOS only) keeps one real Kiwi
window busy for `SOAK_MINUTES` (30 by default). It drives the same Cocoa
desktop fixture as `desktop-workflow-smoke`. In each cycle it:

- opens a native tab;
- saves a Unicode edit in Vim;
- prints 20,000 lines and styled Unicode;
- splits and closes a pane;
- runs and quits `top`;
- resizes the window and waits for a frame at the new size;
- closes the tab.

After every cycle the soak samples:

- Kiwi's resident memory;
- its physical footprint;
- its Lua heap after a full collection;
- its count of open files.

A `vmmap` breakdown by region type is saved after cycle 5 and at the end. The run fails if:

- Kiwi exits;
- any step stops responding;
- resident memory grows more than 64 MiB between the warm-up cycles and the end;
- physical footprint, the "Memory" figure in Activity Monitor, grows faster
  than 1.2 MiB per cycle. The rate is fitted after warm-up. The footprint also
  counts GPU and IOSurface backing that resident size leaves out. Each closed
  tab still leaves about 0.9 MiB, a known limitation recorded in
  `docs/evidence/2026-12-10-daily-use-soak.md`, so the limit catches that leak
  getting worse;
- the late cycles take more than twice as long as the early ones.

The cycle times, memory samples and summary are written to
`.build/daily-soak/report.json`.

`make window-lifetime-probe` (`src/kiwi/window_lifetime_probe.lua`, macOS only)
opens and closes 200 windows, adding one piece of what a Kiwi tab owns at a
time. It fits the physical-footprint growth per window and reports the WGPU
objects still alive before each window's context is destroyed.
`.github/workflows/window-lifetime.yml` runs it on demand. Set `PROBE_MODES`
to choose the pieces.

`.github/workflows/soak.yml` runs the soak daily and on demand on an Apple Silicon
runner, instead of on every push.

Run it on a Mac only when Kiwi can stay in front. In one local trial, a
background Kiwi window was resized by AppKit but drew no frame at the new size,
so the resize step timed out.

## Evidence recorded during the 2026-10-25 application pass

Host: Intel x86_64, macOS 15.7.7 (24G720), LuaJIT, GLFW/Cocoa/Metal.

- `make test-core`: 261 tests across 51 suites, plus CLI checks.
- `make check`: 473 tests across 106 suites; 15 real PTY tests; parser fuzzing
  with 6 corpus inputs and 128 seeded cases; C watcher, terminfo and CLI checks;
  syntax validation of 300 Lua files, plus macOS application launcher C checks.
- C watcher passed AddressSanitizer + UndefinedBehaviorSanitizer and, separately,
  ThreadSanitizer.
- Live interaction smoke passed. Host-wake smoke observed output in approximately
  70 ms with a 2000 ms host timeout, including the child's deliberate 50 ms delay.
- Cocoa bridge, multi-window, session-move, layout-restore, toolbar, directory
  proxy and palette smokes passed. The staged app also passed the bounded native
  Apple-event action smoke when invoked directly. The development `.app` launched
  through LaunchServices, exited at its bounded deadline and removed its PID file.
- `make cocoa-smoke` and `make release-check` stop at the `sdp` dictionary check:
  this host has Command Line Tools but no full Xcode. The release check completed
  its two-archive byte comparison, checksum validation, extraction and release
  `--version` check before that stop. Neither aggregate gate is reported as passed.
- fish and Nushell were unavailable locally; their executable integration paths
  were explicitly skipped, not claimed as locally verified.

See the [daily-driver ledger](DAILY_DRIVER_COMPATIBILITY.md) for unresolved
application compatibility and manual desktop requirements. These checks do not
prove Windows support, screen-reader usability, Linux graphics qualification,
or performance superiority to another terminal.

## Incremental search regression gates

`make check` includes the bounded POSIX oracle. `make search-smoke` needs a
WGPU graphical session and checks live Find input isolation with a raw PTY,
Unicode regex, yielding, error feedback, cancellation and held-key handling.
Linux CI runs it with Xvfb/software Vulkan; macOS CI uses the native window.
`make bench-search SEARCH_HISTORY=10000` checks per-slice work, temporary heap,
result bounds and cancellation while reporting CPU/model timings. See the
[search evidence](evidence/2026-10-25-search.md) for measured results and the
intentional difference in oracle coverage between Linux and macOS.
