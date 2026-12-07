local Cell = require("kiwi.terminal.cell")
local Reflow = {}

local function copy_cell(cell)
  -- keep history compact until its destination is selected for the visible screen.
  if Cell.is_compact(cell) then return Cell.pack(cell) end
  local copy = {}
  for key, value in pairs(cell) do copy[key] = value end
  return copy
end

local function default_blank(cell)
  return cell.glyph == " "
    and not cell.continuation
    and (cell.width == nil or cell.width == 1)
    and cell.codepoints == nil
    and cell.display_text == nil
    and cell.hyperlink_id == nil
    and (cell.flags == nil or cell.flags == 0)
end

local function last_content_column(source, old_columns, is_blank, context)
  for column = old_columns - 1, 0, -1 do
    local cell = source.cells[column]
    if cell and not cell.continuation and not is_blank(cell, context) then return column end
  end
end

local function position_for(segments, offset, columns)
  local selected = segments[1]
  for _, segment in ipairs(segments) do
    if segment.start > offset then break end
    selected = segment
  end
  return {
    column = math.min(columns, math.max(0, offset - selected.start)),
    line_id = selected.line_id,
  }
end

-- Keep hot helpers shared: per-operation closures can become JIT constants
-- and retain entire discarded reflow documents through their upvalues.
local function retain_row(output, row)
  local index = output.count
  if output.limit then index = index % output.limit end
  output.rows[index + 1] = row
  output.count = output.count + 1
end

local function start_segment(output, segments, logical, new_row, context, offset)
  local row = new_row(context)
  if #segments == 0 then row.line_id = logical[1].line_id end
  local segment = { row = row, start = offset, line_id = row.line_id }
  segments[#segments + 1] = segment
  retain_row(output, row)
  return segment, 0
end

local function reuse_packed_row(row, output, map, membership, old_columns, new_columns, is_blank, context)
  -- A physical line packed on entry to history can transfer as a whole
  -- once its content width is known. Its padding and identity are reusable.
  local packed_columns = row.reflow_packed_columns
  if not packed_columns then return false end
  local length = row.reflow_content_columns
  if not length and packed_columns == old_columns then
    local last = last_content_column(row, old_columns, is_blank, context)
    length = last and last + (row.cells[last].width or 1) or 0
  end
  if not length or length > old_columns then return false end
  row.reflow_content_columns = length
  if length > new_columns then return false end
  local id = row.line_id
  map[id] = length
  membership[id] = id
  retain_row(output, row)
  return true
end

local function flush(logical, output, map, membership, old_columns, new_columns,
    new_row, is_blank, context, options)
  if #logical == 0 then return end
  local blank_cell, compact_map = options.blank_cell, options.compact_map
  -- Terminal rows have a cell at every column, including wide continuations.
  -- With a destination at least two columns wide, gaps are linear up to the
  -- retained content length even when the logical line wraps.
  local linear_gaps = options.normalized_rows and new_columns > 1
  local transfer_packed = linear_gaps and options.transfer_packed
  local offsets, length, segments = {}, 0, {}
  local segment, column = start_segment(output, segments, logical, new_row, context, 0)
  for _, source in ipairs(logical) do
    local cached_width = transfer_packed and source.reflow_packed_columns == old_columns
      and source.reflow_content_columns
    local last = cached_width and cached_width <= old_columns and cached_width - 1
      or last_content_column(source, old_columns, is_blank, context)
    local gaps, base = not linear_gaps and {}, length
    local end_column = linear_gaps and (last or -1) or old_columns - 1
    -- Emit directly into destination rows. The old implementation allocated
    -- both an anchor and an item table for every retained source character.
    for source_column = 0, end_column do
      local original = source.cells[source_column]
      if original and not original.continuation then
        local original_width = original.width or 1
        local source_width = math.min(math.max(1, original_width), old_columns - source_column)
        local retained = last ~= nil and source_column <= last
        local width = retained and (source_width > new_columns and 1 or source_width) or 0
        if gaps then
          for gap = source_column, source_column + source_width do
            gaps[gap] = length - base + math.min(gap - source_column, width)
          end
        end
        if retained then
          if column > 0 and column + width > new_columns then
            segment.row.wrapped = true
            if transfer_packed then segment.row.reflow_packed_columns = column end
            segment, column = start_segment(output, segments, logical, new_row, context, length)
          end
          local cell
          if transfer_packed and width == original_width and Cell.is_compact(original) then
            cell = original
          else
            cell = transfer_packed and Cell.pack(original) or copy_cell(original)
            cell.width = width
            if cell.continuation ~= nil then cell.continuation = nil end
            if cell.anchor_column ~= nil then cell.anchor_column = nil end
          end
          segment.row.cells[column] = cell
          if width == 2 and column + 1 < new_columns then
            local continuation = copy_cell(cell)
            continuation.glyph, continuation.width, continuation.continuation, continuation.anchor_column = "", 0, true, column
            segment.row.cells[column + 1] = continuation
          end
          column, length = column + width, length + width
        end
      end
    end
    offsets[source.line_id] = { base = base, gaps = gaps, length = length - base }
  end
  if linear_gaps then segment.row.reflow_content_columns = column end
  if transfer_packed then segment.row.reflow_packed_columns = column end
  if blank_cell then
    for _, destination in ipairs(segments) do
      for gap = 0, new_columns - 1 do
        if destination.row.cells[gap] == nil then destination.row.cells[gap] = blank_cell(context) end
      end
    end
  end

  for _, source in ipairs(logical) do
    local source_offsets = offsets[source.line_id]
    local gaps = source_offsets.gaps
    local first_gap = gaps and (gaps[0] or source_offsets.length) or 0
    local position = position_for(segments, source_offsets.base + first_gap, new_columns)
    if compact_map then
      -- Keep numeric gap offsets and shared output segments. Resolve only
      -- positions actually requested by cursor/selection/shell metadata.
      map[source.line_id] = {
        base = source_offsets.base, gaps = gaps, length = source_offsets.length, segments = segments,
        old_columns = old_columns, new_columns = new_columns,
      }
    else
      local entries = {}
      for source_column = 0, old_columns do
        local gap = gaps and (gaps[source_column] or source_offsets.length) or math.min(source_column, source_offsets.length)
        local mapped = position_for(segments, source_offsets.base + gap, new_columns)
        entries[#entries + 1] = { column = mapped.column, line_id = mapped.line_id, source_column = source_column }
      end
      map[source.line_id] = entries
    end
    membership[source.line_id] = position.line_id
  end
  -- Position maps only need line identities. Keeping the row here would
  -- retain its cells even when the destination falls outside scrollback.
  for _, destination in ipairs(segments) do destination.row = nil end
end

-- Rewrap physical rows joined by their wrapped flag. `new_row` supplies a
-- row with a fresh line_id; the first resulting segment retains the
-- first source line_id. The returned map translates every old cell-gap
-- coordinate, including blank trailing cells. The membership table maps each
-- source row to the first output row that represents it, for row metadata.
-- Optional context is passed to factories and as the second is_blank argument.
function Reflow.transform(rows, old_columns, new_columns, new_row, is_blank, options)
  assert(type(rows) == "table" and old_columns >= 1 and new_columns >= 1, "invalid reflow input")
  assert(type(new_row) == "function", "reflow requires a row factory")
  options = options or {}
  is_blank = is_blank or default_blank
  local context, blank_cell, retain_rows = options.context, options.blank_cell, options.retain_rows
  assert(blank_cell == nil or type(blank_cell) == "function", "reflow blank-cell factory must be a function")
  assert(retain_rows == nil or (type(retain_rows) == "number" and retain_rows >= 1 and retain_rows % 1 == 0),
    "reflow row retention must be a positive integer")

  local output, map, membership, logical = { rows = {}, count = 0, limit = retain_rows }, {}, {}, {}
  local reuse = options.transfer_packed and options.normalized_rows and options.compact_map and new_columns > 1
  for _, row in ipairs(rows) do
    if #logical ~= 0 or row.wrapped or not reuse
      or not reuse_packed_row(row, output, map, membership, old_columns, new_columns, is_blank, context) then
      logical[#logical + 1] = row
      if not row.wrapped then
        flush(logical, output, map, membership, old_columns, new_columns,
          new_row, is_blank, context, options)
        logical = {}
      end
    end
  end
  flush(logical, output, map, membership, old_columns, new_columns,
    new_row, is_blank, context, options)
  if retain_rows and output.count > retain_rows then
    local rows = {}
    for index = 1, retain_rows do
      local slot = (output.count - retain_rows + index - 1) % retain_rows + 1
      rows[index] = output.rows[slot]
    end
    output.rows = rows
  end
  return output.rows, map, membership
end

function Reflow.remap_position(map, line_id, column, fallback)
  local entries = map[line_id]
  if type(entries) == "number" then
    return { column = math.max(0, math.min(entries, math.floor(column))), line_id = line_id }
  end
  if entries and entries.segments then
    local gap = math.max(0, math.min(entries.old_columns, math.floor(column)))
    local offset = entries.gaps and (entries.gaps[gap] or entries.length) or math.min(gap, entries.length)
    return position_for(entries.segments, entries.base + offset, entries.new_columns)
  end
  if entries == nil or #entries == 0 then return fallback end
  local selected = entries[1]
  for _, entry in ipairs(entries) do
    if entry.source_column > column then break end
    selected = entry
  end
  return { column = selected.column, line_id = selected.line_id }
end

return Reflow
