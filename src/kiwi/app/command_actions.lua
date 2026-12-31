-- What a person can do to one finished command: fold its output. The host gives
-- the active pane's state, a way to redraw it and a way to say what happened.
local Folds = require("kiwi.terminal.folds")
local Commands = {}
Commands.__index = Commands

-- context: state(), changed(), say(kind).
function Commands.new(context) return setmetatable({ context = context }, Commands) end

-- The finished command at a row of the view, for the context menu.
function Commands:at(row)
  local state = self.context.state()
  if state.active_screen ~= state.primary then return nil end
  return Folds.region_at(state, state:document_row(row))
end

function Commands:click(row, column)
  local state = self.context.state()
  local region = Folds.clicked(state, row, column)
  return region ~= nil and Folds.toggle(state, region) ~= nil
end

function Commands:hover(row, column)
  local over = Folds.clicked(self.context.state(), row, column) ~= nil
  if over == (self.over_fold or false) then return false end
  self.over_fold = over
  return true
end

function Commands:perform(action)
  local state = self.context.state()
  local live = state.history_offset == 0
  if action == "toggle-fold" then
    local region = self.target or Folds.current(state)
    local result, hidden = Folds.toggle(state, region)
    if not result then self.context.say("fold_none"); return nil, hidden end
    -- From the prompt, go to where the fold shows. Rows still on screen fold as they leave it.
    if result == "closed" and hidden == 0 then self.context.say("fold_waits")
    elseif result == "closed" and live then Folds.show(state, region) end
  elseif action == "fold-all" then
    local result, reason = Folds.toggle_all(state)
    if not result then self.context.say("fold_none"); return nil, reason end
    if live then self.context.say(result == "closed" and "folded" or "fold_opened") end
  else return nil, "unknown command action" end
  self.context.changed()
  return true
end

return Commands
