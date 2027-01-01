-- Maps host wheel deltas to primary-screen history navigation without
-- interfering with terminal mouse reporting or alternate-screen scroll mode.
local Tuning = require("kiwi.tuning")
local Wheel = {}
Wheel.__index = Wheel

Wheel.maximum_lines_per_event = 16

local function finite_number(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

-- The setting mouse-scroll-multiplier, for the terminal and the programs in it.
function Wheel.scale(event)
  local factor = Tuning.mouse_scroll_multiplier
  if event.kind ~= "wheel" or factor == 1 then return end
  event.delta, event.precise_points, event.horizontal_delta = event.delta and event.delta * factor, event.precise_points and event.precise_points * factor, event.horizontal_delta and event.horizontal_delta * factor
end

function Wheel.new()
  return setmetatable({ remainder = 0 }, Wheel)
end

function Wheel:reset()
  self.remainder = 0
  self.precise = nil
end

function Wheel.precise_delta(event, modes, cell_points)
  if modes.alternate_screen or modes.mouse_tracking ~= "none"
    or not finite_number(event.precise_points) or not finite_number(cell_points) or cell_points <= 0 then
    return nil
  end
  local limit = Wheel.maximum_lines_per_event
  return math.max(-limit, math.min(limit, event.precise_points / cell_points))
end

function Wheel:consume(event, modes, cell_points, offset, limit)
  if type(event) ~= "table" or type(modes) ~= "table"
    or modes.alternate_screen == true or modes.mouse_tracking ~= "none" then
    self:reset()
    return nil
  end
  local precise = finite_number(event.precise_points) and finite_number(cell_points) and cell_points > 0
  local delta = precise and event.precise_points / cell_points or event.delta
  if not finite_number(delta) or delta == 0 then return nil end
  if limit ~= nil and ((delta > 0 and offset >= limit) or (delta < 0 and offset <= 0)) then
    self:reset()
    return nil
  end
  delta = math.max(-Wheel.maximum_lines_per_event, math.min(Wheel.maximum_lines_per_event, delta))
  if self.precise ~= precise or (self.remainder ~= 0 and (self.remainder > 0) ~= (delta > 0)) then
    self:reset()
  end
  self.precise = precise
  self.remainder = self.remainder + delta
  local lines = math.floor(math.abs(self.remainder))
  if lines == 0 then return nil end
  local direction = self.remainder < 0 and -1 or 1
  self.remainder = self.remainder - direction * lines
  return direction * lines
end

return Wheel
