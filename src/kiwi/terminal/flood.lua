-- The fast lane for a program printing faster than anyone reads. native/flood.c
-- writes the rows that would only scroll past straight into history; the last
-- screenful, and anything it does not understand, goes through State as usual.
-- So this file decides nothing about the screen: it starts the lane only where
-- a row begins on an empty bottom line, and answers what styles and widths mean.
local ffi = require("ffi")
local Attributes = require("kiwi.terminal.attributes")
local Codec = require("kiwi.terminal.history_codec")
local KittyPlaceholders = require("kiwi.terminal.kitty_placeholders")
local Properties = require("kiwi.unicode.properties")
local Utf8 = require("kiwi.terminal.utf8")
local Width = require("kiwi.terminal.width")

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
  uint32_t used, chunk_rows, rows_per_chunk, chunk_bytes, style_bytes;
  uint32_t line_id;
  uint32_t codepoint, sequence, sequence_length, attached, wrapped, widest;
  uint32_t starts, stop, keep;
  int32_t keep_style, column;
  uint32_t last_at, last_size;
} KiwiFlood; /* the public part */
KiwiFlood *kiwi_flood_new(void);
void kiwi_flood_free(KiwiFlood *);
void kiwi_flood_forget_styles(KiwiFlood *);
int kiwi_flood_learn(KiwiFlood *, int32_t from, int32_t to);
int kiwi_flood_scan(KiwiFlood *);
int kiwi_flood_write(KiwiFlood *);
void kiwi_flood_new_chunk(KiwiFlood *);
void kiwi_flood_know(KiwiFlood *, int32_t style, int32_t number);
]]

local Flood = { minimum = 4096, least_rows = 8, maximum_styles = 4096, rest = 64, tries = 8 }
Flood.__index = Flood
local root = os.getenv("KIWI_ROOT") or "."
local loaded, native = pcall(ffi.load, os.getenv("KIWI_SURFACE_LIB") or root .. "/.build/native/libkiwi_surface.dylib")
loaded = loaded and pcall(function() return native.kiwi_flood_new end)
local DONE, FULL, STYLE, WIDTH, INTERN = 0, 1, 2, 3, 4
Flood.available = loaded
local widths = {} -- one table of character widths per policy, shared by every pane

function Flood.new(state)
  if not loaded or type(state.scrollback) ~= "table" then return nil end
  local lane = native.kiwi_flood_new()
  if lane == nil then return nil end
  return setmetatable({ state = state, lane = ffi.gc(lane, native.kiwi_flood_free), resting = 0, suited = 0, tried = 0, attributes = {}, ids = {}, cells = {}, count = 0 }, Flood)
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
  return id
end

function Flood:forget()
  self.attributes, self.ids, self.cells, self.count, self.builder = {}, {}, {}, 0, nil
  native.kiwi_flood_forget_styles(self.lane)
end

-- 1 or 2 columns for a character that never joins the one before it, else 3.
local function classify(codepoint, policy)
  local gcb, kinds = Properties.gcb(codepoint), Properties.grapheme_break
  if codepoint < 0xa0 or codepoint == KittyPlaceholders.codepoint or gcb ~= kinds.other and gcb ~= kinds.lv and gcb ~= kinds.lvt then return 3 end
  local width = Width.columns({ codepoint }, policy)
  return (width == 1 or width == 2) and width or 3
end

function Flood:learn(bytes)
  local state, lane = self.state, self.lane
  local screen = state.active_screen
  local before = screen.attributes
  self.sgr = self.sgr or require("kiwi.terminal.parser").new(function(action) state:apply(action) end)
  screen.attributes = Attributes.copy(self.attributes[lane.keep_style]) -- a sequence changes them in place
  self.sgr:feed(bytes:sub(lane.sequence + 1, lane.sequence + lane.sequence_length))
  local after = screen.attributes
  screen.attributes = before
  return native.kiwi_flood_learn(lane, lane.keep_style, self:identify(after)) == 1
end

-- Write the rows into a chunk, answering what each style is called there.
-- Returns whether the chunk is full and the cells of its widest row.
function Flood:fill(builder)
  local lane, state = self.lane, self.state
  if self.builder ~= builder or self.epoch ~= builder.epoch then
    self.builder, self.epoch = builder, builder.epoch
    native.kiwi_flood_new_chunk(lane)
    local blank = state.default_cell
    native.kiwi_flood_know(lane, 0, builder:intern_cell(blank))
  end
  local answer
  repeat
    lane.body = builder:reserve_body(Codec.chunk_bytes + state.columns * 16 + 128)
    lane.index, lane.used, lane.chunk_rows, lane.widest, lane.wrapped = builder.index, builder.used, builder.rows, builder.columns, builder.wrapped and 1 or 0
    lane.rows_per_chunk, lane.chunk_bytes, lane.style_bytes = Codec.rows_per_chunk, Codec.chunk_bytes, builder:size() - builder.used - builder.rows * 12
    answer = native.kiwi_flood_write(lane)
    builder.used, builder.rows, builder.columns, builder.wrapped = lane.used, lane.chunk_rows, lane.widest, lane.wrapped ~= 0
    if lane.attached > 0 then builder.regions = true end
    if answer == INTERN then
      local id = lane.sequence
      local cell = self.cells[id]
      if not cell then
        local screen = state.active_screen
        local before = screen.attributes
        screen.attributes = self.attributes[id]
        cell = state:cell_from_attributes(" ")
        self.cells[id], screen.attributes = cell, before
      end
      native.kiwi_flood_know(lane, id, builder:intern_cell(cell))
    end
  until answer ~= INTERN
  return answer == FULL
end

local function ready(state)
  local screen, cursor, modes = state.primary, state.primary.cursor, state.modes
  local bottom = screen.rows[state.rows - 1]
  return state.active_screen == screen and state.rows > 1 and state.columns > 1 and state.scrollback.limit > 0
    and screen.top_margin == 0 and screen.bottom_margin == state.rows - 1 and not modes.left_right_margin
    and modes.autowrap and not modes.insert and not modes.newline and not modes.origin
    and state.character_sets[state.character_sets.gl] == "ascii" and not state.text_counters
    and state.history_offset == 0 and not state.history_fraction and not state.selection.scope and not state.vi.active
    and screen.hyperlink_id == nil
    and cursor.row == state.rows - 1 and cursor.column == 0 and not cursor.pending_wrap
    and bottom.line_id == state.next_line_id and bottom.text_revision == nil and not bottom.command_region_ids and not bottom.kitty_placement_ids and not bottom.wrapped
end

-- Returns where State should go on, and where it is worth asking again.
function Flood:run(bytes, index)
  local state, lane, length = self.state, self.lane, #bytes
  if length - index < Flood.minimum then return index, length + 1 end
  if self.resting > 0 then self.resting = self.resting - 1; return index, length + 1 end
  if not ready(state) then return index, (bytes:find("\n", index, true) or length) + 1 end
  local columns, rows, policy = state.columns, state.rows, state.width_policy
  if self.generation ~= state.palette_generation or self.colors ~= state.colors or self.count > Flood.maximum_styles / 2 then
    self:forget()
    self.generation, self.colors = state.palette_generation, state.colors
  end
  local name = policy.ambiguous_width * 2 + policy.private_use_width
  widths[name] = widths[name] or ffi.new("uint8_t[?]", 0x110000)
  if self.columns ~= columns then self.columns, self.tabs = columns, ffi.new("uint8_t[?]", columns) end
  for column = 0, columns - 1 do self.tabs[column] = state.tab_stops[column] and 1 or 0 end
  local start = self:identify(state.primary.attributes)
  lane.bytes, lane.length, lane.at, lane.starts, lane.column = ffi.cast("const uint8_t *", bytes), length, index - 1, 0, 0
  lane.columns, lane.rows, lane.style, lane.tabs, lane.widths = columns, rows, start, self.tabs, widths[name]
  while true do
    local answer = native.kiwi_flood_scan(lane)
    if answer == DONE then break end
    if answer == WIDTH then lane.widths[lane.codepoint] = classify(lane.codepoint, policy)
    elseif answer ~= STYLE or not self:learn(bytes) then -- too many colours to be worth it
      self:forget()
      self.resting = Flood.rest
      return index, length + 1
    end
  end
  local passing, stop = lane.starts - rows, lane.stop + 1
  -- Bytes the lane takes, or would if more had come at once: kiwi.process.output_service sizes blocks by it.
  if passing >= Flood.least_rows or length - lane.stop < 256 then self.suited = self.suited + lane.stop - index + 1 end
  if passing < Flood.least_rows then
    self.tried = index > 1 and self.tried + 1 or 1 -- a program that moves the cursor on every line: stop asking until the next block
    return index, self.tried >= Flood.tries and length + 1 or math.max(stop, index) + 1
  end
  self.tried = 0
  lane.at, lane.style, lane.last_size = index - 1, start, 0
  state:flood(self, passing)
  if lane.last_size > 0 then
    local glyph = bytes:sub(lane.last_at + 1, lane.last_at + lane.last_size)
    state.last_print_glyph, state.last_print_codepoint = glyph, Utf8.decode_one(glyph)
  end
  state.primary.attributes = Attributes.copy(self.attributes[lane.keep_style])
  return lane.keep + 1, stop + 1
end

return Flood
