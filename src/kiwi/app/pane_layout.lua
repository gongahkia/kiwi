local Layout = { scrollbar_width = 14, map_width = 8 } -- logical pixels
Layout.sidebars = setmetatable({}, { __mode = "k" }) -- by window: a function of the window and the scale; one that held its window would keep both for good

-- The pixels on the left of a window that the inbox sidebar takes.
function Layout.sidebar(window, scale)
  local place = Layout.sidebars[window]
  return place and place(window, scale) or 0
end

Layout.right_sidebars = setmetatable({}, { __mode = "k" }) -- the same for the notes on the right
function Layout.right_sidebar(window, scale)
  local place = Layout.right_sidebars[window]
  return place and place(window, scale) or 0
end

-- Pixels kept clear beside the text: for the command map, and for a scroll bar that stays visible.
function Layout.gutter(configuration, scale, bar_stays_visible)
  local map = configuration.command_map and math.ceil(Layout.map_width * scale) or 0
  return map + (configuration.scrollbar == "always" and bar_stays_visible and math.ceil(Layout.scrollbar_width * scale) or 0), map
end

-- Pixels kept clear at the sides and at the top and bottom, from logical pixels.
function Layout.inset(width, height, font, x, y)
  local scale = font.content_scale or 1
  return math.max(0, math.min(math.floor(x * scale + 0.5), math.floor((width - font.cell_width) / 2))),
    math.max(0, math.min(math.floor(y * scale + 0.5), math.floor((height - font.cell_height) / 2)))
end

-- Height of the tab strip along the top edge, in logical pixels.
function Layout.tab_bar_extent(height, scale)
  return math.max(1, math.min(44, math.floor(height / scale / 3)))
end

-- `gutter` is the width in pixels kept clear beside the text, or 0. Panes at the right edge of the grid need nothing here: the
-- grid already leaves that much beside them.
function Layout.project(grid, font, columns, rows, inset_x, inset_y, gutter)
  local cw, ch = font.cell_width, font.cell_height
  local bounds = { x = inset_x + grid.x * cw, y = (inset_y or inset_x) + grid.y * ch,
    width = grid.width * cw, height = grid.height * ch }
  local horizontal = grid.width > 2 and (grid.x > 0 or grid.x + grid.width < columns)
  local vertical = grid.height > 2 and (grid.y > 0 or grid.y + grid.height < rows)
  local content_columns, content_rows = grid.width - (horizontal and 1 or 0), grid.height - (vertical and 1 or 0)
  local scrollbar_right
  if (gutter or 0) > 0 and grid.x + grid.width < columns then
    scrollbar_right = bounds.x + math.floor(cw / 2) + content_columns * cw
    content_columns = math.max(1, content_columns - math.ceil(gutter / cw))
  end
  return {
    scrollbar_right = scrollbar_right,
    grid = grid, bounds = bounds, columns = content_columns, rows = content_rows,
    viewport = {
      x = bounds.x + (horizontal and math.floor(cw / 2) or 0),
      y = bounds.y + (vertical and math.floor(ch / 2) or 0),
      width = content_columns * cw, height = content_rows * ch,
    },
  }
end

function Layout.contains(rect, x, y)
  return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
end

function Layout.divider_at(dividers, x, y, font, inset_x, inset_y)
  local scale = font.content_scale or 1
  inset_y = inset_y or inset_x
  local hit = math.max(4, 5 * scale)
  for index = #dividers, 1, -1 do
    local divider = dividers[index]
    local vertical = divider.vertical
    local cell = vertical and font.cell_width or font.cell_height
    local cross_cell = vertical and font.cell_height or font.cell_width
    local axis, cross = vertical and x or y, vertical and y or x
    local axis_inset, cross_inset = vertical and inset_x or inset_y, vertical and inset_y or inset_x
    if math.abs(axis - (axis_inset + divider.at * cell)) <= hit
      and cross >= cross_inset + divider.from * cross_cell and cross < cross_inset + divider.to * cross_cell then
      return divider
    end
  end
end

return Layout
