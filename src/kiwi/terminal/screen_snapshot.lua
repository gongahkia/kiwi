-- A compressed copy of everything that decides what a terminal shows next, for
-- rewind. History, images, selection and the keyboard protocol are left out.
-- Restoring makes a State of its own that answers and changes nothing outside.
local ffi = require("ffi")
local Attributes = require("kiwi.terminal.attributes")
local Cell = require("kiwi.terminal.cell")
local Slabs = require("kiwi.terminal.slabs")
local bit = require("bit")
local Codec = require("kiwi.terminal.history_codec")
local State = require("kiwi.terminal.state")
local Widgets = require("kiwi.terminal.widgets")

ffi.cdef[[
size_t compression_encode_buffer(uint8_t *, size_t, const uint8_t *, size_t, void *, int);
size_t compression_decode_buffer(uint8_t *, size_t, const uint8_t *, size_t, void *, int);
size_t compression_encode_scratch_buffer_size(int);
size_t compression_decode_scratch_buffer_size(int);
int memcmp(const void *, const void *, size_t);
]]
local compression = ffi.load("/usr/lib/libcompression.dylib")
local lzfse = 0x801
local bytes_pointer = ffi.typeof("uint8_t *")
local row_pointer, style_pointer = ffi.typeof("kiwi_history_row *"), ffi.typeof("kiwi_history_style *")
local row_size, style_size = ffi.sizeof("kiwi_history_row"), ffi.sizeof("kiwi_history_style")

local Snapshot = {}
local scratch, encode_scratch, decode_scratch = { capacity = 0 }, nil, nil

-- From malloc, for 16-byte alignment: libcompression's Intel code crashes on ffi.new's 8.
local function allocate(size)
  local block = ffi.C.malloc(math.max(1, size))
  assert(block ~= nil, "rewind allocation failed")
  return ffi.gc(ffi.cast(bytes_pointer, block), ffi.C.free)
end

-- Bytes kept outside the Lua heap, compressed when that makes them smaller.
function Snapshot.pack(source, size, slabs)
  if scratch.capacity < size then scratch.buffer, scratch.capacity = allocate(size), size end
  encode_scratch = encode_scratch or allocate(tonumber(compression.compression_encode_scratch_buffer_size(lzfse)))
  local stored = size > 0 and tonumber(compression.compression_encode_buffer(scratch.buffer, size, ffi.cast("const uint8_t *", source), size, encode_scratch, lzfse)) or 0
  local compressed = stored > 0
  if not compressed then stored = size end
  local block = Slabs.take(slabs, stored)
  ffi.copy(block, compressed and scratch.buffer or source, stored)
  return { block = block, stored = stored, size = size, compressed = compressed, references = 1 }
end

function Snapshot.unpack(packed)
  local block = allocate(packed.size)
  if not packed.compressed then ffi.copy(block, packed.block, packed.size); return block end
  decode_scratch = decode_scratch or allocate(tonumber(compression.compression_decode_scratch_buffer_size(lzfse)))
  local size = tonumber(compression.compression_decode_buffer(block, packed.size, packed.block, packed.stored, decode_scratch, lzfse))
  assert(size == packed.size, "rewind data is damaged")
  return block
end

-- For the test: every buffer handed to libcompression.
function Snapshot.buffers() return { scratch.buffer, encode_scratch, decode_scratch } end

-- Returns the bytes given back.
function Snapshot.release(packed)
  packed.references = packed.references - 1
  if packed.references > 0 or not packed.block then return 0 end
  Slabs.give(packed.block)
  packed.block = nil
  return packed.stored
end

local builder
local row_scratch = { line_id = 0 }

-- One screen's rows. Shares `previous` when nothing on that screen changed.
local function pack_screen(state, screen, previous, slabs)
  builder = builder or Codec.Builder.new()
  local chunks, blank = {}, state.default_cell
  for first = 0, state.rows - 1, Codec.rows_per_chunk do
    builder:reset()
    builder.generation, builder.default_fg, builder.default_bg = state, blank.fg, blank.bg
    for row = first, math.min(state.rows, first + Codec.rows_per_chunk) - 1 do
      row_scratch.cells, row_scratch.wrapped = screen.rows[row].cells, screen.rows[row].wrapped
      if not builder:encode(row_scratch, state.columns) then
        row_scratch.cells = nil
        for _, chunk in ipairs(chunks) do Snapshot.release(chunk) end
        return nil
      end
    end
    local sealed, chunk = Codec.seal(builder), nil
    chunk = Snapshot.pack(sealed.block, sealed.bytes, slabs)
    chunk.rows, chunk.styles, chunk.used, chunk.columns = sealed.rows, builder.style_count, sealed.used, state.columns
    Codec.release(sealed)
    local same = previous and previous[#chunks + 1]
    if same and same.block and same.stored == chunk.stored and same.size == chunk.size and same.rows == chunk.rows and same.columns == chunk.columns
      and same.styles == chunk.styles and ffi.C.memcmp(same.block, chunk.block, chunk.stored) == 0 then
      Snapshot.release(chunk)
      same.references = same.references + 1
      chunk = same
    end
    chunks[#chunks + 1] = chunk
  end
  row_scratch.cells, builder.generation = nil, nil
  return chunks
end

-- Colours follow a theme chosen since. A slot of 0 means "the default", which is the other default when inverted.
local function recolour(cell, colors)
  local inverse, concealed = bit.band(cell.flags, Attributes.flags.inverse) ~= 0, bit.band(cell.flags, Attributes.flags.concealed) ~= 0
  if cell.bg_slot == 0 then cell.bg = inverse and colors.foreground or colors.background end
  if cell.fg_slot == 0 then cell.fg = inverse ~= concealed and colors.background or colors.foreground end
end

local function unpack_screen(state, screen, chunks, styles, stale)
  local row = 0
  for _, packed in ipairs(chunks) do
    local block = Snapshot.unpack(packed)
    local rows, body = packed.rows * row_size, packed.rows * row_size + packed.styles * style_size
    local chunk = { block = block, index = ffi.cast(row_pointer, block), styles = ffi.cast(style_pointer, block + rows),
      body = block + body, rows = packed.rows, used = packed.used, generation = stale and 1 or 0 }
    for index = 0, packed.rows - 1 do
      local source, target = Codec.decode(chunk, index, state.columns, styles, 0, state.colors, styles.blank), screen.rows[row]
      for column = 0, state.columns - 1 do
        local cell = source.cells[column]
        if cell ~= styles.blank then
          Cell.copy_into(target.cells[column], cell)
          if stale then recolour(target.cells[column], state.colors) end
        end
      end
      target.wrapped, row = source.wrapped, row + 1
    end
    ffi.C.free(ffi.gc(block, nil))
  end
end

local function copy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for key, item in pairs(value) do result[key] = copy(item) end
  return result
end

local screen_fields = { "top_margin", "bottom_margin", "left_margin", "right_margin", "hyperlink_id" }
local state_fields = { "last_print_glyph", "last_print_codepoint", "cursor_color", "default_cursor_style", "minimum_contrast",
  "width_policy", "max_cluster_codepoints", "max_repeat", "hyperlink_limit", "hyperlink_uri_maximum_bytes", "next_hyperlink_id", "terminal_version", "widgets_enabled" }

local function default_tabs(state)
  for column = 0, state.columns - 1 do
    if (state.tab_stops[column] or false) ~= (column > 0 and column % 8 == 0) then return false end
  end
  return true
end

-- Nil when a cell does not fit the compact format; terminal output makes none.
function Snapshot.capture(state, previous, slabs)
  local usable = previous and previous.columns == state.columns and previous.rows == state.rows
  local widgets, widget_bytes
  if state.widgets then widgets, widget_bytes = Widgets.save(state) end -- first, as it may show hidden text
  local primary = pack_screen(state, state.primary, usable and previous.primary.chunks, slabs)
  local alternate = primary and pack_screen(state, state.alternate, usable and previous.alternate.chunks, slabs)
  if not alternate then
    for _, chunk in ipairs(primary or {}) do Snapshot.release(chunk) end
    return nil
  end
  local colors = state.colors
  local snapshot = { columns = state.columns, rows = state.rows, on_alternate = state.active_screen == state.alternate,
    primary = { chunks = primary }, alternate = { chunks = alternate }, modes = copy(state.modes),
    saved_private_modes = copy(state.saved_private_modes), tab_stops = not default_tabs(state) and copy(state.tab_stops) or nil,
    character_sets = copy(state.character_sets), hyperlink_count = #state.hyperlinks,
    theme = { colors.configured_foreground, colors.configured_background, colors.configured_indexed },
    overrides = next(colors.indexed_overrides) and copy(colors.indexed_overrides) or nil,
    foreground = colors.foreground ~= colors.configured_foreground and colors.foreground or nil,
    background = colors.background ~= colors.configured_background and colors.background or nil }
  for _, field in ipairs(state_fields) do snapshot[field] = state[field] end
  for name, target in pairs({ primary = snapshot.primary, alternate = snapshot.alternate }) do
    local screen = state[name]
    target.cursor, target.saved_cursor, target.attributes = copy(screen.cursor), copy(screen.saved_cursor), copy(screen.attributes)
    for _, field in ipairs(screen_fields) do target[field] = screen[field] end
  end
  snapshot.widgets, snapshot.widget_bytes = widgets, widget_bytes
  -- A combining mark in the next output may still join the last cluster.
  local context = state.grapheme_context
  if context then
    local screen = context.screen == state.primary and "primary" or context.screen == state.alternate and "alternate" or nil
    local row = screen and context.screen.rows[context.row]
    local cell = row and row.cells[context.column]
    snapshot.grapheme = { screen = screen, row = context.row, column = context.column, last_gcb = context.last_gcb,
      joined = cell ~= nil and not cell.continuation and cell.codepoints == context.codepoints }
  end
  return snapshot
end

function Snapshot.dispose(snapshot)
  local released = 0
  for _, screen in ipairs({ snapshot.primary, snapshot.alternate }) do
    for _, chunk in ipairs(screen.chunks) do released = released + Snapshot.release(chunk) end
  end
  return released
end

-- Bytes only this snapshot holds, plus its Lua tables.
function Snapshot.size(snapshot)
  local size = 0
  for _, screen in ipairs({ snapshot.primary, snapshot.alternate }) do
    for _, chunk in ipairs(screen.chunks) do if chunk.references == 1 then size = size + chunk.stored end end
  end
  return size
end

-- An image is not kept, only how far it moved the text around it.
local function replay_image(state)
  local log = state.image_log
  log.count = log.count + 1
  local effect = log[log.count]
  if not effect then return end
  if effect.scroll > 0 then state:scroll_up(effect.scroll) end
  if effect.column then state:set_cursor(effect.column, effect.row) end
end

local function same_theme(theme, palette)
  if theme[1] ~= palette.configured_foreground or theme[2] ~= palette.configured_background then return false end
  if theme[3] == palette.configured_indexed then return true end
  for index = 0, 255 do if theme[3][index] ~= palette.configured_indexed[index] then return false end end
  return true
end

-- `palette` is the live palette: a theme chosen since then applies to the past too.
function Snapshot.restore(snapshot, palette, first_line_id)
  local state = State.new(snapshot.columns, snapshot.rows, { scrollback_limit = 0, queue_responses = false, reflow_on_resize = false,
    colors = { foreground = palette.configured_foreground, background = palette.configured_background, palette = palette.configured_indexed } })
  for _, field in ipairs(state_fields) do state[field] = snapshot[field] end
  state.hyperlink_limit = math.max(0, snapshot.hyperlink_limit - snapshot.hyperlink_count)
  local colors = state.colors
  colors.indexed_overrides = copy(snapshot.overrides) or {}
  colors.foreground, colors.background = snapshot.foreground or colors.foreground, snapshot.background or colors.background
  state.default_cell.fg, state.default_cell.bg = colors.foreground, colors.background
  state.modes, state.saved_private_modes = copy(snapshot.modes), copy(snapshot.saved_private_modes)
  state.character_sets = copy(snapshot.character_sets)
  if snapshot.tab_stops then state.tab_stops = copy(snapshot.tab_stops) end
  -- The renderer knows a row by its id, so no two restored rows may share one.
  state.next_line_id = first_line_id or 0
  local styles, stale = Codec.Styles.new(), not same_theme(snapshot.theme, palette)
  styles.blank = Cell.pack(state.default_cell)
  for _, name in ipairs({ "primary", "alternate" }) do
    local screen, source = state[name], snapshot[name]
    if snapshot.foreground or snapshot.background then
      for row = 0, state.rows - 1 do for column = 0, state.columns - 1 do Cell.copy_into(screen.rows[row].cells[column], styles.blank) end end
    end
    unpack_screen(state, screen, source.chunks, styles, stale)
    for row = 0, state.rows - 1 do screen.rows[row].line_id = state:allocate_line_id() end
    screen.cursor, screen.saved_cursor, screen.attributes = copy(source.cursor), copy(source.saved_cursor), copy(source.attributes) or Attributes.default()
    for _, field in ipairs(screen_fields) do screen[field] = source[field] end
  end
  state.active_screen = snapshot.on_alternate and state.alternate or state.primary
  state.cursor = state.active_screen.cursor
  local grapheme = snapshot.grapheme
  if grapheme then
    local context = state.grapheme_context_storage
    context.screen, context.row, context.column, context.last_gcb = state[grapheme.screen or "none"], grapheme.row, grapheme.column, grapheme.last_gcb
    context.codepoints = grapheme.joined and context.screen.rows[context.row].cells[context.column].codepoints or {}
    state.grapheme_context = context
  end
  if snapshot.widgets then Widgets.restore(state, snapshot.widgets) end
  state.apply_apc = replay_image
  state:mark_all_dirty()
  return state
end

return Snapshot
