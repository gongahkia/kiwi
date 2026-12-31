-- Sends pointer events to the buttons that programs draw (kiwi.terminal.widgets).
local Terminal = require("kiwi.session.terminal")
local Widgets = require("kiwi.terminal.widgets")

local WidgetPointer = {}
WidgetPointer.__index = WidgetPointer

function WidgetPointer.new(sync_shape) return setmetatable({ sync_shape = sync_shape, pane = nil }, WidgetPointer) end

local function redraw(pane)
  if pane.session.renderer then pane.session.renderer:invalidate("terminal") end
end

-- True when a button took the event.
function WidgetPointer:handle(pane, event)
  local state, was = Terminal.state(pane.session.terminal), self.pane
  if was and was ~= pane then self:leave() end
  if not state.widgets then return false end
  local handled, changed = Widgets.pointer(state, event)
  if changed then redraw(pane) end
  self.pane = state.widgets.hover and pane or nil
  if self.pane ~= was then self.sync_shape() end
  return handled
end

function WidgetPointer:leave()
  local pane = self.pane
  if not pane then return end
  self.pane = nil
  local terminal = pane.session.terminal
  if terminal and not terminal.closed and Widgets.leave(Terminal.state(terminal)) then redraw(pane) end
  self.sync_shape()
end

return WidgetPointer
