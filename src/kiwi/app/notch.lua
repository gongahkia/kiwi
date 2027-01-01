-- What the notch panel shows: commands that take a while, how they ended, pinned commands, password
-- prompts and, if asked for, bells and coding agents. Nothing here draws; native/notch.swift does.
--
-- A pane the user is looking at is no news, so it is left out unless `notch-when = always`.
-- The listing is sent only when it changed: the Swift side counts the seconds itself.
local Activity = require("kiwi.app.activity")
local Config = require("kiwi.config")
local Json = require("kiwi.json")
local MenuBar = require("kiwi.app.menu_bar")
local PaneText = require("kiwi.app.pane_text")
local Reply = require("kiwi.app.agent_reply")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")
local WindowTitle = require("kiwi.app.window_title")

local Notch = { after = 10, long_running = 3600, interval = 0.2, secret_interval = 0.5, maximum_bytes = 200, maximum_question = 1200,
  defaults = { commands = true, results = true, pins = true, passwords = true, bells = false, agents = false } }
Notch.__index = Notch

-- What stands beside the notch when several things happen: what needs the user, then what runs, then how things ended.
local ranks = { password = 1, waiting = 1, failed = 2, running = 3, pin_failed = 4, done = 5, bell = 6 }

local function shorten(text, maximum)
  if #text <= maximum then return text end
  while maximum > 0 and text:byte(maximum + 1) >= 0x80 and text:byte(maximum + 1) < 0xc0 do maximum = maximum - 1 end
  return text:sub(1, maximum) .. "…"
end

function Notch.new(manager, api)
  return setmetatable({ manager = manager, api = api, clock = api.clock, -- the clock command regions use, not the time since the Mac started
    next_at = 0, serial = 0, sessions = {},
    seen = setmetatable({}, { __mode = "k" }) }, Notch)
end

-- How the panel looks and opens, for AppKit and for the sample in the Settings window.
function Notch.look(configuration)
  local function chosen(key, field)
    local names = {}
    for _, name in ipairs(Config.lists[key]) do if configuration[field][name] then names[#names + 1] = name end end
    return Json.array(names)
  end
  return { beside = chosen("notch-beside", "notch_beside"), buttons = chosen("notch-buttons", "notch_buttons"), progress = configuration.notch_progress,
    open = configuration.notch_open, delay = configuration.notch_hover_delay, stay = configuration.notch_stay, haptics = configuration.notch_haptics,
    moves = configuration.notch_animation, width = configuration.notch_width, display = configuration.notch_display, fullScreen = configuration.notch_in_full_screen }
end

function Notch:configure(wanted, show, always, commands, after, look)
  if wanted ~= self.wanted then self.override = nil end -- a changed setting ends an earlier toggle
  self.wanted, self.show, self.always, self.commands, self.after, self.appearance = wanted, show, always, commands, after, look
  self:sync()
end

function Notch:shown()
  if self.override ~= nil then return self.override end
  return self.wanted == true
end

function Notch:toggle() self.override = not self:shown(); self:sync() end

function Notch:sync()
  self.signature, self.next_at = nil, 0
  if not self:shown() then self:remove() end
  if self.api.notch_checked then self.api.notch_checked(self:shown()) end
end

function Notch:remove()
  if self.present then self.api.notch_set(nil) end
  self.present, self.sessions, self.due, self.started = false, {}, nil, false
end

-- One pane's entry, or nil and the seconds until it may need one. `event` names a moment worth opening for.
function Notch:describe(session, state, now, looked_at)
  local show, regions = self.show, state.command_regions
  local region = Status.running(regions)
  local name = self.commands and region and region.title or nil
  if show.passwords and session.pty and session.pty.is_reading_secret and session.pty:is_reading_secret() then
    return { kind = "password", title = "Password needed", note = name, event = "password:" .. (region and region.id or 0) }
  end
  if state.program_status:summary() then -- it reports for itself; a plain timer beside that would mislead
    if not show.agents then return nil end
    local item = MenuBar.describe(state, now, nil, self.commands)
    if not item then return nil end
    item.kind = item.kind == "done" and "done" or item.group
    if item.kind ~= "running" then item.event = "agent:" .. item.kind .. ":" .. (item.note or "") end
    item.agent, item.group = true, nil
    return item
  end
  if session.pin then
    if not show.pins or session.pin.file then return nil end -- a followed file neither passes nor fails
    local last = Status.last(regions)
    local failed = last and Status.outcome(last) == "failed"
    local item = { kind = failed and "pin_failed" or last and "pin_passed" or "pin_waiting", pin = true, working = region ~= nil,
      title = self.commands and session.pin.command or "Pinned command",
      note = (state.user_vars or {}).kiwi_pin == "paused" and "Paused" or failed and "Exit " .. last.exit_status or last and "Passing" or "First run",
      ago = last and last.finished_at and math.max(0, now - last.finished_at) or nil }
    item.event = last and (failed and "pin failed" or "pin passed") or nil -- only a change between the two is news
    return item
  end
  if region then
    if region.full_screen or not show.commands then return nil end
    local progress, elapsed = Activity.progress(state), Status.elapsed(region, now)
    if not elapsed then return nil end
    if elapsed < self.after and not (progress and progress.progress) then return nil, self.after - elapsed end
    local estimate = self.manager.command_history and self.manager.command_history:estimate(Status.key(region))
    return { kind = "running", title = name or "Command", elapsed = elapsed, estimate = estimate, progress = progress and progress.progress or nil,
      trouble = progress and (progress.state == "error" or progress.state == "paused") and progress.state or nil }
  end
  region = Status.last(regions)
  if region and looked_at then region.looked_at = true end
  local outcome, took = Status.outcome(region), region and Status.elapsed(region)
  if show.results and region and not region.looked_at and not region.full_screen and took and took >= self.after
    and (outcome == "succeeded" or outcome == "failed") and region.exit_status ~= 130 then -- Control-C is the user's choice
    return { kind = outcome == "failed" and "failed" or "done", title = self.commands and region.title or "Command", region = region.id,
      note = (outcome == "failed" and "Exit " .. region.exit_status .. " after " or "Took ") .. Status.duration(took),
      ago = math.max(0, now - region.finished_at), event = "result:" .. region.id }
  end
  if show.bells then
    local heard = self.seen[session] and self.seen[session].bells or state.stats.bells
    if state.stats.bells > heard then
      return { kind = "bell", title = self.commands and region and region.title or "Bell", note = "Rang the bell", event = "bell:" .. state.stats.bells }
    end
  end
  return nil
end

function Notch:collect(now)
  local items, sessions, wait, flash = {}, {}, nil, nil
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = controller.adapter
    if adapter and adapter.workspace then
      local ids, panes, front = {}, adapter.workspace().panes, adapter.looked_at()
      for id in pairs(panes) do ids[#ids + 1] = id end
      table.sort(ids)
      for _, id in ipairs(ids) do
        local session = panes[id].session
        local state, looked_at = Terminal.state(session.terminal), session == front
        local item, soon = self:describe(session, state, now, looked_at)
        if soon then wait = math.min(wait or soon, soon) end
        local seen = self.seen[session]
        if not seen then seen = { bells = state.stats.bells, event = not self.started and item and item.event or nil }; self.seen[session] = seen end
        if looked_at then seen.bells = state.stats.bells end
        local news = item and item.event
        -- A pinned command that passes for the first time, or again, is no news; one that changed is.
        if news and news ~= seen.event and not looked_at and not (item.pin and not seen.event and news == "pin passed") then flash = session end
        if news or not (item and item.pin) then seen.event = news end
        if item and (self.always or not looked_at) then
          local directory = state.shell.current_directory
          item.event, item.id = nil, #items + 1
          item.place = directory and directory.path and WindowTitle.fallback(directory.path, os.getenv("HOME")) or nil
          if item.kind == "waiting" and self.manager.agents then
            item.token = self.manager.agents:question(session)
            local screen = item.token and self.commands and PaneText.read(state, nil, nil, Reply.maximum_screen_bytes)
            item.options = screen and Reply.options(screen.text) or nil
          end
          if not item.options or #(item.note or "") > self.maximum_question then item.token, item.options = nil, nil end -- answered where it can be read whole
          if item.options then item.title = shorten(item.title, self.maximum_bytes)
          else item.title, item.note = shorten(item.title, self.maximum_bytes), item.note and shorten(item.note, self.maximum_bytes) end
          items[item.id], sessions[item.id] = item, session
        end
      end
    end
  end
  self.started = true
  return items, sessions, wait, flash
end

-- The entry beside the notch, and the seconds until that may change. A command that has run for an hour
-- is most likely a server: it stays in the list but no longer holds the place.
function Notch.lead(items)
  local best, rank, change
  for _, item in ipairs(items) do
    local own = ranks[item.kind]
    if item.kind == "running" and not item.progress and not item.agent then
      if item.elapsed >= Notch.long_running then own = nil
      else change = math.min(change or math.huge, Notch.long_running - item.elapsed) end
    end
    if own and (not best or own < rank or own == rank and (item.elapsed or 0) > (best.elapsed or 0)) then best, rank = item, own end
  end
  return best and best.id, change
end

function Notch:update()
  if not self:shown() then return end
  local now = self.clock()
  if now < self.next_at then self.due = self.next_at; return end
  self.next_at = now + self.interval
  local items, sessions, wait, flash = self:collect(now)
  local lead, change = Notch.lead(items)
  if change then wait = math.min(wait or change, change) end
  self.due = wait and now + wait or nil
  local parts = { tostring(lead) }
  for index, item in ipairs(items) do
    parts[#parts + 1] = table.concat({ item.kind, item.title, item.note or "", item.place or "", item.progress or "", item.trouble or "",
      tostring(item.working), item.region or "", item.token or "", table.concat(item.options or {}, "\2"), tostring(sessions[index]) }, "\0")
  end
  local signature, opened = table.concat(parts, "\1"), nil
  for index, session in ipairs(sessions) do if session == flash then opened = index end end
  if self.present and signature == self.signature and not opened then return end
  if opened then self.serial = self.serial + 1 end
  self.present, self.signature, self.sessions = true, signature, sessions
  self.api.notch_set(Json.encode({ lead = lead, flash = opened, serial = self.serial, look = self.appearance, items = Json.array(items) }))
end

function Notch:timeout(timeout)
  return self.due and math.min(timeout, math.max(0, self.due - self.clock())) or timeout
end

function Notch:pump()
  if not self.present then return end
  local choice = self.api.notch_take()
  if not choice then return end
  local done, reason = true, nil
  if choice == "new-window" then done, reason = self.manager:request_window(nil, { kind = "standalone" })
  elseif choice == "quick-terminal" then done, reason = self.manager:toggle_quick_terminal()
  elseif choice == "overview" then done, reason = self.manager:pane_overview():toggle()
  elseif choice == "settings" then done, reason = self.manager:show_settings()
  elseif choice:match("^answer %d+ ") then
    local token, text = choice:match("^answer (%d+) (.*)$")
    self.manager:answer(tonumber(token), text) -- it reports and shows the pane itself
  else
    local session = self.sessions[tonumber(choice)]
    if session then done, reason = MenuBar.reveal(self, session) end
  end
  if not done then io.stderr:write("Kiwi notch panel: ", tostring(reason), "\n") end
end

return Notch
