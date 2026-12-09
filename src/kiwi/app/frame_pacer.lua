-- Paces presentation to the display so bursts of terminal output coalesce.
--
-- Rendering blocks while the surface waits for a free drawable (vsync with
-- FIFO presentation). Rendering again immediately after a present therefore
-- stalls the event loop for most of a refresh interval, and on macOS a PTY
-- delivers about 1 KiB per read, so a fast producer was drained at roughly
-- 1 KiB per frame. Holding the next render until most of an interval has
-- passed lets the loop keep reading meanwhile. A render requested after an
-- idle gap, such as a keystroke echo, is never delayed.
local FramePacer = {}
FramePacer.__index = FramePacer

FramePacer.default_interval = 1 / 60
-- Wake slightly before the refresh so the frame is ready for that vsync.
FramePacer.lead = 0.75

function FramePacer.new(interval)
  interval = interval or FramePacer.default_interval
  assert(type(interval) == "number" and interval > 0 and interval <= 1, "frame pacer interval must be in (0, 1] seconds")
  return setmetatable({ interval = interval, last_present = nil }, FramePacer)
end

-- Builds a pacer from a refresh rate in Hz, ignoring absent or implausible values.
function FramePacer.from_refresh(hz)
  if type(hz) == "number" and hz >= 20 and hz <= 500 then return FramePacer.new(1 / hz) end
  return FramePacer.new()
end

-- The earliest time the next frame should be rendered.
function FramePacer:earliest(now)
  if self.last_present == nil then return now end
  return math.max(now, self.last_present + self.interval * FramePacer.lead)
end

function FramePacer:ready(now)
  return self:earliest(now) <= now
end

function FramePacer:presented(at)
  self.last_present = at
end

-- Forgets the last present, so the next render is not delayed (for example
-- after a resize, where the drawable was just reconfigured).
function FramePacer:reset()
  self.last_present = nil
end

return FramePacer
