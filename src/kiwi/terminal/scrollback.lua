-- Primary-screen history: a ring of rows kept in compact chunks and turned
-- back into row objects on demand.
--
-- peek returns a read-only row whose cells are shared; it must not be changed.
-- get returns a private row that the caller may change. Changes are kept: the
-- row stays the one that get and peek return until live_rows later rows have
-- been fetched, and is then written back.
local bit = require("bit")
local Codec = require("kiwi.terminal.history_codec")

local Scrollback = { default_memory_limit = 50 * 1024 * 1024, live_rows = 128, peeked_rows = 16 }
Scrollback.__index = Scrollback
local flags = Codec.flags
local no_metadata = {} -- an evicted row that owned nothing

local function reset(self)
  -- entries[first_entry..last_entry] are { chunk, first, from, count, columns }:
  -- `first` numbers rows since the last clear, `from` indexes into the chunk.
  self.entries, self.first_entry, self.last_entry = {}, 1, 0
  self.first, self.count, self.native = 1, 0, 0
  self.live, self.live_order, self.live_next = {}, {}, 1
  self.peeked, self.styles = {}, Codec.Styles.new()
  self.builder, self.recent = nil, nil
end

function Scrollback.new(limit, memory_limit)
  assert(limit >= 0, "scrollback limit must not be negative")
  local self = setmetatable({ limit = limit, memory_limit = memory_limit or Scrollback.default_memory_limit }, Scrollback)
  reset(self)
  return self
end

function Scrollback:size() return self.count end

-- Bytes held outside the Lua heap, plus the chunk still being filled.
function Scrollback:bytes() return self.native + (self.builder and self.builder:size() or 0) end

local function palette(self)
  local owner = self.owner
  if not owner then return nil, nil, nil end
  return owner.palette_generation, owner.colors, owner.default_cell
end

local function release_entry(self, entry)
  if entry.chunk ~= self.builder then
    self.native = self.native - entry.chunk.bytes
    Codec.release(entry.chunk)
  end
  for _, override in pairs(entry.overrides or {}) do
    self.native = self.native - override.bytes
    Codec.release(override)
  end
end

function Scrollback:clear()
  for index = self.first_entry, self.last_entry do release_entry(self, self.entries[index]) end
  reset(self)
end

local function locate(self, row)
  local entry = self.recent
  if entry and row >= entry.first and row < entry.first + entry.count then return entry end
  local low, high, entries = self.first_entry, self.last_entry, self.entries
  while low < high do
    local middle = math.floor((low + high + 1) / 2)
    if entries[middle].first <= row then low = middle else high = middle - 1 end
  end
  self.recent = entries[low]
  return entries[low]
end

-- The chunk and index holding a row, after any written-back change to it.
local function row_at(entry, index)
  local override = entry.overrides and entry.overrides[index]
  if override then return override, 0 end
  return entry.chunk, index
end
local function stored(entry, row) return row_at(entry, entry.from + row - entry.first) end

local function seal(self)
  local builder = self.builder
  if not builder or builder.rows == 0 then return end
  local entry, chunk = self.entries[self.last_entry], Codec.seal(builder)
  entry.chunk, self.native = chunk, self.native + chunk.bytes
  builder:reset()
end

local function open_entry(self, columns)
  local entry, builder = self.entries[self.last_entry], self.builder
  if entry and entry.chunk == builder then
    if entry.columns == columns and not builder:full() then return entry end
    if builder.rows > 0 then seal(self) else
      self.entries[self.last_entry], self.last_entry = nil, self.last_entry - 1
      if self.recent == entry then self.recent = nil end
    end
  end
  if not builder then
    builder = Codec.Builder.new()
    self.builder = builder
  end
  entry = { chunk = builder, first = self.first + self.count, from = builder.rows, count = 0, columns = columns }
  self.last_entry = self.last_entry + 1
  self.entries[self.last_entry] = entry
  return entry
end

local function sync_palette(self, builder)
  local generation, colors, blank = palette(self)
  builder:set_palette(generation, blank and blank.fg, blank and blank.bg, colors)
end

local function cell_count(cells) return cells[0] and #cells + 1 or 0 end

-- A row that does not fit the format keeps its object. Terminal output never
-- produces one; rows changed by a caller can.
local function object_chunk(row)
  local columns = row.cells and cell_count(row.cells) or 0
  return { object = Codec.copy_row(row), rows = 1, bytes = 256 + 160 * columns, references = 1, columns = columns,
    wrapped = row.wrapped == true, regions = row.command_region_ids ~= nil, kitty = row.kitty_placement_ids ~= nil, irregular = true }
end

local function evict(self)
  local row = self.first
  local entry = self.entries[self.first_entry]
  local chunk, index = stored(entry, row)
  local metadata = self.live[row]
  if metadata then self.live[row] = nil
  elseif chunk.object then metadata = chunk.object
  elseif bit.band(chunk.index[index].flags, flags.regions + flags.kitty) ~= 0 then metadata = Codec.metadata(chunk, index)
  else metadata = no_metadata end
  local override = entry.overrides and entry.overrides[entry.from]
  if override then
    entry.overrides[entry.from], self.native = nil, self.native - override.bytes
    Codec.release(override)
  end
  entry.first, entry.from, entry.count = entry.first + 1, entry.from + 1, entry.count - 1
  self.first, self.count = row + 1, self.count - 1
  if entry.count == 0 and entry.chunk ~= self.builder then
    release_entry(self, entry)
    self.entries[self.first_entry], self.first_entry = nil, self.first_entry + 1
    if self.recent == entry then self.recent = nil end
  end
  return metadata
end

-- Drop the oldest row while over a bound. Returns that row's metadata.
function Scrollback:trim()
  if self.count > self.limit or (self.first_entry < self.last_entry and self:bytes() > self.memory_limit) then return evict(self) end
end

-- Encode a row; the caller may reuse it as soon as this returns. Returns the
-- metadata of a row this one pushed out, and how many cells come before the
-- default blanks at the end. More rows may be due: call trim until nil.
function Scrollback:push(row)
  if self.limit == 0 then return row end
  local generation, _, blank = palette(self)
  if self.resolve_row and row.palette_generation and row.palette_generation ~= generation then self.resolve_row(self.owner, row) end
  local columns = row.cells and cell_count(row.cells) or 0
  local entry = open_entry(self, columns)
  local builder = self.builder
  if builder.generation ~= generation or blank and (builder.default_fg ~= blank.fg or builder.default_bg ~= blank.bg) then sync_palette(self, builder) end
  local used = row.cells and builder:encode(row, columns)
  if not used then
    seal(self)
    if entry.count == 0 then self.entries[self.last_entry], self.last_entry = nil, self.last_entry - 1 end
    local chunk = object_chunk(row)
    entry = { chunk = chunk, first = self.first + self.count, from = 0, count = 0, columns = columns }
    self.last_entry = self.last_entry + 1
    self.entries[self.last_entry], self.native = entry, self.native + chunk.bytes
  end
  entry.count, self.count = entry.count + 1, self.count + 1
  return self:trim(), used or columns
end

-- Take rows that native code writes, see kiwi.terminal.flood. The chunk is
-- ready for the current palette because the screen was pushed just before.
function Scrollback:flood(source, columns)
  local more = true
  while more do
    local entry, builder = open_entry(self, columns), self.builder
    local before = builder.rows
    more = source:fill(builder)
    entry.count, self.count = entry.count + builder.rows - before, self.count + builder.rows - before
  end
end

-- Drop whole chunks of the oldest rows while over a bound, telling `release`
-- how many rows each command region lost. `trim` does the rest, row by row.
function Scrollback:trim_chunks(release)
  while self.first_entry < self.last_entry do
    local entry = self.entries[self.first_entry]
    local chunk = entry.chunk
    if self.count - self.limit < entry.count and self:bytes() <= self.memory_limit or chunk.object or chunk.kitty or entry.overrides then return end
    for row in pairs(self.live) do if row < entry.first + entry.count then return end end
    if chunk.regions then release(Codec.count_regions(chunk, entry.from, entry.count)) end
    self.first, self.count = self.first + entry.count, self.count - entry.count
    release_entry(self, entry)
    self.entries[self.first_entry], self.first_entry = nil, self.first_entry + 1
    if self.recent == entry then self.recent = nil end
  end
end

-- Line ids are unique, so the newest match is the only one.
function Scrollback:position(line_id)
  if type(line_id) ~= "number" then return nil end
  for number = self.last_entry, self.first_entry, -1 do
    local entry = self.entries[number]
    local chunk, from, last = entry.chunk, entry.from, entry.from + entry.count - 1
    if chunk.object then
      if chunk.object.line_id == line_id then return entry.first - self.first + 1 end
    else
      local index = chunk.index
      if not entry.lowest or chunk == self.builder then
        local lowest, highest = math.huge, -1
        for row = from, last do
          local id = index[row].line_id
          if id < lowest then lowest = id end
          if id > highest then highest = id end
        end
        if chunk ~= self.builder then entry.lowest, entry.highest = lowest, highest end
        if line_id < lowest or line_id > highest then last = -1 end
      elseif line_id < entry.lowest or line_id > entry.highest then last = -1 end
      for row = from, last do
        if index[row].line_id == line_id then return entry.first + row - from - self.first + 1 end
      end
    end
  end
end

local function decode(self, row, private)
  local entry = locate(self, row)
  local chunk, index = stored(entry, row)
  local generation, colors, blank = palette(self)
  if chunk.object then
    if private or not self.resolve_row then return Codec.copy_row(chunk.object) end
    local copy = Codec.copy_row(chunk.object)
    self.resolve_row(self.owner, copy)
    return copy
  end
  if self.styles.generation ~= generation or self.styles.colors ~= colors then
    self.styles = Codec.Styles.new()
    self.styles.generation, self.styles.colors = generation, colors
    self.styles.blank = blank and Codec.pack(blank)
  end
  return Codec.decode(chunk, index, entry.columns, self.styles, generation, colors, self.styles.blank, private)
end

function Scrollback:peek(index)
  assert(index >= 1 and index <= self.count, "scrollback index out of bounds")
  local row = self.first + index - 1
  local live = self.live[row]
  if live then
    if self.resolve_row then self.resolve_row(self.owner, live) end
    return live
  end
  local slot, generation = row % Scrollback.peeked_rows, palette(self)
  local cached = self.peeked[slot]
  if cached and cached.row == row and cached.generation == generation then return cached.value end
  local value = decode(self, row, false)
  if not cached then
    cached = {}
    self.peeked[slot] = cached
  end
  cached.row, cached.generation, cached.value = row, generation, value
  return value
end

local function same_ids(left, right)
  local count = left and #left or 0
  if count ~= (right and #right or 0) then return false end
  for index = 1, count do if left[index] ~= right[index] then return false end end
  return true
end

local function same_row(left, right)
  if left.line_id ~= right.line_id or (left.wrapped or false) ~= (right.wrapped or false) or left.text_revision ~= right.text_revision
    or (left.command_regions_truncated or false) ~= (right.command_regions_truncated or false)
    or not same_ids(left.command_region_ids, right.command_region_ids)
    or not same_ids(left.kitty_placement_ids, right.kitty_placement_ids) then return false end
  local count = cell_count(left.cells)
  if count ~= cell_count(right.cells) then return false end
  for column = 0, count - 1 do if not Codec.same_cell(left.cells[column], right.cells[column]) then return false end end
  return true
end

-- Keep a caller's changes to a fetched row, if it made any.
local function write_back(self, row, value)
  if self.resolve_row then self.resolve_row(self.owner, value) end
  if same_row(value, decode(self, row, false)) then return end
  local entry = locate(self, row)
  local index, columns = entry.from + row - entry.first, cell_count(value.cells)
  local builder = Codec.Builder.new()
  sync_palette(self, builder)
  local override = columns == entry.columns and builder:encode(value, columns) and Codec.seal(builder) or object_chunk(value)
  entry.overrides = entry.overrides or {}
  local previous = entry.overrides[index]
  if previous then
    self.native = self.native - previous.bytes
    Codec.release(previous)
  end
  entry.overrides[index], self.native = override, self.native + override.bytes
  self.peeked[row % Scrollback.peeked_rows] = nil
end

local function write_back_all(self)
  for row, value in pairs(self.live) do write_back(self, row, value) end
end

function Scrollback:get(index)
  assert(index >= 1 and index <= self.count, "scrollback index out of bounds")
  local row = self.first + index - 1
  local value = self.live[row]
  if value then
    if self.resolve_row then self.resolve_row(self.owner, value) end
    return value
  end
  value = decode(self, row, true)
  if self.resolve_row then self.resolve_row(self.owner, value) end
  -- A tall pane reads every visible row for each frame.
  local capacity = math.max(Scrollback.live_rows, self.owner and self.owner.rows and self.owner.rows * 2 or 0)
  local slot = self.live_next
  local oldest = self.live_order[slot]
  if oldest and self.live[oldest] then
    write_back(self, oldest, self.live[oldest])
    self.live[oldest] = nil
  end
  self.live_order[slot], self.live[row] = row, value
  self.live_next = slot % capacity + 1
  return value
end

-- A row's identity and references, without decoding its cells.
function Scrollback:metadata(index)
  assert(index >= 1 and index <= self.count, "scrollback index out of bounds")
  local row = self.first + index - 1
  if self.live[row] then return self.live[row] end
  local chunk, at = stored(locate(self, row), row)
  if chunk.object then return chunk.object end
  return (Codec.metadata(chunk, at))
end

function Scrollback:line_id(index)
  local row = self.first + index - 1
  if self.live[row] then return self.live[row].line_id end
  local chunk, at = stored(locate(self, row), row)
  return chunk.object and chunk.object.line_id or tonumber(chunk.index[at].line_id)
end

-- visit(entry, index) for each run of rows, the newest first; `index` is its first row's.
-- Returning false stops it.
function Scrollback:each_entry(visit)
  for index = self.last_entry, self.first_entry, -1 do
    local entry = self.entries[index]
    if entry.count > 0 and visit(entry, entry.first - self.first + 1) == false then return end
  end
end

-- How many lines a range of rows holds: a soft-wrapped line counts once.
function Scrollback:count_lines(first, last)
  local lines, wrapped = 0, false
  for index = first, last do
    local row = self.first + index - 1
    local live = self.live[row]
    if live then wrapped = live.wrapped
    else
      local chunk, at = stored(locate(self, row), row)
      if chunk.object then wrapped = chunk.object.wrapped else wrapped = bit.band(chunk.index[at].flags, flags.wrapped) ~= 0 end
    end
    if not wrapped then lines = lines + 1 end
  end
  return wrapped and lines + 1 or lines
end

-- Rows that refer to command regions ("regions") or images ("kitty").
function Scrollback:rows_with(kind, callback)
  write_back_all(self)
  local wanted = flags[kind]
  for number = self.first_entry, self.last_entry do
    local entry = self.entries[number]
    local whole = entry.chunk[kind]
    if whole or entry.overrides then
      for row = entry.first, entry.first + entry.count - 1 do
        local chunk, index = stored(entry, row)
        if chunk.object then
          if chunk[kind] then callback(chunk.object, row - self.first + 1) end
        elseif bit.band(chunk.index[index].flags, wanted) ~= 0 then callback(Codec.metadata(chunk, index), row - self.first + 1) end
      end
    end
  end
end

-- Add the number of history rows that refer to each command region.
function Scrollback:count_regions(counts)
  write_back_all(self)
  for number = self.first_entry, self.last_entry do
    local entry = self.entries[number]
    if entry.chunk.regions or entry.overrides then
      for row = entry.first, entry.first + entry.count - 1 do
        local chunk, index = stored(entry, row)
        if chunk.object then
          for _, id in ipairs(chunk.object.command_region_ids or {}) do counts[id] = (counts[id] or 0) + 1 end
        elseif bit.band(chunk.index[index].flags, flags.regions) ~= 0 then
          local remaining, at = Codec.get_varint(chunk.body, chunk.index[index].offset)
          for _ = 1, remaining do
            local id
            id, at = Codec.get_varint(chunk.body, at)
            counts[id] = (counts[id] or 0) + 1
          end
        end
      end
    end
  end
end

local function summary(entry, name)
  if entry.chunk[name] == true then return true end
  for _, override in pairs(entry.overrides or {}) do if override[name] == true then return true end end
  return false
end

local function widest(entry)
  local columns = entry.chunk.columns
  for _, override in pairs(entry.overrides or {}) do columns = math.max(columns, override.columns) end
  return columns
end

-- Whether every row keeps its place at a new width.
function Scrollback:fits(columns)
  write_back_all(self)
  for number = self.first_entry, self.last_entry do
    local entry = self.entries[number]
    if entry.chunk.object or summary(entry, "irregular") or summary(entry, "wrapped") or widest(entry) > columns then return false end
  end
  return true
end

function Scrollback:set_columns(columns)
  write_back_all(self)
  for number = self.first_entry, self.last_entry do self.entries[number].columns = columns end
  self.live, self.live_order, self.live_next, self.peeked = {}, {}, 1, {}
end

-- Share every sealed chunk. Neither side can see the other's later changes.
function Scrollback:fork()
  write_back_all(self)
  seal(self)
  local fork = Scrollback.new(self.limit, self.memory_limit)
  fork.owner, fork.resolve_row = self.owner, self.resolve_row
  fork.first, fork.count, fork.native = self.first, self.count, self.native
  for number = self.first_entry, self.last_entry do
    local entry = self.entries[number]
    if entry.count > 0 then
      local copy = { chunk = Codec.retain(entry.chunk), first = entry.first, from = entry.from, count = entry.count,
        columns = entry.columns, lowest = entry.lowest, highest = entry.highest }
      if entry.overrides then
        copy.overrides = {}
        for index, override in pairs(entry.overrides) do copy.overrides[index] = Codec.retain(override) end
      end
      fork.last_entry = fork.last_entry + 1
      fork.entries[fork.last_entry] = copy
    end
  end
  return fork
end

-- An empty history for the same owner, to build a new document in.
function Scrollback:unbounded()
  local result = Scrollback.new(math.huge, math.huge)
  result.owner, result.resolve_row = self.owner, self.resolve_row
  return result
end

function Scrollback:stored(index)
  local row = self.first + index - 1
  return stored(locate(self, row), row)
end

-- The width of a row without its trailing default cells.
function Scrollback:content_columns(index)
  local chunk, at = self:stored(index)
  return chunk.object and chunk.columns or tonumber(chunk.index[at].columns)
end

-- Take over another history's rows whole, at a new width.
function Scrollback:share(entry, columns)
  seal(self)
  local last = self.entries[self.last_entry]
  if last and last.count == 0 then self.entries[self.last_entry], self.last_entry = nil, self.last_entry - 1 end
  local copy = { chunk = Codec.retain(entry.chunk), first = self.first + self.count, from = entry.from, count = entry.count,
    columns = columns, lowest = entry.lowest, highest = entry.highest }
  self.native, self.count = self.native + entry.chunk.bytes, self.count + entry.count
  if entry.overrides then
    copy.overrides = {}
    for index, override in pairs(entry.overrides) do
      copy.overrides[index], self.native = Codec.retain(override), self.native + override.bytes
    end
  end
  self.last_entry = self.last_entry + 1
  self.entries[self.last_entry] = copy
end

-- A builder ready for one row that is already compact, and the call that
-- records the row once it is written.
function Scrollback:begin_row(columns)
  open_entry(self, columns)
  if self.builder.rows == 0 then sync_palette(self, self.builder) end
  return self.builder
end

function Scrollback:end_row()
  local entry = self.entries[self.last_entry]
  entry.count, self.count = entry.count + 1, self.count + 1
end

-- Forget the newest rows.
function Scrollback:truncate(count)
  while self.count > count do
    local entry = self.entries[self.last_entry]
    local keep = math.max(0, entry.count - (self.count - count))
    self.count, entry.count = self.count - (entry.count - keep), keep
    for index, override in pairs(entry.overrides or {}) do
      if index >= entry.from + keep then
        entry.overrides[index], self.native = nil, self.native - override.bytes
        Codec.release(override)
      end
    end
    if entry.chunk == self.builder then self.builder:truncate(entry.from + keep) end
    if keep == 0 then
      if entry.chunk ~= self.builder then release_entry(self, entry) end
      self.entries[self.last_entry], self.last_entry = nil, self.last_entry - 1
    end
  end
  self.live, self.live_order, self.live_next, self.peeked, self.recent = {}, {}, 1, {}, nil
end

Scrollback.entry_has, Scrollback.entry_columns, Scrollback.row_at = summary, widest, row_at -- for HistoryReflow

return Scrollback
