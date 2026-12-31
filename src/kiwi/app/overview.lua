-- The pane overview's side in Lua: says what each pane is and does, and hands its cells to
-- native/overview.swift, which draws small pictures of them off the main thread. Hidden tabs are
-- only read, never woken or drawn by the renderer. Nothing here runs while the overview is closed.
-- The window manager calls `pump` after each event wait; Swift notes what the user did and wakes it.
local ffi, bit = require("ffi"), require("bit")
local Activity = require("kiwi.app.activity")
local Json = require("kiwi.json")
local LocalDirectory = require("kiwi.process.local_directory")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")
local WindowTitle = require("kiwi.app.window_title")

local Overview = { refresh_seconds = 0.25, turn_seconds = 0.004, maximum_panes = 200, maximum_text = 160 }
Overview.__index = Overview

local bold, faint, italic, underline, concealed, strike = 1, 8, 0x10, 0x20, 0x80, 0x100
local blocked_text = { permission = "needs your permission", question = "has a question for you", auth = "needs you to sign in" }

function Overview.new(manager, api, clock)
  return setmetatable({ manager = manager, api = api, clock = clock, numbers = {}, next_number = 0 }, Overview)
end

-- One line of valid UTF-8, or "". Titles come from programs.
function Overview.clean(text)
  if type(text) ~= "string" then return "" end
  local out, index, count = {}, 1, 0
  while index <= #text and count < Overview.maximum_text do
    local first = text:byte(index)
    local size = first < 0x80 and 1 or first >= 0xc2 and first < 0xe0 and 2 or first >= 0xe0 and first < 0xf0 and 3 or first >= 0xf0 and first < 0xf5 and 4 or 0
    local part = text:sub(index, index + math.max(size, 1) - 1)
    local second = part:byte(2) or 0
    local valid = size > 0 and #part == size and not part:find("[^\128-\191]", 2)
      and not (first == 0xe0 and second < 0xa0 or first == 0xed and second > 0x9f or first == 0xf0 and second < 0x90 or first == 0xf4 and second > 0x8f)
    if not valid then part, size = "?", 1 end
    out[#out + 1] = (part:find("%c") or part:find("^\194[\128-\159]")) and " " or part
    index, count = index + size, count + 1
  end
  return (table.concat(out):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

function Overview.time(seconds)
  seconds = math.floor(seconds)
  if seconds < 60 then return seconds .. "s" end
  if seconds < 600 then return string.format("%dm %02ds", math.floor(seconds / 60), seconds % 60) end
  if seconds < 3600 then return math.floor(seconds / 60) .. "m" end
  return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds / 60) % 60)
end

local function said(text) return text ~= nil and text ~= "" and text or nil end

local function place_name(model)
  local directory = model.shell.current_directory
  if not directory then return "" end
  local here = LocalDirectory.path(directory)
  return here and WindowTitle.fallback(here, os.getenv("HOME")) or (directory.host or "remote") .. ":" .. (directory.path or "")
end

local words = { waiting = "waiting for you", failed = "failed", running = "running", done = "finished", idle = "" }

-- What a pane's card says. A program that reports its own state, such as a coding agent, knows
-- better than the shell what it is doing; what needs the user comes first.
function Overview.describe(session, now)
  local model = Terminal.state(session.terminal)
  local regions = model.command_regions
  local record, named = model.program_status:summary(true), Activity.status(model) -- the first is unseen or unfinished work
  local running, last = Status.running(regions), Status.last(regions)
  local region, state, note = running or last, "idle", ""
  if record and record.state == "blocked" then
    state = "waiting"
    note = said(record.message) or said(record.title) or blocked_text[record.kind] or "needs you"
  elseif record and record.state == "error" then state, note = "failed", said(record.message) or "Failed"
  elseif record and record.state == "working" then state = "running"
  elseif record then state, note = "done", "Finished"
  elseif running then state = "running"
  elseif model.progress_report then state = model.progress_report.state == 2 and "failed" or "running"
  elseif session.child_status then state, note = "failed", "Ended"
  elseif last and Status.outcome(last) == "failed" and last.exit_status ~= 130 then state, note = "failed", "Exit " .. last.exit_status -- 130 is Control-C
  elseif not region and session.pty and session.pty.fd and not session.pty.eof and not session.pty:is_foreground() then state = "running" end -- no shell integration
  if state == "idle" then region = nil end
  local place, command = place_name(model), region and region.title or ""
  local title = session.control_title or named and (record or running) and named.app or region and region.title
    or session.profile and session.profile.label or model.title
  title = Overview.clean(title)
  if title == "" then title = place ~= "" and place or "Terminal" end
  local seconds = region and Status.elapsed(region, now)
  local card = { title = title, place = Overview.clean(place), command = Overview.clean(command), note = Overview.clean(note), state = state,
    time = seconds and Overview.time(seconds) or "" }
  local label = { card.title }
  if words[state] ~= "" then label[#label + 1] = words[state] end
  if card.note ~= "" and card.note ~= "Finished" and card.note ~= "Failed" then label[#label + 1] = card.note end
  if card.command ~= "" and card.command ~= card.title then label[#label + 1] = "command " .. card.command end
  if card.time ~= "" then label[#label + 1] = (state == "running" and "for " or "took ") .. card.time end
  if state == "waiting" and card.time ~= "" then label[#label] = "started " .. card.time .. " ago" end
  if card.place ~= "" and card.place ~= card.title then label[#label + 1] = "in " .. card.place end
  card.label = table.concat(label, ", ")
  return card
end

local function leaves(node, output)
  if node.kind == "leaf" then output[#output + 1] = node.pane_id else leaves(node.first, output); leaves(node.second, output) end
  return output
end

-- Every pane in the order windows, tabs and splits have, with what is needed to draw and reach it.
function Overview:collect()
  local windows, by_group = {}, {}
  for _, controller in ipairs(self.manager.controllers) do
    local adapter, window = controller.adapter, controller.window
    local quick = controller.options.quick_terminal
    if adapter and adapter.overview and window and window.handle and not window:should_close()
      and (not quick or self.manager.quick and self.manager.quick.shown) then
      local group, index, _, selected
      if adapter.native_tab then group, index, _, selected = adapter.native_tab() end
      local entry = group and by_group[group]
      if not entry then
        entry = { quick = quick, tabs = {} }
        windows[#windows + 1] = entry
        if group then by_group[group] = entry end
      end
      entry.tabs[#entry.tabs + 1] = { controller = controller, index = index or #entry.tabs + 1, selected = selected }
    end
  end
  local panes, groups, ordinary = {}, {}, 0
  local now, seen = self.api.clock(), {} -- the clock command regions use
  for _, entry in ipairs(windows) do
    table.sort(entry.tabs, function(a, b) return a.index < b.index end)
    local count, tab_number, front = 0, 0, nil
    for _, item in ipairs(entry.tabs) do
      local view = item.controller.adapter.overview.view()
      for _, tab in ipairs(view.workspace.tabs) do
        for _, id in ipairs(leaves(tab.root, {})) do
          local pane = view.workspace.panes[id]
          if pane and #panes < Overview.maximum_panes then
            local key = item.controller.id .. ":" .. id
            if not self.numbers[key] then self.next_number = self.next_number + 1; self.numbers[key] = self.next_number end
            local card = Overview.describe(pane.session, now)
            local active = tab.id == view.workspace.active_tab_id and tab.active_pane_id == id
            if active and (item.selected or not front) then front = card.place end
            card.id, card.group, card.tab = self.numbers[key], #groups, tab_number
            card.current = active and item.controller.id == self.source_id
            seen[card.id] = true
            panes[#panes + 1] = { card = card, number = card.id, pane_id = id, session = pane.session, controller = item.controller, view = view }
            count = count + 1
          end
        end
        tab_number = tab_number + 1
      end
    end
    if count > 0 then
      if not entry.quick then ordinary = ordinary + 1 end
      local detail = tab_number > 1 and tab_number .. " tabs" or count > 1 and count .. " panes" or ""
      if front and front ~= "" then detail = front .. (detail ~= "" and "  ·  " .. detail or "") end
      groups[#groups + 1] = { title = entry.quick and "Quick Terminal" or "Window " .. ordinary, detail = detail }
    end
  end
  for key, number in pairs(self.numbers) do if not seen[number] then self.numbers[key] = nil end end
  return groups, panes
end

-- Copy what the pane shows into `cells`: text and style, foreground, background for each cell.
function Overview.pack(model, cells)
  local at, rgb, blank = 0, 0xffffff, model.colors.background
  local base = bit.band(blank, rgb)
  for row = 0, model.rows - 1 do
    local source = model:visible_row(row)
    local line = source and source.cells
    for column = 0, model.columns - 1 do
      local cell = line and line[column]
      if cell then
        local foreground, background = model:presentation_colors(cell)
        local flags, text = cell.flags, 0
        if not cell.continuation and bit.band(flags, concealed) == 0 then
          text = cell.codepoints and cell.codepoints[1] or cell.glyph:byte() or 0
          if text ~= 0 then
            if bit.band(flags, bold) ~= 0 then text = text + 0x200000 end
            if bit.band(flags, italic) ~= 0 then text = text + 0x400000 end
            if bit.band(flags, faint) ~= 0 then text = text + 0x800000 end
            if bit.band(flags, underline) ~= 0 then text = text + 0x1000000 end
            if bit.band(flags, strike) ~= 0 then text = text + 0x2000000 end
            if cell.width == 2 then text = text + 0x4000000 end
          end
        end
        cells[at], cells[at + 1], cells[at + 2] = text, bit.band(foreground, rgb), bit.band(background, rgb)
      else cells[at], cells[at + 1], cells[at + 2] = 0, 0, base end
      at = at + 3
    end
  end
  return base
end

-- Changes whenever the picture may. Without output there is nothing new to draw.
function Overview.signature(session, model)
  return table.concat({ session.pty and tonumber(session.pty.bytes_read) or 0, model.columns, model.rows, model.history_offset or 0,
    tostring(model.active_screen), model.colors.background, model.colors.foreground, model.command_regions.revision }, ":")
end

function Overview:draw(item)
  local model = Terminal.state(item.session.terminal)
  local size = model.columns * model.rows * 3
  if not self.cells or self.capacity < size then self.cells, self.capacity = ffi.new("uint32_t[?]", size), size end
  local background = Overview.pack(model, self.cells)
  local cursor = model.cursor
  local shown = cursor.visible and (model.history_offset or 0) == 0
  local font = item.view.font
  self.api.overview_screen(item.number, self.cells, model.columns, model.rows, font.cell_width, font.cell_height, background,
    shown and math.min(cursor.column, model.columns - 1) or -1, shown and cursor.row or -1, bit.band(model.cursor_color or model.colors.foreground, 0xffffff))
end

-- Bring the pictures up to date, oldest first, for at most a few milliseconds. Returns whether all are.
function Overview:draw_changed(budget)
  local started, count = self.clock(), #self.panes
  for step = 1, count do
    self.next_pane = (self.next_pane or 0) % count + 1
    local item = self.panes[self.next_pane]
    if item.session.terminal and not item.session.closed then
      local signature = Overview.signature(item.session, Terminal.state(item.session.terminal))
      if self.drawn[item.number] ~= signature then
        self.drawn[item.number] = signature
        self:draw(item)
        if step < count and self.clock() - started > budget then return false end
      end
    end
  end
  return true
end

function Overview:place(item)
  local view = item.controller.adapter.overview.view()
  local bounds = view.layouts[item.pane_id] and view.layouts[item.pane_id].viewport
  local scale = view.font.content_scale or 1
  self.api.overview_place(item.number, item.controller.window, bounds and bounds.x / scale or 0, bounds and bounds.y / scale or 0,
    bounds and bounds.width / scale or 0, bounds and bounds.height / scale or 0)
end

function Overview:update()
  local groups, panes = self:collect()
  self.panes = panes
  local cards = {}
  for index, item in ipairs(panes) do cards[index] = item.card end
  local text = Json.encode({ groups = Json.array(groups), panes = Json.array(cards) })
  if text ~= self.sent then self.sent = text; self.api.overview_update(text) end
end

function Overview:configure(pinch)
  if self.pinch == pinch then return end
  self.pinch = pinch
  self.api.overview_watch_pinch(pinch)
end

function Overview:open(source_id, fingers)
  if self.active then return false end
  local controller = self.manager:controller(source_id) or self:front()
  if not controller or not controller.adapter or not controller.adapter.overview or not controller.window then return false end
  self.source_id, self.sent, self.drawn, self.next_pane = controller.id, nil, {}, nil
  if not self.api.overview_begin(controller.window, controller.adapter.overview.view().font.font_path or "") then return false end
  self.active = true
  self:update()
  self:draw_changed(1) -- all of them; a card without its picture would flash
  for _, item in ipairs(self.panes) do self:place(item) end
  self.api.overview_present(fingers)
  self.due = self.clock() + Overview.refresh_seconds
  return true
end

-- The window the user is in, or was in last.
function Overview:front()
  local fallback
  for _, controller in ipairs(self.manager.controllers) do
    if controller.adapter and controller.adapter.overview and controller.window and controller.window.handle then
      if controller.window:is_active() then return controller end
      if controller.id == self.source_id or not fallback then fallback = controller end
    end
  end
  return fallback
end

function Overview:close() if self.active then self.api.overview_close(0) end end
function Overview:toggle(source_id) if self.active then self:close() else self:open(source_id, false) end return true end

function Overview:go(number)
  for _, item in ipairs(self.panes) do
    if item.number == number and item.controller.window and item.controller.window.handle and not item.controller.window:should_close() then
      local overview = item.controller.adapter.overview
      local reached, reason = overview.focus(item.pane_id)
      if reached == nil and reason then break end
      overview.raise()
      self:place(item)
      return self.api.overview_close(number)
    end
  end
  self.api.overview_close(0) -- it ended meanwhile
end

function Overview:forget()
  self.active, self.panes, self.sent, self.drawn, self.due, self.cells, self.capacity = nil, nil, nil, nil, nil, nil, nil
end

function Overview:pump()
  while true do
    local event, number = self.api.overview_take()
    if not event then break end
    if event == "pinch" then self:open(nil, true)
    elseif event == "choose" and self.active then self:go(number)
    elseif event == "closed" then self:forget() end
  end
  if not self.active or self.clock() < self.due then return end
  self.due = self.clock() + Overview.refresh_seconds
  self:update()
  if #self.panes == 0 then return self:close() end
  local finished = self:draw_changed(Overview.turn_seconds)
  self.due = self.clock() + (finished and Overview.refresh_seconds or 0.01)
end

function Overview:timeout(timeout)
  return self.active and math.min(timeout, math.max(0, self.due - self.clock())) or timeout
end

return Overview
