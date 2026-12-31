local Selection = {}
Selection.__index = Selection

local function clamp(value, lower, upper)
  return math.max(lower, math.min(value, upper))
end

local function copy_endpoint(endpoint)
  return { column = endpoint.column, line_id = endpoint.line_id, row_index = endpoint.row_index }
end

local function positions_for(document)
  if document.position then return nil end
  local positions = {}
  for index, entry in ipairs(document) do
    positions[entry.line_id] = index
  end
  return positions
end

local function compare(left, right)
  local left_index = left.row_index
  local right_index = right.row_index
  if left_index ~= right_index then return left_index < right_index and -1 or 1 end
  if left.column == right.column then return 0 end
  return left.column < right.column and -1 or 1
end

local function clamp_endpoint(endpoint, document, positions, columns)
  local index
  if document.position then index = document:position(endpoint.line_id, endpoint.row_index)
  else index = positions[endpoint.line_id] end
  if index == nil then return nil end
  return { column = clamp(endpoint.column, 0, columns), line_id = endpoint.line_id, row_index = index }
end

local function row_at(document, index)
  return (document.row and document:row(index) or document[index]).row
end

local function snap(row, column, columns, toward_end)
  if column <= 0 or column >= columns then return column end
  local cell = row.cells[column]
  if not cell or not cell.continuation then return column end
  local anchor_column = cell.anchor_column
  local anchor = type(anchor_column) == "number" and row.cells[anchor_column] or nil
  if not anchor then return column end
  if toward_end then return math.min(columns, anchor_column + math.max(1, anchor.width or 1)) end
  return anchor_column
end

function Selection.new()
  return setmetatable({ anchor = nil, focus = nil, scope = nil }, Selection)
end

function Selection:clear()
  self.anchor = nil
  self.focus = nil
  self.scope = nil
  self.mode = "normal"
end

function Selection:remap(scope, mapper)
  assert(type(mapper) == "function", "selection remap requires a mapper")
  if self.scope ~= scope or self.anchor == nil or self.focus == nil then return false end
  if self.mode == "block" then self:clear(); return false end
  local anchor = mapper(self.anchor)
  local focus = mapper(self.focus)
  if anchor == nil or focus == nil then
    self:clear()
    return false
  end
  self.anchor = copy_endpoint(anchor)
  self.focus = copy_endpoint(focus)
  return true
end

function Selection:reconcile(document, columns)
  if self.anchor == nil or self.focus == nil then return false end
  local positions = positions_for(document)
  local anchor = clamp_endpoint(self.anchor, document, positions, columns)
  local focus = clamp_endpoint(self.focus, document, positions, columns)
  if anchor == nil or focus == nil then
    self:clear()
    return false
  end
  if self.mode == "block" then
    -- Rectangular edges are snapped separately for every copied/rendered row.
  elseif compare(anchor, focus) <= 0 then
    anchor.column = snap(row_at(document, anchor.row_index), anchor.column, columns, false)
    focus.column = snap(row_at(document, focus.row_index), focus.column, columns, true)
  else
    anchor.column = snap(row_at(document, anchor.row_index), anchor.column, columns, true)
    focus.column = snap(row_at(document, focus.row_index), focus.column, columns, false)
  end
  self.anchor = anchor
  self.focus = focus
  return true
end

function Selection:set(scope, anchor, focus, document, columns, mode)
  assert(mode == nil or mode == "normal" or mode == "block", "invalid selection mode")
  self.mode = mode or "normal"
  self.scope = scope
  self.anchor = copy_endpoint(anchor)
  self.focus = copy_endpoint(focus)
  return self:reconcile(document, columns)
end

function Selection:view(document, columns, visible_scope)
  if not self:reconcile(document, columns) then
    return { active = false, empty = true, visible = false }
  end
  local start, finish
  if compare(self.anchor, self.focus) <= 0 then
    start, finish = self.anchor, self.focus
  else
    start, finish = self.focus, self.anchor
  end
  start, finish = copy_endpoint(start), copy_endpoint(finish)
  if self.mode == "block" then
    start.column = math.min(self.anchor.column, self.focus.column)
    finish.column = math.max(self.anchor.column, self.focus.column)
  end
  return {
    active = true,
    anchor = copy_endpoint(self.anchor),
    empty = start.column == finish.column and (self.mode == "block" or start.line_id == finish.line_id),
    finish = copy_endpoint(finish),
    focus = copy_endpoint(self.focus),
    scope = self.scope,
    start = copy_endpoint(start),
    visible = self.scope == visible_scope,
    mode = self.mode or "normal",
  }
end

Selection.snap = snap

-- The columns of one document row that a selection covers: start included, finish not.
function Selection.row_span(view, row, index, columns)
  local block = view.mode == "block"
  local start = (block or index == view.start.row_index) and view.start.column or 0
  local finish = (block or index == view.finish.row_index) and view.finish.column or columns
  if block then return Selection.snap(row, start, columns, false), Selection.snap(row, finish, columns, true) end
  -- A selection through the right edge includes text, not unused cell padding.
  -- Explicitly printed spaces carry codepoints and must survive copying.
  if finish == columns then
    while finish > start do
      local cell = row.cells[finish - 1]
      if cell and (cell.glyph ~= " " or cell.codepoints ~= nil or cell.continuation) then break end
      finish = finish - 1
    end
  end
  return start, finish
end

return Selection
