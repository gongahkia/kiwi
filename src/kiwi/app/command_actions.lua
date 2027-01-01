-- What a person can do to one finished command: fold its output, pin it or watch it, and follow a file. The host gives
-- the active pane's state, a way to redraw it and a way to say what happened.
local Folds = require("kiwi.terminal.folds")
local Pin = require("kiwi.app.pin")
local Filesystem = require("kiwi.platform.filesystem")
local LocalDirectory = require("kiwi.process.local_directory")
local Commands = { pinned_bytes = 256 * 1024 }
Commands.__index = Commands

-- context: state(), changed(), say(kind), open_pin(definition, last, bytes), and clock() for finished_at.
-- interval() gives the seconds between runs, and choose_file(directory) asks for a file: a path, false when cancelled.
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

-- A finished command that can run again: the one given, the one gone to, or else the last.
function Commands:repeatable(region)
  local context, state = self.context, self.context.state()
  if state.active_screen ~= state.primary then context.say("pin_none"); return nil, "alternate-screen" end
  local regions, navigation = state.command_regions, state.command_region_navigation
  region = region or navigation and regions.by_id[navigation.id]
  for index = #regions.regions, 1, -1 do
    if region then break end
    local candidate = regions.regions[index]
    if candidate.state == "completed" and candidate.output_start then region = candidate end
  end
  if not region or region.state ~= "completed" or not region.output_start or region.full_screen then context.say("pin_none"); return nil, "no-completed-output" end
  if not region.command_text then context.say("pin_unknown"); return nil, "the shell did not report the command" end
  local directory = LocalDirectory.path(state.shell.directories[region.cwd_id])
  if not directory then context.say("pin_elsewhere"); return nil, "the command did not run on this Mac" end
  return region, directory
end

-- Pin it. The new pane shows the output there is, so nothing runs until a file changes or the user asks.
function Commands:pin(region)
  local context, state, directory = self.context, self.context.state(), nil
  region, directory = self:repeatable(region)
  if not region then return nil, directory end
  local definition, reason = Pin.definition(region.command_text, directory)
  if not definition then context.say("pin_unknown"); return nil, reason end
  local ago = region.finished_at and context.clock and math.max(0, context.clock() - region.finished_at) or 0
  local text = state:command_output(Commands.pinned_bytes, region.id) or ""
  local opened, problem = context.open_pin(definition, { status = region.exit_status, at = math.floor(os.time() - ago) }, Pin.replay(definition, text, region.exit_status))
  if not opened then context.say("pin_room"); return nil, problem end
  return true
end

-- Run it again every few seconds, in a pane of its own.
function Commands:watch(region)
  local context, directory = self.context, nil
  region, directory = self:repeatable(region)
  if not region then return nil, directory end
  local definition, reason = Pin.watching(region.command_text, directory, context.interval())
  if not definition then context.say("pin_unknown"); return nil, reason end
  local opened, problem = context.open_pin(definition)
  if not opened then context.say("pin_room"); return nil, problem end
  return true
end

-- The file a selected path names, seen from the pane's folder.
function Commands.named_file(text, directory)
  text = text and text:match("^%s*(.-)%s*$"):gsub("^(['\"])(.*)%1$", "%2")
  if not text or text == "" or text:find("%c") then return nil end
  if text:sub(1, 2) == "~/" then text = (os.getenv("HOME") or "") .. text:sub(2)
  elseif text:sub(1, 1) ~= "/" then
    if not directory then return nil end
    text = directory .. "/" .. text
  end
  for _, path in ipairs({ text, (text:gsub(":%d+:?%d*:?$", "")) }) do
    if Filesystem.kind(path) == "file" then return Filesystem.realpath(path:match("^(.*)/")) .. "/" .. path:match("[^/]*$") end -- the name stays: a log may be a link that moves
  end
end

function Commands:follow()
  local context, state = self.context, self.context.state()
  local current = state.shell.current_directory
  local directory = LocalDirectory.path(current)
  local selected = (directory or not current) and Commands.named_file((state:selection_text(4096)), directory) -- a path on another computer is none here
  local path = selected or context.choose_file(directory)
  if not path then return path == false or nil, "no file" end
  local definition, reason = Pin.following(path)
  if not definition then context.say("pin_room"); return nil, reason end
  local opened, problem = context.open_pin(definition)
  if not opened then context.say("pin_room"); return nil, problem end
  return true
end

function Commands:perform(action)
  if action == "pin-command" then return self:pin(self.target) end
  if action == "watch-command" then return self:watch(self.target) end
  if action == "follow-file" then return self:follow() end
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
