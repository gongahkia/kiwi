local Activity = require("kiwi.app.activity")
local Tuning = require("kiwi.tuning")
local PaneLayout = require("kiwi.app.pane_layout")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")

local Chrome = { scrollbar = 1, vertical = 2, horizontal = 3, hint = 4, map = 5, progress = 6, progress_height = 3, map_seconds = 0.1 }
Chrome.__index = Chrome

function Chrome.new(window)
  return setmetatable({ window = window, scrollbars = {}, maps = {}, progress = {}, visible = false }, Chrome)
end

-- A tooltip: the command, then how it went. Kept on the region, because it changes only when the command ends.
local function describe(mark)
  local region = mark.region
  if region.described ~= mark.kind then
    local text = region.title or "Command"
    if #text > 160 then text = text:sub(1, 160):gsub("[\192-\255][\128-\191]*$", "") .. "…" end
    local seconds = region.finished_at and Status.elapsed(region)
    local took = seconds and Status.duration(seconds)
    local result = mark.kind == "running" and "Running since " .. os.date("%H:%M")
      or mark.kind == "failed" and "Exit " .. region.exit_status .. (took and " after " .. took or "")
      or took and "Took " .. took
    region.described, region.description = mark.kind, text .. (result and "\n" .. result or "")
  end
  return region.description .. (mark.count > 1 and string.format("\nand %d more here", mark.count - 1) or "")
end

-- Place a pane's marks again only when a command or the history changed. Output
-- moves every mark a little, so while it streams that happens ten times a second.
function Chrome:update_map(id, model, height, spec)
  local map, regions = self.maps[id], model.command_regions
  if not spec.command_map or model.active_screen ~= model.primary then
    self.maps[id] = nil
    return map ~= nil and #map.marks > 0
  end
  local size, bottom = model.scrollback:size(), model.primary.rows[model.rows - 1].line_id
  if map and map.regions == regions and map.revision == regions.revision and map.height == height and map.rows == model.rows and map.shown == Tuning.command_map_show then
    if map.size == size and map.bottom == bottom then return false end
    if #regions.regions == 0 then return false end
    local due = map.at + Chrome.map_seconds
    if spec.now and spec.now < due then self.map_due = math.min(self.map_due or due, due); return false end
  end
  local marks = Status.marks(model, height)
  for _, mark in ipairs(marks) do mark.label = describe(mark) end
  self.maps[id] = { regions = regions, revision = regions.revision, height = height, rows = model.rows, shown = Tuning.command_map_show, size = size,
    bottom = bottom, at = spec.now or 0, marks = marks }
  return #marks > 0 or map ~= nil and #map.marks > 0
end

function Chrome:sync(spec, handler)
  local state, layouts, font = spec.state, spec.layouts, spec.font
  local revision, scale = state.hints.revision, font.content_scale or 1
  local changed = self.layouts ~= layouts or self.state ~= state or self.revision ~= revision
    or self.visible ~= spec.visible or self.scrollbar_policy ~= spec.scrollbar
    or self.width ~= spec.width or self.gutter ~= spec.gutter or self.scale ~= scale or self.font ~= font or self.dividers ~= spec.dividers
  self.map_due = nil
  if not spec.visible then
    if self.visible then self.window:sync_workspace_chrome({}, handler) end
    self.visible = false
    return
  end
  self.visible, self.layouts, self.state = true, layouts, state
  self.revision, self.scrollbar_policy = revision, spec.scrollbar
  self.scale, self.font, self.dividers = scale, font, spec.dividers
  self.width, self.gutter = spec.width, spec.gutter
  for id in pairs(self.scrollbars) do
    if not layouts[id] then self.scrollbars[id] = nil; changed = true end
  end
  for id in pairs(self.maps) do
    if not layouts[id] then self.maps[id] = nil; changed = true end
  end
  for id in pairs(self.progress) do
    if not layouts[id] then self.progress[id] = nil; changed = true end
  end
  for id, layout in pairs(layouts) do
    local model = Terminal.state(spec.workspace.panes[id].session.terminal)
    local kind, percent
    if spec.progress_bar then kind, percent = Activity.bar(model) end
    local key = kind and kind * 1000 + (percent or 999) or nil
    if self.progress[id] ~= key then self.progress[id] = key; changed = true end
    local size = spec.scrollbar == "always" and model.active_screen == model.primary and model:view_history_size() or 0
    local offset = model:view_offset() + (model.history_fraction or 0)
    local bar = self.scrollbars[id]
    if bar == nil or bar.size ~= size or bar.offset ~= offset then
      self.scrollbars[id] = { size = size, offset = offset }
      changed = true
    end
    if self:update_map(id, model, math.floor(layout.viewport.height / scale + 0.5), spec) then changed = true end
  end
  if not changed then return end

  local items = {}
  local function points(pixels) return math.floor(pixels / scale + 0.5) end
  local function add(kind, id, x, y, w, h)
    local left, top = points(x), points(y)
    local item = { kind = kind, id = id, x = left, y = top,
      width = math.max(1, points(x + w) - left), height = math.max(1, points(y + h) - top) }
    items[#items + 1] = item
    return item
  end
  local map_width = spec.command_map and math.ceil(PaneLayout.map_width * scale) or 0
  for id, layout in pairs(layouts) do
    local bar, map, viewport = self.scrollbars[id], self.maps[id], layout.viewport
    local progress = self.progress[id]
    if progress then -- along the pane's top edge, out to the window's where nothing is in between
      local bounds = layout.bounds
      local left = bounds.x <= spec.inset and PaneLayout.sidebar(self.window, scale) or bounds.x
      local right = bounds.x + bounds.width + font.cell_width >= spec.width - spec.inset - (spec.gutter or 0) and spec.width or bounds.x + bounds.width
      local item = add(Chrome.progress, id, left, bounds.y <= spec.inset_y and 0 or bounds.y, right - left, Chrome.progress_height * scale)
      item.value, item.upper = progress % 1000 <= 100 and progress % 1000 or -1, math.floor(progress / 1000)
    end
    -- Right after the text, in room the grid keeps for it, so before a bar that stays visible.
    local map_x = viewport.x + viewport.width
    if map and #map.marks > 0 and map_x + map_width <= (layout.scrollbar_right or spec.width) then
      add(Chrome.map, id, map_x, viewport.y, map_width, viewport.height).marks = map.marks
    end
    if bar.size > 0 then
      local width = PaneLayout.scrollbar_width * scale
      -- Beside the text when the grid keeps a gutter for it, over it otherwise.
      local right = (spec.gutter or 0) > map_width and (layout.scrollbar_right or spec.width) or viewport.x + viewport.width
      local item = add(Chrome.scrollbar, id, right - width, viewport.y, width, viewport.height)
      item.value, item.upper, item.page = bar.size - bar.offset, bar.size + layout.rows, layout.rows
    end
  end
  local grip = 8 * scale
  for index, split in ipairs(spec.dividers) do
    local cell = split.vertical and font.cell_width or font.cell_height
    local cross_cell = split.vertical and font.cell_height or font.cell_width
    local axis_inset, cross_inset = split.vertical and spec.inset or spec.inset_y, split.vertical and spec.inset_y or spec.inset
    local axis, cross = axis_inset + split.at * cell - grip / 2, cross_inset + split.from * cross_cell
    local extent = (split.to - split.from) * cross_cell
    if split.vertical then add(Chrome.vertical, index, axis, cross, grip, extent)
    else add(Chrome.horizontal, index, cross, axis, extent, grip) end
  end
  local pane = spec.workspace:active_pane()
  local layout = pane and layouts[pane.id]
  if state.hints.active and layout then
    local viewport = layout.viewport
    local height = math.min(font.cell_height, 22 * scale)
    for _, label in ipairs(state.hints:labels(state)) do
      local column, row = label.first % state.columns, math.floor(label.first / state.columns)
      local y = viewport.y + row * font.cell_height + (font.cell_height - height) / 2
      local item = add(Chrome.hint, label.index, viewport.x + column * font.cell_width, y,
        math.min(math.max(12 * scale, #label.code * font.cell_width), viewport.width - column * font.cell_width), height)
      item.label, item.value = label.code, label.selected and 1 or 0
    end
  end
  self.window:sync_workspace_chrome(items, handler)
end

return Chrome
