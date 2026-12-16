# Scripting and automation audit, against WezTerm and Rex (2026-12-12)

How far Kiwi can be programmed and driven from outside, compared with
[WezTerm](https://wezterm.org/config/lua/general.html) and Superlogical's
[Rex](https://www.superlogical.com/rex/docs/what-is-rex). This is a read-only
audit of the code at `555cf1eb`. Rex facts come from its published docs, from
the pages on what Rex is, Lua events, the CLI, Lua scripts, the server API,
config and actions. The full Rex reference pages were not read.

## Summary

Kiwi has a small, same-user control socket. It can list, open, split, focus,
rename and close windows, tabs and panes. It also reports seven lifecycle
events, which clients must poll.

Kiwi cannot:

- send text to a pane;
- read a pane's text;
- run user code inside the app;
- bind a key to anything but a built-in action.

Its configuration is `key = value`, not Lua. The earlier public Lua SDK was
removed on purpose (`docs/ROADMAP.md`, `docs/PRODUCT_PARITY.md`).

WezTerm and Rex both use Lua configuration, run user callbacks on events, bind
keys to user code, and can send input to and read output from any pane from a
CLI.

## Capability table

| Capability | Kiwi | WezTerm | Rex |
| --- | --- | --- | --- |
| Configuration language | `key = value` with `import` (`src/kiwi/config.lua`) | Lua | Lua (`init.lua`, `rex.set`) |
| User code inside the app on events | No | `wezterm.on` | `rex.on` in `rex do` scripts: windows, sessions, panes, title, cwd, bell, child exit |
| Lifecycle events available from outside | 7 kinds, polled from a 256-entry buffer (`app/workspace_events.lua`) | Through Lua events | `rex wait` and the events above |
| Key binding to user code | No; built-in actions only (`app/actions.lua`) | `action_callback` | `rex.action{ run = ... }` |
| Key binding that sends text or runs a command | No | `SendString`, `SpawnCommandInNewTab` | Custom actions |
| Key sequences | Chords of up to 3 steps | Leader key, key tables | Sequences and key modes |
| List windows, tabs and panes as JSON | Yes, `kiwi ctl NAME list` | `wezterm cli list` | `rex ls --json` |
| Split, focus, close a pane | Yes | Yes | Yes |
| Open a tab or window | Yes, with a profile or directory; no arbitrary command | Yes, any command | Yes |
| Set a title | Per pane, for the session (`rename`) | Tab title | Not confirmed |
| Send text to a pane | Yes, `send-text` (added after this audit) | `cli send-text` | `rex send` |
| Read a pane's text or scrollback | Yes, `get-text` (added after this audit) | `cli get-text` | `rex capture` |
| Run a script against the app | `kiwi ctl NAME lua FILE` (a client-side Lua script) | Lua | `rex do`, `rex run --wait` |
| Self-describing API | No | No | `rex api list/describe/call` with JSON Schema |
| Persistent session server | No; tmux or Zellij by design | Multiplexer domains | Rex server keeps sessions without a client |
| User variables (OSC 1337 `SetUserVar`) | No | Yes | Not documented in the pages read |
| Status bar formatting | No | `update-status` | Not documented in the pages read |
| AppleScript | 8 fixed commands on the key window | No | Not documented |
| Control security | Same user only (peer UID check, 0700 directory) | Unix socket; TLS/SSH domains | Local socket, SSH or Tailscale; remote control must be turned on |

Evidence for Kiwi:

- **Socket and protocol:** `src/kiwi/app/workspace_control.lua`,
  `src/kiwi/control.lua`, `src/kiwi/app/control_cli.lua`,
  `src/kiwi/platform/control_socket*.lua`, `native/control_socket_macos.c`.
- **AppleScript:** `packaging/macos/Kiwi.sdef`.
- **Renderer extensions:** `docs/RENDERER_API.md`. They can observe but not draw.
- **Tests:** `src/tests/test_workspace_control.lua`, `make test-cocoa-control`,
  `make cocoa-workspace-e2e`.
- **Not verified:** live verification of the macOS control socket is still
  pending (`docs/PARITY_TODO.md`).

## The biggest gaps, most limiting first

| Gap | Why it matters | What closing it takes |
| --- | --- | --- |
| No way to send text to a pane | The most common automation, "run this in that pane", is impossible | A `send-text {pane_id, text}` verb that queues input on the pane's PTY, with bracketed paste when the program asks for it. Small. |
| No way to read a pane's text | Scripts and agents cannot see output, only exit statuses | A bounded `get-text {pane_id, from, to}` reading terminal rows and scrollback within the 192 KiB reply limit. Small to medium. |
| Keys can only trigger built-in actions | No "send this string" or "run this command" bindings | Parameterised actions such as `send-text:` and `spawn:` in `app/actions.lua`. Small to medium. |
| Events are few and must be polled | Nothing to react to titles, focus, bell or output | A subscribe connection, more event kinds, and OSC 1337 user variables. Medium. |
| No user code inside the app | No `wezterm.on` or `rex.on` equivalent, and no programmable config | A sandboxed user Lua file with an event registry. Large, and it reverses the decision to remove the SDK, so it needs a design decision first. |

Not gaps by design: Kiwi keeps tmux and Zellij as its persistence layer rather
than its own session server (`docs/evidence/2026-12-07-multiplexer-evaluation.md`).

## Follow-up (2026-12-12)

The first two gaps are closed. `kiwi ctl NAME send-text` and `get-text`
(and the Lua client's `send_text` and `get_text`) follow `wezterm cli`:

- text is sent like a paste unless `--no-paste` is given;
- line 0 is the top of the screen and negative lines are scrollback.

Limits are 3,072 bytes in and 128 KiB out per request. Unit tests cover them
in `src/tests/test_pane_text.lua`. The live round trip runs in the
`cocoa-workspace-e2e` check, which is started by hand from the "Cocoa
workspace automation" workflow and is not part of every push. It passed on
`5f99e4ad` (run `48928126590`). The first runs of that check found a
SIGSEGV when a second window opened. A bisect across this day's commits
traced it to the drag-and-drop bridge (`9c73cc3f`), which freed its list of
wrapped view classes too early; it is fixed. The live GTK path has not been
run.

## Conclusion

Kiwi can be driven from outside for workspace layout: windows, tabs and panes.
It cannot yet be driven the way WezTerm or Rex are for work inside a pane.

The first two gaps, sending text to a pane and reading it back, are small
additions to the existing socket protocol. They would bring Kiwi's external
control close to `wezterm cli` and the core of `rex send` and `rex capture`.
In-app Lua hooks are the only large item, and they need a product decision.

## Follow-up (2026-12-15)

The remaining gaps are closed:

- **Pushed events.** An `events` read can wait up to 60 seconds and filter
  by kind; Kiwi answers when a matching event arrives. `kiwi ctl NAME
  subscribe` streams events as JSON lines. New kinds cover window focus,
  panes opening, moving and gaining focus, titles, directories, the bell,
  user variables, commands starting and programs exiting. The history
  holds 1,024 events and up to eight clients can wait at once.
- **OSC 1337 user variables**, readable with `user-vars` and reported as
  `user-var-changed`.
- **A self-describing API.** One schema validates every request and is
  printed by `api list` and `api describe` as JSON Schema. The CLI's
  `api call` and the Lua client's `call` and `describe` use it.
- **In-app Lua hooks.** `script = PATH` loads a sandboxed script with
  `kiwi.on`, `kiwi.action` (bound as `lua:NAME`) and one function per
  action. Keys that send text or run commands are `lua:` actions.

Tests:

- `src/tests/test_control_api.lua` and `src/tests/test_scripting.lua` are
  deterministic and cover validation, description, waiting reads, the
  sandbox, time budgets, reloads, and key and palette actions.
- `make test-control-events` (in `make check` on both platforms) drives the
  real socket and CLI without a window: waiting reads, expiry, `subscribe`,
  the waiting-client cap and a client disconnecting while it waits. It
  passed locally on macOS and in Linux CI with GLib pumping the listener
  (run `49496079325`).
- The live macOS check in the "Cocoa workspace automation" workflow drives
  the API description, a waiting read answered by a bell, a subscription,
  user variables and hooks in a running window. It passed on `5ebfbd81`
  (run `49494780424`) and on `19bd6a0c` (run `49496118542`, second attempt).
  The first attempt on `19bd6a0c` failed because Kiwi did not answer the
  harness's first `list` within 2.5 seconds of starting; Kiwi was still
  running and the rerun of the same commit passed, so it is recorded as a
  start-up flake on the runner. Its first run failed because the schema rejected
  valid profile names; that was fixed in the same commit range.
- Checking the sandbox while documenting it found that `getmetatable`
  reached the string metatable shared with Kiwi's own code. That is fixed
  and tested.

- GTK: Linux CI runs `./script/gtk-command-output-e2e --events-and-hooks`
  under headless Sway. It drives a real GTK window through waiting reads,
  subscriptions, user variables, Lua hooks, a `lua:` key binding, directory
  and command events, splits, process exit status and window focus. It first
  passed on 2026-12-16 at `5fc88ea5` (Linux CI run `49706427905`), and again
  at `555f643b` (run `49706903782`). A bell answered a waiting read 19 to
  24 ms after it was sent.
  Later that day it gained OSC 7501 program status and OSC 9;4 progress,
  pane zoom, directional focus and resize by ID, a key mode entered and left
  by key, and undo close by key and by API. All passed at `1ceaf49b`
  (run `49732824799`). Two runs failed on the way. One was a bug in the check
  itself. In the other, GTK's terminal widget reported focus out and in when
  `wtype` added a keyboard, which ended the key mode early, so modes now end
  when the window loses focus.

  Its first runs found a real bug: a new window never published
  `window-focused`. A diagnostic run showed that Sway did focus the new
  window and that typed keys reached its shell; only the event was missing,
  because it followed the terminal widget's focus signal, which does not
  fire when a window opens. Window focus is now reported from whether the
  window is active (GTK `gtk_window_is_active`, GLFW's focused attribute),
  checked once per loop iteration (`fa0b5451`). Two earlier attempts that
  kept the widget signal did not fix it.

Not verified:

- GTK hooks and events on a real compositor and display, rather than
  headless Sway; and reloading an edited `script = PATH` in a live GTK
  window.
- The hook time budget does not interrupt a single library call, so a
  script can still allocate a very large string in one call.
