-- Rewrap compact history without rebuilding its cells. The rules are those of
-- Reflow.transform, which stays the reference for rows this cannot handle:
-- run returns nil for them. Chunks whose rows all fit are shared whole.
local bit = require("bit")
local ffi = require("ffi")
local Codec = require("kiwi.terminal.history_codec")
local HistoryReflow = {}
local flags, put_varint, get_varint = Codec.flags, Codec.put_varint, Codec.get_varint
local band, bor = bit.band, bit.bor
local small_entry = 32 -- copying a few rows beats leaving a sparse chunk

-- Style indexes of `chunk` in the chunk being written.
local function style_map(state, chunk, builder)
  if state.chunk ~= chunk or state.epoch ~= builder.epoch then state.chunk, state.epoch, state.styles = chunk, builder.epoch, {} end
  return state.styles
end

local function map_style(state, chunk, builder, style)
  local styles = style_map(state, chunk, builder)
  local mapped = styles[style]
  if not mapped then
    mapped = builder:intern_from(chunk, style, state.colors)
    styles[style] = mapped
  end
  return mapped
end

local function row_references(chunk, index)
  local value = chunk.index[index].flags
  if band(value, flags.regions + flags.truncated) == 0 then return nil end
  return Codec.metadata(chunk, index)
end

-- Copy a row that keeps its shape.
local function copy_row(state, chunk, index)
  local out, columns = state.out, state.columns
  local builder = out:begin_row(columns)
  local entry, start, at, finish = chunk.index[index], Codec.record(chunk, index)
  local body, metadata, run_count = chunk.body, at - start, nil
  run_count, at = get_varint(body, at)
  local runs, used = builder:reserve_runs(0, run_count * 10 + 8), 0
  for _ = 1, run_count do
    local style, length
    style, at = get_varint(body, at)
    length, at = get_varint(body, at)
    used = put_varint(runs, put_varint(runs, used, map_style(state, chunk, builder, style)), length)
  end
  builder:copy_row(entry, body + start, metadata, run_count, used, body + at, finish - at)
  out:end_row()
end

-- One output row being assembled from pieces of source rows.
local function add_run(state, style, length)
  if state.run_style == style then state.run_length = state.run_length + length return end
  if state.run_length > 0 then
    local runs = state.builder:reserve_runs(state.runs_used, 16)
    state.runs_used = put_varint(runs, put_varint(runs, state.runs_used, state.run_style), state.run_length)
    state.run_count = state.run_count + 1
  end
  state.run_style, state.run_length = style, length
end

local function flush_blanks(state)
  local count = state.blanks
  if count == 0 then return end
  local text = state.builder:reserve_text(state.text_used, 8)
  text[state.text_used] = 0
  state.text_used, state.blanks, state.ascii = put_varint(text, state.text_used + 1, count), 0, false
  add_run(state, state.blank_style, count)
end

local function open_segment(state, line_id, start)
  state.builder = state.out:begin_row(state.columns)
  state.line_id, state.start, state.column = line_id, start, 0
  state.text_used, state.runs_used, state.run_count, state.run_style, state.run_length = 0, 0, 0, -1, 0
  state.blanks, state.ascii = 0, true
  state.segments = state.segments + 1
  state.segment_start[state.segments], state.segment_id[state.segments] = start, line_id
end

-- Rows named by a source's references follow its first cell.
local function close_segment(state, wrapped, boundary)
  local ids, truncated, owners = nil, false, state.owners
  local kept = 0
  for index = 1, #owners do
    local owner = owners[index]
    if boundary and owner.base >= boundary then
      kept = kept + 1
      owners[kept] = owner
    else
      truncated = truncated or owner.row.command_regions_truncated
      for _, id in ipairs(owner.row.command_region_ids or {}) do
        ids = ids or {}
        local present = false
        for _, existing in ipairs(ids) do if existing == id then present = true break end end
        if not present then
          if #ids < state.region_limit then ids[#ids + 1] = id
          else
            truncated = true
            state.overflows[#state.overflows + 1] = { row = state.out.count + 1, id = id }
          end
        end
      end
    end
  end
  for index = #owners, kept + 1, -1 do owners[index] = nil end
  local columns = state.column - state.blanks
  if state.run_length > 0 then add_run(state, -1, 0) end
  state.builder:finish_row(state.line_id, columns, (wrapped and flags.wrapped or 0) + (truncated and flags.truncated or 0)
    + (state.ascii and flags.ascii or 0), ids, nil, nil, state.run_count, state.runs_used, state.text_used)
  state.out:end_row()
end

local function next_segment(state, offset)
  close_segment(state, true, offset)
  open_segment(state, state.allocate(state.owner), offset)
end

local function add_ascii(state, chunk, text, offset, run_at, run_count)
  local columns, body, at = state.columns, chunk.body, 0
  for _ = 1, run_count do
    local style, length
    style, run_at = get_varint(body, run_at)
    length, run_at = get_varint(body, run_at)
    while length > 0 do
      if state.column == columns then next_segment(state, offset) end
      local take = math.min(length, columns - state.column)
      flush_blanks(state)
      add_run(state, map_style(state, chunk, state.builder, style), take)
      ffi.copy(state.builder:reserve_text(state.text_used, take) + state.text_used, text + at, take)
      state.text_used, state.column = state.text_used + take, state.column + take
      at, offset, length = at + take, offset + take, length - take
    end
  end
end

local function add_tokens(state, chunk, text, finish, offset, run_at)
  local columns, body, at, style, left = state.columns, chunk.body, 0, 0, 0
  while at < finish do
    local bytes, width = Codec.token(text, at)
    if text[at] == 0 then
      while width > 0 do
        if left == 0 then
          style, run_at = get_varint(body, run_at)
          left, run_at = get_varint(body, run_at)
        end
        if state.column == columns then next_segment(state, offset) end
        local take = math.min(width, left, columns - state.column)
        local mapped = map_style(state, chunk, state.builder, style)
        if state.blanks > 0 and state.blank_style ~= mapped then flush_blanks(state) end
        state.blanks, state.blank_style = state.blanks + take, mapped
        if not state.builder.plain[mapped] then flush_blanks(state) end
        state.column, offset, left, width = state.column + take, offset + take, left - take, width - take
      end
    else
      if left == 0 then
        style, run_at = get_varint(body, run_at)
        left, run_at = get_varint(body, run_at)
      end
      if state.column > 0 and state.column + width > columns then next_segment(state, offset) end
      flush_blanks(state)
      add_run(state, map_style(state, chunk, state.builder, style), width)
      ffi.copy(state.builder:reserve_text(state.text_used, bytes) + state.text_used, text + at, bytes)
      if bytes > 1 then state.ascii = false end
      state.text_used, state.column = state.text_used + bytes, state.column + width
      offset, left = offset + width, left - width
    end
    at = at + bytes
  end
end

-- Rewrap one logical line, held as pending source rows.
local function flush(state)
  local count = state.pending
  if count == 0 then return end
  state.pending = 0
  local chunks, indexes = state.chunks, state.indexes
  if count == 1 then
    local entry = chunks[1].index[indexes[1]]
    if entry.columns <= state.columns and band(entry.flags, flags.wrapped) == 0 then
      copy_row(state, chunks[1], indexes[1])
      return
    end
  end
  local first = state.segments + 1
  open_segment(state, tonumber(chunks[1].index[indexes[1]].line_id), 0)
  local length = 0
  for source = 1, count do
    local chunk, index = chunks[source], indexes[source]
    local entry, ordinal = chunk.index[index], state.ordinal - count + source
    local references = row_references(chunk, index)
    if references then state.owners[#state.owners + 1] = { base = length, row = references } end
    state.base[ordinal], state.length[ordinal], state.first_segment[ordinal] = length, tonumber(entry.columns), first
    if entry.columns > 0 then
      local _, run_at, finish = Codec.record(chunk, index)
      local run_count, at
      run_count, run_at = get_varint(chunk.body, run_at)
      at = run_at
      for _ = 1, run_count * 2 do
        while chunk.body[at] >= 128 do at = at + 1 end
        at = at + 1
      end
      if band(entry.flags, flags.ascii) ~= 0 then add_ascii(state, chunk, chunk.body + at, length, run_at, run_count)
      else add_tokens(state, chunk, chunk.body + at, finish - at, length, run_at) end
    end
    length = length + entry.columns
  end
  close_segment(state, false)
  for source = 1, count do state.last_segment[state.ordinal - count + source] = state.segments end
end

local function new_state(history, out, columns, allocate, region_limit)
  return { out = out, owner = history.owner, colors = history.owner and history.owner.colors, columns = columns,
    allocate = allocate, region_limit = region_limit, chunks = {}, indexes = {}, pending = 0, ordinal = 0,
    base = {}, length = {}, first_segment = {}, last_segment = {}, segments = 0, segment_start = {}, segment_id = {},
    owners = {}, overflows = {}, styles = {} }
end

-- How many of the oldest rows cannot reach the newest `needed` output rows.
-- A line takes at least its length over the width, so this never skips too many.
local function unreachable(source, columns, needed)
  local produced, length = 0, nil
  for number = source.last_entry, source.first_entry, -1 do
    local entry, above = source.entries[number], source.entries[number - 1]
    local starts_line = true
    if number > source.first_entry then
      local chunk, at = source.row_at(above, above.from + above.count - 1)
      starts_line = band(chunk.index[at].flags, flags.wrapped) == 0
    end
    if length == nil and starts_line and not source.entry_has(entry, "wrapped") and source.entry_columns(entry) <= columns
      and produced + entry.count < needed then produced = produced + entry.count
    else
      for index = entry.from + entry.count - 1, entry.from, -1 do
        local chunk, at = source.row_at(entry, index)
        local row = chunk.index[at]
        if band(row.flags, flags.wrapped) == 0 then
          if length then produced = produced + math.max(1, math.ceil(length / columns)) end
          if produced >= needed then return entry.first + index - entry.from - source.first + 1 end
          length = 0
        end
        length = (length or 0) + row.columns
      end
      if starts_line then
        produced, length = produced + math.max(1, math.ceil(length / columns)), nil
        if produced >= needed then return entry.first - source.first end
      end
    end
  end
  return 0
end

-- Rewrap history followed by the screen's rows. options: rows (the screen,
-- from 0), row_count, columns, previous_columns, needed (the newest output rows
-- that will be kept), allocate(owner) for new line ids, region_limit. Returns the new document as one history, a position
-- mapper, and the region references that did not fit.
function HistoryReflow.run(history, options)
  if options.columns < 2 then return nil end
  local source = history:fork()
  source.limit, source.memory_limit = math.huge, math.huge
  for row = 0, options.row_count - 1 do source:push(options.rows[row]) end
  for number = source.first_entry, source.last_entry do
    local entry = source.entries[number]
    if entry.chunk.object or source.entry_has(entry, "irregular") or source.entry_columns(entry) > options.previous_columns then
      source:clear()
      return nil
    end
  end
  local skipped = unreachable(source, options.columns, options.needed)
  local out = history:unbounded()
  local state = new_state(history, out, options.columns, options.allocate, options.region_limit)
  for number = source.first_entry, source.last_entry do
    local entry = source.entries[number]
    local first = math.max(0, skipped - (entry.first - source.first))
    if first >= entry.count then state.ordinal = state.ordinal + entry.count
    elseif first == 0 and state.pending == 0 and entry.count >= small_entry and entry.chunk ~= source.builder
      and not source.entry_has(entry, "wrapped") and source.entry_columns(entry) <= options.columns then
      out:share(entry, options.columns)
      state.ordinal = state.ordinal + entry.count
    else
      state.ordinal = state.ordinal + first
      for index = entry.from + first, entry.from + entry.count - 1 do
        local chunk, at = source.row_at(entry, index)
        state.pending, state.ordinal = state.pending + 1, state.ordinal + 1
        state.chunks[state.pending], state.indexes[state.pending] = chunk, at
        if band(chunk.index[at].flags, flags.wrapped) == 0 then flush(state) end
      end
    end
  end
  flush(state)
  state.source, state.skipped, state.previous_columns = source, skipped, options.previous_columns
  return out, state, state.overflows
end

local function no_line_id() return 0 end

-- Rewrap one skipped line for a position in it. Its rows are gone, so only
-- the column matters, which callers keep with the evicted position.
local function skipped_line(mapping, ordinal)
  local source = mapping.source
  local first, last = ordinal, ordinal
  while first > 1 and source:metadata(first - 1).wrapped do first = first - 1 end
  while last < source:size() and source:metadata(last).wrapped do last = last + 1 end
  local out = source:unbounded()
  local state = new_state(source, out, mapping.columns, no_line_id, mapping.region_limit)
  state.source, state.skipped, state.previous_columns, state.ordinal = source, 0, mapping.previous_columns, last
  for index = first, last do
    state.pending = state.pending + 1
    state.chunks[state.pending], state.indexes[state.pending] = source:stored(index)
  end
  flush(state)
  out:clear()
  return state
end

-- Where a position in the source document went, or nil if it was not there.
function HistoryReflow.remap(mapping, line_id, column)
  local ordinal = mapping.source:position(line_id)
  if not ordinal then return nil end
  if ordinal <= mapping.skipped then mapping = skipped_line(mapping, ordinal) end
  local base = mapping.base[ordinal]
  if not base then
    local content = mapping.source:content_columns(ordinal)
    return { column = math.max(0, math.min(content, math.floor(column))), line_id = line_id }
  end
  local gap = math.max(0, math.min(mapping.previous_columns, math.floor(column)))
  local offset = base + math.min(gap, mapping.length[ordinal])
  local low, high = mapping.first_segment[ordinal], mapping.last_segment[ordinal]
  while low < high do
    local middle = math.floor((low + high + 1) / 2)
    if mapping.segment_start[middle] <= offset then low = middle else high = middle - 1 end
  end
  return { column = math.min(mapping.columns, math.max(0, offset - mapping.segment_start[low])), line_id = mapping.segment_id[low] }
end

return HistoryReflow
