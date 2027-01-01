local SelectionPointer = {}
SelectionPointer.__index = SelectionPointer

local bit = require("bit")

local double_click_seconds = 0.4 -- unless the event says what macOS is set to
local click_distance = 4
local scroll_seconds = 0.04
local maximum_scroll_rows = 10

local function clamp(value, lower, upper)
  return math.max(lower, math.min(value, upper))
end

local function finite(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

local function application_mouse_enabled(modes)
  return modes and (modes.mouse_tracking == "x10" or modes.mouse_tracking == "normal" or modes.mouse_tracking == "button" or modes.mouse_tracking == "any")
end

local function mouse_captures_shift(modes, policy)
  if policy == "always" then return true end
  if policy == "never" then return false end
  local application_request = modes and modes.mouse_shift_escape
  if policy == true then return application_request ~= false end
  return application_request == true
end

local function shift_override(event, modes, policy)
  return event.button == 0 and bit.band(event.modifiers or 0, 0x0001) ~= 0
    and not mouse_captures_shift(modes, policy)
end

function SelectionPointer.application_captures(event, modes, policy)
  return application_mouse_enabled(modes) and not
    (bit.band(event.modifiers or 0, 0x0001) ~= 0 and not mouse_captures_shift(modes, policy))
end

function SelectionPointer.new()
  return setmetatable({ drag = nil, last_click = nil }, SelectionPointer)
end

function SelectionPointer:reset()
  self.drag, self.edge = nil, nil
  self.last_click = nil
end

function SelectionPointer.cell_position(x, y, content_scale, cell_width, cell_height, columns, rows)
  assert(finite(x) and finite(y) and finite(content_scale) and finite(cell_width) and finite(cell_height), "pointer position must be finite")
  assert(content_scale > 0 and cell_width > 0 and cell_height > 0 and columns > 0 and rows > 0, "pointer cell geometry must be positive")
  return clamp(math.floor(x * content_scale / cell_width), 0, columns - 1), clamp(math.floor(y * content_scale / cell_height), 0, rows - 1)
end

function SelectionPointer:next_click(event)
  local previous = self.last_click
  if not finite(event.time) then
    self.last_click = nil
    return 1
  end
  local count = 1
  if previous and event.time >= previous.time and event.time - previous.time <= (event.double_click or double_click_seconds)
    and math.abs(event.x - previous.x) <= click_distance
    and math.abs(event.y - previous.y) <= click_distance then
    count = previous.count < 3 and previous.count + 1 or 1
  end
  self.last_click = { count = count, time = event.time, x = event.x, y = event.y }
  return count
end

-- A drag grows by the unit it began with. Its anchor is a retained row, so output
-- and scrolling during the drag do not move it.
function SelectionPointer:update_drag(state, row, column)
  local drag = self.drag
  if state:selection_scope() ~= drag.scope then return false end -- the program changed screens
  local start, finish = state:selection_unit(drag.unit, row, column)
  if drag.unit == "cell" and not drag.moved and start.line_id == drag.start.line_id and start.column == drag.start.column then return false end
  if drag.last_line == start.line_id and drag.last_column == start.column then return false end
  drag.moved, drag.last_line, drag.last_column = true, start.line_id, start.column
  state:extend_selection(drag.start, drag.finish, start, finish, drag.mode)
  return true
end

function SelectionPointer:begin(state, unit, start, finish, mode)
  self.drag = { unit = unit, start = start, finish = finish, mode = mode, scope = state:selection_scope() }
  self.edge = nil
end

-- Past the top or bottom edge a drag keeps scrolling while the pointer rests there.
function SelectionPointer:track_edge(event)
  local rows = event.overshoot or 0
  if rows == 0 then self.edge = nil; return end
  self.edge = { rows = clamp(rows, -maximum_scroll_rows, maximum_scroll_rows), column = event.selection_column, at = self.edge and self.edge.at }
end

function SelectionPointer:scroll_wait(now)
  if not self.drag or not self.edge then return math.huge end
  return math.max(0, (self.edge.at or now) - now)
end

function SelectionPointer:scroll(state, now)
  if self:scroll_wait(now) > 0 then return false end
  local edge = self.edge
  edge.at = now + scroll_seconds
  if not state:scroll_history(-edge.rows) then return false end
  self:update_drag(state, edge.rows < 0 and 0 or state.rows - 1, edge.column)
  return true
end

function SelectionPointer:handle(event, state, modes, mouse_shift_capture)
  if self.drag ~= nil then
    if event.kind == "motion" then
      self:track_edge(event)
      return true, self:update_drag(state, event.selection_row, event.selection_column)
    end
    if event.kind == "button" and event.button == 0 and event.action == "release" then
      local changed = self:update_drag(state, event.selection_row, event.selection_column)
      local drag = self.drag
      self.drag, self.edge = nil, nil
      self.clicked = drag.unit == "cell" and not drag.moved and not drag.mode -- a plain click that selected nothing
      return true, changed
    end
  end
  local captured = application_mouse_enabled(modes)
  if captured and not shift_override(event, modes, mouse_shift_capture) then
    self.drag, self.edge = nil, nil
    return false, false
  end
  if event.kind ~= "button" or event.button ~= 0 or event.action ~= "press" then return false, false end
  local modifiers = event.modifiers or 0
  local view = not captured and bit.band(modifiers, 0x0001) ~= 0 and state:selection_view()
  if view and view.active and view.visible and not view.empty then -- Shift-click moves the end
    self.last_click = nil
    self:begin(state, "cell", view.anchor, view.anchor, view.mode)
    self.drag.moved = true
    return true, self:update_drag(state, event.selection_row, event.selection_column)
  end
  local unit = ({ "cell", "word", "line" })[self:next_click(event)]
  local start, finish = state:selection_unit(unit, event.selection_row, event.selection_column)
  local block = unit == "cell" and bit.band(modifiers, 0x0004) ~= 0 and "block" or nil -- Option selects a rectangle
  self:begin(state, unit, start, finish, block)
  state:extend_selection(start, start, start, unit == "cell" and start or finish, block)
  return true, true
end

return SelectionPointer
