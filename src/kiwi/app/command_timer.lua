-- Shows how long the active pane's command has been running in the window's subtitle.
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")

local Timer = { covered_seconds = 10 }
Timer.__index = Timer

-- `history` is shared by every window, so a run in one tab helps estimate the next in another.
-- `finished(region, state)` hears of each command that ended.
function Timer.new(window, history, finished)
  return setmetatable({ window = window, history = history, finished = finished, text = "" }, Timer)
end

-- Every look at a pane's finished commands goes through here: each is reported once, to whoever looks first.
function Timer:observe(state) return Status.observe(state, self.history, self.finished) end

-- Learns from every pane, and sets `due`, the next time the text will change by itself.
function Timer:step(panes, state, configuration, now, visible)
  for _, pane in pairs(panes) do self:observe(Terminal.state(pane.session.terminal)) end
  self.due = nil
  if not visible then return end
  local text, wait
  if configuration.command_timer and self.window.set_subtitle then
    text, wait = Status.timer(Status.current(state.command_regions, now, self.history), configuration.command_timer_after)
  end
  if (text or "") ~= self.text then
    self.text = text or ""
    self.window:set_subtitle(self.text)
  end
  -- Behind other windows nobody reads the seconds.
  if wait then self.due = now + (self.window.is_covered and self.window:is_covered() and math.max(wait, Timer.covered_seconds) or wait) end
end

return Timer
