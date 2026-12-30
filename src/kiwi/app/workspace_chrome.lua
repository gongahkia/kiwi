local PaneLayout = require("kiwi.app.pane_layout")
local Terminal = require("kiwi.session.terminal")

local Chrome = { scrollbar = 1, vertical = 2, horizontal = 3, hint = 4 }
Chrome.__index = Chrome

function Chrome.new(window)
  return setmetatable({ window = window, scrollbars = {}, visible = false }, Chrome)
end

function Chrome:sync(spec, handler)
  local state, layouts, font = spec.state, spec.layouts, spec.font
  local revision, scale = state.hints.revision, font.content_scale or 1
  local changed = self.layouts ~= layouts or self.state ~= state or self.revision ~= revision
    or self.visible ~= spec.visible or self.scrollbar_policy ~= spec.scrollbar
    or self.width ~= spec.width or self.gutter ~= spec.gutter or self.scale ~= scale or self.font ~= font or self.dividers ~= spec.dividers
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
  for id in pairs(layouts) do
    local model = Terminal.state(spec.workspace.panes[id].session.terminal)
    local size = spec.scrollbar == "always" and model.active_screen == model.primary and model.scrollback:size() or 0
    local offset = model.history_offset + (model.history_fraction or 0)
    local bar = self.scrollbars[id]
    if bar == nil or bar.size ~= size or bar.offset ~= offset then
      self.scrollbars[id] = { size = size, offset = offset }
      changed = true
    end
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
  for id, layout in pairs(layouts) do
    local bar, viewport = self.scrollbars[id], layout.viewport
    if bar.size > 0 then
      local width = PaneLayout.scrollbar_width * scale
      -- Beside the text when the grid keeps a gutter for it, over it otherwise.
      local right = (spec.gutter or 0) > 0 and (layout.scrollbar_right or spec.width) or viewport.x + viewport.width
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
