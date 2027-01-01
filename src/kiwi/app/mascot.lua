-- What the kiwi in the corner reacts to, and whether there is room for it. native/mascot.swift draws and
-- moves it, and sends it to sleep: nothing here waits for it or wakes up because of it.
--
-- Over a pane it stands only on blank cells of the live screen. Text that comes near makes it step aside at
-- once; it returns when the place has been free for a moment.
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")

local Mascot = { places = { pane = 1, title = 2 }, returns = 0.6, headroom = 0.2, stirs = 20, margin = 6, bell_seconds = 2,
  corners = { ["bottom-right"] = true, ["bottom-left"] = true, ["top-right"] = true, ["top-left"] = true },
  levels = { calm = 0, normal = 1, lively = 2 }, kinds = { "running", "results", "agents", "bells" } }
Mascot.__index = Mascot

local function fail(line, key, what) error("configuration line " .. line .. " " .. key .. " " .. what) end

-- One `mascot…` line of the settings file, into the configuration.
function Mascot.parse_setting(config, key, raw, line)
  local value = raw:match('^"([^"\\]*)"$') or raw
  local function number(minimum, maximum)
    local found = value:match("^%d+$") and tonumber(value)
    if not found or found < minimum or found > maximum then fail(line, key, ("must be %d to %d"):format(minimum, maximum)) end
    return found
  end
  if key == "mascot" then
    if value ~= "true" and value ~= "false" then fail(line, key, "must be true or false") end
    config.mascot = value == "true"
  elseif key == "mascot-place" then
    if not Mascot.places[value] and value ~= "notch" then fail(line, key, "must be pane, title or notch") end
    config.mascot_place = value
  elseif key == "mascot-corner" then
    if not Mascot.corners[value] then fail(line, key, "must be bottom-right, bottom-left, top-right or top-left") end
    config.mascot_corner = value
  elseif key == "mascot-liveliness" then
    if not Mascot.levels[value] then fail(line, key, "must be calm, normal or lively") end
    config.mascot_liveliness = value
  elseif key == "mascot-reacts" then
    local reacts = { running = false, results = false, agents = false, bells = false }
    for name in (value .. ","):gmatch("%s*([^,]-)%s*,") do
      if name ~= "none" then
        if reacts[name] == nil then fail(line, key, "lists running, results, agents and bells, or none") end
        reacts[name] = true
      end
    end
    config.mascot_reacts = reacts
  elseif key == "mascot-size" then config.mascot_size = number(24, 160)
  elseif key == "mascot-after" then config.mascot_after = number(0, 86400)
  elseif key == "mascot-sleep" then config.mascot_sleep = number(0, 86400)
  else error("configuration line " .. line .. " has an unknown key: " .. key) end
end

function Mascot.new(window)
  return setmetatable({ window = window, seen = setmetatable({}, { __mode = "k" }) }, Mascot)
end

-- What the panes of this window amount to: how the bird stands, what just happened, and when to look again.
function Mascot:read(panes, configuration, now)
  local reacts, resting, moment, due, stirred = configuration.mascot_reacts, "idle", nil, nil, false
  for _, pane in pairs(panes) do
    local state = Terminal.state(pane.session.terminal)
    local seen, regions = self.seen[pane.session], state.command_regions
    local last = Status.last(regions)
    if not seen then -- what ended before it was there is no news
      seen = { last = last, bells = state.stats.bells, bell_at = -math.huge, revision = regions.revision }
      self.seen[pane.session] = seen
    end
    if regions.revision ~= seen.revision then seen.revision, stirred = regions.revision, true end
    local running, agent = Status.running(regions), reacts.agents and state.program_status:summary() or nil
    if agent and agent.state == "blocked" then resting = "waiting"
    elseif agent and agent.state == "working" and resting == "idle" then resting = "watching" end
    if agent and agent.state ~= seen.agent and seen.agent == "working" then
      if agent.state == "done" then moment = moment or "celebrating" elseif agent.state == "error" then moment = "sad" end
    end
    seen.agent = agent and agent.state
    if reacts.running and running and not running.full_screen and not state.program_status:summary() then
      local elapsed = Status.elapsed(running, now)
      if elapsed and elapsed >= configuration.mascot_after then if resting == "idle" then resting = "watching" end
      elseif elapsed then due = math.min(due or math.huge, now + configuration.mascot_after - elapsed) end
    end
    if last ~= seen.last then
      seen.last = last
      local took, outcome = last and Status.elapsed(last), Status.outcome(last)
      if reacts.results and took and took >= configuration.mascot_after and not last.full_screen and last.exit_status ~= 130 then -- Control-C is the user's choice
        if outcome == "failed" then moment = "sad" elseif outcome == "succeeded" and moment ~= "sad" then moment = "celebrating" end
      end
    end
    if state.stats.bells ~= seen.bells then
      seen.bells = state.stats.bells
      if reacts.bells and not moment and now - seen.bell_at >= Mascot.bell_seconds then moment, seen.bell_at = "waiting", now end
    end
  end
  return resting, moment, due, stirred
end

local function blank(cell, background)
  return not cell.continuation and (cell.glyph == " " or cell.glyph == "" or cell.glyph == nil) and cell.bg == background
end

-- The place in points from the top left of the window's content, or nil when it would stand on something.
function Mascot.spot(state, viewport, font, configuration)
  local scale = font.content_scale or 1
  local side, margin = configuration.mascot_size, Mascot.margin
  local left, top, width, height = viewport.x / scale, viewport.y / scale, viewport.width / scale, viewport.height / scale
  if state.active_screen ~= state.primary or state.history_offset ~= 0 or width < side * 3 or height < side * 2 then return nil end
  local corner = configuration.mascot_corner
  local x = corner:find("left") and margin or width - side - margin
  local y = corner:find("top") and margin or height - side
  local cell_width, cell_height = font.cell_width / scale, font.cell_height / scale
  local first, last = math.max(0, math.floor(x / cell_width)), math.min(state.columns - 1, math.floor((x + side) / cell_width))
  local from, to = math.max(0, math.floor((y - side * Mascot.headroom) / cell_height)), math.min(state.rows - 1, math.ceil((y + side) / cell_height) - 1) -- with room to jump
  local cursor, background, rows = state.cursor, state.colors.background, state.primary.rows
  if cursor and cursor.row >= from and cursor.row <= to and cursor.column >= first - 2 and cursor.column <= last then return nil end
  for row = from, to do
    local cells = rows[row].cells
    for column = first, last do if not blank(cells[column], background) then return nil end end
  end
  return left + x, top + y
end

-- `spec`: panes, state, viewport, font, configuration, now, and `blocked` while something else covers the pane.
function Mascot:step(spec)
  local configuration, window, now = spec.configuration, self.window, spec.now
  self.due = nil
  local place = configuration.mascot and Mascot.places[configuration.mascot_place] or 0
  if place == 0 then
    if self.place then window:mascot_place(0, 0, 0, 0, false, 0, 0); self.place, self.key, self.told, self.shown = nil, nil, nil, nil end
    return
  end
  local x, y = 0, 0
  if place == 1 then
    x, y = nil, nil
    if spec.viewport and not spec.blocked then x, y = Mascot.spot(spec.state, spec.viewport, spec.font, configuration) end
    if not x then self.free_at = nil
    elseif not self.shown and self.key then
      self.free_at = self.free_at or now
      if now < self.free_at + Mascot.returns then self.due, x = self.free_at + Mascot.returns, nil end
    end
  end
  if x then
    local key = table.concat({ place, x, y, configuration.mascot_size, configuration.mascot_corner, configuration.mascot_liveliness, configuration.mascot_sleep }, " ")
    if key ~= self.key then
      self.key, self.place = key, place
      window:mascot_place(place, x, y, configuration.mascot_size, configuration.mascot_corner:find("left") ~= nil, Mascot.levels[configuration.mascot_liveliness], configuration.mascot_sleep)
    end
  end
  if self.place then
    local shown = x ~= nil
    if shown ~= self.shown then self.shown = shown; window:mascot_show(shown) end
  end
  local resting, moment, due, stirred = self:read(spec.panes, configuration, now)
  if due then self.due = math.min(self.due or math.huge, due) end
  local awake = stirred and now >= (self.told_at or -math.huge) + Mascot.stirs -- any command keeps it from dozing off
  if self.place and (moment or resting ~= self.told or awake) then self.told, self.told_at = resting, now; window:mascot_tell(resting, moment) end
end

return Mascot
