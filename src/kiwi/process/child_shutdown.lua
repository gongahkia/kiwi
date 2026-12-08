local Shutdown = {}
Shutdown.__index = Shutdown

local signals = { 1, 15, 9 } -- HUP, TERM, KILL
local grace = 0.25
local poll_interval = 0.01

function Shutdown.new(clock, pause)
  return setmetatable({ clock = clock, pause = pause, pending = {} }, Shutdown)
end

function Shutdown:add(child)
  if self.pending[child] then return end
  if child.pid == nil or child:poll_exit() then
    child:close_descriptors()
    return
  end
  child:signal_shutdown(signals[1])
  if child.hangup then child:hangup() end
  self.pending[child] = { phase = 1, deadline = self.clock() + grace }
end

function Shutdown:poll()
  if next(self.pending) == nil then return math.huge, false end
  local now = self.clock()
  local delay = math.huge
  local in_grace = false
  for child, pending in pairs(self.pending) do
    if child:poll_exit() then
      child:close_descriptors()
      self.pending[child] = nil
    else
      if pending.deadline and now >= pending.deadline then
        pending.phase = pending.phase + 1
        local signal = signals[pending.phase]
        if signal then
          child:signal_shutdown(signal)
          pending.deadline = now + grace
        else
          child:close_descriptors()
          pending.deadline = nil
        end
      end
      -- Continue reaping a slow child while other windows are alive. The
      -- final application exit is bounded even if the kernel delays waitpid.
      if pending.deadline then
        in_grace = true
        delay = math.min(delay, poll_interval, pending.deadline - now)
      else
        delay = math.min(delay, grace)
      end
    end
  end
  return delay, in_grace
end

function Shutdown:finish()
  local delay, in_grace = self:poll()
  while in_grace do
    self.pause(delay)
    delay, in_grace = self:poll()
  end
end

return Shutdown
