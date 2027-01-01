-- The fast lane for a program printing faster than anyone reads. native/flood.c
-- writes the rows that would only scroll past straight into history and the last
-- screenful onto a sheet, which `show` puts on the screen. The row the cursor ends
-- on, and anything it does not understand, goes through State as usual. The lane
-- starts only where a row begins on an empty line at the bottom of what scrolls,
-- and this file answers what styles, widths and joined characters mean.
local ffi = require("ffi")
local Attributes = require("kiwi.terminal.attributes")
local Class = require("kiwi.terminal.character_class")
local ClusterPool = require("kiwi.terminal.cluster_pool")
local Codec = require("kiwi.terminal.history_codec")
local Utf8 = require("kiwi.terminal.utf8")

ffi.cdef[[
typedef struct {
  const uint8_t *bytes;
  uint32_t length, at;
  int32_t columns, rows, style;
  const uint8_t *tabs;
  uint8_t *widths;
  uint32_t region;
  void *index;
  uint8_t *body;
  void *styles;
  uint32_t style_count;
  uint32_t used, chunk_rows, rows_per_chunk, chunk_bytes;
  uint32_t finish;
  uint32_t line_id;
  uint32_t codepoint, sequence, sequence_length, attached, wrapped, widest;
  uint32_t starts, stop;
  uint32_t show, keep;
  int32_t keep_style, column;
  uint32_t last_at, last_size;
  uint32_t passed;
} KiwiFlood; /* the public part */
KiwiFlood *kiwi_flood_new(void);
void kiwi_flood_free(KiwiFlood *);
void kiwi_flood_forget_styles(KiwiFlood *);
int kiwi_flood_learn(KiwiFlood *, int32_t from, int32_t to);
int kiwi_flood_scan(KiwiFlood *);
int kiwi_flood_write(KiwiFlood *);
void kiwi_flood_new_chunk(KiwiFlood *);
kiwi_history_style *kiwi_flood_style(KiwiFlood *, int32_t style, int32_t alias);
void kiwi_flood_forget_spans(KiwiFlood *);
int kiwi_flood_learn_span(KiwiFlood *, uint32_t columns, uint32_t revision, uint32_t first, int solid, const uint8_t *tokens, uint32_t size);
void kiwi_flood_skip(KiwiFlood *);
]]

local Flood = { minimum = 512, least_rows = 2, maximum_styles = 4096, rest = 64, tries = 8 }
Flood.__index = Flood
local root = os.getenv("KIWI_ROOT") or "."
local loaded, native = pcall(ffi.load, os.getenv("KIWI_SURFACE_LIB") or root .. "/.build/native/libkiwi_surface.dylib")
loaded = loaded and pcall(function() return native.kiwi_flood_new end)
local DONE, FULL, STYLE, WIDTH, SPAN = 0, 1, 2, 3, 4
local sheet_rows, sheet_bytes, style_bytes = 64, 64 * 1024, ffi.sizeof("kiwi_history_style")
Flood.available = loaded
local widths = {} -- one table of character widths per policy, shared by every pane

function Flood.new(state)
  if not loaded or type(state.scrollback) ~= "table" then return nil end
  local lane = native.kiwi_flood_new()
  if lane == nil then return nil end
  return setmetatable({ state = state, lane = ffi.gc(lane, native.kiwi_flood_free), resting = 0, suited = 0, tried = 0, attributes = {}, ids = {}, cells = {}, looks = {}, count = 0 }, Flood)
end

local function describe(value)
  if type(value) ~= "table" then return tostring(value) end
  local parts = {}
  for key, item in pairs(value) do parts[#parts + 1] = tostring(key) .. "=" .. describe(item) end
  table.sort(parts)
  return "{" .. table.concat(parts, ",") .. "}"
end

function Flood:identify(attributes)
  local key = describe(attributes)
  local id = self.ids[key]
  if id or self.count >= Flood.maximum_styles - 1 then return id or -1 end
  id = self.count + 1 -- 0 is a cell nobody wrote
  self.count, self.ids[key], self.attributes[id] = id, id, Attributes.copy(attributes)
  local state = self.state
  local screen = state.active_screen
  local before = screen.attributes
  screen.attributes = self.attributes[id]
  local cell = state:cell_from_attributes(" ")
  screen.attributes = before
  local look = describe(cell)
  self.looks[look], self.cells[id] = self.looks[look] or id, cell
  Codec.store_style(native.kiwi_flood_style(self.lane, id, self.looks[look]), cell)
  return id
end

function Flood:forget()
  local blank = self.state.default_cell
  self.attributes, self.ids, self.count, self.builder = {}, {}, 0, nil
  self.cells, self.looks = { [0] = blank }, { [describe(blank)] = 0 }
  Codec.store_style(native.kiwi_flood_style(self.lane, 0, 0), blank)
  native.kiwi_flood_forget_styles(self.lane)
end

-- What joined characters come to, from writing them on a row of their own.
function Flood:learn_span(bytes)
  local state, lane, policy = self.state, self.lane, self.state.width_policy
  local text, scratch, builder = bytes:sub(lane.sequence + 1, lane.sequence + lane.sequence_length), self.scratch, self.span_builder
  if not scratch then
    scratch = require("kiwi.terminal.state").new(128, 2, { scrollback_limit = 0, ambiguous_width = policy.ambiguous_width, private_use_width = policy.private_use_width,
      max_cluster_codepoints = state.max_cluster_codepoints })
    builder = Codec.Builder.new()
    self.scratch, self.span_builder = scratch, builder
  end
  local screen, solid, first = scratch.active_screen, true, nil
  local row = screen.rows[0]
  screen:clear_row(0, function() return scratch.default_cell end)
  row.text_revision = nil
  scratch:set_cursor(0, 0)
  for glyph in text:gmatch("[%z\1-\127\192-\255][\128-\191]*") do
    scratch:write_codepoint(glyph)
    first = first or screen.cursor.column
    solid = solid and first == screen.cursor.column
  end
  local column = screen.cursor.column
  for index = 0, column - 1 do if row.cells[index].display_text then column = 0; break end end
  builder:reset()
  if column == 0 or not builder:encode(row, column) then return native.kiwi_flood_learn_span(lane, 0, 0, 0, 0, nil, 0) == 1 end
  local _, at, finish = Codec.record(builder, 0)
  local runs
  runs, at = Codec.get_varint(builder.body, at)
  for _ = 1, runs * 2 do _, at = Codec.get_varint(builder.body, at) end
  return native.kiwi_flood_learn_span(lane, column, row.text_revision, first, solid and 1 or 0, builder.body + at, finish - at) == 1
end

local sgr, learning
function Flood:learn(bytes)
  local state, lane = self.state, self.lane
  local screen = state.active_screen
  local before = screen.attributes
  -- One for every pane: compiled code keeps the function it calls, and so a closed pane's state.
  sgr = sgr or require("kiwi.terminal.parser").new(function(action) learning:apply(action) end)
  learning = state
  screen.attributes = Attributes.copy(self.attributes[lane.keep_style]) -- a sequence changes them in place
  sgr:feed(bytes:sub(lane.sequence + 1, lane.sequence + lane.sequence_length))
  learning = nil
  local after = screen.attributes
  screen.attributes = before
  return native.kiwi_flood_learn(lane, lane.keep_style, self:identify(after)) == 1
end

-- Write rows into a chunk of history. Returns whether it is full.
function Flood:fill(builder)
  local lane, columns = self.lane, self.state.columns
  if self.builder ~= builder or self.epoch ~= builder.epoch then
    self.builder, self.epoch = builder, builder.epoch
    native.kiwi_flood_new_chunk(lane)
  end
  lane.body = builder:reserve_body(Codec.chunk_bytes + columns * 64 + 256)
  lane.styles, lane.style_count = builder:reserve_styles(math.ceil(Codec.chunk_bytes / style_bytes) + columns + 8), builder.style_count
  lane.index, lane.used, lane.chunk_rows, lane.widest, lane.wrapped = builder.index, builder.used, builder.rows, builder.columns, builder.wrapped and 1 or 0
  lane.rows_per_chunk, lane.chunk_bytes, lane.finish = Codec.rows_per_chunk, Codec.chunk_bytes, lane.show
  local attached = lane.attached
  local answer = native.kiwi_flood_write(lane)
  builder.used, builder.rows, builder.columns, builder.wrapped = lane.used, lane.chunk_rows, lane.widest, lane.wrapped ~= 0
  if lane.attached > attached then builder.regions = true end
  builder:adopt_styles(lane.style_count)
  return answer == FULL
end

function Flood:skip() native.kiwi_flood_skip(self.lane) end

local band, get_varint, ascii_glyphs, ascii_codepoints, clusters = bit.band, Codec.get_varint, {}, ClusterPool.ascii, ClusterPool.shared
for codepoint = 0x20, 0x7e do ascii_glyphs[codepoint] = string.char(codepoint) end
local flags = Codec.flags

local function set_cell(cell, style, glyph, codepoints, width)
  cell.glyph, cell.fg, cell.bg, cell.fg_slot, cell.bg_slot = glyph, style.fg, style.bg, style.fg_slot, style.bg_slot
  cell.flags, cell.codepoints, cell.width = style.flags, codepoints, width
  -- avoid adding storage for absent optional fields
  local underline_style, underline_color, underline_slot = style.underline_style, style.underline_color, style.underline_slot
  if underline_style ~= nil then cell.underline_style = underline_style end
  if underline_color ~= nil then cell.underline_color = underline_color end
  if underline_slot ~= nil then cell.underline_slot = underline_slot end
end

-- Put one row of the sheet on a blank row of the screen.
local function show_row(row, entry, body, cells, region)
  local at, kind, target = entry.offset, entry.flags, row.cells
  if band(kind, flags.regions) ~= 0 then
    row.command_region_ids, at = { region }, at + 1
    while body[at] >= 128 do at = at + 1 end
    at = at + 1
  end
  if band(kind, flags.revision) ~= 0 then row.text_revision, at = get_varint(body, at) end
  if band(kind, flags.wrapped) ~= 0 then row.wrapped = true end
  local runs, run_at = get_varint(body, at)
  at = run_at
  for _ = 1, runs * 2 do
    while body[at] >= 128 do at = at + 1 end
    at = at + 1
  end
  local column, blanks = 0, 0
  for _ = 1, runs do
    local id, last
    id, run_at = get_varint(body, run_at)
    last, run_at = get_varint(body, run_at)
    last = column + last
    local style = cells[id]
    while column < last do
      local lead = blanks > 0 and 0 or body[at]
      if lead >= 0x20 and lead < 0x7f then
        set_cell(target[column], style, ascii_glyphs[lead], ascii_codepoints[lead], 1)
        column, at = column + 1, at + 1
      elseif lead == 0 then -- erased cells may go on in the next style
        if blanks == 0 then blanks, at = get_varint(body, at + 1) end
        local stop = math.min(last, column + blanks)
        blanks = blanks - stop + column
        if id == 0 then column = stop end -- as they are
        while column < stop do set_cell(target[column], style, " ", nil, 1); column = column + 1 end
      else
        local width, length = 1, nil
        if lead == 1 then width, at, length = 2, at + 1, Codec.sequence_bytes(body[at + 1])
        elseif lead == 2 then
          width = body[at + 1]
          length, at = get_varint(body, at + 2)
        else length = Codec.sequence_bytes(lead) end
        local glyph = ffi.string(body + at, length)
        set_cell(target[column], style, glyph, clusters:decode(glyph), width)
        if width == 2 then
          local following = target[column + 1]
          set_cell(following, style, "", nil, 0)
          following.continuation, following.anchor_column = true, column
        end
        column, at = column + width, at + length
      end
    end
  end
end

-- Put the last rows before the cursor's on the screen, from row `first` on. Their cells are blank.
function Flood:show(rows, first)
  local lane = self.lane
  if not self.sheet then self.sheet, self.sheet_index, self.sheet_size = ffi.new("uint8_t[?]", sheet_bytes), ffi.new("kiwi_history_row[?]", sheet_rows), sheet_bytes end
  local most = self.state.columns * 64 + 256 -- bytes in a row
  if self.sheet_size < most * 2 then self.sheet, self.sheet_size = ffi.new("uint8_t[?]", most * 2), most * 2 end
  lane.index, lane.body, lane.styles, lane.rows_per_chunk, lane.chunk_bytes, lane.finish = self.sheet_index, self.sheet, nil, sheet_rows, self.sheet_size - most, lane.keep
  local answer
  repeat
    lane.used, lane.chunk_rows = 0, 0
    answer = native.kiwi_flood_write(lane)
    for index = 0, lane.chunk_rows - 1 do show_row(rows[first + index], self.sheet_index[index], self.sheet, self.cells, lane.region) end
    first = first + lane.chunk_rows
  until answer ~= FULL
end

-- A resized or rebuilt row can hold coloured blanks without saying that it changed.
local function is_blank(row, blank, columns)
  local cells = row.cells
  for column = 0, columns - 1 do
    local cell = cells[column]
    if cell.glyph ~= " " or cell.codepoints ~= nil or cell.flags ~= 0 or cell.width ~= 1 or cell.fg ~= blank.fg or cell.bg ~= blank.bg
      or cell.fg_slot ~= 0 or cell.bg_slot ~= 0 or cell.underline_style ~= nil or cell.underline_color ~= nil or cell.underline_slot ~= nil
      or cell.hyperlink_id ~= nil or cell.continuation ~= nil or cell.anchor_column ~= nil or cell.display_text ~= nil then return false end
  end
  return true
end

-- Whether rows scroll through an empty line that the cursor is at the start of, and whether history keeps them.
local function ready(state)
  local screen, modes = state.active_screen, state.modes
  local cursor, top, last = screen.cursor, screen.top_margin, screen.bottom_margin
  local bottom = screen.rows[last]
  local keeps = screen == state.primary and top == 0 and last == state.rows - 1 and state.scrollback.limit > 0
  return last > top and state.columns > 1 and not modes.left_right_margin
    and modes.autowrap and not modes.insert and not modes.newline and not modes.origin
    and state.character_sets[state.character_sets.gl] == "ascii" and not state.text_counters
    and state.history_offset == 0 and not state.history_fraction and not state.selection.scope and not state.vi.active
    and screen.hyperlink_id == nil
    and cursor.row == last and cursor.column == 0 and not cursor.pending_wrap
    and bottom.text_revision == nil and not bottom.command_region_ids and not bottom.kitty_placement_ids and not bottom.wrapped
    and (not keeps or bottom.line_id == state.next_line_id) and is_blank(bottom, state.default_cell, state.columns), keeps
end

-- Returns where State should go on, and where it is worth asking again.
function Flood:run(bytes, index)
  local state, lane, length = self.state, self.lane, #bytes
  if length - index < Flood.minimum then return index, length + 1 end
  if self.resting > 0 then self.resting = self.resting - 1; return index, length + 1 end
  local suits, keeps = ready(state)
  if not suits then return index, (bytes:find("\n", index, true) or length) + 1 end
  local screen, columns, policy = state.active_screen, state.columns, state.width_policy
  local rows = screen.bottom_margin - screen.top_margin + 1
  self.keeps = keeps
  if self.generation ~= state.palette_generation or self.colors ~= state.colors or self.count > Flood.maximum_styles / 2 then
    self:forget()
    self.generation, self.colors = state.palette_generation, state.colors
  end
  local name = policy.ambiguous_width * 2 + policy.private_use_width
  widths[name] = widths[name] or ffi.new("uint8_t[?]", 0x110000)
  if self.policy ~= name then
    self.policy, self.scratch = name, nil
    native.kiwi_flood_forget_spans(lane)
  end
  if self.columns ~= columns then self.columns, self.tabs = columns, ffi.new("uint8_t[?]", columns) end
  for column = 0, columns - 1 do self.tabs[column] = state.tab_stops[column] and 1 or 0 end
  local start = self:identify(screen.attributes)
  lane.bytes, lane.length, lane.at, lane.starts, lane.column = ffi.cast("const uint8_t *", bytes), length, index - 1, 0, 0
  lane.columns, lane.rows, lane.style, lane.tabs, lane.widths = columns, rows, start, self.tabs, widths[name]
  local again
  while true do
    local answer = native.kiwi_flood_scan(lane)
    if answer == DONE then break end
    if answer == WIDTH then lane.widths[lane.codepoint] = Class.of(lane.codepoint, policy)
    elseif answer == SPAN then
      if not self:learn_span(bytes) then -- full: start again, for the rows are written with what is known then
        native.kiwi_flood_forget_spans(lane)
        if again then self.resting = Flood.rest; return index, length + 1 end
        again, lane.at, lane.starts, lane.column, lane.style = true, index - 1, 0, 0, start
      end
    elseif answer ~= STYLE or not self:learn(bytes) then -- too many colours to be worth it
      self:forget()
      self.resting = Flood.rest
      return index, length + 1
    end
  end
  local completed, stop = lane.starts - 1, lane.stop + 1
  -- Bytes the lane takes, or would if more had come at once: kiwi.process.output_service sizes blocks by it.
  if completed >= Flood.least_rows or length - lane.stop < 256 then self.suited = self.suited + lane.stop - index + 1 end
  if completed < Flood.least_rows then
    self.tried = index > 1 and self.tried + 1 or 1 -- a program that moves the cursor on every line: stop asking until the next block
    return index, self.tried >= Flood.tries and length + 1 or math.max(stop, index) + 1
  end
  self.tried = 0
  lane.at, lane.style = index - 1, start
  state:flood(self, completed, math.max(0, completed - rows + 1))
  if lane.last_size > 0 then
    local glyph = bytes:sub(lane.last_at + 1, lane.last_at + lane.last_size)
    state.last_print_glyph, state.last_print_codepoint = glyph, Utf8.decode_one(glyph)
  end
  screen.attributes = Attributes.copy(self.attributes[lane.keep_style])
  return lane.keep + 1, stop + 1
end

return Flood
