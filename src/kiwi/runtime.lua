-- A terminal's parser, layout and renderer share one compiled-code cache.
-- LuaJIT throws all of it away when it reaches either limit, 1,000 traces or 512 KiB
-- to 2 MiB by default, and then compiles hot paths again in the middle of output. Mixed
-- output needs about 2,500 traces. Keep finite ceilings well above that, without changing
-- optimization flags, executable-memory protections, or an explicitly disabled JIT.
local Runtime = { machine_code_limit_kib = 16384, trace_limit = 8000 }
require("jit.opt").start("maxmcode=" .. Runtime.machine_code_limit_kib, "maxtrace=" .. Runtime.trace_limit)
-- A new cycle when the heap has grown by half, not doubled: what output leaves behind stays in the process for good,
-- because LuaJIT rarely finds a whole segment to give back. Costs about 1% while printing.
collectgarbage("setpause", 150)
return Runtime
