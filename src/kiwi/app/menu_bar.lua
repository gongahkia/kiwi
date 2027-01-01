-- The menu bar item: which panes wait for the user, run or failed. The window
-- manager calls `update` after its windows ran and `pump` after each event wait.
--
-- AppKit gets a new list only when something changed, never for time passing: the
-- Swift side counts the seconds itself, and only while its menu is open.
local Activity = require("kiwi.app.activity")
local Tuning = require("kiwi.tuning")
local Config = require("kiwi.config")
local Json = require("kiwi.json")
local PaneText = require("kiwi.app.pane_text")
local Reply = require("kiwi.app.agent_reply")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")
local WindowTitle = require("kiwi.app.window_title")

local MenuBar = { interval = 0.2, maximum_bytes = 200, maximum_question = 1200 }
MenuBar.__index = MenuBar

local needs = { permission = "Needs your permission", question = "Has a question", auth = "Needs you to sign in" }
local interrupted = 130 -- Control-C is the user's choice, not a failure

local function shorten(text, maximum)
  if #text <= maximum then return text end
  local cut = maximum
  while cut > 0 and text:byte(cut + 1) >= 0x80 and text:byte(cut + 1) < 0xc0 do cut = cut - 1 end
  return text:sub(1, cut) .. "…"
end

function MenuBar.new(manager, api)
  return setmetatable({ manager = manager, api = api, sessions = {}, next_at = 0 }, MenuBar)
end

function MenuBar:shown()
  if self.override ~= nil then return self.override end
  return self.wanted == true
end

-- How the item looks and what its menu holds, for AppKit and for the sample in the Settings window.
function MenuBar.look(configuration)
  local show = {}
  for _, name in ipairs(Config.lists["menu-bar-show"]) do if configuration.menu_bar_show[name] then show[#show + 1] = name end end
  return { icon = configuration.menu_bar_icon, badge = configuration.menu_bar_badge, moves = configuration.menu_bar_animation, text = configuration.menu_bar_text,
    hides = configuration.menu_bar_hide_when_idle, length = configuration.menu_bar_list_length, failedFor = configuration.menu_bar_failed_minutes * 60, show = Json.array(show) }
end

function MenuBar:configure(wanted, commands, look, states)
  if wanted ~= self.wanted then self.override = nil end -- a changed setting ends an earlier toggle
  self.wanted, self.commands, self.appearance, self.states = wanted, commands, look, states
  self:sync()
end

function MenuBar:toggle()
  self.override = not self:shown()
  self:sync()
end

function MenuBar:sync()
  self.signature, self.next_at = nil, 0
  if not self:shown() then self:remove() end
  if self.api.menu_bar_checked then self.api.menu_bar_checked(self:shown()) end
end

function MenuBar:remove()
  if self.present then self.api.menu_bar_set(nil) end
  self.present, self.sessions, self.due = false, {}, nil
end

-- One pane's entry, or nil and the seconds until it may need one.
function MenuBar.describe(state, now, history, commands)
  local regions, record = state.command_regions, state.program_status:summary(true)
  local region = Status.running(regions)
  local title = commands and region and region.title or nil
  if record and record.state ~= "working" then
    local waiting = record.state ~= "error"
    local text = record.state == "error" and "Failed" or record.state == "done" and "Finished" or needs[record.kind] or "Needs you"
    local message = commands and (record.message ~= "" and record.message or record.title) or nil
    return { group = waiting and "waiting" or "failed", kind = record.state == "done" and "done" or record.kind or record.state,
      title = record.app or title or "A program", note = message and message ~= "" and text .. ": " .. message or text }
  end
  if region or record then
    local elapsed = region and Status.elapsed(region, now)
    if not record then
      if region.full_screen or state.program_status:summary() then return nil end -- an editor, or a program idle at its prompt
      if not elapsed then return nil end
      if elapsed < Tuning.menu_bar_after then return nil, Tuning.menu_bar_after - elapsed end
    end
    local estimate = region and history and Status.about(history:estimate(Status.key(region)))
    local progress = record and record.progress or (Activity.progress(state) or {}).progress
    return { group = "running", kind = "running", title = title or record and record.app or "Command", elapsed = elapsed,
      note = record and record.title ~= "" and commands and record.title or estimate and "usually " .. estimate or nil, progress = progress }
  end
  region = Status.last(regions)
  if not region or Status.outcome(region) ~= "failed" or region.exit_status == interrupted or not region.finished_at then return nil end
  return { group = "failed", kind = "failed", title = commands and region.title or "Command", note = "Exit " .. region.exit_status,
    ago = math.max(0, now - region.finished_at), seen = region.looked_at == true, region = region.id }
end

function MenuBar:collect(now)
  local items, sessions, wait = {}, {}, nil
  local home = os.getenv("HOME")
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = controller.adapter
    if adapter and adapter.workspace then
      local ids, workspace = {}, adapter.workspace()
      for id in pairs(workspace.panes) do ids[#ids + 1] = id end
      table.sort(ids)
      local looked_at = adapter.looked_at()
      if looked_at and not (controller.options or {}).quick_terminal then self.manager.last_used = controller end
      for _, id in ipairs(ids) do
        local session = workspace.panes[id].session
        local state = Terminal.state(session.terminal)
        local last = session == looked_at and Status.last(state.command_regions)
        if last then last.looked_at = true end
        local item, soon = MenuBar.describe(state, now, self.manager.command_history, self.commands)
        if soon then wait = math.min(wait or soon, soon) end
        if item then
          local directory = state.shell.current_directory
          item.place = directory and directory.path and WindowTitle.fallback(directory.path, home) or nil
          item.id = #items + 1
          if item.group == "waiting" and item.kind ~= "done" and self.manager.agents then
            item.token = self.manager.agents:question(session)
            local screen = item.token and self.commands and PaneText.read(state, nil, nil, Reply.maximum_screen_bytes)
            item.options = screen and Reply.options(screen.text) or nil
            -- Nobody should approve what they cannot read whole: such a question is answered in its pane.
            if #(item.note or "") > MenuBar.maximum_question then item.token, item.options = nil, nil end
          end
          item.title, item.note = shorten(item.title, MenuBar.maximum_bytes), item.note and (item.token and item.note or shorten(item.note, MenuBar.maximum_bytes))
          items[item.id], sessions[item.id] = item, session
        end
      end
    end
  end
  return items, sessions, wait
end

-- What the icon shows: what needs the user first, then failures not yet seen; of these only `states`, if given.
-- Also the words for it, how many there are of what it shows, and whether nothing is going on at all.
function MenuBar.summary(items, states)
  local counts = { waiting = 0, failed = 0, running = 0 }
  for _, item in ipairs(items) do if not item.seen then counts[item.group] = counts[item.group] + 1 end end
  local parts = {}
  for _, group in ipairs({ "waiting", "failed", "running" }) do
    if counts[group] > 0 then parts[#parts + 1] = counts[group] .. " " .. group end
  end
  local icon = "idle"
  for _, group in ipairs({ "running", "failed", "waiting" }) do if counts[group] > 0 and (not states or states[group]) then icon = group end end
  return icon, #parts > 0 and table.concat(parts, ", ") or "nothing running", counts[icon] or 0, #parts == 0
end

function MenuBar:update()
  if not self:shown() then return end
  local now = self.api.clock()
  if now < self.next_at then self.due = self.next_at; return end
  self.next_at = now + MenuBar.interval
  local items, sessions, wait = self:collect(now)
  self.due = wait and now + wait or nil
  local parts = {}
  for index, item in ipairs(items) do
    parts[index] = table.concat({ item.group, item.kind, item.title, item.note or "", item.place or "", item.progress or "",
      tostring(item.seen), item.region or "", item.token or "", table.concat(item.options or {}, "\2"), tostring(sessions[index]) }, "\0")
  end
  local signature = table.concat(parts, "\1")
  if self.present and signature == self.signature then return end
  local icon, summary, count, idle = MenuBar.summary(items, self.states)
  self.present, self.signature, self.sessions = true, signature, sessions
  self.api.menu_bar_set(Json.encode({ icon = icon, summary = summary, count = count, idle = idle, look = self.appearance, items = Json.array(items) }))
end

function MenuBar:timeout(timeout)
  return self.due and math.min(timeout, math.max(0, self.due - self.api.clock())) or timeout
end

-- Bring the very pane that was listed forward, wherever it has moved since.
function MenuBar:reveal(session)
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = controller.adapter
    for id, pane in pairs(adapter and adapter.workspace and adapter.workspace().panes or {}) do
      if pane.session == session then
        local focused, reason = adapter.focus_pane(id)
        if focused then adapter.bring_forward() end
        return focused, reason
      end
    end
  end
  return nil, "the pane has closed"
end

function MenuBar:pump()
  if not self.present then return end
  local choice = self.api.menu_bar_take()
  if not choice then return end
  local done, reason = true, nil
  if choice == "new-window" then done, reason = self.manager:request_window(nil, { kind = "standalone" })
  elseif choice == "quick-terminal" then done, reason = self.manager:toggle_quick_terminal()
  elseif choice == "overview" then done, reason = self.manager:pane_overview():toggle()
  elseif choice == "show-kiwi" then done, reason = self.manager:show_windows()
  elseif choice == "settings" then done, reason = self.manager:show_settings()
  elseif choice == "quit" then self.manager:quit() -- asks first when something still runs
  elseif choice:match("^answer %d+ ") then
    local token, text = choice:match("^answer (%d+) (.*)$")
    self.manager:answer(tonumber(token), text) -- it reports and shows the pane itself
  else
    local session = self.sessions[tonumber(choice)]
    if session then done, reason = self:reveal(session) end
  end
  if not done then io.stderr:write("Kiwi menu bar item: ", tostring(reason), "\n") end
end

return MenuBar
