# Testing Kiwi

Run from the repository root. The product is the terminal application; tests
exercise internal models, native boundaries and user-visible behavior.

| Command | Dependencies | What it verifies |
| --- | --- | --- |
| `make test-core` | LuaJIT, standard shell utilities | Headless core suites plus CLI help/version/error paths. The runner disables `ffi.load` so installed graphics libraries cannot hide an accidental dependency. |
| `./script/debug QUESTION` | Homebrew packages; a GUI session for `trace`, `memory` and `compare` | Not a check: shows where time and memory go, or why CI failed. See [DEBUGGING.md](DEBUGGING.md). `make test-debug` runs its windowless part. |
| `make test-compiled-code` | LuaJIT, native build | Mixed output in its own process: LuaJIT must never reach a limit and throw its compiled code away. Part of `make check`. |
| `make check` | Documented native build dependencies and C compiler | Complete Lua suite, seeded parser fuzzing, real PTYs, C readiness watcher, terminfo contract, CLI behavior and syntax of every Lua file. |
| `make test-applications` | Native build, Python 3, Bash, Zsh, fish, Vim, Neovim, tmux, less, system top | Eleven real-program workflows, independent saved-file assertions, job control, resize, parser diagnostics and chunk-invariant replay. Optional explicit Nushell case; no display is needed. |
| `make test-popular-applications` | Native build, Python 3, and any of htop, btop, fzf, git (delta optional), man, Neovim, starship, Emacs, Helix, lazygit and yazi | Eleven workflows with popular terminal applications, each used as a person would: open, act, resize where relevant, save or select, then quit. Every escape sequence Kiwi does not understand is named; any not explained in `src/kiwi/compatibility/popular_known_gaps.lua` fails the case. Missing programs are reported as skipped, or fail with `KIWI_POPULAR_REQUIRE=1`. No display is needed. |
| `KIWI_FRESH_INSTALL=1 ./script/readme-install-test` | A disposable machine or container: macOS with Homebrew | Follows the README install recipe exactly as written, then launches Kiwi with `make run` and requires the shell inside it to run. Refuses to run without `KIWI_FRESH_INSTALL=1` because it installs packages. |
| `make test-ssh-applications` | Native build, Python 3, OpenSSH client/server/keygen, Bash, Neovim, tmux, less | Real authenticated loopback SSH, remote shell/editor input, resize through SSH/tmux, disconnect/HUP cleanup, replay, and reattachment to the same shell through `kiwi-ssh --no-terminfo --session`. |
| `make test-pty` | Native build, terminfo, Python 3, Bash/Zsh/fish/Nushell and tmux/Zellij optional | Real PTY lifecycle, resize, terminal replies, command editing and output capture. Verifies shell state on reattach with installed multiplexers. On macOS, a headless PTY verifies rich paste through a private Cocoa pasteboard. |
| `make test-cocoa-pasteboard` | macOS, Objective-C compiler and AppKit | Private pasteboard format mapping, binary bytes, change counts and transfer bounds. Opens no windows. |
| `make test-cocoa-control` | macOS, native build, Python 3 | Real CLI and local control listener, packet bounds, incomplete-client timeout, duplicate names and socket cleanup. Opens no windows. |
| `make test-control-events` | Native build, Python 3 | Real control socket and CLI: API description, schema rejection, waiting event reads, deadline expiry, `subscribe`, the waiting-client cap and a client leaving while it waits. Opens no windows. |
| `script/agent-trial claude\|codex [JOB...]` | Native build, a signed-in Claude Code or Codex CLI | A real agent does five tasks through Kiwi's MCP server in a throwaway folder, and every call is printed. Costs tokens, so CI does not run it. Opens no windows. |
| `make test-control-api` | Native build, terminfo, Python 3, zsh | Every group of control actions through the real socket and CLI, with real shells and real settings, notes and history files in a temporary folder: waits, permissions, MCP, Lua hooks and their reload, the scripts in `examples/automation`, real AppleScript in a hidden app, and broken, huge, slow and abandoned requests. AppKit is replaced, so nothing is drawn. Opens no windows. |
| `make test-cocoa-pane-gesture` | C17 compiler | Drag threshold, reversal, cancellation and release. Opens no windows. |
| `./script/cocoa-qualification --output DIR` | macOS, prerequisites for `make check` | Runs the headless gate and writes its log, source revision, architecture, and macOS version. Add `--compatibility` for headless application and loopback SSH workflows, or `--desktop` for the live workflows. Use `--plan` to print the commands. |
| `make command-tools-smoke` | Native WGPU host and desktop | Presents the inline block browser, result table and editor through the GPU renderer. Also exercises command-output search and return to the original pane. Reports first presentation and teardown timing. |
| `make desktop-workflow-smoke` | macOS GUI session, Python 3, native build | AppKit Find and Command Output with a live split and PTYs, native composer and tables, pane swap/cancel and divider input, live tab detach and reattach, palette dispatch, and relaunch into two tab groups and a detached window. Saves programmatic resize and presentation evidence under `.build/desktop-workflow`. |
| `make cocoa-command-tools-e2e` | macOS GUI session, Python 3, native build | Drives AppKit controls with live split PTYs. Verifies multiline Compose insertion and execution, block and streaming result tables, private clipboard feedback and reload, and reopening a saved split template in a fresh Kiwi process. |
| `make cocoa-parity-e2e` | macOS GUI session, Python 3, tmux, native build | Drives AppKit pane controls, an isolated tmux reconnect and named profile, rich one-use paste through a real PTY, AppKit tab reorder and detach/reattach, and moving a live split pane into its own window. |
| `make cocoa-workspace-e2e` | macOS GUI session, Python 3, native build | Drives the CLI and a Lua client against AppKit tabs and live PTYs. Fails when a new or reopened tab shows no text on screen. Checks zoom, imported configuration reload and recovery, regex hint copying, saved scrollback and command blocks, and history opt-out. Types into one split pane while its sibling floods styled Unicode, then closes the split tab and requires both shells to exit. Records those latencies. Reports in `.build/cocoa-workspace-e2e/`. |
| `make cocoa-input-e2e` | macOS GUI session, Python 3, native build | Sends AppKit mouse, wheel and key events: selection and copy, Command-V, command views, Command-wheel zoom, scroll bar and divider drags, pane drag, focus after clicks and Find, marked text, accents, held keys, and tab and window keys. Composition is simulated by sending what an input method sends. Takes keyboard focus. Runs on every push on Apple Silicon and Intel. Report in `.build/cocoa-input-e2e/`. |
| `make quick-terminal-check` | macOS GUI session, Python 3, native build. Screen Recording permission for whole-screen pictures | Shows and hides the quick terminal over Finder 40 times, then checks output while hidden, focus return, autohide, splits, secure entry, paste protection, shell exit and staying open. Prints latency from the press and fails above 200 ms. Takes no key from macOS; `./script/quick-terminal-check --real-key` does, and asks you to press it. Takes focus and brings Finder forward. Not in CI. Report, trace and screenshots in `.build/quick-terminal/`. |
| `make menu-bar-check` | macOS GUI session, Python 3, native build. Screen Recording permission for pictures of the open menu | Adds a menu bar item with a running, a waiting and a failed pane, chooses from it, hides commands and toggles it. Opens the real menu for four seconds. Not in CI. Report and screenshots in `.build/menu-bar/`. |
| `make agents-check` | macOS GUI session, Python 3, Git, native build | Two stand-in agents that report like Claude Code: Command+J, an answer from the menu bar, a late answer, typed text, a notification's No, the changed files, the timeline, and whether the Mac is kept awake. Then the inbox sidebar: room beside the terminal, approving, replying, a failed command, and a search through every tab. Last the Settings window with its file and the notch panel, with pictures of the whole screen. |
| `make window-merge-check` | macOS GUI session, Python 3, native build | Drags a window over another with the process's own events: Escape, a split on the right and a tab, with every shell still running. Not in CI. Screenshots in `.build/window-merge/`. A dialog of another app over the windows makes the pane drag in `make cocoa-input-e2e` fail. |
| `make notes-check` | macOS GUI session, Python 3, native build | Notes beside the shell: Command+Shift+N, typing, undo and redo, a line put at the prompt without running, a second window with the same note, the saved file. Then two outputs compared in the compare window. |
| `make watch-check` | macOS GUI session, Python 3, native build | Watch Command and Follow File: a chart of a changing number, pause, a longer interval, no runs while its tab is hidden or after closing, and a file that grows, is replaced and comes back. Not in CI. Screenshots, log and report in `.build/feature-checks/watch/`. |
| `make paste-check` | macOS GUI session, Python 3, native build | The sheet about a risky paste: its reasons, Cancel, each way to paste one at a time, a look-alike address, a program that does not mark pasted text, and the two other protection settings. Not in CI. Screenshots, log and report in `.build/feature-checks/paste/`. |
| `make ambient-check` | macOS GUI session, Python 3, native build | Ambient mode with the clock moved: day, night, five moments of dusk, a second window, no drawing at rest, and off again. Not in CI. Screenshots, log and report in `.build/feature-checks/ambient/`. |
| `make mascot-check` | macOS GUI session, Python 3, native build | The kiwi watching, glad, sad, clicked and asleep, making room for text and full-screen programs, another corner and the title bar. Not in CI. Screenshots, log and report in `.build/feature-checks/mascot/`. |
| `make palette-check` | macOS GUI session, Python 3, native build | The command palette from Command+Shift+P: an action, a recent command that does not run, another tab, Escape; then Command Stats. Not in CI. Screenshots, log and report in `.build/feature-checks/palette/`. |
| `make shaders-check` | macOS GUI session, Python 3, native build | A GLSL shader from a saved settings file, a saved change, a mistake that keeps the last one, two in a row with and without animation, and none. Not in CI. Screenshots, log and report in `.build/feature-checks/shaders/`. |
| `make settings-check` | macOS GUI session, Python 3, native build | The settings of the menu bar item and the notch panel, one at a time, while commands wait and run. Not in CI. Screenshots, log and report in `.build/feature-checks/settings/`. |
| `make scripting-check` | macOS GUI session, Python 3, native build | A script's title text, right-click line and key; then `kiwi ctl` for a notification, settings, commands, a pin, notes, and showing and hiding parts. Not in CI. Screenshots, log and report in `.build/feature-checks/scripting/`. |
| `make mistake-check` | macOS GUI session, Python 3, native build | A settings file with a mistake at launch, one saved later, and one that cannot be read: Kiwi and new tabs open with the last settings that worked, and the title says what is wrong. Not in CI. Screenshots, log and report in `.build/feature-checks/mistake/`. |
| `make feature-checks` | The same | The nine above in this order; goes on after a failure. |
| `make unseen-checks` | A login session, native build; the Mac stays usable | The same nine with nothing on the screen: windows that believe they are open, and no focus, sound, menu or Dock icon. It checks what Kiwi does, not what macOS shows. `KIWI_UNSEEN=1` does the same for the other window checks, except the pane drag in `cocoa-input-e2e` and the Find field in `desktop-workflow-smoke`. |
| `make browser-check` | macOS GUI session, Python 3, native build | The browser preview in a Kiwi window, with a server on this Mac and website data of its own: both shortcuts, the shell's outlined cursor, Command-click on a local link, `kiwi browse` and a pipe, find, errors put at the prompt, before and after, a window to sign in, a project's page, resizing, its own window and back without loading again, full screen, Command+W, and quitting with a page open. Goes full screen for a moment. |
| `make test-text-tools` | native build | Notes: saving, undo, two views, a restart, conflicts and failures. Comparing: changes, words, spaces, folds, a private clipboard, files, 400 random texts against `line_diff.lua`, and large texts. No window. `script/test-text-tools DIRECTORY` also draws pictures. Part of `make check`. |
| `make test-panels` | Native build | Every panel Kiwi draws itself, with sample content and in no window: each control needs a name, a role and a way to reach it by keyboard, and no text on screen may be missing from what VoiceOver finds. The pictures are in `.build/panels`, in light, dark and high contrast. `luajit src/kiwi/test_panels.lua DIRECTORY trees` also prints what VoiceOver finds. Part of `make check`. |
| `make test-browser` | Python 3, native build | The browser preview with real WebKit and a web server on this Mac: files and their folder, live reload, piped HTML as it arrives and its missing network, a server that stops and starts, a bad certificate, find, errors and who gets them, before and after, signing in through a window with real clicks, a project's pages, what pages may not do, kept logins across a restart, private pages, its own window, focus, the control API, `kiwi browse` on a real PTY, and that closing frees the process. No window and no outside network. `script/test-browser DIRECTORY` also draws pictures; `KIWI_BROWSER_TESTS=PATTERN` picks parts. Part of `make check`. |
| `script/browser-dev-servers FOLDER` | Node, PHP, and Vite, webpack and webpack-dev-server in `FOLDER/node_modules` | The preview with real development servers: opened before they are up, hot reload, restarts in place, another port, HTTPS with an untrusted certificate. No window. Not part of `make check`. |
| `make test-palette` | Native build | Ranking and speed of the command palette with 5,000 commands, and the numbers and controls of Command Stats, without a window. Part of `make check`. |
| `make test-shaders` | Native build, a GPU | Draws custom shaders without a window and compares pixels: colors, direction, transparency, chains, the previous frame, every uniform but the dates and mouse, error lines, files that crash or stall the compiler, and all examples. Skips without a GPU. Part of `make check`. |
| `make test-agent-changes` | Git, native build | Snapshots of real repositories without a window. Part of `make check`. |
| `make projects-check` | macOS GUI session, Python 3, native build | Saves a split window as a project through its sheet, opens it with `--project`, asks for it from a second process, and opens it again after its folder moved. Uses a temporary home. Not in CI. Report and screenshots in `.build/projects/`. |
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
CFLAGS='-fsanitize=address,undefined -fno-omit-frame-pointer' make test-tree-watch
make configuration-reload-smoke
```

The runner sorts test names for repeatable failure order. A failed test stops
the run and returns nonzero. Unknown suite names are errors. The core target
is a fast subset; image decoding, font shaping and native hosts still require
the complete suite.

Shell-script and PTY tests report explicit skips for missing optional shells.
CI requires shells through `KIWI_REQUIRE_SHELLS`, and Apple Silicon CI requires
tmux and Zellij through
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
for the focused AppKit workflow after building with `make native terminfo`, or
use `--command-map-only` for the command map and timer, `--widgets-only` for widgets,
`--rewind-only` for rewind, `--folds-and-pins-only` for folded output and pinned commands,
`--merge-only` for joining windows by dragging, or
`--overview-peek-only` for the pane overview and peek in both appearances
(leave the mouse alone while it runs). `./script/native-preview DIRECTORY` draws
both into PNG files with sample content and opens no window. `make bench-rewind`
reports what recording costs, how long it lasts and how fast a moment is rebuilt.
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

The macOS workflow includes interaction and host-wake gates on Intel and Apple
Silicon.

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
Its version must identify Vim: set `KIWI_INTERACTIVE_VIM` to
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

CI installs the applications, runs the gate on both macOS
architectures, and uploads reports and controlled recordings even on failure.
Captures contain only these test sessions; they may include timestamps, process
IDs and temporary paths. This does not exercise physical keyboard layouts,
native input routing, IME, clipboard ownership or visual rendering. Those remain
independent qualification requirements. Nushell is required in macOS CI; it
must be explicitly selected and installed for a local run.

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
them. It then launches Kiwi through the recipe's own `make run`,
bounded by `KIWI_MAX_SECONDS`, and requires a shell command inside Kiwi to run.
macOS CI runs it on a fresh Apple Silicon runner.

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

`make feature-soak` switches everything on and repeats one feature at a time for
`SOAK_MINUTES` (20 by default), such as opening and closing the notes. Around each
block it takes Kiwi's memory, Lua heap, open files, threads and child processes. It
fails if whole rounds leave something behind, and names the feature that left most.
`FEATURES=tab,notes` runs only those. With `KIWI_UNSEEN=1` it shows no window. The report is
`.build/feature-soak/report.json`.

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
prove screen-reader usability or performance superiority to another terminal.

## Incremental search regression gates

`make check` includes the bounded POSIX oracle. `make search-smoke` needs a
WGPU graphical session and checks live Find input isolation with a raw PTY,
Unicode regex, yielding, error feedback, cancellation and held-key handling.
macOS CI runs it in a native window.
`make bench-search SEARCH_HISTORY=10000` checks per-slice work, temporary heap,
result bounds and cancellation while reporting CPU/model timings. See the
[search evidence](evidence/2026-10-25-search.md) for measured results.
