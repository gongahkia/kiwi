-- Renderer-neutral selection of decoded Kitty image data and visible rows.
-- Texture residency, upload, and release remain backend responsibilities.
local KittyPlacements = require("kiwi.terminal.kitty_placements")
local Placeholders = require("kiwi.terminal.kitty_placeholders")
local PreparedImages = {}

local function integer(value, minimum)
  return type(value) == "number" and value % 1 == 0 and value >= minimum
end

local function append_instances(target, placement, remaining)
  if not integer(placement.image_id, 1) or not integer(placement.placement_id, 0)
    or not integer(placement.column, 0) or not integer(placement.columns, 1)
    or not integer(placement.row_count, 1) then
    return
  end
  for _, row in ipairs(placement.rows or {}) do
    if integer(row.row, 0) and integer(row.source_row, 0) and row.source_row < placement.row_count then
      local instance = {
        column = placement.column,
        columns = placement.columns,
        image_id = placement.image_id,
        placement_id = placement.placement_id,
        row = row.row,
        row_count = placement.row_count,
        source_row = row.source_row,
        z = placement.z or 0,
      }
      local source = placement.source
      local draw = placement.draw or source and { x = 0, y = 0, width = placement.columns, height = placement.row_count }
      if draw then
        local width = math.min(draw.width, placement.columns - draw.x)
        local top = math.max(row.source_row, draw.y)
        local bottom = math.min(row.source_row + 1, draw.y + draw.height)
        if width > 0 and bottom > top then
          local quad = { x = placement.column + draw.x, y = row.row + top - row.source_row,
            width = width, height = bottom - top, u1 = width / draw.width,
            v0 = (top - draw.y) / draw.height, v1 = (bottom - draw.y) / draw.height }
          if source then
            quad.u0 = source.u0
            quad.u1 = source.u0 + quad.u1 * (source.u1 - source.u0)
            quad.v0 = source.v0 + quad.v0 * (source.v1 - source.v0)
            quad.v1 = source.v0 + quad.v1 * (source.v1 - source.v0)
          end
          instance.quad = quad
        end
      end
      if not draw or instance.quad then target[#target + 1] = instance end
      if #target >= remaining then return end
    end
  end
end

function PreparedImages.plan(view)
  local under = {}
  local over = {}
  for _, placement in ipairs(view and view.placements or {}) do
    if #under + #over >= KittyPlacements.max_render_instances then break end
    if placement.visible then
      if (placement.z or 0) < 0 then append_instances(under, placement, KittyPlacements.max_render_instances - #over)
      else append_instances(over, placement, KittyPlacements.max_render_instances - #under) end
    end
  end
  return under, over
end

local function append_placeholder_run(under, over, placement, column, row, source_column, source_row, count)
  if #under + #over >= KittyPlacements.max_render_instances then return end
  local draw = placement.draw
  local left = math.max(source_column, draw.x)
  local right = math.min(source_column + count, draw.x + draw.width)
  local top = math.max(source_row, draw.y)
  local bottom = math.min(source_row + 1, draw.y + draw.height)
  if right <= left or bottom <= top then return end
  local target = placement.z < 0 and under or over
  target[#target + 1] = {
    image_id = placement.image_id, placement_id = placement.placement_id, z = placement.z,
    column = column, columns = count, row = row, row_count = placement.rows, source_row = source_row,
    quad = { x = column + left - source_column, y = row + top - source_row, width = right - left, height = bottom - top,
      u0 = (left - draw.x) / draw.width, u1 = (right - draw.x) / draw.width,
      v0 = (top - draw.y) / draw.height, v1 = (bottom - draw.y) / draw.height },
  }
end

local function image_order(a, b)
  if a.z ~= b.z then return a.z < b.z end
  if a.image_id ~= b.image_id then return a.image_id < b.image_id end
  if a.placement_id ~= b.placement_id then return a.placement_id < b.placement_id end
  if a.row ~= b.row then return a.row < b.row end
  return a.column < b.column
end

local function append_placeholders(model, under, over)
  local placements = model.kitty_placements
  if not placements or placements.virtual_count == 0 then return end
  local previous_count = #under + #over
  for row = 0, model.rows - 1 do
    if #under + #over >= KittyPlacements.max_render_instances then break end
    local cells = model:visible_row(row).cells
    local previous, run, first_column, source_column, source_row
    for column = 0, model.columns do
      local tile = Placeholders.decode(cells[column], previous)
      local placement = tile and placements:virtual_placement(tile.image_id, tile.placement)
      if placement and (tile.column >= placement.columns or tile.row >= placement.rows) then placement = nil end
      if not run or placement ~= run or tile.row ~= source_row or tile.column ~= source_column + column - first_column then
        if run then append_placeholder_run(under, over, run, first_column, row, source_column, source_row, column - first_column) end
        run, first_column = placement, column
        if tile then source_column, source_row = tile.column, tile.row end
      end
      previous = tile
    end
  end
  if previous_count ~= #under + #over and previous_count > 0 then
    table.sort(under, image_order)
    table.sort(over, image_order)
  end
end

function PreparedImages.prepare(model)
  local graphics = model.kitty_graphics
  if graphics == nil or type(model.kitty_placements_view) ~= "function" then return nil end
  local placement_view = model:kitty_placements_view()
  local under, over = PreparedImages.plan(placement_view)
  append_placeholders(model, under, over)
  local wanted = {}
  local wanted_ids = {}
  for _, layer in ipairs({ under, over }) do
    for _, item in ipairs(layer) do
      if not wanted[item.image_id] then
        wanted[item.image_id] = true
        wanted_ids[#wanted_ids + 1] = item.image_id
      end
    end
  end
  if type(graphics.set_active_images) == "function" then graphics:set_active_images(wanted) end
  local descriptors = {}
  for _, id in ipairs(wanted_ids) do
    local image = graphics:upload_descriptor(id)
    if image then descriptors[id] = image end
  end
  return {
    columns = model.columns,
    descriptors = descriptors,
    over = over,
    placement_view = placement_view,
    releases = type(graphics.take_gpu_releases) == "function" and graphics:take_gpu_releases() or {},
    rows = model.scroll_viewport_rows or model.rows,
    scroll_row_shift = model.scroll_row_shift or 0,
    under = under,
    wanted = wanted,
    wanted_ids = wanted_ids,
  }
end

return PreparedImages
