-- Where printed output spends its time, without a window: PTY, reader thread,
-- output service and terminal, as in the app. script/debug output runs this.
local Flood = require("kiwi.terminal.flood")
local Json = require("kiwi.json")
local Metrics = require("kiwi.bench.process_metrics")
local Pty = require("kiwi.process.pty")
local Service = require("kiwi.process.output_service")
local Terminal = require("kiwi.session.terminal")
local clock = Metrics.monotonic_seconds
local kind, file = arg[1], arg[2]

local function read_all(path) local handle = assert(io.open(path, "rb")); local bytes = handle:read("*a"); handle:close(); return bytes end
local function options() return { columns = 182, rows = 51, state_options = { scrollback_limit = 50000 }, rewind_memory = 64 * 1024 * 1024, rewind_clock = clock } end
local mebibytes = #read_all(file) / 1048576
local result = { kind = kind, mebibytes = mebibytes }

-- Reading alone: nothing is done with the output.
local function child() return Pty.spawn({ "/bin/sh", "-c", 'stty raw; exec cat "$1"', "sh", file }, 182, 51) end
local pty = child()
pty:start_reader()
pty:set_block(Service.maximum_block)
local started, total = nil, 0
while not pty.eof do
  local output = pty:read_available(Pty.reader_bytes)
  if #output > 0 then started, total = started or clock(), total + #output else pty:wait_output() end
end
result.reading_mib_s = total / 1048576 / (clock() - started)
pty:shutdown()

-- Processing alone, in the largest blocks, split between the fast lane and the ordinary path.
local bytes, terminal, lane, lane_bytes = read_all(file), Terminal.new(options()), 0, 0
local run = Flood.run
Flood.run = function(self, block, index)
  local before = clock()
  local next_index, due = run(self, block, index)
  lane, lane_bytes = lane + clock() - before, lane_bytes + next_index - index
  return next_index, due
end
started = clock()
for at = 1, #bytes, Service.maximum_block do terminal:write(bytes:sub(at, at + Service.maximum_block - 1)) end
local elapsed = clock() - started
Flood.run = run
terminal:close()
result.processing_mib_s, result.fast_lane_bytes, result.fast_lane_time = mebibytes / elapsed, lane_bytes / #bytes, lane / elapsed

-- Both together, as the app schedules them.
pty, terminal = child(), Terminal.new(options())
local session = { pty = pty, terminal = terminal }
local service = Service.new({ clock = clock })
started, total = nil, 0
local processing, largest, turns = 0, 0, 0
while not pty.eof do
  local before = clock()
  local count = service:exchange({ session }, function(endpoint) endpoint:flush() end, function(target, output) target.terminal:write(output); return target.terminal:take_suited() end)
  if count > 0 then
    started, total, turns = started or before, total + count, turns + 1
    processing, largest = processing + service.stats.processing, math.max(largest, service.stats.block)
  end
end
elapsed = clock() - started
result.together_mib_s, result.processing_share, result.largest_block, result.turns = total / 1048576 / elapsed, processing / elapsed, largest, turns
pty:shutdown(); terminal:close()
print(Json.encode(result))
