local Folds = require("kiwi.terminal.folds")
local KittyPlacements = {}
KittyPlacements.__index = KittyPlacements

KittyPlacements.default_limit = 4096
KittyPlacements.default_max_rows = 256
KittyPlacements.max_render_instances = 65536
KittyPlacements.max_virtual_placements = 256
local maximum_relative_depth = 8

local function positive_integer(value, maximum)
  if value == nil or not value:match("^%d+$") then return nil end
  local number = tonumber(value)
  if number == nil or number == 0 or number > maximum then return nil end
  return number
end

local function signed_integer(value)
  if value == nil or not value:match("^-?%d+$") then return nil end
  local number = tonumber(value)
  if number == nil or number < -2147483648 or number > 2147483647 then return nil end
  return number
end

local function pixel_offset(value)
  if value == nil or value == "0" then return 0 end
  return positive_integer(value, 0xffffffff)
end

local function source_rectangle(controls)
  if not (controls.x or controls.y or controls.w or controls.h) then return end
  local x, y = pixel_offset(controls.x), pixel_offset(controls.y)
  local w, h = pixel_offset(controls.w), pixel_offset(controls.h)
  if x == nil or y == nil or w == nil or h == nil then return nil, "invalid-source-rectangle" end
  return { x = x, y = y, w = w, h = h }
end

local function source_uv(crop, image)
  local width, height = image.width, image.height
  if crop.x >= width or crop.y >= height then return nil end
  local right = crop.w == 0 and width or math.min(width, crop.x + crop.w)
  local bottom = crop.h == 0 and height or math.min(height, crop.y + crop.h)
  return { u0 = crop.x / width, v0 = crop.y / height, u1 = right / width, v1 = bottom / height }
end

local function key(image_id, placement_id)
  return tostring(image_id) .. ":" .. tostring(placement_id)
end

local function copy_stats(stats)
  return {
    clipped = stats.clipped,
    created = stats.created,
    rejected = stats.rejected,
    released = stats.released,
    replaced = stats.replaced,
  }
end

local function copy_record(record)
  local rows = {}
  for index, row in ipairs(record.rows) do
    rows[index] = { line_id = row.line_id, source_row = row.source_row }
  end
  return {
    column = record.column,
    columns = record.columns,
    draw = record.draw and { x = record.draw.x, y = record.draw.y, width = record.draw.width, height = record.draw.height },
    id = record.id,
    image_id = record.image_id,
    placement_id = record.placement_id,
    row_count = record.row_count,
    rows = rows,
    scope = record.scope,
    source = record.source,
    z = record.z,
    relative = record.relative,
  }
end

function KittyPlacements.new(options)
  options = options or {}
  local limit = options.limit or KittyPlacements.default_limit
  local max_rows = options.max_rows or KittyPlacements.default_max_rows
  assert(type(limit) == "number" and limit >= 1 and limit % 1 == 0, "kitty placement limit must be a positive integer")
  assert(type(max_rows) == "number" and max_rows >= 1 and max_rows % 1 == 0, "kitty placement row limit must be a positive integer")
  return setmetatable({
    by_key = {},
    children = {},
    orphaned_images = {},
    relative_count = 0,
    limit = limit,
    max_rows = max_rows,
    next_id = 0,
    placements = {},
    virtual = {},
    virtual_count = 0,
    stats = { clipped = 0, created = 0, rejected = 0, released = 0, replaced = 0 },
  }, KittyPlacements)
end

function KittyPlacements:reject(reason)
  self.stats.rejected = self.stats.rejected + 1
  return nil, reason
end

function KittyPlacements:remove_children(parent_key)
  local children = self.children[parent_key]
  while children and next(children) do
    local _, child = next(children)
    self.orphaned_images[child.image_id] = true
    self:remove(child, "parent-released")
  end
end

function KittyPlacements:remove(record, reason)
  if not record.index then return end
  local own_key = key(record.image_id, record.placement_id)
  if reason ~= "replaced" then self:remove_children(own_key) end
  if record.relative then
    local parent = record.relative.key
    self.children[parent][own_key] = nil
    if not next(self.children[parent]) then self.children[parent] = nil end
    self.relative_count = self.relative_count - 1
  end
  self.by_key[own_key] = nil
  local last = #self.placements
  local tail = self.placements[last]
  self.placements[record.index] = tail
  tail.index = record.index
  self.placements[last] = nil
  record.index = nil
  self.stats.released = self.stats.released + 1
  return record, reason
end

local function read_relative(controls)
  if not (controls.P or controls.Q or controls.H or controls.V) then return end
  local image_id = positive_integer(controls.P, 0xffffffff)
  local placement_id = controls.Q == "0" and 0 or positive_integer(controls.Q, 0xffffffff)
  local x = controls.H == nil and 0 or signed_integer(controls.H)
  local y = controls.V == nil and 0 or signed_integer(controls.V)
  if not image_id or not placement_id or not x or not y or controls.U == "1" then return nil, "invalid-relative-placement" end
  return { key = key(image_id, placement_id), image_id = image_id, placement_id = placement_id, x = x, y = y }
end

function KittyPlacements:relative_ancestors(command, scope)
  local own_key = key(command.image_id, command.placement_id)
  local relative, ancestors, depth = command.relative, {}, 0
  while relative do
    if relative.key == own_key then return nil, "relative-cycle" end
    local parent = self.by_key[relative.key]
    local virtual = self.virtual[relative.image_id]
    if (not parent or parent.scope ~= scope) and not (virtual and virtual[relative.placement_id]) then
      return nil, "relative-parent-missing"
    end
    ancestors[relative.image_id] = true
    depth = depth + 1
    if depth > maximum_relative_depth then return nil, "relative-too-deep" end
    relative = parent and parent.scope == scope and parent.relative or nil
  end
  local function fits(parent_key, remaining)
    for child_key in pairs(self.children[parent_key] or {}) do
      if remaining == 0 or not fits(child_key, remaining - 1) then return false end
    end
    return true
  end
  if not fits(own_key, maximum_relative_depth - depth) then return nil, "relative-too-deep" end
  return ancestors
end

function KittyPlacements:parse(controls)
  if controls.a == "p" then
    for field in pairs(controls) do
      if field ~= "a" and field ~= "C" and field ~= "c" and field ~= "h" and field ~= "i" and field ~= "p"
        and field ~= "q" and field ~= "r" and field ~= "w" and field ~= "x" and field ~= "y" and field ~= "z"
        and field ~= "P" and field ~= "Q" and field ~= "H" and field ~= "V"
        and field ~= "X" and field ~= "Y" then
        return self:reject("unsupported-placement-controls")
      end
    end
    local relative, relative_error = read_relative(controls)
    if relative_error then return self:reject(relative_error) end
    local image_id = positive_integer(controls.i, 0xffffffff)
    local placement_id = relative and (controls.p == nil or controls.p == "0") and 0 or positive_integer(controls.p, 0xffffffff)
    local columns = positive_integer(controls.c, 0xffffffff)
    local rows = positive_integer(controls.r, self.max_rows)
    local z = controls.z == nil and 0 or signed_integer(controls.z)
    if image_id == nil or placement_id == nil or (not columns and (controls.c or not relative))
      or (not rows and (controls.r or not relative)) then return self:reject("invalid-placement") end
    if not relative and (controls.X or controls.Y) then return self:reject("unsupported-placement-controls") end
    if not relative and controls.C ~= "1" or relative and controls.C and controls.C ~= "0" and controls.C ~= "1" then
      return self:reject("unsupported-cursor-policy")
    end
    if z == nil then return self:reject("invalid-z-index") end
    local crop, reason = source_rectangle(controls)
    if reason then return self:reject(reason) end
    if crop and (not columns or not rows or controls.X or controls.Y) then return self:reject("invalid-source-rectangle") end
    return { columns = columns, crop = crop, image_id = image_id, kind = "place", placement_id = placement_id,
      rows = rows, z = z, relative = relative,
      auto_size = relative and not crop and (not columns or not rows or controls.X or controls.Y) }
  end

  if controls.a == "d" then
    for field in pairs(controls) do
      if field ~= "a" and field ~= "d" and field ~= "i" and field ~= "p" and field ~= "q" then
        return self:reject("unsupported-delete-controls")
      end
    end
    local mode = controls.d or "a"
    if mode ~= "a" and mode ~= "A" and mode ~= "i" and mode ~= "I" then return self:reject("unsupported-delete") end
    local image_id = controls.i and positive_integer(controls.i, 0xffffffff) or nil
    local placement_id = controls.p and positive_integer(controls.p, 0xffffffff) or nil
    if controls.i and image_id == nil or controls.p and placement_id == nil then return self:reject("invalid-delete") end
    if (mode == "i" or mode == "I") and image_id == nil then return self:reject("missing-image-id") end
    if (mode == "a" or mode == "A") and (image_id ~= nil or placement_id ~= nil) then return self:reject("invalid-delete") end
    return { image_id = image_id, kind = "delete", mode = mode, placement_id = placement_id }
  end

  return self:reject("unsupported-action")
end

function KittyPlacements:prepare_display(controls, image, image_id, cell_width, cell_height, scope)
  local virtual = controls.U == "1"
  local relative, relative_error = read_relative(controls)
  if relative_error then return self:reject(relative_error) end
  local columns = positive_integer(controls.c, 0xffffffff)
  local rows = positive_integer(controls.r, self.max_rows)
  local placement_id = controls.p == "0" and 0 or positive_integer(controls.p, 0xffffffff)
  local z = controls.z == nil and 0 or signed_integer(controls.z)
  if (controls.c and not columns) or (controls.r and not rows) or (controls.p and not placement_id) then
    return self:reject("invalid-placement")
  end
  if controls.C and controls.C ~= "0" and controls.C ~= "1" then return self:reject("unsupported-cursor-policy") end
  local offset_x, offset_y = pixel_offset(controls.X), pixel_offset(controls.Y)
  if offset_x == nil or offset_y == nil then return self:reject("invalid-pixel-offset") end
  if z == nil then return self:reject("invalid-z-index") end
  if virtual then
    if self.virtual_count >= KittyPlacements.max_virtual_placements and not self.virtual[image_id] then
      return self:reject("virtual-placement-limit")
    end
  elseif #self.placements >= self.limit and not self:has_image(image_id) then
    return self:reject("placement-limit")
  end
  if not cell_width then return self:reject("missing-cell-metrics") end

  local width, height = image.width / cell_width, image.height / cell_height
  local scale = (columns or rows) and math.min(columns and columns / width or math.huge,
    rows and rows / height or math.huge) or 1
  width, height = width * scale, height * scale
  local x = math.min(offset_x, cell_width - 1) / cell_width + (columns and math.max(0, (columns - width) / 2) or 0)
  local y = math.min(offset_y, cell_height - 1) / cell_height + (rows and math.max(0, (rows - height) / 2) or 0)
  rows = rows or math.ceil(y + height)
  if rows > self.max_rows then return self:reject("placement-row-limit") end
  local draw = { width = width, height = height, x = x, y = y }
  local command = { kind = "place", image_id = image_id, placement_id = image_id > 0xffffffff and 0 or placement_id or 0,
    columns = columns or math.ceil(x + width), rows = rows, z = z, draw = draw,
    advance = not virtual and not relative and controls.C ~= "1", virtual = virtual or nil, relative = relative }
  if relative then
    local ancestors, reason = self:relative_ancestors(command, scope)
    if not ancestors then return self:reject(reason) end
    if controls.a ~= "p" and ancestors[image_id] then return self:reject("relative-parent-replaced") end
    command.protected_images = ancestors
  end
  return command
end

function KittyPlacements:place_virtual(command)
  local image, id = command.image_id, command.placement_id
  local by_image = self.virtual[image]
  if not by_image or not by_image[id] then
    if self.virtual_count >= KittyPlacements.max_virtual_placements then return self:reject("virtual-placement-limit") end
    self.virtual_count = self.virtual_count + 1
  end
  if not by_image then by_image = {}; self.virtual[image] = by_image end
  by_image[id] = command
  self.next_id = self.next_id + 1
  return command
end

function KittyPlacements:virtual_placement(image_id, placement_id)
  local by_image = self.virtual[image_id]
  if not by_image then return nil end
  if by_image[placement_id] or placement_id ~= 0 then return by_image[placement_id] end
  local first
  for id in pairs(by_image) do
    if not first or id < first then first = id end
  end
  return by_image[first]
end

function KittyPlacements.track_origin(origins, placement, column, row)
  local origin = origins[placement]
  if origin then
    origin.x, origin.y = math.min(origin.x, column), math.min(origin.y, row)
  else
    origins[placement] = { x = column, y = row }
  end
end

function KittyPlacements:remove_virtual(image_id, placement_id)
  local by_image = self.virtual[image_id]
  if not by_image then return end
  for id in pairs(by_image) do
    if not placement_id or placement_id == id then
      by_image[id] = nil
      self.virtual_count = self.virtual_count - 1
      if not self.by_key[key(image_id, id)] then self:remove_children(key(image_id, id)) end
    end
  end
  if not next(by_image) then self.virtual[image_id] = nil end
end

function KittyPlacements:place(command, context)
  local image = context.image
  if not image then return self:reject("unknown-image") end
  local source = command.crop and source_uv(command.crop, image)
  if command.crop and not source then return self:reject("empty-source-rectangle") end
  local columns, row_count = command.columns, command.rows
  if command.relative then
    local ancestors, reason = self:relative_ancestors(command, context.scope)
    if not ancestors then return self:reject(reason) end
  elseif command.draw then
    columns = math.min(columns, context.columns - context.column)
    row_count = math.min(row_count, context.rows - context.row)
  elseif columns > context.columns - context.column or row_count > context.rows - context.row then
    return self:reject("placement-outside-viewport")
  end

  local rows = {}
  for offset = 0, (command.relative and 0 or row_count) - 1 do
    local row = context.screen.rows[context.row + offset]
    rows[#rows + 1] = { line_id = row.line_id, source_row = offset }
  end

  local previous = self.by_key[key(command.image_id, command.placement_id)]
  if previous == nil and #self.placements >= self.limit then return self:reject("placement-limit") end
  if previous then
    if previous.scope ~= context.scope then self:remove_children(key(previous.image_id, previous.placement_id)) end
    self:remove(previous, "replaced")
    self.stats.replaced = self.stats.replaced + 1
  end
  self.next_id = self.next_id + 1
  local placement = {
    column = context.column,
    columns = columns,
    draw = command.draw,
    id = self.next_id,
    index = #self.placements + 1,
    image_id = command.image_id,
    placement_id = command.placement_id,
    row_count = command.rows,
    relative = command.relative,
    rows = rows,
    scope = context.scope,
    source = source,
    z = command.z,
  }
  self.placements[#self.placements + 1] = placement
  local own_key = key(placement.image_id, placement.placement_id)
  self.by_key[own_key] = placement
  if placement.relative then
    local parent_key = placement.relative.key
    local children = self.children[parent_key] or {}
    self.children[parent_key] = children
    children[own_key] = placement
    self.relative_count = self.relative_count + 1
  end
  self.stats.created = self.stats.created + 1
  return placement, previous
end

function KittyPlacements:matching(command, scope)
  if command.placement_id then
    local placement = self.by_key[key(command.image_id, command.placement_id)]
    return placement and { placement } or {}
  end
  local matches = {}
  for _, placement in ipairs(self.placements) do
    local matches_scope = command.mode == "a" and placement.scope == scope
    local matches_image = (command.mode == "i" or command.mode == "I")
      and placement.image_id == command.image_id
      and (command.placement_id == nil or placement.placement_id == command.placement_id)
    if matches_scope or matches_image then
      matches[#matches + 1] = placement
    end
  end
  return matches
end

function KittyPlacements:delete(command, scope)
  local removed = {}
  for _, placement in ipairs(self:matching(command, scope)) do
    removed[#removed + 1] = self:remove(placement, "deleted")
  end
  return removed
end

function KittyPlacements:remove_image(image_id)
  self:remove_virtual(image_id)
  local removed = {}
  local placements = self.relative_count > 0 and { unpack(self.placements) } or self.placements
  for index = #placements, 1, -1 do
    local placement = placements[index]
    if placement.index and placement.image_id == image_id then removed[#removed + 1] = self:remove(placement, "image-released") end
  end
  return removed
end

-- With `images_only`, widgets stay: a program that clears its images did not mean them.
function KittyPlacements:release_line(scope, line_id, images_only)
  local placements = self.relative_count > 0 and { unpack(self.placements) } or self.placements
  for index = #placements, 1, -1 do
    local placement = placements[index]
    if placement.index and placement.scope == scope and not (images_only and placement.widget) then
      for row_index = #placement.rows, 1, -1 do
        if placement.rows[row_index].line_id == line_id then
          table.remove(placement.rows, row_index)
          self.stats.clipped = self.stats.clipped + 1
          if #placement.rows == 0 then self:remove(placement, "row-released") end
          break
        end
      end
    end
  end
end

function KittyPlacements:widget_ids(ids)
  local kept
  for _, placement in ipairs(self.placements) do
    if placement.widget then
      for _, id in ipairs(ids) do
        if id == placement.id then kept = kept or {}; kept[#kept + 1] = id end
      end
    end
  end
  return kept
end

function KittyPlacements:clear_scope(scope)
  local removed = {}
  local placements = self.relative_count > 0 and { unpack(self.placements) } or self.placements
  for index = #placements, 1, -1 do
    local placement = placements[index]
    if placement.index and placement.scope == scope then removed[#removed + 1] = self:remove(placement, "cleared") end
  end
  return removed
end

function KittyPlacements:clear()
  self.virtual, self.virtual_count = {}, 0
  local removed = {}
  while #self.placements > 0 do removed[#removed + 1] = self:remove(self.placements[#self.placements], "reset") end
  self.orphaned_images = {}
  return removed
end

function KittyPlacements:resize_scope(scope, columns)
  local removed = {}
  local placements = self.relative_count > 0 and { unpack(self.placements) } or self.placements
  for index = #placements, 1, -1 do
    local placement = placements[index]
    if placement.index and not placement.relative and placement.scope == scope then
      if placement.column >= columns then
        removed[#removed + 1] = self:remove(placement, "resize-clipped")
      elseif placement.column + placement.columns > columns then
        placement.columns = columns - placement.column
        self.stats.clipped = self.stats.clipped + 1
      end
    end
  end
  return removed
end

function KittyPlacements:has_image(image_id)
  for _, placement in ipairs(self.placements) do
    if placement.image_id == image_id then return true end
  end
  return false
end

function KittyPlacements:take_orphaned_images()
  if not next(self.orphaned_images) then return end
  local images = self.orphaned_images
  self.orphaned_images = {}
  return images
end

local function project_origin(placements, record, origins, by_line_id, document, virtual_origins)
  local cached = origins[record]
  if cached ~= nil then return cached or nil end
  local position
  local relative = record.relative
  if relative then
    local parent = placements.by_key[relative.key]
    local base = parent and parent.scope == record.scope and project_origin(placements, parent, origins, by_line_id, document, virtual_origins)
    if not base and virtual_origins then
      local virtual = placements.virtual[relative.image_id]
      base = virtual and virtual_origins[virtual[relative.placement_id]]
    end
    if base then position = { x = base.x + relative.x, y = base.y + relative.y } end
  else
    for _, reference in ipairs(record.rows) do
      local row = by_line_id[reference.line_id]
      if row == nil and document then
        local index = document:position(reference.line_id)
        if index and not Folds.at(document.state, index) then row = Folds.distance(document.state, document:top(), index) end
      end
      if row ~= nil then
        position = { x = record.column, y = row - reference.source_row }
        break
      end
    end
  end
  origins[record] = position or false
  return position
end

function KittyPlacements:view(scope, visible_rows, columns, document, virtual_origins)
  local by_line_id = {}
  for row, line_id in ipairs(visible_rows or {}) do by_line_id[line_id] = row - 1 end
  local placements, origins = {}, self.relative_count > 0 and {} or nil
  for _, placement in ipairs(self.placements) do
    if scope == nil or placement.scope == scope then
      local rows = {}
      local column, width, left_clip = placement.column, placement.columns, nil
      if placement.relative then
        local position = project_origin(self, placement, origins, by_line_id, document, virtual_origins)
        if position and columns and position.x < columns and position.x + width > 0 then
          column = math.max(0, position.x)
          left_clip = column - position.x
          width = math.min(width, columns - position.x)
          for row = math.max(0, position.y), math.min(#visible_rows - 1, position.y + placement.row_count - 1) do
            rows[#rows + 1] = { row = row, source_row = row - position.y }
          end
        end
      else
        for _, reference in ipairs(placement.rows) do
          local row = by_line_id[reference.line_id]
          if row ~= nil then rows[#rows + 1] = { row = row, source_row = reference.source_row } end
        end
      end
      placements[#placements + 1] = {
        column = column,
        columns = width,
        left_clip = left_clip,
        unclipped_columns = left_clip and placement.columns or nil,
        draw = placement.draw,
        id = placement.id,
        image_id = placement.image_id,
        placement_id = placement.placement_id,
        row_count = placement.row_count,
        rows = rows,
        scope = placement.scope,
        source = placement.source,
        visible = #rows > 0,
        relative = placement.relative ~= nil,
        z = placement.z,
      }
    end
  end
  table.sort(placements, function(left, right)
    if left.z ~= right.z then return left.z < right.z end
    if left.image_id ~= right.image_id then return left.image_id < right.image_id end
    return left.placement_id < right.placement_id
  end)
  return { placements = placements, stats = copy_stats(self.stats) }
end

function KittyPlacements:delete_visible_relative(view)
  for _, placement in ipairs(view.placements) do
    if placement.relative and placement.visible then
      local record = self.by_key[key(placement.image_id, placement.placement_id)]
      if record then self:remove(record, "deleted") end
    end
  end
end

function KittyPlacements:snapshot()
  local placements = {}
  for index, placement in ipairs(self.placements) do placements[index] = copy_record(placement) end
  table.sort(placements, function(left, right)
    if left.image_id ~= right.image_id then return left.image_id < right.image_id end
    return left.placement_id < right.placement_id
  end)
  local virtual
  if self.virtual_count > 0 then
    virtual = {}
    for _, by_image in pairs(self.virtual) do
      for _, placement in pairs(by_image) do virtual[#virtual + 1] = placement end
    end
    table.sort(virtual, function(left, right)
      if left.image_id ~= right.image_id then return left.image_id < right.image_id end
      return left.placement_id < right.placement_id
    end)
  end
  return { placements = placements, stats = copy_stats(self.stats), virtual = virtual }
end

return KittyPlacements
