-- LuaJIT drops every compiled trace at its limits (see kiwi.runtime). Runs on its own:
-- limits and traces belong to the process, and other suites would add theirs.
require("kiwi.runtime")
local Terminal = require("kiwi.session.terminal")
local flushes, traces = 0, 0
jit.attach(function(what)
  if what == "flush" then flushes = flushes + 1 elseif what == "stop" then traces = traces + 1 end
end, "trace")

math.randomseed(7)
local words = { "the", "quick", "日本語", "é", "🎉", "─│┌", "naïve", "\27[1;31mred\27[0m", "\27[38;2;9;80;200mrgb\27[0m", "\27[4mu\27[24m", "\t", "👨‍👩‍👧" }
local kinds = {
  { 1500, function(line) return ("%07d the quick brown fox jumps over the lazy dog\r\n"):format(line) end },
  { 1500, function(line) return ("\27[3%dm%07d\27[1m quick\27[0m \27[38;5;%dmbrown\27[0m fox\r\n"):format(line % 8, line, line % 256) end },
  { 1500, function()
    local text = {}
    for index = 1, 8 do text[index] = words[math.random(#words)] end
    return table.concat(text, " ") .. "\r\n"
  end },
  { 400, function(line) return ("\27[%d;%dH\27[7m %d \27[27m\27[K\27[%dL\27[%dM\27[%d@\27[%dP\27[%dX"):format(line % 51 + 1, line % 150 + 1, line, line % 3 + 1, line % 3 + 1, line % 5 + 1, line % 5 + 1, line % 7 + 1) end },
  { 15, function(line) return ("\27[?1049h\27[2J\27[5;20r\27[H%d\r\n\27M\27[2S\27[1T\27[r\27[?1049l"):format(line) end },
}
local terminal = Terminal.new({ columns = 182, rows = 51, state_options = { scrollback_limit = 50000 }, rewind_memory = 64 * 1024 * 1024, rewind_clock = os.clock })
for _, kind in ipairs(kinds) do
  local lines = {}
  for line = 1, kind[1] do lines[line] = kind[2](line) end
  kind.text = table.concat(lines)
end
for _ = 1, 12 do
  for _, kind in ipairs(kinds) do
    for at = 1, #kind.text, 65536 do terminal:write(kind.text:sub(at, at + 65535)) end
  end
end
if jit.status() then
  assert(traces > 500, "the output was not compiled: " .. traces .. " traces")
  assert(flushes == 0, ("compiled code was thrown away %d times in %d traces"):format(flushes, traces))
end
print(("Compiled code tests passed: %d traces, none thrown away."):format(traces))
