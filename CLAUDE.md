# Kiwi

Kiwi is a LuaJIT terminal emulator for macOS, with AppKit chrome and a Metal
renderer. macOS is the only supported platform for now; do not add Linux or
Windows code (`docs/adr/0052-macos-only.md`). Start with
`docs/PARITY_TODO.md`: its "Next" section lists what to work on next, and the
rest is the backlog.
`docs/TESTING.md` lists every check and what it needs.
When something is slow or wrong, run `./script/debug` before writing a probe
(`docs/DEBUGGING.md`).

## Working here

- Do not edit `README.md` unless asked.
- Make small, atomic commits. Never stage or discard edits you did not make.
- Record skips, flakes, unsupported dependencies and anything unverified in
  the relevant docs (`docs/evidence/` notes, `docs/PARITY_TODO.md`). Keep
  raw machine-specific reports under `.build/`.
- Prefer GitHub CI for heavy or GUI checks; the development laptops can be
  short on memory. Batch docs-only commits, and cancel superseded or
  probe-only macOS runs.
- Explain findings before starting a deep investigation or a large change.

## Checks

- `make test`: deterministic LuaJIT tests. Run one suite with
  `LUA_PATH='src/?.lua;src/?/init.lua;;' luajit src/kiwi/test.lua tests.NAME`.
- `./script/check`: Lua syntax for every file.
- `make check`: the full local gate CI runs, including real PTY tests.
- Running `src/kiwi/test_pty.lua` directly, rather than through
  `make test-pty`, needs `KIWI_ROOT` and the `LUA_PATH` above;
  `KIWI_PTY_TESTS=PATTERN` selects tests.
