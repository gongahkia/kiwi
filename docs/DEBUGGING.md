# Debugging and profiling Kiwi

Start with `script/debug`. It needs the Homebrew packages in
[REFERENCE.md](REFERENCE.md), builds Kiwi itself, and answers one question per
command. Results go under `.build/debug`.

| Question | Command | Opens windows |
| --- | --- | --- |
| Is reading or processing the limit for printed output? | `./script/debug output [plain\|styled\|unicode]` | No |
| What did a window do, moment by moment? | `./script/debug trace [--seconds N] [-- PROGRAM ...]` | Yes |
| What is a new window's memory made of? | `./script/debug memory` | Yes |
| How does this build compare with Ghostty? | `./script/debug compare [--trials N] [--kiwi-only]` | Yes, several |
| Why did CI fail? | `./script/debug ci [RUN]` | No |

Windows it opens use a private configuration and never touch saved layouts. Do
not run `compare` or `trace` while the Mac is busy: the numbers will be wrong.

## Reading a trace

Each burst of output gets one line. **Processing** is reading and parsing,
**gathering** is waiting briefly for a larger block, **drawing** is preparing and
rendering the frame, **asleep** is waiting for events.

| You see | Look at |
| --- | --- |
| Missed wake-ups | `kiwi_cocoa_wait` in `native/surface_macos.m`, `native/pty_watch.c` |
| Mostly asleep, no missed wake-ups | The program is slow, not Kiwi |
| High gathering | `src/kiwi/process/output_service.lua` |
| High processing | `./script/debug output`, then `src/kiwi/terminal/flood.lua` and `native/flood.c` |
| High drawing | `src/kiwi/renderer/`, then `make bench-*` in [BENCHMARKS.md](BENCHMARKS.md) |
| Slow `terminal-layout` | Resizing: `src/kiwi/app/pane_layout.lua` |

`--all` lists every event. `script/inspect-performance-trace FILE --around-ms MS`
shows what overlapped one moment.

## Switches for a normal Kiwi

Set these when a problem only shows up in everyday use. The files are written
where you say, and contain no terminal text, commands, titles or paths.

- `KIWI_LOG=stderr` or `KIWI_LOG=/absolute/new/file`: what happened, one JSON
  object a line, written as it happens. Areas are `config`, `gpu`, `jit`,
  `layout`, `pane`, `pty` and `window`. A `compiled-code-dropped` event is always
  worth fixing: everything slows down until it is compiled again.
- `KIWI_PERFORMANCE_TRACE=/absolute/new/file`: how long each step took. Written
  when Kiwi quits normally, so a crash loses it; the log survives a crash.
- `KIWI_DIAGNOSTICS=1`: escape sequences Kiwi did not understand, and crashes.
- `make doctor`: what this Mac and its graphics support.

## Adding to them

- An event: `require("kiwi.diagnostics.log").event("pane", "closed", { pid = pid })`.
  Values must be numbers, booleans or fixed words; other text raises an error so
  that nobody's terminal contents can end up in a log. When logging is off a call
  still builds its table, so keep calls out of per-frame and per-byte code.
- A timing: add its fields to `src/kiwi/diagnostics/performance_trace.lua`.
- If you wrote a throwaway probe to find something, consider adding it to
  `script/debug`.
