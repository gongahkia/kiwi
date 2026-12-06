local Layout = {}

function Layout.inset(width, height, font)
  return math.max(0, math.min(math.floor(6 * (font.content_scale or 1) + 0.5),
    math.floor((width - font.cell_width) / 2), math.floor((height - font.cell_height) / 2)))
end

function Layout.tab_bar_extent(width, height, scale, edge)
  local vertical = edge == "left" or edge == "right"
  return math.max(1, math.min(vertical and 168 or 44, math.floor((vertical and width or height) / scale / 3)))
end

function Layout.project(grid, font, columns, rows, inset_x, inset_y)
  local cw, ch = font.cell_width, font.cell_height
  local bounds = { x = inset_x + grid.x * cw, y = (inset_y or inset_x) + grid.y * ch,
    width = grid.width * cw, height = grid.height * ch }
  local horizontal = grid.width > 2 and (grid.x > 0 or grid.x + grid.width < columns)
  local vertical = grid.height > 2 and (grid.y > 0 or grid.y + grid.height < rows)
  local content_columns, content_rows = grid.width - (horizontal and 1 or 0), grid.height - (vertical and 1 or 0)
  return {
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
