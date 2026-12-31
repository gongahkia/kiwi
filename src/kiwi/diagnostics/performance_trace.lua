local Json = require("kiwi.json")
local Trace = {}
Trace.__index = Trace

local fields = {
  ["event-wait"] = { "requested_ms", "windows" },
  ["surface-configure"] = { "width", "height", "present_mode" },
  ["surface-acquire"] = { "status" },
  ["queue-submit"] = {},
  ["surface-present"] = { "status" },
  ["terminal-layout"] = { "columns", "rows" },
  ["model-update"] = {},
  ["render"] = { "presented" },
  ["input-queued"] = { "bytes" },
  ["pty-input-flush"] = { "bytes", "pending" },
  -- processing includes reading; block is the largest read. backlog and waited are what the
  -- reader thread already had when the turn began: a long wait there is a missed wake-up.
  ["pty-output"] = { "bytes", "reads", "pending", "processing_ms", "gathering_ms", "block", "backlog", "waited_ms" },
  -- Each starts at the key press or action.
  ["quick-terminal-show"] = { "prewarmed", "drawn" }, -- ordered in, after drawing if the last frame was out of date
  ["quick-terminal-frame"] = {}, -- the first frame drawn while shown
  ["quick-terminal-visible"] = { "visible_ms" }, -- when the window server first reported it visible
}

function Trace.new(clock, clock_name, capacity)
  return setmetatable({
    clock = clock, clock_name = clock_name, started = clock(),
    capacity = capacity or 4096, total = 0, ring = {},
  }, Trace)
end

function Trace:record(phase, window, start, ...)
  local schema = assert(fields[phase], "unknown performance trace phase")
  local event = {
    phase = phase, window = window,
    at_ms = (start - self.started) * 1000,
    elapsed_ms = (self.clock() - start) * 1000,
  }
  -- This accepts timings, enums and counts only. In particular, terminal
  -- strings, clipboard contents and native error text have no field here.
  assert(type(window) == "number")
  for index, name in ipairs(schema) do
    local value = select(index, ...)
    assert(type(value) == "number" or type(value) == "boolean")
    -- An unbounded wait has no deadline; JSON cannot represent infinity,
    -- so such a field is omitted and the inspector reads it as "no limit".
    if type(value) ~= "number" or (value == value and value > -math.huge and value < math.huge) then
      event[name] = value
    end
  end
  self.ring[self.total % self.capacity + 1] = event
  self.total = self.total + 1
end

function Trace:report()
  local events = Json.array({})
  local dropped = math.max(0, self.total - self.capacity)
  for index = dropped, self.total - 1 do
    events[#events + 1] = self.ring[index % self.capacity + 1]
  end
  return { schema_version = 1, clock = self.clock_name, clock_origin_seconds = self.started,
    dropped = dropped, events = events }
end

function Trace.from_environment()
  local path = os.getenv("KIWI_PERFORMANCE_TRACE")
  if not path or path == "" then return nil end
  assert(path:sub(1, 1) == "/" and path:sub(-1) ~= "/" and not path:find("%c"),
    "KIWI_PERFORMANCE_TRACE requires a new absolute file path")
  local metrics = require("kiwi.bench.process_metrics")
  local trace = Trace.new(metrics.monotonic_seconds, metrics.clock_name())
  trace.path = path
  return trace
end

function Trace:save()
  return require("kiwi.platform.filesystem").write_new_file(self.path, Json.encode(self:report()) .. "\n")
end

return Trace
