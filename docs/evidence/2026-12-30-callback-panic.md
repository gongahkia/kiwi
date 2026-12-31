# LuaJIT callback panic in window calls, 2026-12-30

macOS CI on `81ed1697` failed on Intel in `desktop-workflow-smoke`: Kiwi exited
with `PANIC: unprotected error in call to Lua API (bad callback)` in the
restored-launch step ([run](https://github.com/gongahkia/kiwi/actions/runs/52732514888)).

LuaJIT panics when a compiled FFI call re-enters Lua. AppKit can deliver a
resize or focus event from inside a window call, and LuaJIT only refuses to
compile a call it has already seen call back. Only the event pump and ten other
window calls were excluded from compilation.

**Reproduced** with a hidden window: thousands of `set_size` calls that change
nothing, then one that does, ends in the same panic. **Not known:** which call
hit it on the Intel runner.

**Fix:** every `Window` method except six plain reads is now excluded
(`src/kiwi/platform/window.lua`). `make cocoa-smoke` runs the reproduction; it
panics with the old code and passes with the new.

## Not verified

- The live window workflows and typing latency with this change: the Mac was
  locked. They need a run before this is pushed.
