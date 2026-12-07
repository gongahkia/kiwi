local ffi = require("ffi")
local Pty = require("kiwi.process.pty")
local clock = require("kiwi.bench.process_metrics").monotonic_seconds

local Command = {}

-- Multiplexer utility commands run without a display, with bounded output
-- and time. Interactive clients use their ordinary terminal pane instead.
function Command.run(argv, environment, maximum)
  local ok, pty = pcall(Pty.spawn, argv, 80, 24, environment)
  if not ok then return nil, tostring(pty) end
  maximum = maximum or 32 * 1024
  local deadline = clock() + 5
  local chunks, size = {}, 0
  while true do
    local chunk = pty:read_available(maximum + 1 - size)
    chunks[#chunks + 1] = chunk
    size = size + #chunk
    local status = pty:poll_exit()
    if size > maximum then
      pty:shutdown()
      return nil, "multiplexer command exceeded its output limit"
    end
    if status and pty.eof then
      pty:shutdown()
      return table.concat(chunks), status
    end
    if clock() >= deadline then
      pty:shutdown()
      return nil, "multiplexer command timed out"
    end
    ffi.C.usleep(1000)
  end
end

return Command
