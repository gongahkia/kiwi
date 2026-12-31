-- What rewind costs and how much it holds. Run: make bench-rewind
local Metrics = require("kiwi.bench.process_metrics")
local Rewind = require("kiwi.terminal.rewind")
local Terminal = require("kiwi.session.terminal")

local clock = Metrics.monotonic_seconds
local columns, rows = 182, 51
local lines = {
  plain = ("the quick brown fox jumps over the lazy dog 0123456789 "):rep(2):sub(1, 99) .. "\r\n",
  styled = "\27[1;31merror\27[0m: \27[38;5;120msomething\27[0m happened at \27[4mline 42\27[0m of the file\r\n",
  unicode = "héllo wörld 日本語 テスト émoji 🎉 done\r\n",
}

local function terminal(memory, time) return Terminal.new({ columns = columns, rows = rows, rewind_memory = memory, rewind_clock = time or clock }) end

local function feed(kind, chunk, memory, mebibytes)
  collectgarbage("collect")
  local subject, data = terminal(memory), lines[kind]:rep(math.ceil(mebibytes * 1048576 / #lines[kind]))
  local started = clock()
  for index = 1, #data, chunk do subject:write(data:sub(index, index + chunk - 1)) end
  local seconds = clock() - started
  subject:close()
  return #data / 1048576 / seconds
end

local function median(values) table.sort(values); return values[math.ceil(#values / 2)] end

local seed = 7
local function random(limit) seed = seed * 48271 % 2147483647; return seed % limit end
local words = { "local", "function", "return", "state", "screen", "update", "=", "(self)", "nil", "end", "if", "value", "128", "--", "table.insert" }
local function source_line(width)
  local parts, size = {}, 0
  while size < width do
    local word = words[random(#words) + 1] .. (random(4) == 0 and random(9999) or "")
    parts[#parts + 1], size = ("\27[%dm%s\27[39m"):format(31 + random(6), word), size + #word + 1
  end
  return table.concat(parts, " ")
end

-- Workloads as { what, bytes, seconds since the last } at a realistic pace.
local workloads = {
  { name = "coding agent: spinner and streamed text", each = function(at)
    local frame = ("\27[?2026h\27[%dA\27[2K\27[38;5;174m✻\27[39m Working… (%ds · ↓ %d tokens)\27[%dB\27[?2026l"):format(6, at, random(9000), 6)
    return random(3) == 0 and frame .. "\r\n  " .. source_line(70) or frame, 0.12
  end },
  { name = "htop: whole screen every 1.5 s", each = function()
    local out = { "\27[H" }
    for row = 1, rows - 1 do
      out[#out + 1] = ("\27[%d;1H\27[32m%6d\27[39m user %5.1f %4.1f \27[1m%d:%02d\27[0m %s\27[K"):format(row, 1000 + row, random(1000) / 10, random(100) / 10, random(60), random(60), words[row % #words + 1])
    end
    return table.concat(out), 1.5
  end },
  { name = "editor: typing, a page every 5 s", each = function(at)
    if random(40) == 0 then
      local out = { "\27[H" }
      for row = 1, rows - 1 do out[#out + 1] = ("\27[%d;1H\27[90m%4d\27[39m %s\27[K"):format(row, row, source_line(60)) end
      return table.concat(out), 0.12
    end
    return ("\27[%d;%dH%s\27[K\27[%d;1H\27[7m NORMAL \27[27m %d:%d"):format(20, 10 + at % 60, source_line(20), rows, 20, at % 60), 0.12
  end },
  { name = "build log: 40 lines/s", each = function() return ("[%d/900] cc -O2 -c %s\r\n"):format(random(900), source_line(80)), 0.025 end },
}

local report = {}
local function say(format, ...) report[#report + 1] = format:format(...); print(report[#report]) end

local rounds = tonumber(arg and arg[1]) or 5
for _, kind in ipairs({ "plain", "styled", "unicode" }) do
  for _, chunk in ipairs({ 1024, 65536 }) do
    local off, on = {}, {}
    for round = 1, rounds do off[round] = feed(kind, chunk, 0, 4); on[round] = feed(kind, chunk, Rewind.default_memory, 4) end
    local before, after = median(off), median(on)
    say("output %-8s %5d-byte writes: %6.1f MiB/s without, %6.1f with (%+.1f%%)", kind, chunk, before, after, (after / before - 1) * 100)
  end
end
for _, workload in ipairs(workloads) do
  local now = 0
  local subject = terminal(Rewind.default_memory, function() return now end)
  local rewind, bytes, started = subject.rewind, 0, clock()
  while (rewind.first == 1 or rewind.last < 60) and now < 200000 and clock() - started < 60 do
    local piece, wait = workload.each(math.floor(now))
    now, bytes = now + wait, bytes + #piece
    subject:write(piece)
  end
  local oldest, newest = rewind:range()
  local covered = newest - oldest
  local per_hour = rewind:bytes() / covered * 3600
  local times = {}
  for index = 1, 200 do
    local position = rewind:locate(oldest + covered * random(10000) / 10000)
    local from = clock()
    rewind:seek(position, subject:state().colors)
    times[index] = (clock() - from) * 1000
  end
  table.sort(times)
  local held = rewind:bytes()
  say("%-42s %5.0f KiB/s raw, %5.2f MiB held, %6.1f MiB per hour, %4.1f h in 8 MiB; seek median %.1f, p95 %.1f, worst %.1f ms",
    workload.name, bytes / now / 1024, held / 1048576, per_hour / 1048576, Rewind.default_memory / per_hour, times[100], times[190], times[200])
  subject:close()
end
