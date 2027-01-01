-- The sidebar (native/inbox.swift): what needs the user, what works and what is over in every
-- pane, and the search through all of them. Commands count as much as coding agents do.
--
-- Docked, it takes room from the terminals in every window. Opened only to search, it lies over
-- the one in front and goes away again, so nothing is redrawn for a quick look.
local Activity = require("kiwi.app.activity")
local Tuning = require("kiwi.tuning")
local Json = require("kiwi.json")
local PaneText = require("kiwi.app.pane_text")
local Reply = require("kiwi.app.agent_reply")
local SearchAll = require("kiwi.app.search_all")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")
local WindowTitle = require("kiwi.app.window_title")

local Inbox = { minimum_window = 560, interval = 0.2, maximum_bytes = 400 }
Inbox.__index = Inbox

local labels = { permission = "Pending Approval", question = "Awaiting Input", auth = "Needs You", failed = "Failed", done = "Completed",
  working = "Working", idle = "Settled" }

-- `api`: inbox_set(json), inbox_found(json or nil), inbox_take()
function Inbox.new(manager, api, options)
  local self = setmetatable({ manager = manager, api = api, clock = options.clock, wall = options.wall or os.time, docked = false, next_at = 0,
    ids = setmetatable({}, { __mode = "k" }), sessions = {}, last_id = 0 }, Inbox)
  self.search = SearchAll.new({ clock = options.clock, panes = function() return self:panes() end })
  return self
end

function Inbox:configure(wanted)
  if wanted ~= self.wanted then self.wanted, self.docked = wanted, wanted end -- a changed setting ends an earlier toggle
end

-- Every pane, those of `self.front` first.
function Inbox:panes()
  local found, others = {}, {}
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = controller.adapter
    if adapter and adapter.workspace then
      local panes, ids = adapter.workspace().panes, {}
      for id in pairs(panes) do ids[#ids + 1] = id end
      table.sort(ids)
      local list = controller.id == self.front and found or others
      for _, id in ipairs(ids) do list[#list + 1] = { session = panes[id].session, adapter = adapter, id = id } end
    end
  end
  for _, pane in ipairs(others) do found[#found + 1] = pane end
  return found
end

local function place_of(state)
  local directory = state.shell.current_directory
  return directory and directory.path and WindowTitle.fallback(directory.path, os.getenv("HOME")) or nil
end

-- What a program asks is never cut: see KiwiInbox's Quote.
local function shorten(text, maximum)
  if not text or #text <= maximum then return text end
  while maximum > 0 and text:byte(maximum + 1) >= 0x80 and text:byte(maximum + 1) < 0xc0 do maximum = maximum - 1 end
  return text:sub(1, maximum) .. "…"
end

-- What the buttons of a waiting program are, from the choices on its screen.
function Inbox.answers(item, options, kind)
  if options then
    local approve, decline = kind == "permission" and Reply.choose(options, "yes") or nil, kind == "permission" and Reply.choose(options, "no") or nil
    if not (approve and decline) then approve, decline = nil, nil end
    item.approve, item.decline, item.choices = approve, decline, Json.array({})
    for number, label in ipairs(options) do
      if number ~= approve and number ~= decline then item.choices[#item.choices + 1] = { number = number, label = shorten(label, Inbox.maximum_bytes) } end
    end
  else item.reply = kind ~= "permission" end
end

-- One pane's section and entry, or nil and the seconds until it may have one.
function Inbox:describe(pane, now, wall)
  local state, session = Terminal.state(pane.session.terminal), pane.session
  local record, region = state.program_status:summary(true), nil
  local track = self.manager.agents and self.manager.agents.by_session[session]
  local item = { place = place_of(state) }
  if record then
    local message = record.message ~= "" and record.message or record.title
    local kind = record.state == "blocked" and (record.kind or "question") or record.state == "error" and "failed" or record.state
    item.title = record.app and Activity.app_name(record.app) or "A program"
    item.note, item.since, item.progress = message ~= "" and message or nil, track and track.since or nil, record.progress
    item.label, item.state = labels[kind] or labels.question, kind == "auth" and "question" or kind
    if kind == "working" then return "working", item end
    item.settles = kind == "failed" or kind == "done" or nil
    if record.state == "blocked" and self.manager.agents then
      item.token = self.manager.agents:question(session)
      local screen = item.token and PaneText.read(state, nil, nil, Reply.maximum_screen_bytes)
      if item.token then Inbox.answers(item, screen and Reply.options(screen.text), kind) end
    end
    return "needs", item
  end
  region = Status.running(state.command_regions)
  if region then
    if track and track.phase then -- an agent at its prompt
      item.title, item.label, item.state, item.since = track.app and Activity.app_name(track.app) or "A program", labels.idle, "idle", track.since
      return "settled", item
    end
    local elapsed = Status.elapsed(region, now)
    if region.full_screen or not elapsed then return nil end
    if elapsed < Tuning.menu_bar_after then return nil, Tuning.menu_bar_after - elapsed end
    local about = self.manager.command_history and Status.about(self.manager.command_history:estimate(Status.key(region)))
    item.title, item.label, item.state, item.since = region.title or "Command", labels.working, "working", region.sidebar_since or math.floor(wall - elapsed)
    region.sidebar_since = item.since -- the two clocks drift apart a little
    item.note, item.progress = about and "usually " .. about or nil, (Activity.progress(state) or {}).progress
    return "working", item
  end
  region = Status.last(state.command_regions)
  if not region or not region.finished_at or region.full_screen then return nil end
  local outcome, took = Status.outcome(region), Status.elapsed(region)
  local failed = outcome == "failed" and region.exit_status ~= 130 -- Control-C is the user's choice
  if not failed and not (outcome == "succeeded" and took and took >= Tuning.inbox_after) then return nil end
  region.sidebar_since = region.sidebar_finished or math.floor(wall - math.max(0, now - region.finished_at))
  region.sidebar_finished = region.sidebar_since
  item.title, item.since = region.title or "Command", region.sidebar_since
  item.state, item.label = failed and "failed" or "done", failed and labels.failed or labels.done
  item.note = failed and "Exit " .. region.exit_status .. (took and " after " .. Status.duration(took) or "") or "Took " .. Status.duration(took)
  item.region = region
  if region.looked_at then
    if not failed then return nil end
    return "settled", item
  end
  item.settles = true
  return "needs", item
end

local sorted = {
  needs = function(a, b) -- answers first, then the longest wait
    local left, right = a.token and 0 or 1, b.token and 0 or 1
    if left ~= right then return left < right end
    if (a.since or 0) ~= (b.since or 0) then return (a.since or 0) < (b.since or 0) end
    return a.id < b.id
  end,
  working = function(a, b) return a.id < b.id end,
  settled = function(a, b)
    if (a.since or 0) ~= (b.since or 0) then return (a.since or 0) > (b.since or 0) end
    return a.id < b.id
  end,
}

function Inbox:listing()
  local now, wall, wait = self.api.clock(), self.wall(), nil
  local sections, sessions = { needs = {}, working = {}, settled = {} }, {}
  for _, pane in ipairs(self:panes()) do
    local session = pane.session
    local state = Terminal.state(session.terminal)
    local last = pane.adapter.looked_at() == session and Status.last(state.command_regions)
    if last then last.looked_at = true end
    local section, item = self:describe(pane, now, wall)
    if section and Tuning.inbox_show[section == "needs" and "waiting" or section] then
      if not self.ids[session] then self.last_id = self.last_id + 1; self.ids[session] = self.last_id end
      item.id = self.ids[session]
      sessions[item.id], item.region = { session = session, region = item.region }, nil
      item.title = shorten(item.title, 200)
      if not item.token then item.note = shorten(item.note, Inbox.maximum_bytes) end
      table.insert(sections[section], item)
    elseif item and not section then wait = math.min(wait or item, item) end
  end
  for name, items in pairs(sections) do table.sort(items, sorted[name]); Json.array(items) end
  return sections, sessions, wait
end

function Inbox:shown() return self.docked or self.floating ~= nil end

-- How many points a window gives up for it.
function Inbox:room(window_width) return self.docked and window_width >= Inbox.minimum_window and Tuning.inbox_width or 0 end

-- Shows it and gives it the keyboard, or puts it away when it has the keyboard already.
function Inbox:toggle(id, window)
  if self.docked and window:inbox_has_focus() then self:close(); return true end
  self:finish_search()
  self.docked, self.floating, self.signature, self.next_at = true, nil, nil, 0
  self.focus = { id = id, part = "list" }
  return true
end

function Inbox:open_search(id)
  if not self.docked then self.floating = id end
  self.focus, self.signature, self.next_at = { id = id, part = "search" }, nil, 0
  return true
end

function Inbox:finish_search()
  if self.search.query ~= "" then self.search:start("") end
  self.api.inbox_found(nil)
end

function Inbox:close()
  self:finish_search()
  self.docked, self.floating, self.focus = false, nil, nil
end

-- Each window calls this before it lays out its panes. Returns the pixels to keep clear.
function Inbox:place(id, window, scale)
  local width, height = window:drawable_size()
  if width <= 0 or height <= 0 then return 0 end
  local points = width / scale
  local room = self:room(points)
  local wanted = room > 0 and room or self.floating == id and math.min(Tuning.inbox_width, points) or 0
  if wanted ~= (window.inbox_width or 0) then
    window:inbox_place(wanted)
    window.inbox_width = wanted
  end
  if self.focus and self.focus.id == id then
    if wanted > 0 then window:inbox_focus(self.focus.part) end
    self.focus = nil
  end
  return math.floor(room * scale + 0.5)
end

local function send_found(self)
  local groups = {}
  for index, result in ipairs(self.search.results) do
    local state = Terminal.state(result.pane.session.terminal)
    local region, matches = Status.running(state.command_regions), {}
    local track = self.manager.agents and self.manager.agents.by_session[result.pane.session]
    for at, match in ipairs(result.matches) do
      matches[at] = { before = match.text:sub(1, match.match), match = match.text:sub(match.match + 1, match.match + match.length),
        after = match.text:sub(match.match + match.length + 1) }
    end
    groups[index] = { title = track and not track.closed and track.app and Activity.app_name(track.app) or region and region.title or "Pane " .. result.pane.id,
      place = place_of(state), total = result.total, matches = Json.array(matches) }
  end
  self.api.inbox_found(Json.encode({ query = self.search.query, pending = self.search:pending(), groups = Json.array(groups) }))
end

function Inbox:update()
  if self.floating and not self.manager:controller(self.floating) then self:close() end -- its window has closed
  if not self:shown() then return end
  if self.search:step() then send_found(self) end
  local now = self.clock()
  if now < self.next_at then self.due = self.next_at; return end
  self.next_at = now + Inbox.interval
  local sections, sessions, wait = self:listing()
  self.due, self.sessions = wait and now + wait or nil, sessions
  local signature = Json.encode(sections)
  if signature == self.signature then return end
  self.signature = signature
  self.api.inbox_set(signature)
end

function Inbox:timeout(timeout)
  if not self:shown() then return timeout end
  if self.search:pending() then return 0 end
  return self.due and math.min(timeout, math.max(0, self.due - self.clock())) or timeout
end

local function show(pane)
  local focused, reason = pane.adapter.focus_pane(pane.id)
  if focused then pane.adapter.bring_forward() end
  return focused, reason
end

function Inbox:find(session)
  for _, pane in ipairs(self:panes()) do if pane.session == session then return pane end end
end

-- A finished or failed one is over once the user says so.
function Inbox:settle(id)
  local entry = self.sessions[id]
  if not entry then return end
  if entry.region then entry.region.looked_at = true
  else Terminal.state(entry.session.terminal).program_status:mark_seen() end
  self.next_at = 0
end

function Inbox:open_match(group, index)
  local result = self.search.results[group]
  local match = result and result.matches[index]
  if not match then return nil, "the search has changed" end
  local pane = self:find(result.pane.session)
  if not pane then return nil, "the pane has closed" end
  local state = Terminal.state(pane.session.terminal)
  local found, reason = SearchAll.reveal(state, match, match.length)
  local shown, why = show(pane)
  if not shown then return nil, why end
  if self.floating then self:close() end
  return found, reason
end

function Inbox:pump()
  while true do
    local choice = self.api.inbox_take()
    if not choice then return end
    local verb, rest = choice:match("^(%S+) ?(.*)$")
    local done, reason = true, nil
    if verb == "show" then
      local entry = self.sessions[tonumber(rest)]
      local pane = entry and self:find(entry.session)
      if pane then done, reason = show(pane) else done, reason = nil, "the pane has closed" end
    elseif verb == "answer" then
      local token, answer = rest:match("^(%d+) (.*)$")
      self.manager:answer(tonumber(token), answer) -- it reports and shows the pane itself
      self.next_at, self.signature = 0, nil
    elseif verb == "settle" then self:settle(tonumber(rest))
    elseif verb == "query" then
      if rest:find("%S") then self.front = self.floating or self.front; self.search:start(rest); send_found(self)
      else self:finish_search() end
    elseif verb == "open" then
      local group, index = rest:match("^(%d+) (%d+)$")
      done, reason = self:open_match(tonumber(group), tonumber(index))
    elseif verb == "leave" and self.floating then self:close() end
    if not done then io.stderr:write("Kiwi inbox: ", tostring(reason), "\n") end
  end
end

return Inbox
