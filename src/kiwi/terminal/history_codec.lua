-- Compact storage for history rows. A chunk holds up to rows_per_chunk rows:
-- an index entry per row, the distinct styles they use, and one byte record
-- per row. Sealed chunks are immutable malloc blocks shared by reference, so
-- a configuration transaction can fork a long history without copying it.
--
-- A row record is [metadata][style runs][text]. Text is a token stream:
--   0x20..0x7e        printed ASCII, one column
--   0xc2..0xf4 ...    one printed codepoint as UTF-8, one column
--   0x00 n            n erased cells
--   0x01 utf8         one printed codepoint, two columns
--   0x02 w n bytes    a cluster of w columns whose codepoints are its UTF-8
--   0x03 ...          any other cell, with every field spelled out
-- A two-column token also stands for the continuation cell after it. Default
-- erased cells at the end of a row are not stored; readers pad them back.
local bit = require("bit")
local ffi = require("ffi")
local Cell = require("kiwi.terminal.cell")
local ClusterPool = require("kiwi.terminal.cluster_pool")
local new_table = require("table.new")

ffi.cdef[[
typedef struct { uint32_t offset, line_id; uint16_t columns, flags; } kiwi_history_row;
typedef struct {
  int32_t fg, bg, underline_color; uint32_t hyperlink;
  uint16_t fg_slot, bg_slot, underline_slot, flags;
  uint8_t underline_style, present;
} kiwi_history_style;
void *malloc(size_t);
void free(void *);
]]

local Codec = { rows_per_chunk = 256, chunk_bytes = 64 * 1024 }
local wrapped_flag, truncated_flag, regions_flag, kitty_flag, revision_flag, ascii_flag, irregular_flag = 1, 2, 4, 8, 16, 32, 64
Codec.flags = { wrapped = wrapped_flag, truncated = truncated_flag, regions = regions_flag,
  kitty = kitty_flag, revision = revision_flag, ascii = ascii_flag, irregular = irregular_flag }
local row_size, style_size = ffi.sizeof("kiwi_history_row"), ffi.sizeof("kiwi_history_style")
local band, bor, bxor, rol, rshift = bit.band, bit.bor, bit.bxor, bit.rol, bit.rshift
local bytes_pointer, row_pointer, style_pointer = ffi.typeof("uint8_t *"), ffi.typeof("kiwi_history_row *"), ffi.typeof("kiwi_history_style *")
local byte_array, style_array, hash_array = ffi.typeof("uint8_t[?]"), ffi.typeof("kiwi_history_style[?]"), ffi.typeof("int32_t[?]")
local row_array = ffi.typeof("kiwi_history_row[?]")
local maximum = 0xffffffff
local no_color = 0x100000000 -- packed colours are signed 32-bit integers
local ascii_codepoints, ascii_glyphs = ClusterPool.ascii, {}
for codepoint = 0x20, 0x7e do ascii_glyphs[codepoint] = string.char(codepoint) end
local clusters = ClusterPool.shared

local function integer(value, limit)
  return type(value) == "number" and value >= 0 and value <= limit and value % 1 == 0
end

local function color(value)
  return type(value) == "number" and value >= -0x80000000 and value <= 0x7fffffff and value % 1 == 0
end

local function put_varint(buffer, at, value)
  while value >= 128 do
    buffer[at], value, at = value % 128 + 128, math.floor(value / 128), at + 1
  end
  buffer[at] = value
  return at + 1
end

local function get_varint(buffer, at)
  local value = buffer[at]
  if value < 128 then return value, at + 1 end
  local scale = 128
  value = value - 128
  repeat
    at = at + 1
    local byte = buffer[at]
    value, scale = value + band(byte, 127) * scale, scale * 128
  until byte < 128
  return value, at + 1
end
Codec.put_varint, Codec.get_varint = put_varint, get_varint

local function sequence_bytes(lead) return lead < 0x80 and 1 or lead < 0xe0 and 2 or lead < 0xf0 and 3 or 4 end
Codec.sequence_bytes = sequence_bytes

-- Exactly the arrays whose UTF-8 is the glyph; anything else is stored in full.
local function canonical(glyph, codepoints)
  if clusters.entries[glyph] == codepoints then return true end
  local at = 1
  for index = 1, #codepoints do
    local value = codepoints[index]
    if not integer(value, 0x10ffff) then return false end
    local a, b, c, d = glyph:byte(at, at + 3)
    if value < 0x80 then
      if a ~= value then return false end
      at = at + 1
    elseif value < 0x800 then
      if a ~= 0xc0 + rshift(value, 6) or b ~= 0x80 + band(value, 63) then return false end
      at = at + 2
    elseif value < 0x10000 then
      if a ~= 0xe0 + rshift(value, 12) or b ~= 0x80 + band(rshift(value, 6), 63) or c ~= 0x80 + band(value, 63) then return false end
      at = at + 3
    else
      if a ~= 0xf0 + rshift(value, 18) or b ~= 0x80 + band(rshift(value, 12), 63)
        or c ~= 0x80 + band(rshift(value, 6), 63) or d ~= 0x80 + band(value, 63) then return false end
      at = at + 4
    end
  end
  return at == #glyph + 1
end

local function same_codepoints(left, right)
  if left == right then return true end
  if left == nil or right == nil or #left ~= #right then return false end
  for index = 1, #left do if left[index] ~= right[index] then return false end end
  return true
end
Codec.same_codepoints = same_codepoints

local function same_style(left, right)
  return left.fg == right.fg and left.bg == right.bg and left.fg_slot == right.fg_slot and left.bg_slot == right.bg_slot
    and left.flags == right.flags and left.underline_style == right.underline_style
    and left.underline_color == right.underline_color and left.underline_slot == right.underline_slot
    and left.hyperlink_id == right.hyperlink_id
end

function Codec.same_cell(left, right)
  return left.glyph == right.glyph and left.width == right.width and left.continuation == right.continuation
    and left.anchor_column == right.anchor_column and left.display_text == right.display_text
    and same_style(left, right)
    and (left.continuation or same_codepoints(left.codepoints, right.codepoints))
end

-- The mutable chunk that new rows are written to. It has the same readable
-- fields as a sealed chunk.
local Builder = {}
Builder.__index = Builder
Codec.Builder = Builder

function Builder.new()
  local self = setmetatable({ index = row_array(Codec.rows_per_chunk), styles = style_array(16), style_capacity = 16,
    body = byte_array(4096), body_capacity = 4096, text = byte_array(1024), text_capacity = 1024,
    runs = byte_array(1024), runs_capacity = 1024, hash = hash_array(64), hash_size = 64, epoch = 0 }, Builder)
  self:reset()
  return self
end

function Builder:reset()
  self.rows, self.used, self.style_count, self.plain = 0, 0, 0, {}
  self.epoch = self.epoch + 1
  self.wrapped, self.regions, self.kitty, self.irregular, self.columns = false, false, false, false, 0
  ffi.fill(self.hash, self.hash_size * 4, 0xff)
end

function Builder:size() return self.used + self.rows * row_size + self.style_count * style_size end
function Builder:full() return self.rows == Codec.rows_per_chunk or self:size() >= Codec.chunk_bytes end

local function grown(capacity, needed)
  while capacity < needed do capacity = capacity * 2 end
  return capacity
end

function Builder:reserve_text(used, needed)
  if used + needed > self.text_capacity then
    self.text_capacity = grown(self.text_capacity, used + needed)
    local text = byte_array(self.text_capacity)
    ffi.copy(text, self.text, used)
    self.text = text
  end
  return self.text
end

function Builder:reserve_runs(used, needed)
  if used + needed > self.runs_capacity then
    self.runs_capacity = grown(self.runs_capacity, used + needed)
    local runs = byte_array(self.runs_capacity)
    ffi.copy(runs, self.runs, used)
    self.runs = runs
  end
  return self.runs
end

function Builder:reserve_body(needed)
  if self.used + needed > self.body_capacity then
    self.body_capacity = grown(self.body_capacity, self.used + needed)
    local body = byte_array(self.body_capacity)
    ffi.copy(body, self.body, self.used)
    self.body = body
  end
  return self.body
end

-- Absent fields hash and compare as -1, or no_color for the underline.
local function style_hash(fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink)
  local value = bxor(fg, rol(bg, 9), rol(fg_slot, 17), rol(bg_slot, 23), rol(flags, 5),
    rol(underline_style, 13), rol(underline_color, 3), rol(underline_slot, 27), rol(hyperlink, 19))
  value = bxor(value, rshift(value, 15), rshift(value, 7))
  return value
end

local function read_style(style)
  local present = style.present
  return style.fg, style.bg, band(present, 1) ~= 0 and style.fg_slot or -1, band(present, 2) ~= 0 and style.bg_slot or -1,
    style.flags, band(present, 4) ~= 0 and style.underline_style or -1, band(present, 8) ~= 0 and style.underline_color or no_color,
    band(present, 16) ~= 0 and style.underline_slot or -1, band(present, 32) ~= 0 and style.hyperlink or -1
end

local function hash_insert(self, style, fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink)
  local mask = self.hash_size - 1
  local slot = band(style_hash(fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink), mask)
  while self.hash[slot] >= 0 do slot = band(slot + 1, mask) end
  self.hash[slot] = style
end

local function rehash(self)
  ffi.fill(self.hash, self.hash_size * 4, 0xff)
  for style = 0, self.style_count - 1 do hash_insert(self, style, read_style(self.styles[style])) end
end

local function fill_style(style, fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink)
  ffi.fill(style, style_size)
  style.fg, style.bg, style.flags = fg, bg, flags
  local present = 0
  if fg_slot >= 0 then style.fg_slot, present = fg_slot, 1 end
  if bg_slot >= 0 then style.bg_slot, present = bg_slot, present + 2 end
  if underline_style >= 0 then style.underline_style, present = underline_style, present + 4 end
  if underline_color ~= no_color then style.underline_color, present = underline_color, present + 8 end
  if underline_slot >= 0 then style.underline_slot, present = underline_slot, present + 16 end
  if hyperlink >= 0 then style.hyperlink, present = hyperlink, present + 32 end
  style.present = present
end

function Codec.store_style(style, cell)
  fill_style(style, cell.fg, cell.bg, cell.fg_slot or -1, cell.bg_slot or -1, cell.flags, cell.underline_style or -1,
    cell.underline_color or no_color, cell.underline_slot or -1, cell.hyperlink_id or -1)
end

function Builder:reserve_styles(needed)
  if needed <= self.style_capacity then return self.styles end
  self.style_capacity = grown(self.style_capacity, needed)
  local styles = style_array(self.style_capacity)
  ffi.copy(styles, self.styles, self.style_count * style_size)
  self.styles = styles
  return styles
end

-- Styles that native code added at the end. Equal ones may come twice, which only costs their bytes.
function Builder:adopt_styles(count)
  local first = self.style_count
  self.style_count = count
  for index = first, count - 1 do
    local style = self.styles[index]
    self.plain[index] = style.present == 3 and style.flags == 0 and style.fg_slot == 0 and style.bg_slot == 0
      and style.fg == self.default_fg and style.bg == self.default_bg
  end
  if count * 2 > self.hash_size then
    self.hash_size = grown(self.hash_size, count * 2)
    self.hash = hash_array(self.hash_size)
    rehash(self)
  else for index = first, count - 1 do hash_insert(self, index, read_style(self.styles[index])) end end
end

local function add_style(self, fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink)
  if not (color(fg) and color(bg) and integer(flags, 0xffff)
    and (fg_slot == -1 or integer(fg_slot, 0xffff)) and (bg_slot == -1 or integer(bg_slot, 0xffff))
    and (underline_style == -1 or integer(underline_style, 0xff)) and (underline_color == no_color or color(underline_color))
    and (underline_slot == -1 or integer(underline_slot, 0xffff)) and (hyperlink == -1 or integer(hyperlink, maximum))) then return nil end
  local index = self.style_count
  local style = self:reserve_styles(index + 1)[index]
  fill_style(style, fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink)
  self.style_count = index + 1
  -- The style of a default erased cell, which row ends may drop.
  self.plain[index] = style.present == 3 and flags == 0 and fg_slot == 0 and bg_slot == 0
    and fg == self.default_fg and bg == self.default_bg
  if self.style_count * 2 > self.hash_size then
    self.hash_size = self.hash_size * 2
    self.hash = hash_array(self.hash_size)
    rehash(self)
  else hash_insert(self, index, fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink) end
  return index
end

function Builder:intern(fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink)
  if type(fg) ~= "number" or type(bg) ~= "number" or type(flags) ~= "number" then return nil end
  local hash, mask, styles = self.hash, self.hash_size - 1, self.styles
  local slot = band(style_hash(fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink), mask)
  while true do
    local index = hash[slot]
    if index < 0 then break end
    local a, b, c, d, e, f, g, h, i = read_style(styles[index])
    if a == fg and b == bg and c == fg_slot and d == bg_slot and e == flags and f == underline_style
      and g == underline_color and h == underline_slot and i == hyperlink then return index end
    slot = band(slot + 1, mask)
  end
  return add_style(self, fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink)
end

-- Colours follow their palette slots once the palette has moved on.
local function resolved(colors, fg, bg, fg_slot, bg_slot, underline_color, underline_slot)
  if fg_slot == 0 then fg = colors.foreground elseif fg_slot > 0 then fg = colors:indexed(fg_slot - 1) end
  if bg_slot == 0 then bg = colors.background elseif bg_slot > 0 then bg = colors:indexed(bg_slot - 1) end
  if underline_slot > 0 then underline_color = colors:indexed(underline_slot - 1) end
  return fg, bg, underline_color
end

function Builder:set_palette(generation, default_fg, default_bg, colors)
  if self.generation == generation and self.default_fg == default_fg and self.default_bg == default_bg then return end
  local stale = self.generation ~= generation and colors
  self.generation, self.default_fg, self.default_bg = generation, default_fg, default_bg
  for index = 0, self.style_count - 1 do
    local style = self.styles[index]
    local fg, bg, fg_slot, bg_slot, flags, _, underline_color, underline_slot = read_style(style)
    if stale then
      fg, bg, underline_color = resolved(colors, fg, bg, fg_slot, bg_slot, underline_color, underline_slot)
      style.fg, style.bg = fg, bg
      if underline_color ~= no_color then style.underline_color, style.present = underline_color, bor(style.present, 8) end
    end
    self.plain[index] = style.present == 3 and flags == 0 and fg_slot == 0 and bg_slot == 0 and fg == default_fg and bg == default_bg
  end
  if stale and self.style_count > 0 then rehash(self) end
end

function Builder:intern_cell(cell)
  return self:intern(cell.fg, cell.bg, cell.fg_slot or -1, cell.bg_slot or -1, cell.flags, cell.underline_style or -1,
    cell.underline_color or no_color, cell.underline_slot or -1, cell.hyperlink_id or -1)
end

function Builder:intern_from(chunk, index, colors)
  local fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink = read_style(chunk.styles[index])
  if colors and chunk.generation ~= self.generation then
    fg, bg, underline_color = resolved(colors, fg, bg, fg_slot, bg_slot, underline_color, underline_slot)
  end
  return self:intern(fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink)
end

local function valid_ids(ids)
  for index = 1, #ids do if not integer(ids[index], maximum) then return false end end
  return true
end

local function put_ids(buffer, at, ids)
  at = put_varint(buffer, at, #ids)
  for index = 1, #ids do at = put_varint(buffer, at, ids[index]) end
  return at
end

-- Append a row whose text and runs are already in the scratch buffers.
function Builder:finish_row(line_id, columns, flags, regions, kitty, revision, run_count, runs_used, text_used)
  if regions and #regions == 0 then regions = nil end
  if kitty and #kitty == 0 then kitty = nil end
  local body = self:reserve_body(32 + 5 * ((regions and #regions or 0) + (kitty and #kitty or 0)) + runs_used + text_used)
  local at = self.used
  local entry = self.index[self.rows]
  if regions then at, flags, self.regions = put_ids(body, at, regions), bor(flags, regions_flag), true end
  if kitty then at, flags, self.kitty = put_ids(body, at, kitty), bor(flags, kitty_flag), true end
  if revision then at, flags = put_varint(body, at, revision), bor(flags, revision_flag) end
  at = put_varint(body, at, run_count)
  ffi.copy(body + at, self.runs, runs_used)
  ffi.copy(body + at + runs_used, self.text, text_used)
  entry.offset, entry.line_id, entry.columns, entry.flags = self.used, line_id, columns, flags
  self.used, self.rows = at + runs_used + text_used, self.rows + 1
  if columns > self.columns then self.columns = columns end
  if band(flags, wrapped_flag) ~= 0 then self.wrapped = true end
  if band(flags, irregular_flag) ~= 0 then self.irregular = true end
end

local function put_bytes(buffer, at, value)
  ffi.copy(buffer + at, value, #value)
  return at + #value
end

-- Cells outside the two hot paths of encode. Returns the text length, the
-- number of cells consumed and whether reflow must treat the row cell by cell.
local function encode_cluster(self, cells, column, cell, at)
  local glyph, codepoints, width = cell.glyph, cell.codepoints, cell.width
  local display, anchor, continuation = cell.display_text, cell.anchor_column, cell.continuation
  if type(glyph) ~= "string" or not integer(width, 0xff) then return nil end
  local consumed, irregular = 1, continuation ~= nil or anchor ~= nil or (width ~= 1 and width ~= 2)
  if width == 2 and not irregular then
    local following = cells[column + 1]
    if following and following.continuation == true and following.glyph == "" and following.width == 0
      and following.anchor_column == column and same_style(cell, following)
      and (following.display_text == nil or following.display_text == display)
      and (following.codepoints == nil or same_codepoints(following.codepoints, codepoints)) then consumed = 2
    else irregular = true end
  end
  if codepoints and not irregular and display == nil and #codepoints > 0 and #glyph < 0x4000 and canonical(glyph, codepoints) then
    local text = self:reserve_text(at, #glyph + 8)
    local lead = codepoints[1]
    if #codepoints == 1 and (lead >= 0x80 or width == 1 and lead >= 0x20 and lead < 0x7f) then
      if width == 2 then text[at], at = 1, at + 1 end
    else
      text[at], text[at + 1] = 2, width
      at = put_varint(text, at + 2, #glyph)
    end
    return put_bytes(text, at, glyph), consumed, false
  end
  if display ~= nil and type(display) ~= "string" or anchor ~= nil and not integer(anchor, 0xffff)
    or continuation ~= nil and type(continuation) ~= "boolean" or codepoints and not valid_ids(codepoints) then return nil end
  local text = self:reserve_text(at, #glyph + (display and #display or 0) + (codepoints and #codepoints * 5 or 0) + 40)
  text[at], text[at + 1] = 3, width
  text[at + 2] = (codepoints and 1 or 0) + (display and 2 or 0) + (anchor and 4 or 0)
    + (continuation == true and 8 or continuation == false and 16 or 0) + (consumed == 2 and 32 or 0)
  at = put_bytes(text, put_varint(text, at + 3, #glyph), glyph)
  if codepoints then at = put_ids(text, at, codepoints) end
  if display then at = put_bytes(text, put_varint(text, at, #display), display) end
  if anchor then at = put_varint(text, at, anchor) end
  return at, consumed, irregular
end

-- Append a row object, reading its cells without keeping any of them.
-- Returns the number of cells before the default blanks that end the row, or
-- nil for a row this format cannot represent.
function Builder:encode(row, count)
  local cells, line_id = row.cells, row.line_id
  local regions, kitty, revision = row.command_region_ids, row.kitty_placement_ids, row.text_revision
  if count > 0xffff or not integer(line_id, maximum) or regions and not valid_ids(regions) or kitty and not valid_ids(kitty)
    or revision and not integer(revision, 2 ^ 52) then return nil end
  local default_fg, default_bg = self.default_fg, self.default_bg
  local last = count - 1
  if default_fg then
    while last >= 0 do
      local cell = cells[last]
      if cell == nil then return nil end
      if cell.glyph ~= " " or cell.codepoints ~= nil or cell.flags ~= 0 or cell.width ~= 1
        or cell.fg_slot ~= 0 or cell.bg_slot ~= 0 or cell.fg ~= default_fg or cell.bg ~= default_bg
        or cell.underline_style ~= nil or cell.underline_color ~= nil or cell.underline_slot ~= nil
        or cell.hyperlink_id ~= nil or cell.display_text ~= nil or cell.continuation ~= nil or cell.anchor_column ~= nil then break end
      last = last - 1
    end
  end
  local text, runs = self:reserve_text(0, count * 2 + 16), self:reserve_runs(0, count * 8 + 16)
  local at, run_at, run_count, style, run, blanks = 0, 0, 0, -1, 0, 0
  local fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink
  local ascii, irregular, column = true, false, 0
  while column <= last do
    local cell = cells[column]
    if cell == nil then return nil end
    if style < 0 or cell.fg ~= fg or cell.bg ~= bg or cell.flags ~= flags or cell.fg_slot ~= fg_slot or cell.bg_slot ~= bg_slot
      or cell.underline_style ~= underline_style or cell.underline_color ~= underline_color
      or cell.underline_slot ~= underline_slot or cell.hyperlink_id ~= hyperlink then
      if run > 0 then
        run_at, run_count, run = put_varint(runs, put_varint(runs, run_at, style), run), run_count + 1, 0
      end
      fg, bg, fg_slot, bg_slot, flags = cell.fg, cell.bg, cell.fg_slot, cell.bg_slot, cell.flags
      underline_style, underline_color = cell.underline_style, cell.underline_color
      underline_slot, hyperlink = cell.underline_slot, cell.hyperlink_id
      style = self:intern(fg, bg, fg_slot or -1, bg_slot or -1, flags, underline_style or -1, underline_color or no_color,
        underline_slot or -1, hyperlink or -1)
      if not style then return nil end
    end
    local codepoints, consumed = cell.codepoints, 1
    local plain = cell.width == 1 and cell.display_text == nil and cell.continuation == nil and cell.anchor_column == nil
    if plain and codepoints == nil and cell.glyph == " " then
      blanks, ascii = blanks + 1, false
    else
      if blanks > 0 then
        text[at] = 0
        at, blanks = put_varint(text, at + 1, blanks), 0
      end
      local codepoint = codepoints and codepoints[1]
      if plain and codepoints and codepoints == ascii_codepoints[codepoint] and cell.glyph == ascii_glyphs[codepoint] then
        text[at], at = codepoint, at + 1
      else
        local odd
        at, consumed, odd = encode_cluster(self, cells, column, cell, at)
        if not at then return nil end
        ascii, irregular = false, irregular or odd
        text = self:reserve_text(at, (count - column) * 2 + 16)
      end
    end
    column, run = column + consumed, run + consumed
  end
  if blanks > 0 then
    text[at] = 0
    at = put_varint(text, at + 1, blanks)
  end
  if run > 0 then run_at, run_count = put_varint(runs, put_varint(runs, run_at, style), run), run_count + 1 end
  self:finish_row(line_id, last + 1, (row.wrapped and wrapped_flag or 0) + (row.command_regions_truncated and truncated_flag or 0)
    + (ascii and ascii_flag or 0) + (irregular and irregular_flag or 0), regions, kitty, revision, run_count, run_at, at)
  return last + 1
end

-- Append a stored row whose style runs are already in the scratch buffer.
function Builder:copy_row(entry, metadata, metadata_bytes, run_count, runs_used, text, text_bytes)
  local body = self:reserve_body(metadata_bytes + runs_used + text_bytes + 8)
  local target, at, flags = self.index[self.rows], self.used, entry.flags
  ffi.copy(body + at, metadata, metadata_bytes)
  at = put_varint(body, at + metadata_bytes, run_count)
  ffi.copy(body + at, self.runs, runs_used)
  ffi.copy(body + at + runs_used, text, text_bytes)
  target.offset, target.line_id, target.columns, target.flags = self.used, entry.line_id, entry.columns, flags
  self.used, self.rows = at + runs_used + text_bytes, self.rows + 1
  if entry.columns > self.columns then self.columns = entry.columns end
  if band(flags, wrapped_flag) ~= 0 then self.wrapped = true end
  if band(flags, regions_flag) ~= 0 then self.regions = true end
  if band(flags, kitty_flag) ~= 0 then self.kitty = true end
end

-- Drop rows from the end, for screen rows that leave a reflowed document.
function Builder:truncate(rows)
  if rows >= self.rows then return end
  self.used, self.rows = tonumber(self.index[rows].offset), rows
end

function Codec.seal(builder)
  local rows, styles = builder.rows * row_size, builder.style_count * style_size
  local bytes = rows + styles + builder.used
  local block = ffi.C.malloc(math.max(1, bytes))
  assert(block ~= nil, "history allocation failed")
  block = ffi.gc(ffi.cast(bytes_pointer, block), ffi.C.free)
  ffi.copy(block, builder.index, rows)
  ffi.copy(block + rows, builder.styles, styles)
  ffi.copy(block + rows + styles, builder.body, builder.used)
  return { block = block, index = ffi.cast(row_pointer, block), styles = ffi.cast(style_pointer, block + rows),
    body = block + rows + styles, rows = builder.rows, used = builder.used, bytes = bytes, references = 1,
    generation = builder.generation, columns = builder.columns, wrapped = builder.wrapped, regions = builder.regions,
    kitty = builder.kitty, irregular = builder.irregular }
end

function Codec.retain(chunk)
  chunk.references = chunk.references + 1
  return chunk
end

function Codec.release(chunk)
  chunk.references = chunk.references - 1
  if chunk.references > 0 or not chunk.block then return end
  ffi.C.free(ffi.gc(chunk.block, nil))
  chunk.block, chunk.index, chunk.styles, chunk.body = nil, nil, nil, nil
end

local function get_ids(body, at)
  local count, ids
  count, at = get_varint(body, at)
  ids = {}
  for index = 1, count do ids[index], at = get_varint(body, at) end
  return ids, at
end
Codec.get_ids = get_ids

local function skip_ids(body, at)
  local count
  count, at = get_varint(body, at)
  for _ = 1, count do
    while body[at] >= 128 do at = at + 1 end
    at = at + 1
  end
  return at
end

-- How many of these rows each command region holds.
function Codec.count_regions(chunk, from, count)
  local counts, body = {}, chunk.body
  for index = from, from + count - 1 do
    local entry = chunk.index[index]
    if band(entry.flags, regions_flag) ~= 0 then
      local ids, at = get_varint(body, entry.offset)
      for _ = 1, ids do
        local id
        id, at = get_varint(body, at)
        counts[id] = (counts[id] or 0) + 1
      end
    end
  end
  return counts
end

-- The bounds of a row's record and the start of its style runs.
function Codec.record(chunk, index)
  local entry = chunk.index[index]
  local start, body, flags = entry.offset, chunk.body, entry.flags
  local finish = index + 1 < chunk.rows and chunk.index[index + 1].offset or chunk.used
  local at = start
  if band(flags, regions_flag) ~= 0 then at = skip_ids(body, at) end
  if band(flags, kitty_flag) ~= 0 then at = skip_ids(body, at) end
  if band(flags, revision_flag) ~= 0 then
    while body[at] >= 128 do at = at + 1 end
    at = at + 1
  end
  return start, at, finish
end

function Codec.metadata(chunk, index)
  local entry = chunk.index[index]
  local flags, at, body = entry.flags, entry.offset, chunk.body
  local row = { line_id = entry.line_id, wrapped = band(flags, wrapped_flag) ~= 0, command_regions_truncated = band(flags, truncated_flag) ~= 0 }
  if band(flags, regions_flag) ~= 0 then row.command_region_ids, at = get_ids(body, at) end
  if band(flags, kitty_flag) ~= 0 then row.kitty_placement_ids, at = get_ids(body, at) end
  if band(flags, revision_flag) ~= 0 then row.text_revision, at = get_varint(body, at) end
  return row, at
end

-- Bytes and columns of the token at `at`. Erased cells report their count.
function Codec.token(text, at)
  local lead = text[at]
  if lead >= 0x20 then return sequence_bytes(lead), 1 end
  if lead == 0 then
    local count, finish = get_varint(text, at + 1)
    return finish - at, count
  end
  if lead == 1 then return 1 + sequence_bytes(text[at + 1]), 2 end
  local width = text[at + 1]
  if lead == 2 then
    local count, finish = get_varint(text, at + 2)
    return finish + count - at, width
  end
  local bits, count = text[at + 2], nil
  local finish = at + 3
  count, finish = get_varint(text, finish)
  finish = finish + count
  if band(bits, 1) ~= 0 then finish = skip_ids(text, finish) end
  if band(bits, 2) ~= 0 then
    count, finish = get_varint(text, finish)
    finish = finish + count
  end
  if band(bits, 4) ~= 0 then count, finish = get_varint(text, finish) end
  return finish - at, width
end

Codec.pack = Cell.pack

function Codec.copy_row(row)
  local copy = {}
  for key, value in pairs(row) do copy[key] = value end
  for _, key in ipairs({ "command_region_ids", "kitty_placement_ids" }) do
    if row[key] then copy[key] = { unpack(row[key]) } end
  end
  if row.cells then
    copy.cells = {}
    for column, cell in pairs(row.cells) do copy.cells[column] = Cell.pack(cell) end
  end
  return copy
end

local function optional(value) if value >= 0 then return value end end

-- Decoded styles are shared by rows, and own the cells that peek hands out.
local Styles = {}
Styles.__index = Styles
Codec.Styles = Styles
Styles.maximum = 1024

function Styles.new() return setmetatable({ entries = {}, count = 0 }, Styles) end

function Styles:decode(chunk, index, generation, colors)
  if self.chunk ~= chunk or self.epoch ~= chunk.epoch then self.chunk, self.epoch, self.map = chunk, chunk.epoch, {} end
  local style = self.map[index]
  if style then return style end
  local stale = colors ~= nil and chunk.generation ~= generation
  local key = ffi.string(chunk.styles + index, style_size) .. (stale and "s" or "")
  style = self.entries[key]
  if not style then
    if self.count >= Styles.maximum then self.entries, self.count = {}, 0 end
    local fg, bg, fg_slot, bg_slot, flags, underline_style, underline_color, underline_slot, hyperlink = read_style(chunk.styles[index])
    if stale then fg, bg, underline_color = resolved(colors, fg, bg, fg_slot, bg_slot, underline_color, underline_slot) end
    style = { fg = fg, bg = bg, fg_slot = optional(fg_slot), bg_slot = optional(bg_slot), flags = flags,
      underline_style = optional(underline_style), underline_color = underline_color ~= no_color and underline_color or nil,
      underline_slot = optional(underline_slot), hyperlink_id = optional(hyperlink), narrow = {}, wide = {}, continuations = {} }
    self.entries[key], self.count = style, self.count + 1
  end
  self.map[index] = style
  return style
end

-- The 0x03 token. Its cells are never shared.
local function decode_full(body, at, row_cells, column, style)
  local width, bits = body[at + 1], body[at + 2]
  local length, codepoints, display, anchor
  length, at = get_varint(body, at + 3)
  local glyph = ffi.string(body + at, length)
  at = at + length
  if band(bits, 1) ~= 0 then codepoints, at = get_ids(body, at) end
  if band(bits, 2) ~= 0 then
    length, at = get_varint(body, at)
    display, at = ffi.string(body + at, length), at + length
  end
  if band(bits, 4) ~= 0 then anchor, at = get_varint(body, at) end
  local continuation
  if band(bits, 8) ~= 0 then continuation = true elseif band(bits, 16) ~= 0 then continuation = false end
  row_cells[column] = Cell.compact(style, glyph, codepoints, width, continuation, anchor, display)
  if band(bits, 32) ~= 0 then
    row_cells[column + 1] = Cell.compact(style, "", nil, 0, true, column)
    return at, 2
  end
  return at, 1
end

-- Rebuild a row object of at least `columns` cells. Without `private`, equal
-- cells are one shared table that callers must not change.
function Codec.decode(chunk, index, columns, styles, generation, colors, blank, private)
  local row, at = Codec.metadata(chunk, index)
  local entry, body = chunk.index[index], chunk.body
  local stored = entry.columns
  local cells = new_table(math.max(columns, stored), 0)
  local run_count, run_at
  run_count, run_at = get_varint(body, at)
  at = run_at
  for _ = 1, run_count * 2 do
    while body[at] >= 128 do at = at + 1 end
    at = at + 1
  end
  local column, left, style = 0, 0, nil
  while column < stored do
    if left == 0 then
      local id
      id, run_at = get_varint(body, run_at)
      left, run_at = get_varint(body, run_at)
      style = styles:decode(chunk, id, generation, colors)
    end
    local lead, taken = body[at], 1
    if lead >= 0x20 and lead < 0x7f then
      local cell = not private and style.narrow[lead]
      if not cell then
        cell = Cell.compact(style, ascii_glyphs[lead], ascii_codepoints[lead], 1)
        if not private then style.narrow[lead] = cell end
      end
      cells[column], at = cell, at + 1
    elseif lead == 0 then
      local count
      count, at = get_varint(body, at + 1)
      taken = 0
      while count > 0 do
        if left == 0 then
          local id
          id, run_at = get_varint(body, run_at)
          left, run_at = get_varint(body, run_at)
          style = styles:decode(chunk, id, generation, colors)
        end
        local cell = not private and style.blank
        if not cell then
          cell = Cell.compact(style, " ", nil, 1)
          if not private then style.blank = cell end
        end
        cells[column] = cell
        column, left, count = column + 1, left - 1, count - 1
      end
    elseif lead == 3 then
      at, taken = decode_full(body, at, cells, column, style)
    else
      local width, length = 1, nil
      if lead == 1 then width, at, length = 2, at + 1, sequence_bytes(body[at + 1])
      elseif lead == 2 then
        width = body[at + 1]
        length, at = get_varint(body, at + 2)
      else length = sequence_bytes(lead) end
      local glyph = ffi.string(body + at, length)
      at = at + length
      local known = width == 2 and style.wide or style.narrow
      local cell = not private and known[glyph]
      if not cell then
        cell = Cell.compact(style, glyph, clusters:decode(glyph), width)
        if not private then known[glyph] = cell end
      end
      cells[column] = cell
      if width == 2 then
        taken = 2
        local continuation = not private and style.continuations[column]
        if not continuation then
          continuation = Cell.compact(style, "", nil, 0, true, column)
          if not private then style.continuations[column] = continuation end
        end
        cells[column + 1] = continuation
      end
    end
    column, left = column + taken, left - taken
  end
  -- Not a numeric for: compiled by LuaJIT 2.1.1795877850 on arm64, one here
  -- was seen to repeat its first iteration for ever after leaving a trace.
  local padding = stored
  while padding < columns do
    cells[padding] = private and Cell.pack(blank) or blank
    padding = padding + 1
  end
  row.cells, row.palette_generation = cells, generation
  return row
end

return Codec
