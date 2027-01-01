-- What Kiwi does inside, one JSON object a line, for whoever is debugging it.
-- KIWI_LOG=stderr or KIWI_LOG=/absolute/new/file turns it on; it costs nothing
-- otherwise. Like the performance trace it holds no terminal text, commands,
-- paths or titles: a value is a number, a boolean or one of the fixed words
-- that the code itself uses, and anything else is an error here, not a leak.
local Json = require("kiwi.json")
local Log = { enabled = false }

local areas = { config = true, gpu = true, jit = true, layout = true, pane = true, pty = true, window = true }
local clock, started, output

function Log.start(target, now)
  assert(target == "stderr" or type(target) == "string" and target:sub(1, 1) == "/" and not target:find("%c"),
    "KIWI_LOG must be stderr or a new absolute file path")
  if target == "stderr" then output = io.stderr
  else
    assert(require("kiwi.platform.filesystem").write_new_file(target, ""))
    output = assert(io.open(target, "ab"))
    output:setvbuf("line")
  end
  clock = now or require("kiwi.bench.process_metrics").monotonic_seconds
  started, Log.enabled = clock(), true
  local traces = 0 -- all compiled code is lost at a flush, which should never happen (see kiwi.runtime)
  Log.trace = function(what)
    if what == "stop" then traces = traces + 1
    elseif what == "flush" then Log.event("jit", "compiled-code-dropped", { traces = traces }); traces = 0 end
  end
  jit.attach(Log.trace, "trace")
end

function Log.stop()
  if output and output ~= io.stderr then output:close() end
  output, Log.enabled = nil, false
  if Log.trace then jit.attach(Log.trace); Log.trace = nil end
end

function Log.from_environment()
  local target = os.getenv("KIWI_LOG")
  if target and target ~= "" then Log.start(target) end
end

local function word(value) return #value <= 48 and value:match("^[%a][%w_%-%.]*$") ~= nil end

function Log.event(area, name, fields)
  if not Log.enabled then return end
  assert(areas[area], "unknown log area") ; assert(word(name), "a log event needs a fixed name")
  local entry = { at_ms = math.floor((clock() - started) * 1e5 + 0.5) / 100, area = area, event = name }
  for key, value in pairs(fields or {}) do
    local kind = type(value)
    assert(kind == "boolean" or kind == "number" and value == value and math.abs(value) < math.huge
      or kind == "string" and word(value), "log field " .. key .. " must be a number, a boolean or a fixed word")
    assert(entry[key] == nil, "log field name is taken")
    entry[key] = value
  end
  output:write(Json.encode(entry), "\n")
end

return Log
