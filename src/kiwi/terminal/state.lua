local Attributes = require("kiwi.terminal.attributes")
local Base64 = require("kiwi.terminal.base64")
local bit = require("bit")
local Cell = require("kiwi.terminal.cell")
local CharacterClass = require("kiwi.terminal.character_class")
local ClusterPool = require("kiwi.terminal.cluster_pool")
local CommandRegions = require("kiwi.terminal.command_regions")
local Damage = require("kiwi.terminal.damage")
local Grapheme = require("kiwi.unicode.grapheme")
local Hyperlink = require("kiwi.terminal.hyperlink")
local KittyGraphics = require("kiwi.terminal.kitty_graphics")
local KittyPlacements = require("kiwi.terminal.kitty_placements")
local KittyPlaceholders = require("kiwi.terminal.kitty_placeholders")
local ProgramStatus = require("kiwi.terminal.program_status")
local Widget = require("kiwi.terminal.widget")
local Widgets = require("kiwi.terminal.widgets")
local Properties = require("kiwi.unicode.properties")
local HistoryReflow = require("kiwi.terminal.history_reflow")
local Reflow = require("kiwi.terminal.reflow")
local Screen = require("kiwi.terminal.screen")
local Scrollback = require("kiwi.terminal.scrollback")
local Search = require("kiwi.input.search")
local Selection = require("kiwi.input.selection")
local Contrast = require("kiwi.terminal.contrast")
local Document = require("kiwi.terminal.document")
local Folds = require("kiwi.terminal.folds")
local Vi = require("kiwi.input.vi")
local Hints = require("kiwi.input.hints")
local ShellIntegration = require("kiwi.terminal.shell_integration")
local Utf8 = require("kiwi.terminal.utf8")
local Width = require("kiwi.terminal.width")
local Color = require("kiwi.terminal.color")

local State = {}
State.__index = State

State.flags = Attributes.flags
State.keyboard_supported_flags = 0x1b
State.osc21_maximum_bytes = 4096
State.osc21_maximum_fields = 260
State.osc52_maximum_bytes = 64 * 1024
State.title_stack_limit = 10
State.reflow, State.history_reflow = Reflow, HistoryReflow
local GCB = Properties.grapheme_break
local ascii_codepoints, ascii_glyphs = ClusterPool.ascii, {}
for codepoint = 0x20, 0x7e do ascii_glyphs[codepoint] = string.char(codepoint) end
local unicode_clusters = ClusterPool.shared

local dec_special_graphics = {
  ["_"] = " ", ["`"] = "◆", ["a"] = "▒", ["b"] = "␉", ["c"] = "␌", ["d"] = "␍", ["e"] = "␊",
  ["f"] = "°", ["g"] = "±", ["h"] = "␤", ["i"] = "␋", ["j"] = "┘", ["k"] = "┐", ["l"] = "┌",
  ["m"] = "└", ["n"] = "┼", ["o"] = "⎺", ["p"] = "⎻", ["q"] = "─", ["r"] = "⎼", ["s"] = "⎽",
  ["t"] = "├", ["u"] = "┤", ["v"] = "┴", ["w"] = "┬", ["x"] = "│", ["y"] = "≤", ["z"] = "≥",
  ["{"] = "π", ["|"] = "≠", ["}"] = "£", ["~"] = "·",
}

local uk_character_set = { ["#"] = "£" }
local default_cursor_color = Color.pack(0x8c, 0xd9, 0xe0, 0xff)
local pointer_shapes = {
  ["auto"] = true,
  ["cell"] = true,
  ["col-resize"] = true,
  ["crosshair"] = true,
  ["default"] = true,
  ["e-resize"] = true,
  ["ew-resize"] = true,
  ["move"] = true,
  ["n-resize"] = true,
  ["ne-resize"] = true,
  ["nesw-resize"] = true,
  ["no-drop"] = true,
  ["not-allowed"] = true,
  ["ns-resize"] = true,
  ["nw-resize"] = true,
  ["nwse-resize"] = true,
  ["pointer"] = true,
  ["row-resize"] = true,
  ["s-resize"] = true,
  ["se-resize"] = true,
  ["sw-resize"] = true,
  ["text"] = true,
  ["vertical-text"] = true,
  ["w-resize"] = true,
}
State.pointer_shapes = pointer_shapes

local function copy_character_sets(character_sets)
  return { g0 = character_sets.g0, g1 = character_sets.g1, gl = character_sets.gl }
end

local copy_cell = Cell.copy_into

local function same_codepoints(left, right)
  if left == right then return true end
  if left == nil or right == nil or #left ~= #right then return false end
  for index = 1, #left do
    if left[index] ~= right[index] then return false end
  end
  return true
end

local function same_cell(left, right)
  return left.glyph == right.glyph
    and left.fg == right.fg
    and left.bg == right.bg
    and left.fg_slot == right.fg_slot
    and left.bg_slot == right.bg_slot
    and left.underline_style == right.underline_style
    and left.underline_color == right.underline_color
    and left.underline_slot == right.underline_slot
    and left.flags == right.flags
    and left.width == right.width
    and left.continuation == right.continuation
    and left.anchor_column == right.anchor_column
    and left.display_text == right.display_text
    and left.hyperlink_id == right.hyperlink_id
    and same_codepoints(left.codepoints, right.codepoints)
end

local function clamp(value, lower, upper)
  return math.max(lower, math.min(value, upper))
end

local function valid_cell_metric(value)
  return type(value) == "number" and value % 1 == 0 and value > 0 and value <= 65535
end

local cell_projection = { __index = function(proxy, index) return proxy.owner:cell_at_index(index) end }

function State:bind_cells(owner)
  self.cells = setmetatable({ owner = owner or self }, cell_projection)
end

function State.new(columns, rows, options)
  assert(columns > 0 and rows > 0, "terminal dimensions must be positive")
  options = options or {}
  assert(options.effect_sink == nil or type(options.effect_sink) == "function", "terminal effect sink must be a function")
  assert(options.queue_responses == nil or type(options.queue_responses) == "boolean", "terminal response queue selection must be a boolean")
  assert(options.reflow_on_resize == nil or type(options.reflow_on_resize) == "boolean", "terminal reflow policy must be a boolean")
  assert(options.keyboard_supported_flags == nil or (type(options.keyboard_supported_flags) == "number" and options.keyboard_supported_flags % 1 == 0 and options.keyboard_supported_flags >= 0 and options.keyboard_supported_flags <= 31), "terminal keyboard supported flags must be an integer from 0 through 31")
  assert((options.cell_width == nil) == (options.cell_height == nil), "terminal cell metrics must provide both width and height")
  assert(options.cell_width == nil or valid_cell_metric(options.cell_width), "terminal cell width must be a positive integer no greater than 65535")
  assert(options.cell_height == nil or valid_cell_metric(options.cell_height), "terminal cell height must be a positive integer no greater than 65535")
  local colors = Attributes.Palette.new(options.colors)
  local terminal_version = options.terminal_version or "development"
  assert(type(terminal_version) == "string" and #terminal_version <= 64 and terminal_version:match("^[%w%._%+%-]+$"), "terminal version must be bounded printable version text")
  local self = setmetatable({
    columns = columns,
    rows = rows,
    cell_width = options.cell_width,
    cell_height = options.cell_height,
    next_line_id = 0,
    colors = colors,
    terminal_version = terminal_version,
    cursor_color = default_cursor_color,
    default_cursor_style = options.cursor_style or 1,
    minimum_contrast = Contrast.level(options.minimum_contrast),
    contrast_cache = {},
    cursor_default_color = default_cursor_color,
    pointer_shape = "default",
    visibility_supported = options.visibility_reporting == true,
    potentially_visible = true,
    default_cell = { glyph = " ", fg = colors.foreground, bg = colors.background, fg_slot = 0, bg_slot = 0, flags = 0, width = 1 },
    damage = Damage.new(columns * rows),
    text_damage = Damage.new(columns * rows),
    modes = {
      autowrap = true,
      origin = false,
      left_right_margin = false,
      insert = false,
      newline = false,
      cursor_visible = true,
      cursor_style = options.cursor_style or 1,
      cursor_blink = true,
      application_cursor = false,
      application_keypad = false,
      application_escape = false,
      color_scheme_reporting = false,
      backarrow = false,
      reverse_video = false,
      reverse_wrap = false,
      bracketed_paste = false,
      synchronized_output = false,
      visibility_reporting = false,
      mouse_tracking = "none",
      mouse_x10 = false,
      mouse_normal = false,
      mouse_button = false,
      mouse_any = false,
      mouse_utf8 = false,
      mouse_sgr = false,
      mouse_pixels = false,
      mouse_urxvt = false,
      mouse_protocol = "x10",
      alternate_scroll = false,
      focus_reporting = false,
      mouse_generation = 0,
      mouse_shift_escape = nil,
      keyboard_flags = 0,
      modify_other_keys = 0,
    },
    saved_private_modes = {},
    tab_stops = {},
    scrollback = Scrollback.new(options.scrollback_limit or 50000, options.scrollback_memory),
    palette_generation = 0,
    search = Search.new(),
    search_generation = 0,
    selection = Selection.new(),
    vi = Vi.new(),
    hints = Hints.new(),
    shell = ShellIntegration.new(options.shell_integration),
    command_regions = CommandRegions.new(options.command_regions),
    command_region_navigation = nil,
    folds = Folds.new(),
    fold_long_output = options.fold_long_output or 0,
    effect_sink = options.effect_sink,
    keyboard_supported_flags = options.keyboard_supported_flags or State.keyboard_supported_flags,
    osc52_read = options.osc52_read == true,
    clipboard_paste_supported = options.clipboard_paste_supported == true,
    drag_drop_supported = options.drag_drop_supported == true,
    osc52_write = options.osc52_write == true,
    osc52_maximum_bytes = options.osc52_maximum_bytes or State.osc52_maximum_bytes,
    history_offset = 0,
    queue_responses = options.queue_responses ~= false,
    reflow_on_resize = options.reflow_on_resize ~= false,
    title = nil,
    icon_title = nil,
    title_stacks = { icon = {}, window = {} },
    user_vars = {},
    user_var_count = 0,
    program_status = ProgramStatus.new(),
    widgets_enabled = options.widgets ~= false,
    progress_report = nil,
    responses = {},
    grapheme_context_storage = {},
    text_counters = options.text_counters,
    width_policy = Width.normalize_policy({
      ambiguous_width = options.ambiguous_width == nil and Width.default_policy.ambiguous_width or options.ambiguous_width,
      private_use_width = options.private_use_width == nil and Width.default_policy.private_use_width or options.private_use_width,
    }),
    max_cluster_codepoints = options.max_cluster_codepoints or 64,
    hyperlink_limit = options.hyperlink_limit or 4096,
    hyperlink_uri_maximum_bytes = options.hyperlink_uri_maximum_bytes or Hyperlink.maximum_uri_bytes,
    hyperlinks = {},
    hyperlink_ids = {},
    kitty_graphics = KittyGraphics.new(options.kitty_graphics),
    kitty_placements = KittyPlacements.new(options.kitty_placements),
    next_hyperlink_id = 0,
    -- REP needs only the last scalar. Avoid allocating a record per write.
    last_print_glyph = nil,
    last_print_codepoint = nil,
    max_repeat = options.max_repeat or 4096,
    character_sets = { g0 = "ascii", g1 = "ascii", gl = "g0" },
    stats = {
      mutations = 0,
      bells = 0,
      text = { over_limit_clusters = 0, width_change_clamped = 0 },
      unknown = { csi = 0, esc = 0, osc = 0, string = 0 },
      unknown_samples = {},
      hyperlinks = { opened = 0, closed = 0, rejected = 0 },
    },
  }, State)
  assert(self.max_cluster_codepoints >= 8, "terminal max_cluster_codepoints must be at least 8")
  assert(self.hyperlink_limit >= 1 and self.hyperlink_limit % 1 == 0, "terminal hyperlink limit must be a positive integer")
  assert(self.hyperlink_uri_maximum_bytes >= 1 and self.hyperlink_uri_maximum_bytes % 1 == 0, "terminal hyperlink URI limit must be a positive integer")
  assert(self.max_repeat >= 1 and self.max_repeat % 1 == 0, "terminal repeat limit must be a positive integer")
  assert(type(self.osc52_maximum_bytes) == "number" and self.osc52_maximum_bytes >= 1 and self.osc52_maximum_bytes <= State.osc52_maximum_bytes and self.osc52_maximum_bytes % 1 == 0, "terminal OSC 52 byte limit must be a positive integer no larger than 65536")
  self.kitty_graphics.on_image_release = function(id)
    self:detach_kitty_placement_records(self.kitty_placements:remove_image(id))
  end
  self.primary = self:new_screen()
  self.alternate = self:new_screen()
  self.primary.attributes = Attributes.default()
  self.alternate.attributes = Attributes.default()
  self.active_screen = self.primary
  self.cursor = self.active_screen.cursor
  self:bind_cells()
  self:reset_tab_stops()
  self:bind_scrollback()
  self.damage:mark_all()
  self.text_damage:mark_all()
  return self
end

function State:blank_cell()
  return {
    glyph = " ",
    fg = self.default_cell.fg,
    bg = self.default_cell.bg,
    fg_slot = self.default_cell.fg_slot,
    bg_slot = self.default_cell.bg_slot,
    flags = 0,
    width = 1,
  }
end

function State:allocate_line_id()
  self.next_line_id = self.next_line_id + 1
  return self.next_line_id
end

function State:new_screen()
  return Screen.new(self.columns, self.rows, State.blank_cell, State.allocate_line_id, self)
end

function State:cell_from_attributes(glyph, metadata)
  local foreground, background, flags, foreground_slot, background_slot, underline_style, underline_color, underline_slot = Attributes.resolve(self.active_screen.attributes, self.colors)
  metadata = metadata or {}
  local hyperlink_id = self.active_screen.hyperlink_id
  if hyperlink_id ~= nil then flags = flags + Attributes.flags.hyperlink end
  local cell = {
    glyph = glyph,
    fg = foreground,
    bg = background,
    fg_slot = foreground_slot,
    bg_slot = background_slot,
    flags = flags,
    codepoints = metadata.codepoints,
    width = metadata.width or 1,
  }
  -- Keep ordinary Unicode anchors in the same eight slots as ASCII cells.
  -- Even absent fields in a table constructor reserve hash storage in LuaJIT.
  if underline_style ~= nil then cell.underline_style = underline_style end
  if underline_color ~= nil then cell.underline_color = underline_color end
  if underline_slot ~= nil then cell.underline_slot = underline_slot end
  if metadata.continuation ~= nil then cell.continuation = metadata.continuation end
  if metadata.anchor_column ~= nil then cell.anchor_column = metadata.anchor_column end
  if metadata.display_text ~= nil and metadata.display_text ~= glyph then cell.display_text = metadata.display_text end
  if hyperlink_id ~= nil then cell.hyperlink_id = hyperlink_id end
  return cell
end

function State:ascii_cell(glyph, codepoints)
  local foreground, background, flags, foreground_slot, background_slot, underline_style, underline_color, underline_slot = Attributes.resolve(self.active_screen.attributes, self.colors)
  local hyperlink_id = self.active_screen.hyperlink_id
  if hyperlink_id ~= nil then flags = flags + Attributes.flags.hyperlink end
  local cell = {
    glyph = glyph,
    fg = foreground,
    bg = background,
    fg_slot = foreground_slot,
    bg_slot = background_slot,
    flags = flags,
    codepoints = codepoints,
    width = 1,
  }
  if underline_style ~= nil then cell.underline_style = underline_style end
  if underline_color ~= nil then cell.underline_color = underline_color end
  if underline_slot ~= nil then cell.underline_slot = underline_slot end
  if hyperlink_id ~= nil then cell.hyperlink_id = hyperlink_id end
  return cell
end

function State:set_print_cell(column, row, glyph, codepoints, width, display_text)
  local foreground, background, flags, foreground_slot, background_slot, underline_style, underline_color, underline_slot = Attributes.resolve(self.active_screen.attributes, self.colors)
  local target = self.active_screen:get(column, row)
  local hyperlink_id = self.active_screen.hyperlink_id
  if hyperlink_id ~= nil then flags = flags + Attributes.flags.hyperlink end
  if target.glyph == glyph
    and target.fg == foreground
    and target.bg == background
    and target.fg_slot == foreground_slot
    and target.bg_slot == background_slot
    and target.underline_style == underline_style
    and target.underline_color == underline_color
    and target.underline_slot == underline_slot
    and target.flags == flags
    and target.width == (width or 1)
    and target.continuation == nil
    and target.anchor_column == nil
    and target.display_text == display_text
    and target.hyperlink_id == hyperlink_id
    and (target.codepoints == codepoints or (width ~= nil and same_codepoints(target.codepoints, codepoints))) then
    return false
  end
  target.glyph = glyph
  target.fg = foreground
  target.bg = background
  target.fg_slot = foreground_slot
  target.bg_slot = background_slot
  -- Avoid adding storage for absent optional fields on ordinary anchors.
  if target.underline_style ~= nil or underline_style ~= nil then target.underline_style = underline_style end
  if target.underline_color ~= nil or underline_color ~= nil then target.underline_color = underline_color end
  if target.underline_slot ~= nil or underline_slot ~= nil then target.underline_slot = underline_slot end
  target.flags = flags
  target.codepoints = codepoints
  target.width = width or 1
  if target.continuation ~= nil then target.continuation = nil end
  if target.anchor_column ~= nil then target.anchor_column = nil end
  if target.display_text ~= nil or display_text ~= nil then target.display_text = display_text end
  if target.hyperlink_id ~= nil or hyperlink_id ~= nil then target.hyperlink_id = hyperlink_id end
  self:mark_changed(column, row)
  local counters = self.text_counters
  if counters then counters.cells_changed = (counters.cells_changed or 0) + 1 end
  return true
end

State.set_ascii_cell = State.set_print_cell

function State:reset_tab_stops()
  self.tab_stops = {}
  for column = 8, self.columns - 1, 8 do
    self.tab_stops[column] = true
  end
end

function State:index(column, row)
  assert(column >= 0 and column < self.columns, "column out of bounds")
  assert(row >= 0 and row < self.rows, "row out of bounds")
  return row * self.columns + column
end

function State:position(index)
  assert(index >= 0 and index < self.columns * self.rows, "cell index out of bounds")
  return index % self.columns, math.floor(index / self.columns)
end

function State:visible_row(row)
  if self.active_screen ~= self.primary or self.history_offset == 0 then
    return self.active_screen.rows[row]
  end
  if self.folds.count > 0 then return Folds.visible_row(self, row) end
  local first = self.scrollback:size() + self.rows - self.history_offset - self.rows
  local source = first + row
  if source < self.scrollback:size() then
    return self.scrollback:get(source + 1)
  end
  return self.primary.rows[source - self.scrollback:size()]
end

-- Rows of the document against rows as shown; they differ only by folded output (see folds.lua).
function State:document_row(row) return (Folds.step(self, self:document():top(), row)) end
function State:view_row(index) return Folds.distance(self, self:document():top(), index) end
function State:view_offset() return Folds.offset(self, self.history_offset) end
function State:view_history_size() return Folds.size(self) end

function State:selection_scope()
  return self.active_screen == self.primary and "primary" or "alternate"
end

function State:document(scope) return Document.new(self, scope or self:selection_scope()) end

function State:vi_toggle()
  self:scroll_history(0)
  self.hints:clear()
  if self.vi.active then self.vi:leave(self, true) else self.vi:enter(self) end
  return true
end
function State:vi_view() return self.vi:view(self) end
function State:vi_pending() return self.vi.active and (self.vi.job ~= nil or self.vi.selection_job ~= nil) end
function State:vi_step(budget) return self.vi:step(self, budget) end

function State:hints_begin(action, rules)
  self:scroll_history(0)
  self:clear_search()
  self.vi.job, self.vi.selection_job = nil, nil
  if self.vi.active then self.vi.status = "normal" end
  self.hints:begin(self, action or "open", rules)
end
function State:hints_view() return self.hints:view(self) end
function State:hints_pending() return self.hints.job ~= nil end
function State:hints_step(budget) return self.hints:step(self, budget) end
function State:navigation_pending() return self:search_pending() or self:vi_pending() or self:hints_pending() end
function State:navigation_step(budget)
  budget = budget or Search.step_budget
  local pending = {}
  if self:search_pending() then pending[#pending + 1] = "search_step" end
  if self:vi_pending() then pending[#pending + 1] = "vi_step" end
  if self:hints_pending() then pending[#pending + 1] = "hints_step" end
  for index, method in ipairs(pending) do
    if budget == 0 then break end
    local share = math.max(1, math.floor(budget / (#pending - index + 1)))
    self[method](self, share)
    budget = budget - share
  end
end

function State:shell_position(use_gap)
  local cursor = self.active_screen.cursor
  return {
    column = use_gap and cursor.pending_wrap and cursor.column + 1 or cursor.column,
    line_id = self.active_screen.rows[cursor.row].line_id,
    scope = self:selection_scope(),
  }
end

function State:attach_command_region(row, id)
  if id == nil then return end
  local ids = row.command_region_ids
  if ids == nil then
    ids = {}
    row.command_region_ids = ids
  end
  for _, existing in ipairs(ids) do
    if existing == id then return end
  end
  if #ids >= self.command_regions.row_reference_limit then
    row.command_regions_truncated = true
    self.command_regions:mark_row_reference_overflow(id)
    return
  end
  ids[#ids + 1] = id
  self.command_regions:attach_row(id)
end

function State:attach_active_command_region(row)
  self:attach_command_region(row, self.command_regions:active_id())
end

function State:release_command_regions(row)
  self.command_regions:release_row(row.command_region_ids)
end

function State:reconcile_command_regions()
  if #self.command_regions.regions == 0 then return end
  local rows, history = {}, {}
  self.scrollback:count_regions(history)
  for row = 0, self.rows - 1 do rows[#rows + 1] = self.primary.rows[row] end
  for row = 0, self.rows - 1 do rows[#rows + 1] = self.alternate.rows[row] end
  self.command_regions:reconcile_rows(rows, history)
end

function State:command_regions_at(row)
  local source = self:visible_row(row)
  local ids = {}
  for index, id in ipairs(source.command_region_ids or {}) do ids[index] = id end
  return { ids = ids, truncated = source.command_regions_truncated }
end

function State:command_region_targets(role)
  local field = ({ command = "command_start", output = "output_start", prompt = "prompt_start" })[role]
  assert(field ~= nil, "unknown command-region role")
  local document, targets = self:document("primary"), {}
  for _, region in ipairs(self.command_regions:view().regions) do
    local position = region[field]
    local row = position and position.scope == "primary" and document:position(position.line_id) or nil
    if row then targets[#targets + 1] = { column = position.column, id = region.id, position = position, region = region, row = row } end
  end
  table.sort(targets, function(left, right)
    if left.row ~= right.row then return left.row < right.row end
    if left.column ~= right.column then return left.column < right.column end
    return left.id < right.id
  end)
  return targets
end

function State:reveal_command_region(target)
  local offset = clamp(self.scrollback:size() - (target.row - 1), 0, self.scrollback:size())
  self.history_offset = self.scrollback:size() + 1 - Folds.top(self, offset)
  self.history_fraction = nil
  self:sync_cursor_visibility()
  self.damage:mark_all()
  self.text_damage:mark_all()
end

function State:navigate_command_region(role, direction)
  if self.active_screen ~= self.primary then return nil, "alternate-screen" end
  if self.modes.keyboard_flags ~= 0 then return nil, "keyboard-mode" end
  if self.search.editing then return nil, "search-active" end
  assert(direction == "forward" or direction == "backward", "unknown command-region direction")
  local targets = self:command_region_targets(role)
  if #targets == 0 then return nil, "no-region" end
  local step = direction == "forward" and 1 or -1
  local navigation = self.command_region_navigation
  local index
  if navigation and navigation.role == role then
    for candidate, target in ipairs(targets) do
      if target.id == navigation.id then
        index = candidate + step
        break
      end
    end
  end
  if index == nil then
    local anchor_row, anchor_column
    if self.history_offset == 0 then
      anchor_row = self.rows + self.scrollback:size()
      anchor_column = self.cursor.column
    else
      anchor_row = self.scrollback:size() - self.history_offset + 1
      anchor_column = 0
    end
    if direction == "forward" then
      for candidate, target in ipairs(targets) do
        if target.row > anchor_row or (target.row == anchor_row and target.column > anchor_column) then
          index = candidate
          break
        end
      end
    else
      for candidate = #targets, 1, -1 do
        local target = targets[candidate]
        if target.row < anchor_row or (target.row == anchor_row and target.column < anchor_column) then
          index = candidate
          break
        end
      end
    end
  end
  if index == nil or targets[index] == nil then return nil, direction == "forward" and "end" or "start" end
  local target = targets[index]
  self:reveal_command_region(target)
  self.command_region_navigation = { id = target.id, role = role }
  return target.region, "navigated"
end

function State:selection_rows(scope, metadata_only)
  local rows = {}
  if scope == "primary" then
    for index = 1, self.scrollback:size() do
      local row = metadata_only and self.scrollback:metadata(index) or self.scrollback:get(index)
      rows[#rows + 1] = { line_id = row.line_id, row = row }
    end
    for index = 0, self.rows - 1 do
      local row = self.primary.rows[index]
      rows[#rows + 1] = { line_id = row.line_id, row = row }
    end
  elseif scope == "alternate" then
    for index = 0, self.rows - 1 do
      local row = self.alternate.rows[index]
      rows[#rows + 1] = { line_id = row.line_id, row = row }
    end
  end
  return rows
end

function State:detach_kitty_placement_records(records)
  local scopes = {}
  for _, record in ipairs(records or {}) do
    local lines = scopes[record.scope] or {}
    scopes[record.scope] = lines
    for _, reference in ipairs(record.rows) do
      local ids = lines[reference.line_id] or {}
      lines[reference.line_id] = ids
      ids[record.id] = true
    end
  end
  for scope, lines in pairs(scopes) do
    local function update(row)
      local removed, ids = lines[row.line_id], row.kitty_placement_ids
      if removed and ids then
        for index = #ids, 1, -1 do
          if removed[ids[index]] then table.remove(ids, index) end
        end
        if #ids == 0 then row.kitty_placement_ids = nil end
      end
      lines[row.line_id] = nil
    end
    local screen = scope == "primary" and self.primary or self.alternate
    for _, row in pairs(screen.rows) do update(row) end
    if scope == "primary" then
      for line_id in pairs(lines) do
        local index = self.scrollback:position(line_id)
        if index then update(self.scrollback:get(index)) end
      end
    end
  end
end

function State:attach_kitty_placement(record, screen, first_row)
  for _, reference in ipairs(record.rows) do
    local row = screen.rows[first_row + reference.source_row]
    row.kitty_placement_ids = row.kitty_placement_ids or {}
    row.kitty_placement_ids[#row.kitty_placement_ids + 1] = record.id
  end
end

function State:release_orphaned_kitty_images()
  local images = self.kitty_placements:take_orphaned_images()
  if not images then return end
  for id in pairs(images) do
    if not self.kitty_placements:has_image(id) and not self.kitty_placements.virtual[id] then
      self.kitty_graphics:delete_image(id)
    end
  end
end

function State:release_kitty_placement_row(scope, row, images_only)
  if row == nil or row.kitty_placement_ids == nil then return end
  self.kitty_placements:release_line(scope, row.line_id, images_only)
  row.kitty_placement_ids = images_only and self.widgets and self.kitty_placements:widget_ids(row.kitty_placement_ids) or nil
  self:release_orphaned_kitty_images()
end

function State:clear_visible_kitty_placements(view, images_only)
  if self.kitty_placements.relative_count > 0 then
    self.kitty_placements:delete_visible_relative(view or self:kitty_placements_view(self:visible_kitty_virtual_origins()))
  end
  local scope = self:selection_scope()
  for row = 0, self.rows - 1 do self:release_kitty_placement_row(scope, self:visible_row(row), images_only) end
  self:release_orphaned_kitty_images()
end

function State:clear_kitty_placement_scope(scope)
  self:detach_kitty_placement_records(self.kitty_placements:clear_scope(scope))
  self:release_orphaned_kitty_images()
end

function State:visible_kitty_virtual_origins()
  local placements = self.kitty_placements
  if placements.relative_count == 0 or placements.virtual_count == 0 then return end
  local origins = {}
  for row = 0, self.rows - 1 do
    local cells, previous = self:visible_row(row).cells, nil
    for column = 0, self.columns - 1 do
      local tile = KittyPlaceholders.decode(cells[column], previous)
      local placement = tile and placements:virtual_placement(tile.image_id, tile.placement)
      if placement and tile.column < placement.columns and tile.row < placement.rows then
        KittyPlacements.track_origin(origins, placement, column, row)
      end
      previous = tile
    end
  end
  return origins
end

function State:kitty_placements_view(virtual_origins)
  local rows = {}
  for row = 0, self.rows - 1 do rows[#rows + 1] = self:visible_row(row).line_id end
  local scope = self:selection_scope()
  local document = self.kitty_placements.relative_count > 0 and self:document(scope)
  return self.kitty_placements:view(scope, rows, self.columns, document, virtual_origins)
end

function State:reconcile_selection()
  local scope = self.selection.scope
  if scope then self.selection:reconcile(self:document(scope), self.columns) end
end

local function selection_coordinate(value, upper)
  if type(value) ~= "number" or value ~= value then return 0 end
  return clamp(math.floor(value), 0, upper)
end

function State:selection_endpoint(row, column)
  row = selection_coordinate(row, self.rows - 1)
  local index, fold = Folds.step(self, self:document():top(), row)
  return {
    column = fold and 0 or selection_coordinate(column, self.columns),
    line_id = self:document():row(index).line_id,
    row_index = index,
  }, fold
end

local function selection_cluster_bounds(row, column, columns)
  local cell = row.cells[column]
  local start = cell and cell.continuation and cell.anchor_column or column
  local anchor = row.cells[start]
  local width = anchor and anchor.width or 1
  return start, math.min(columns, start + math.max(1, width))
end

function State:selection_cell_bounds(row, column)
  row = selection_coordinate(row, self.rows - 1)
  column = selection_coordinate(column, self.columns - 1)
  local start, finish = selection_cluster_bounds(self:visible_row(row), column, self.columns)
  return { finish = finish, row = row, start = start }
end

function State:hyperlink_at(row, column)
  row = selection_coordinate(row, self.rows - 1)
  column = selection_coordinate(column, self.columns - 1)
  local visible = self:visible_row(row)
  local start = selection_cluster_bounds(visible, column, self.columns)
  local id = visible.cells[start].hyperlink_id
  return id and self.hyperlinks[id] or nil
end

function State:hyperlink_at_cursor()
  if self.history_offset ~= 0 then return nil end
  local cursor = self.active_screen.cursor
  if not cursor.visible then return nil end
  return self:hyperlink_at(cursor.row, cursor.column)
end

-- Double-click words keep paths, URLs and flags whole; blanks, quotes, brackets and box drawing end them.
-- The setting word-separators can say otherwise.
local Tuning = require("kiwi.tuning")
local maximum_word_cells = 8192

local function word_cell(row, column)
  local cell = row.cells[column]
  local codepoint = cell and cell.codepoints and cell.codepoints[1]
  if not codepoint then return false end
  local word_breaks = Tuning.breaks
  if codepoint == 0x3a and word_breaks[0x3a] and word_breaks.links then -- the colon in https://, which a soft wrap can cut
    local first, second = row.cells[column + 1], row.cells[column + 2]
    if not first then return row.wrapped == true end
    return first.glyph == "/" and (second and second.glyph == "/" or not second and row.wrapped == true)
  end
  return not word_breaks[codepoint] and not (codepoint >= 0x2500 and codepoint <= 0x259f)
end

-- The cell, word or line at a viewport position, as endpoints that survive scrolling and new output.
-- Words and lines continue across soft wraps.
function State:selection_unit(unit, row, column)
  row = selection_coordinate(row, self.rows - 1)
  column = selection_coordinate(column, self.columns - 1)
  local document = self:document()
  local first, fold = Folds.step(self, document:top(), row)
  local last = first
  local current = document:row(first).row
  local start, finish = selection_cluster_bounds(current, column, self.columns)
  local function endpoint(index, at) return { column = at, line_id = document:row(index).line_id, row_index = index } end
  if fold then return endpoint(fold.first, 0), endpoint(fold.last, self.columns) end -- a folded output is one thing
  if unit == "line" then
    while first > 1 and document:row(first - 1).row.wrapped do first = first - 1 end
    while document:row(last).row.wrapped and document:row(last + 1) do last = last + 1 end
    start, finish = 0, self.columns
  elseif unit == "word" and word_cell(current, start) then
    local scanned, shown = 0, current
    while scanned < maximum_word_cells do
      local index, previous, before = first, shown, start
      if start == 0 then
        local above = first > 1 and document:row(first - 1).row
        if not above or not above.wrapped then break end
        index, previous, before = first - 1, above, self.columns
      end
      local cluster = selection_cluster_bounds(previous, before - 1, self.columns)
      if not word_cell(previous, cluster) then break end
      first, shown, start, scanned = index, previous, cluster, scanned + 1
    end
    scanned, shown = 0, current
    while scanned < maximum_word_cells do
      local index, following, after = last, shown, finish
      if finish >= self.columns then
        local below = shown.wrapped and document:row(last + 1)
        if not below then break end
        index, following, after = last + 1, below.row, 0
      end
      local cluster, cluster_finish = selection_cluster_bounds(following, after, self.columns)
      if not word_cell(following, cluster) then break end
      last, shown, finish, scanned = index, following, cluster_finish, scanned + 1
    end
  end
  return endpoint(first, start), endpoint(last, finish)
end

-- Extend a selection from the unit it began on through the unit under the pointer.
function State:extend_selection(anchor_start, anchor_finish, start, finish, mode)
  local scope = self:selection_scope()
  local document = self:document(scope)
  local anchor = document:position(anchor_start.line_id, anchor_start.row_index)
  local anchor_last = document:position(anchor_finish.line_id, anchor_finish.row_index)
  if not anchor or not anchor_last then -- its row left the scrollback
    local oldest = { line_id = document:row(1).line_id, row_index = 1, column = 0 }
    anchor_start, anchor_finish, anchor, anchor_last = oldest, oldest, 1, 1
  end
  local before
  if mode == "block" then before = start.column < anchor_start.column
  else before = start.row_index < anchor or (start.row_index == anchor and start.column < anchor_start.column) end
  if before then return self.selection:set(scope, anchor_finish, start, document, self.columns, mode) end
  return self.selection:set(scope, anchor_start, finish, document, self.columns, mode)
end

function State:set_selection(anchor_row, anchor_column, focus_row, focus_column)
  local scope = self:selection_scope()
  local document = self:document(scope)
  local anchor, anchor_fold = self:selection_endpoint(anchor_row, anchor_column)
  local focus, focus_fold = self:selection_endpoint(focus_row, focus_column)
  local fold = anchor.row_index > focus.row_index and anchor_fold or focus_fold
  if fold then -- the later end takes in the whole folded output
    local finish = anchor.row_index > focus.row_index and anchor or focus
    finish.row_index, finish.line_id, finish.column = fold.last, document:row(fold.last).line_id, self.columns
  end
  return self.selection:set(scope, anchor, focus, document, self.columns)
end

function State:clear_selection()
  self.selection:clear()
end

function State:select_all()
  local scope = self:selection_scope()
  local document = self:document(scope)
  local count = document:count()
  if count == 0 then return false end
  return self.selection:set(scope, { line_id = document:row(1).line_id, row_index = 1, column = 0 },
    { line_id = document:row(count).line_id, row_index = count, column = self.columns }, document, self.columns)
end

function State:clear_scrollback()
  if self.active_screen ~= self.primary then return false end
  local placed = {}
  self.scrollback:rows_with("kitty", function(row) placed[#placed + 1] = row end)
  for _, row in ipairs(placed) do self:release_kitty_placement_row("primary", row) end
  self.scrollback:clear()
  self.restored_commands = nil
  self.history_offset = 0
  self.history_fraction = nil
  self.command_region_navigation = nil
  self:reconcile_command_regions()
  self:reconcile_selection()
  self:invalidate_search()
  self:sync_cursor_visibility()
  self:mark_all_dirty()
  return true
end

function State:selection_view()
  local scope = self.selection.scope
  if scope == nil then return { active = false, empty = true, visible = false } end
  return self.selection:view(self:document(scope), self.columns, self:selection_scope())
end

function State:selection_text(maximum_bytes)
  assert(type(maximum_bytes) == "number" and maximum_bytes >= 0 and maximum_bytes % 1 == 0, "selection text limit must be a non-negative integer")
  local view = self:selection_view()
  if not view.active or not view.visible or view.empty then return nil, "no-selection" end
  return self:range_text(view, maximum_bytes)
end

-- One line, without control or direction-changing characters.
local function clean_label(text)
  return text:gsub("[%c]", " "):gsub("\194[\128-\159]", " ")
    :gsub("\226\128[\170-\174]", ""):gsub("\226\129[\166-\169]", ""):match("^%s*(.-)%s*$")
end

local function command_label(state, document, region, first_output_row)
  if region.command_text then
    local label = clean_label(region.command_text)
    if #label > 256 then
      local last = 256
      while label:find("^[\128-\191]", last + 1) do last = last - 1 end
      label = label:sub(1, last)
    end
    if label ~= "" then return label end
  end
  local command = region.command_start
  local row = command and document:position(command.line_id)
  local start = command and command.column
  if row and row <= first_output_row then
    local finish = row == first_output_row and region.output_start.column or state.columns
    -- Hooks that emit B and C together after Enter leave the echoed input on
    -- the preceding row. Keep that visible line, including any prompt prefix.
    if row == first_output_row and finish == 0 and start == 0 then
      local prompt = region.prompt_start
      local prompt_row = prompt and document:position(prompt.line_id)
      if prompt_row and prompt_row < row then
        row = row - 1
        while row > prompt_row and document:row(row - 1).row.wrapped do row = row - 1 end
        start, finish = row == prompt_row and prompt.column or 0, state.columns
      end
    end
    if finish > start then
      local label = state:range_text({ scope = "primary", start = { row_index = row, column = start },
        finish = { row_index = row, column = math.min(finish, start + 96) } }, 512)
      label = label and clean_label(label)
      if label and label ~= "" then return label end
    end
  end
  return "#" .. region.id
end

-- What was typed: as the shell reports it, or else as the screen shows it, which can include the prompt.
function State:command_text(region)
  local text = region.command_text and clean_label(region.command_text)
  if text and text ~= "" then return text end
  local first = region.output_start and region.output_start.scope == "primary"
    and self:document("primary"):position(region.output_start.line_id)
  local label = first and command_label(self, self:document("primary"), region, first)
  return label and label ~= "#" .. region.id and label or nil
end

-- Scroll until a command's prompt is the top line, or as near as the history allows.
function State:reveal_command(id)
  local region = self.command_regions.by_id[id]
  if self.active_screen ~= self.primary or not region then return false end
  local document = self:document("primary")
  local start, role = region.prompt_start or region.start, region.prompt_start and "prompt" or "output"
  local row = start.scope == "primary" and document:position(start.line_id)
  if not row and region.output_start then row, role = document:position(region.output_start.line_id), "output" end
  if not row then return false end
  local scrolled = self:show_row(row)
  self.command_region_navigation = { id = id, role = role } -- the next and previous prompt actions go on from here
  return scrolled
end

State.restored_command_base = 0x80000000

function State:command_output(maximum_bytes, region_id, describe, inspect_primary)
  if self.active_screen ~= self.primary and not inspect_primary then return nil, "alternate-screen" end
  local document = self:document("primary")
  local region
  if region_id and region_id < State.restored_command_base then
    region = self.command_regions.by_id[region_id]
  elseif region_id then
    local archived = self.restored_commands and self.restored_commands[region_id - State.restored_command_base]
    if not archived then return nil, "no-completed-output" end
    if #archived.output > maximum_bytes then return nil, "over-limit" end
    return archived.output, nil, describe and { label = archived.label, exit_status = archived.exit_status } or nil
  elseif self.command_region_navigation then
    region = self.command_regions.by_id[self.command_region_navigation.id]
  else
    local regions = self.command_regions.regions
    for index = #regions, 1, -1 do
      local candidate = regions[index]
      if candidate.scope == "primary" and candidate.state == "completed" then region = candidate; break end
    end
    if not region and self.restored_commands then
      return self:command_output(maximum_bytes, State.restored_command_base + 1, describe, inspect_primary)
    end
  end
  if not region or region.state ~= "completed" or not region.output_start or not region.finish then
    return nil, "no-completed-output"
  end
  local start, finish = region.output_start, region.finish
  local first, last = document:position(start.line_id), document:position(finish.line_id)
  if not first or not last or last < first or (first == last and finish.column < start.column) then
    return nil, "output-no-longer-retained"
  end
  local text, reason = self:range_text({ scope = "primary", start = { row_index = first, column = start.column },
    finish = { row_index = last, column = finish.column } }, maximum_bytes)
  if not text or not describe then return text, reason end
  return text, nil, { label = command_label(self, document, region, first), exit_status = region.exit_status, region_id = region.id }
end

function State:command_blocks(inspect_primary)
  if self.active_screen ~= self.primary and not inspect_primary then return nil, "alternate-screen" end
  local document, regions = self:document("primary"), self.command_regions.regions
  local blocks = { columns = { "Command", "Exit", "Output preview" }, rows = {}, region_ids = {}, finished = true }
  for index = #regions, 1, -1 do
    local region = regions[index]
    if region.scope == "primary" and region.state == "completed" and region.output_start and region.finish then
      local first = document:position(region.output_start.line_id)
      local last = document:position(region.finish.line_id)
      if first and last and first <= last then
        local preview = ""
        for row = first, math.min(last, first + 2) do
          local start = row == first and region.output_start.column or 0
          local finish = math.min(start + 80, row == last and region.finish.column or self.columns)
          preview = self:range_text({ scope = "primary", start = { row_index = row, column = start },
            finish = { row_index = row, column = finish } }, 4096) or ""
          if preview:find("%S") then break end
        end
        local fields = { command_label(self, document, region, first),
          region.exit_status == nil and "—" or tostring(region.exit_status), preview }
        blocks.rows[#blocks.rows + 1], blocks.region_ids[fields] = fields, region.id
      end
    end
  end
  for index, archived in ipairs(self.restored_commands or {}) do
    local fields = { archived.label, archived.exit_status == nil and "—" or tostring(archived.exit_status),
      archived.output:match("^[^\n]*"):sub(1, 240) }
    blocks.rows[#blocks.rows + 1], blocks.region_ids[fields] = fields, State.restored_command_base + index
  end
  if #blocks.rows == 0 then return nil, "no-completed-output" end
  return blocks
end

function State:range_text(view, maximum_bytes)
  local document = self:document(view.scope)
  local first = view.start.row_index
  local last = view.finish.row_index
  if first == nil or last == nil then return nil, "no-selection" end
  local bytes = 0
  local text, chunk, chunk_bytes = {}, {}, 0
  local function append(value)
    bytes = bytes + #value
    if bytes > maximum_bytes then return false end
    -- Bound temporary cell references independently of the selected history.
    -- A 1 MiB ASCII copy must not create a million-element Lua table.
    if chunk_bytes + #value > 4096 and #chunk > 0 then
      text[#text + 1] = table.concat(chunk)
      chunk, chunk_bytes = {}, 0
    end
    chunk[#chunk + 1], chunk_bytes = value, chunk_bytes + #value
    return true
  end
  for index = first, last do
    local row = document:row(index).row
    local block = view.mode == "block"
    local start, finish = Selection.row_span(view, row, index, self.columns)
    for column = start, finish - 1 do
      local cell = row.cells[column]
      if cell and not cell.continuation and not append(cell.glyph) then return nil, "over-limit" end
    end
    if index < last and (block or not row.wrapped) and not append("\n") then return nil, "over-limit" end
  end
  if #chunk > 0 then text[#text + 1] = table.concat(chunk) end
  return table.concat(text)
end

function State:invalidate_search()
  self.search_generation = self.search_generation + 1
  self.search:invalidate()
end

function State:search_begin(direction, mode)
  self:scroll_history(0)
  self.hints:clear()
  if self.vi.active then self.vi.job = nil end
  self.search:begin(self:selection_scope(), direction or "forward", mode)
end

function State:search_append(text)
  return self.search:append(text)
end

function State:search_toggle_mode()
  return self.search:toggle_mode()
end

function State:search_backspace()
  return self.search:backspace()
end

function State:clear_search()
  self.search:clear()
end

function State:reveal_search_match(match)
  if self.active_screen ~= self.primary then return false end
  local position
  if match.row_index then
    local entry = self:search_row(match.row_index, "primary")
    if entry and entry.line_id == match.line_id then position = match.row_index - 1 end
  else
    local index = self:document("primary"):position(match.line_id)
    position = index and index - 1
  end
  if position == nil then return false end
  local opened = Folds.reveal(self, position + 1)
  local offset = self.scrollback:size() + 1 - Folds.top(self, clamp(self.scrollback:size() - position, 0, self.scrollback:size()))
  if not opened and offset == self.history_offset and self.history_fraction == nil then return false end
  self.history_offset = offset
  self.history_fraction = nil
  self:sync_cursor_visibility()
  self.damage:mark_all()
  self.text_damage:mark_all()
  return true
end

function State:search_row(index, scope)
  return Document.row_at(self, index, scope)
end

function State:search_pending() return self.search.job ~= nil end

function State:search_step(budget)
  local scope = self:selection_scope()
  local match, status = self.search:step(function(index) return self:search_row(index, scope) end,
    self.search_generation, scope, budget)
  if match then
    if self.vi:reconcile(self) then
      -- Find starts relative to the vi cursor and wraps among retained results.
      local cursor, direction = self.vi.cursor, self.search.direction
      local chosen = direction == "forward" and 1 or #self.search.matches
      for index, candidate in ipairs(self.search.matches) do
        local after = candidate.row_index > cursor.row_index or
          (candidate.row_index == cursor.row_index and candidate.start_column > cursor.column)
        local before = candidate.row_index < cursor.row_index or
          (candidate.row_index == cursor.row_index and candidate.start_column < cursor.column)
        if direction == "forward" and after then chosen = index; break end
        if direction == "backward" and before then chosen = index end
      end
      self.search.current, self.vi.search_direction = chosen, direction
      match = self.search.matches[chosen]
      self.vi:set_position(self, match.row_index, match.start_column, false, true)
    else self:reveal_search_match(match) end
  end
  return match, status
end

function State:search_submit(direction)
  self.search:start(self.columns, self.search_generation, self:selection_scope(), direction or self.search.direction or "forward")
  return self:search_step()
end

function State:search_navigate(direction)
  local match, status = self.search:navigate(direction or "forward", self.search_generation, self:selection_scope())
  if match then
    if self.vi:reconcile(self) then self.vi:set_position(self, match.row_index, match.start_column)
    else self:reveal_search_match(match) end
  end
  return match, status
end

function State:search_view(summary)
  return self.search:view(self.search_generation, self:selection_scope(), summary)
end

function State:cell_at_index(index)
  local column, row = self:position(index)
  local visible = self:visible_row(row)
  return visible and visible.cells[column] or self.default_cell
end

-- DEC mode 5 is a presentation transform. Keep stored cells semantic so
-- selection, accessibility, snapshots, and palette updates retain their
-- original rendition; render consumers request the effective colour pair.
function State:presentation_colors(cell)
  local foreground, background = cell.fg, cell.bg
  if self.modes.reverse_video then foreground, background = background, foreground end
  if self.minimum_contrast and foreground ~= background and not Contrast.is_drawing(cell) then
    foreground = Contrast.adjust(foreground, background, self.minimum_contrast, self.contrast_cache)
  end
  return foreground, background
end

function State:get(column, row)
  return self.active_screen:get(column, row)
end

function State:mark_changed(column, row)
  local index = self:index(column, row)
  local source = self.active_screen.rows[row]
  source.text_revision = (source.text_revision or 0) + 1
  self.damage:mark(index)
  self.text_damage:mark(index)
  self.stats.mutations = self.stats.mutations + 1
  self:invalidate_search()
end

function State:set_cell(column, row, cell)
  local target = self.active_screen:get(column, row)
  if same_cell(target, cell) then
    return false
  end
  copy_cell(target, cell)
  self:mark_changed(column, row)
  local counters = self.text_counters
  if counters then counters.cells_changed = (counters.cells_changed or 0) + 1 end
  return true
end

function State:mark_region(top, bottom)
  -- Full-width moves keep row contents and identities intact.
  self.row_motion_revision = (self.row_motion_revision or 0) + 1
  local first = top * self.columns
  local count = (bottom - top + 1) * self.columns
  self.damage:mark_range(first, count)
  self.text_damage:mark_range(first, count)
  self:invalidate_search()
end

function State:mark_rectangle(top, bottom, left, right)
  for row = top, bottom do
    local source = self.active_screen.rows[row]
    source.text_revision = (source.text_revision or 0) + 1
    local first = self:index(left, row)
    local count = right - left + 1
    self.damage:mark_range(first, count)
    self.text_damage:mark_range(first, count)
  end
  self:invalidate_search()
end

function State:horizontal_margins()
  if self.modes.left_right_margin then
    return self.active_screen.left_margin, self.active_screen.right_margin
  end
  return 0, self.columns - 1
end

function State:cursor_within_horizontal_margins(cursor)
  cursor = cursor or self.active_screen.cursor
  local left, right = self:horizontal_margins()
  return cursor.column >= left and cursor.column <= right
end

function State:horizontal_motion_bounds(cursor)
  cursor = cursor or self.active_screen.cursor
  local left, right = self:horizontal_margins()
  if cursor.column < left then left = 0 end
  if cursor.column > right then right = self.columns - 1 end
  return left, right
end

function State:write_right_boundary(cursor)
  cursor = cursor or self.active_screen.cursor
  local left, right = self:horizontal_margins()
  if cursor.column >= left and cursor.column <= right then return right end
  return self.columns - 1
end

function State:carriage_return_column(cursor)
  cursor = cursor or self.active_screen.cursor
  local left = self:horizontal_margins()
  if self.modes.origin or cursor.column >= left then return left end
  return 0
end

function State:sync_cursor_visibility()
  self.cursor.visible = self.modes.cursor_visible and self.history_offset == 0
end

function State:clear_grapheme_context()
  self.grapheme_context = nil
end

function State:set_cursor(column, row, preserve_grapheme_context)
  local cursor = self.active_screen.cursor
  local old_column, old_row = cursor.column, cursor.row
  cursor.column = clamp(column, 0, self.columns - 1)
  cursor.row = clamp(row, 0, self.rows - 1)
  cursor.pending_wrap = false
  if not preserve_grapheme_context then
    self:clear_grapheme_context()
  end
  self:sync_cursor_visibility()
  self.damage:mark(self:index(old_column, old_row))
  self.damage:mark(self:index(cursor.column, cursor.row))
end

function State:save_cursor()
  local cursor = self.active_screen.cursor
  self.active_screen.saved_cursor = {
    column = cursor.column,
    row = cursor.row,
    attributes = Attributes.copy(self.active_screen.attributes),
    hyperlink_id = self.active_screen.hyperlink_id,
    character_sets = copy_character_sets(self.character_sets),
  }
end

function State:restore_cursor()
  local saved = self.active_screen.saved_cursor
  self.active_screen.attributes = Attributes.copy(saved.attributes or Attributes.default())
  self.active_screen.hyperlink_id = saved.hyperlink_id
  if saved.character_sets then self.character_sets = copy_character_sets(saved.character_sets) end
  self:set_cursor(saved.column, saved.row)
end

-- Shared, not made for each scroll: LuaJIT does not compile code that creates a function.
local function erased_cell(state) return state:cell_from_attributes(" ") end
local function discard_row(state, screen, row)
  state:release_command_regions(row)
  state:release_kitty_placement_row(screen == state.primary and "primary" or "alternate", row)
end

-- Moves the top row of the main screen into the history.
local function keep_top_row(self, screen)
  local scrollback = self.scrollback
  -- History copies the row, so the screen reuses it and its cells.
  local evicted, used = scrollback:push(screen.rows[0])
  while evicted do
    self:release_command_regions(evicted)
    self:release_kitty_placement_row("primary", evicted)
    evicted = scrollback:trim()
  end
  screen:recycle_top_row(used or self.columns, self.default_cell)
end

function State:scroll_up(count)
  self:clear_grapheme_context()
  local screen = self.active_screen
  local top, bottom = screen.top_margin, screen.bottom_margin
  local left, right = self:horizontal_margins()
  count = clamp(count or 1, 1, bottom - top + 1)
  if left ~= 0 or right ~= self.columns - 1 then
    screen:scroll_rect_up(top, bottom, left, right, count, erased_cell)
    for row = top, bottom do self:normalize_row(row) end
    self:mark_rectangle(top, bottom, left, right)
    self.stats.mutations = self.stats.mutations + (bottom - top + 1) * (right - left + 1)
    return
  end
  if screen == self.primary and top == 0 and bottom == self.rows - 1 then
    for _ = 1, count do keep_top_row(self, screen) end
  else
    screen:scroll_up(top, bottom, count, discard_row)
  end
  self:mark_region(top, bottom)
  self.stats.mutations = self.stats.mutations + (bottom - top + 1) * self.columns
  self:reconcile_selection()
end

-- New bounds for the history and the width of ambiguous characters. A lower bound drops the oldest lines
-- now; the width counts for text written from now on, so what stands on the screen keeps its columns.
function State:configure_history(limit, memory_limit, ambiguous_width)
  local scrollback, regions = self.scrollback, self.command_regions
  if ambiguous_width and ambiguous_width ~= self.width_policy.ambiguous_width then
    self.width_policy = Width.normalize_policy({ ambiguous_width = ambiguous_width, private_use_width = self.width_policy.private_use_width })
    self:clear_grapheme_context()
  end
  if limit == scrollback.limit and memory_limit == scrollback.memory_limit then return end
  scrollback.limit, scrollback.memory_limit = limit, memory_limit
  scrollback:trim_chunks(function(counts) regions:release_rows(counts) end)
  local evicted = scrollback:trim()
  while evicted do
    self:release_command_regions(evicted)
    self:release_kitty_placement_row("primary", evicted)
    evicted = scrollback:trim()
  end
  self.history_offset = math.min(self.history_offset, scrollback:size())
  self:reconcile_selection()
end

-- Scroll by `completed` rows, `passing` of which never show: a flood writes them to
-- history or, where a scroll region or the alternate screen keeps none, nowhere.
-- It then fills the rows above the cursor's. See kiwi.terminal.flood.
function State:flood(source, completed, passing)
  local screen, lane, regions = self.active_screen, source.lane, self.command_regions
  local top, bottom, newest = screen.top_margin, screen.bottom_margin, self.next_line_id
  local shown = completed - passing
  lane.line_id, lane.region, lane.attached = screen.rows[bottom].line_id, regions:active_id() or 0, 0
  self:scroll_up(shown)
  if passing > 0 then
    if source.keeps then self.scrollback:flood(source, self.columns)
    else
      local region = regions.by_id[lane.region]
      if region then region.row_count = region.row_count + lane.passed end -- attached and released again
      source:skip()
    end
    for row = top, bottom do screen.rows[row].line_id = newest + completed - bottom + row end
    self.next_line_id = newest + completed
  end
  source:show(screen.rows, bottom - shown)
  if lane.attached > 0 then regions:attach_rows(lane.region, lane.attached) end
  if passing > 0 and source.keeps then
    self.scrollback:trim_chunks(function(counts) regions:release_rows(counts) end)
    local evicted = self.scrollback:trim()
    while evicted do
      self:release_command_regions(evicted)
      self:release_kitty_placement_row("primary", evicted)
      evicted = self.scrollback:trim()
    end
  end
  self:clear_grapheme_context()
end

function State:scroll_down(count)
  self:clear_grapheme_context()
  local screen = self.active_screen
  local top, bottom = screen.top_margin, screen.bottom_margin
  local left, right = self:horizontal_margins()
  count = clamp(count or 1, 1, bottom - top + 1)
  if left ~= 0 or right ~= self.columns - 1 then
    screen:scroll_rect_down(top, bottom, left, right, count, erased_cell)
    for row = top, bottom do self:normalize_row(row) end
    self:mark_rectangle(top, bottom, left, right)
    self.stats.mutations = self.stats.mutations + (bottom - top + 1) * (right - left + 1)
    return
  end
  screen:scroll_down(top, bottom, count, discard_row)
  self:mark_region(top, bottom)
  self.stats.mutations = self.stats.mutations + (bottom - top + 1) * self.columns
end

function State:index_line()
  local cursor = self.active_screen.cursor
  cursor.pending_wrap = false
  if cursor.row == self.active_screen.bottom_margin and self:cursor_within_horizontal_margins(cursor) then
    self:scroll_up(1)
  elseif cursor.row < self.rows - 1 then
    self:set_cursor(cursor.column, cursor.row + 1)
  end
end

function State:reverse_index()
  local cursor = self.active_screen.cursor
  cursor.pending_wrap = false
  if cursor.row == self.active_screen.top_margin and self:cursor_within_horizontal_margins(cursor) then
    self:scroll_down(1)
  elseif cursor.row > 0 then
    self:set_cursor(cursor.column, cursor.row - 1)
  end
end

function State:line_feed()
  if self.modes.newline then
    self:carriage_return()
  end
  self:index_line()
end

function State:carriage_return()
  local cursor = self.active_screen.cursor
  self:set_cursor(self:carriage_return_column(cursor), cursor.row)
end

function State:backspace()
  local cursor = self.active_screen.cursor
  local left, right = self:horizontal_margins()
  if cursor.column < left then left = 0 end
  local reverse_wrap = self.modes.autowrap and self.modes.reverse_wrap
  local count = reverse_wrap and cursor.pending_wrap and 0 or 1
  local column = cursor.column - count
  if column >= left then
    self:set_cursor(column, cursor.row)
    return
  end
  if not reverse_wrap then
    self:set_cursor(left, cursor.row)
    return
  end

  if cursor.column == left
    and self:cursor_within_horizontal_margins(cursor)
    and cursor.row >= self.active_screen.top_margin
    and cursor.row <= self.active_screen.bottom_margin
    and cursor.row == self.active_screen.top_margin then
    self:set_cursor(right, self.active_screen.bottom_margin)
    return
  end

  local width = right - left + 1
  local offset = width * cursor.row + column - left
  if offset < 0 then
    local length = width * self.rows
    offset = offset + (math.floor((-offset) / length) + 1) * length
  end
  self:set_cursor((offset % width) + left, math.floor(offset / width))
end

function State:tab()
  local cursor = self.active_screen.cursor
  local _, maximum = self:horizontal_margins()
  local target = maximum
  for column = cursor.column + 1, maximum do
    if self.tab_stops[column] then
      target = column
      break
    end
  end
  self:set_cursor(target, cursor.row)
end

function State:forward_tab(count)
  for _ = 1, count or 1 do self:tab() end
end

function State:back_tab(count)
  local cursor = self.active_screen.cursor
  local minimum = self.modes.origin and self:horizontal_margins() or 0
  for _ = 1, count or 1 do
    local target = minimum
    for column = cursor.column - 1, minimum, -1 do
      if self.tab_stops[column] then
        target = column
        break
      end
    end
    self:set_cursor(target, cursor.row)
  end
end

function State:current_grapheme_cluster()
  local context = self.grapheme_context
  if context == nil or context.screen ~= self.active_screen then return nil end
  local row = context.screen.rows[context.row]
  local cell = row and row.cells[context.column]
  if cell == nil or cell.continuation or cell.codepoints ~= context.codepoints then
    self:clear_grapheme_context()
    return nil
  end
  return cell, context
end

function State:continuation_cell(anchor_column)
  return self:cell_from_attributes("", { width = 0, continuation = true, anchor_column = anchor_column })
end

-- The second cell of the wide character just written at `column`, in its style.
function State:set_continuation(column, row)
  local anchor, target = self.active_screen:get(column, row), self.active_screen:get(column + 1, row)
  if target.continuation and target.anchor_column == column and target.glyph == "" and target.width == 0 and target.codepoints == nil and target.display_text == nil
    and target.fg == anchor.fg and target.bg == anchor.bg and target.fg_slot == anchor.fg_slot and target.bg_slot == anchor.bg_slot and target.flags == anchor.flags
    and target.underline_style == anchor.underline_style and target.underline_color == anchor.underline_color and target.underline_slot == anchor.underline_slot
    and target.hyperlink_id == anchor.hyperlink_id then return end
  target.glyph, target.fg, target.bg, target.fg_slot, target.bg_slot = "", anchor.fg, anchor.bg, anchor.fg_slot, anchor.bg_slot
  target.flags, target.codepoints, target.width, target.continuation, target.anchor_column = anchor.flags, nil, 0, true, column
  -- avoid adding storage for absent optional fields
  if target.underline_style ~= anchor.underline_style then target.underline_style = anchor.underline_style end
  if target.underline_color ~= anchor.underline_color then target.underline_color = anchor.underline_color end
  if target.underline_slot ~= anchor.underline_slot then target.underline_slot = anchor.underline_slot end
  if target.display_text ~= nil then target.display_text = nil end
  if target.hyperlink_id ~= anchor.hyperlink_id then target.hyperlink_id = anchor.hyperlink_id end
  self:mark_changed(column + 1, row)
  local counters = self.text_counters
  if counters then counters.cells_changed = (counters.cells_changed or 0) + 1 end
end

function State:clear_cluster_at(column, row)
  local screen = self.active_screen
  local cell = screen:get(column, row)
  local anchor_column = cell.continuation and cell.anchor_column or column
  local anchor = screen:get(anchor_column, row)
  if anchor.continuation then
    self:set_cell(column, row, self.default_cell)
    return
  end
  local width = anchor.width
  self:set_cell(anchor_column, row, self.default_cell)
  if width == 2 and anchor_column + 1 < self.columns then
    self:set_cell(anchor_column + 1, row, self.default_cell)
  end
end

function State:prepare_cluster_write(width)
  local screen = self.active_screen
  local cursor = screen.cursor
  if cursor.pending_wrap then
    if self.modes.autowrap then
      screen.rows[cursor.row].wrapped = true
      self:carriage_return()
      self:index_line()
      cursor = screen.cursor
    end
    cursor.pending_wrap = false
  end
  local right = self:write_right_boundary(cursor)
  if width == 2 and right == 0 then
    self.stats.text.width_change_clamped = self.stats.text.width_change_clamped + 1
    width = 1
  elseif width == 2 and cursor.column == right then
    if self.modes.autowrap then
      screen.rows[cursor.row].wrapped = true
      self:carriage_return()
      self:index_line()
      cursor = screen.cursor
      right = self:write_right_boundary(cursor)
    else
      self.stats.text.width_change_clamped = self.stats.text.width_change_clamped + 1
      width = 1
    end
  end
  if self.modes.insert then
    self:insert_characters(1)
  end
  return cursor, width
end

-- `known` is the width of a character whose class says so, which spares looking it up.
function State:write_new_cluster(glyph, codepoint, gcb, known)
  self:clear_grapheme_context()
  local codepoints = unicode_clusters:intern(glyph, nil, codepoint)
  local counters = self.text_counters
  if counters then
    counters.unicode_property_lookups = (counters.unicode_property_lookups or 0) + 1
    counters.width_policy_calls = (counters.width_policy_calls or 0) + 1
    counters.clusters_created = (counters.clusters_created or 0) + 1
  end
  local leading = gcb == Properties.grapheme_break.extend
    or gcb == Properties.grapheme_break.zwj
    or gcb == Properties.grapheme_break.spacing_mark
  local display_text = leading and Utf8.encode(0x25cc) .. glyph or nil
  local placeholder = codepoint == KittyPlaceholders.codepoint and self.kitty_graphics.unicode_placeholders
  local cursor, width = self:prepare_cluster_write(placeholder and 1 or known or Width.columns(codepoints, self.width_policy))
  local column, row = cursor.column, cursor.row
  self:attach_active_command_region(self.active_screen.rows[row])
  local occupied = self.active_screen:get(column, row)
  if occupied.continuation or occupied.width == 2 then self:clear_cluster_at(column, row) end
  if width == 2 and column + 1 < self.columns then
    local next_cell = self.active_screen:get(column + 1, row)
    if next_cell.continuation or next_cell.width == 2 then self:clear_cluster_at(column + 1, row) end
  end
  self:set_print_cell(column, row, glyph, codepoints, width, display_text)
  if width == 2 and column + 1 < self.columns then self:set_continuation(column, row) end
  local context = self.grapheme_context_storage
  context.screen = self.active_screen
  context.row = row
  context.column = column
  -- set_cell keeps the existing array when repainting identical contents.
  -- Track that stored array so a following combining mark can still extend it.
  context.codepoints = self.active_screen:get(column, row).codepoints
  context.last_gcb = gcb
  self.grapheme_context = context
  local right = self:write_right_boundary(cursor)
  if column + width - 1 == right then
    self:set_cursor(right, row, true)
    cursor.pending_wrap = true
  else
    self:set_cursor(column + width, row, true)
  end
end

function State:extend_grapheme_cluster(cell, context, glyph, codepoint, gcb)
  local text = cell.glyph .. glyph
  local codepoints = unicode_clusters:intern(text, context.codepoints, codepoint)
  local old_width = cell.width
  local placeholder = codepoints[1] == KittyPlaceholders.codepoint and self.kitty_graphics.unicode_placeholders
  local new_width = placeholder and 1 or Width.columns(codepoints, self.width_policy)
  local counters = self.text_counters
  if counters then
    counters.unicode_property_lookups = (counters.unicode_property_lookups or 0) + 1
    counters.width_policy_calls = (counters.width_policy_calls or 0) + 1
    counters.clusters_extended = (counters.clusters_extended or 0) + 1
  end
  local updated = Cell.clone(cell)
  updated.glyph = text
  updated.codepoints = codepoints
  if cell.display_text ~= nil then updated.display_text = cell.display_text .. glyph end
  local column, row = context.column, context.row
  local cursor = self.active_screen.cursor
  if old_width == 1 and new_width == 2 then
    local right = self:write_right_boundary({ column = column })
    local next_cell = column + 1 <= right and self.active_screen:get(column + 1, row) or nil
    if next_cell and next_cell.glyph == " " and not next_cell.continuation then
      updated.width = 2
      self:set_cell(column, row, updated)
      self:set_cell(column + 1, row, self:continuation_cell(column))
      if cursor.row == row and cursor.column == column + 1 then
        self:set_cursor(math.min(right, column + 2), row, true)
        cursor.pending_wrap = column + 1 == right
      end
    else
      self.stats.text.width_change_clamped = self.stats.text.width_change_clamped + 1
      self:set_cell(column, row, updated)
    end
  elseif old_width == 2 and new_width == 1 then
    updated.width = 1
    self:set_cell(column, row, updated)
    self:set_cell(column + 1, row, self:blank_cell())
    if cursor.row == row and (cursor.column == column + 2 or cursor.pending_wrap) then
      self:set_cursor(column + 1, row, true)
    end
  else
    self:set_cell(column, row, updated)
  end
  context.codepoints = codepoints
  context.last_gcb = gcb
  self.grapheme_context = context
end

function State:write_ascii_cluster(glyph, codepoint)
  self:clear_grapheme_context()
  local counters = self.text_counters
  if counters then
    counters.ascii_fast_path = (counters.ascii_fast_path or 0) + 1
    counters.clusters_created = (counters.clusters_created or 0) + 1
  end
  local cursor = self:prepare_cluster_write(1)
  local column, row = cursor.column, cursor.row
  self:attach_active_command_region(self.active_screen.rows[row])
  local occupied = self.active_screen:get(column, row)
  if occupied.continuation or occupied.width == 2 then self:clear_cluster_at(column, row) end
  local codepoints = ascii_codepoints[codepoint]
  self:set_ascii_cell(column, row, glyph, codepoints)
  local context = self.grapheme_context_storage
  context.screen = self.active_screen
  context.row = row
  context.column = column
  context.codepoints = codepoints
  context.last_gcb = GCB.other
  self.grapheme_context = context
  if column == self:write_right_boundary(cursor) then
    cursor.pending_wrap = true
  else
    self:set_cursor(column + 1, row, true)
  end
end

function State:write_codepoint(glyph, codepoint)
  codepoint = codepoint or Utf8.decode_one(glyph)
  local character_set = self.character_sets[self.character_sets.gl]
  local translation
  if character_set == "dec_special_graphics" then
    translation = dec_special_graphics[glyph]
  elseif character_set == "uk" then
    translation = uk_character_set[glyph]
  end
  if translation then
    glyph = translation
    codepoint = Utf8.decode_one(glyph)
  end
  local counters = self.text_counters
  if counters then counters.unicode_scalars = (counters.unicode_scalars or 0) + 1 end
  local context = self.grapheme_context
  if codepoint >= 0x20 and codepoint <= 0x7e and (context == nil or context.last_gcb ~= GCB.prepend) then
    self:write_ascii_cluster(glyph, codepoint)
    self.last_print_glyph, self.last_print_codepoint = glyph, codepoint
    return
  end
  if not counters and (context == nil or context.last_gcb == GCB.other or context.last_gcb == GCB.lv or context.last_gcb == GCB.lvt) then
    local policy = self.width_policy
    if self.class_policy ~= policy then self.class_policy, self.classes = policy, CharacterClass.table(policy) end
    local class = self.classes[codepoint]
    if class <= 2 then -- neither side joins
      self:write_new_cluster(glyph, codepoint, codepoint >= 0xac00 and codepoint <= 0xd7a3 and Properties.gcb(codepoint) or GCB.other, class)
      self.last_print_glyph, self.last_print_codepoint = glyph, codepoint
      return
    end
  end
  local cell, context = self:current_grapheme_cluster()
  local gcb = Properties.gcb(codepoint)
  if cell and not Grapheme.should_break(context.codepoints, codepoint, context.last_gcb, gcb) then
    if counters then counters.grapheme_boundary_checks = (counters.grapheme_boundary_checks or 0) + 1 end
    if #context.codepoints < self.max_cluster_codepoints then
      self:extend_grapheme_cluster(cell, context, glyph, codepoint, gcb)
      self.last_print_glyph, self.last_print_codepoint = glyph, codepoint
      return
    end
    self.stats.text.over_limit_clusters = self.stats.text.over_limit_clusters + 1
  end
  self:write_new_cluster(glyph, codepoint, gcb)
  self.last_print_glyph, self.last_print_codepoint = glyph, codepoint
end

-- Printable ASCII between two controls, a row at a time. It must leave the same
-- cells, damage and cursor as writing each character alone.
function State:write_ascii_run(bytes, first, last)
  local context = self.grapheme_context
  if self.text_counters or self.modes.insert or self.character_sets[self.character_sets.gl] ~= "ascii"
    or (context and context.last_gcb == GCB.prepend) then
    for index = first, last do
      local codepoint = bytes:byte(index)
      self:write_codepoint(ascii_glyphs[codepoint], codepoint)
    end
    return
  end
  self:clear_grapheme_context()
  local screen = self.active_screen
  local foreground, background, flags, foreground_slot, background_slot, underline_style, underline_color, underline_slot = Attributes.resolve(screen.attributes, self.colors)
  local hyperlink_id = screen.hyperlink_id
  if hyperlink_id ~= nil then flags = flags + Attributes.flags.hyperlink end
  local index, stats, column, row = first, self.stats, nil, nil
  while index <= last do
    local cursor = self:prepare_cluster_write(1)
    column, row = cursor.column, cursor.row
    local right, left = self:write_right_boundary(cursor), self:horizontal_margins()
    if column < left then right = left - 1 end -- the right margin applies once inside
    local count = math.min(last - index + 1, right - column + 1)
    local source = screen.rows[row]
    self:attach_active_command_region(source)
    local changed, run = 0, 0
    local base = self:index(0, row)
    for offset = 0, count - 1 do
      local position, codepoint = column + offset, bytes:byte(index + offset)
      local target, glyph = screen:get(position, row), ascii_glyphs[codepoint]
      if target.continuation or target.width == 2 then self:clear_cluster_at(position, row) end
      if target.glyph == glyph and target.fg == foreground and target.bg == background
        and target.fg_slot == foreground_slot and target.bg_slot == background_slot and target.flags == flags
        and target.width == 1 and target.codepoints == ascii_codepoints[codepoint]
        and target.underline_style == underline_style and target.underline_color == underline_color and target.underline_slot == underline_slot
        and target.continuation == nil and target.anchor_column == nil and target.display_text == nil and target.hyperlink_id == hyperlink_id then
        if run > 0 then self.text_damage:mark_range(base + position - run, run); run = 0 end
      else
        target.glyph, target.fg, target.bg, target.fg_slot, target.bg_slot = glyph, foreground, background, foreground_slot, background_slot
        target.flags, target.codepoints, target.width = flags, ascii_codepoints[codepoint], 1
        -- avoid adding storage for absent optional fields
        if target.underline_style ~= underline_style then target.underline_style = underline_style end
        if target.underline_color ~= underline_color then target.underline_color = underline_color end
        if target.underline_slot ~= underline_slot then target.underline_slot = underline_slot end
        if target.continuation ~= nil then target.continuation = nil end
        if target.anchor_column ~= nil then target.anchor_column = nil end
        if target.display_text ~= nil then target.display_text = nil end
        if target.hyperlink_id ~= hyperlink_id then target.hyperlink_id = hyperlink_id end
        changed, run = changed + 1, run + 1
      end
    end
    if run > 0 then self.text_damage:mark_range(base + column + count - run, run) end
    if changed > 0 then
      source.text_revision = (source.text_revision or 0) + changed
      stats.mutations = stats.mutations + changed
      self:invalidate_search()
    end
    if changed > 0 or count > 1 or column ~= right then self.damage:mark_range(base + column, count) end -- else the cursor stays too
    index, column = index + count, column + count - 1
    if column < right or column < left then self:set_cursor(column + 1, row, true)
    else
      if right ~= cursor.column then self:set_cursor(right, row, true) end
      cursor.pending_wrap = true
    end
  end
  local codepoint = bytes:byte(last)
  context = self.grapheme_context_storage
  context.screen, context.row, context.column, context.codepoints, context.last_gcb = screen, row, column, ascii_codepoints[codepoint], GCB.other
  self.grapheme_context = context
  self.last_print_glyph, self.last_print_codepoint = ascii_glyphs[codepoint], codepoint
end

function State:repeat_last_print(count)
  local glyph, codepoint = self.last_print_glyph, self.last_print_codepoint
  if glyph == nil then return false end
  count = math.min(count or 1, self.max_repeat)
  for _ = 1, count do self:write_codepoint(glyph, codepoint) end
  return true
end

function State:erase_cell(column, row, selective)
  if selective and bit.band(self:get(column, row).flags, Attributes.flags.protected) ~= 0 then
    return false
  end
  self:clear_grapheme_context()
  self:clear_cluster_at(column, row)
  return self:set_cell(column, row, self:cell_from_attributes(" "))
end

-- What erase_cell does to each of these cells, with the same damage and count of
-- changes: a cell is blanked first, and then takes the style if there is one.
function State:erase_cells(row, first, last)
  self:clear_grapheme_context()
  local source, blank, erased = self.active_screen.rows[row], self.default_cell, self:cell_from_attributes(" ")
  local cells, styled = source.cells, not same_cell(blank, erased)
  local fg, bg, fg_slot, bg_slot = blank.fg, blank.bg, blank.fg_slot, blank.bg_slot
  local base, changed, run, column = self:index(0, row), 0, 0, first
  while column <= last do
    local cell = cells[column]
    if cell.continuation or cell.width == 2 then -- its other half may be outside
      if run > 0 then self.damage:mark_range(base + column - run, run); self.text_damage:mark_range(base + column - run, run); run = 0 end
      self:clear_cluster_at(column, row)
      cell = cells[column]
    end
    local was_blank = cell.glyph == " " and cell.codepoints == nil and cell.fg == fg and cell.bg == bg and cell.flags == 0 and cell.fg_slot == fg_slot and cell.bg_slot == bg_slot
      and cell.width == 1 and cell.underline_style == nil and cell.underline_color == nil and cell.underline_slot == nil and cell.hyperlink_id == nil and cell.display_text == nil
    if styled or not was_blank then
      copy_cell(cell, erased)
      changed, run = changed + (was_blank and 0 or 1) + (styled and 1 or 0), run + 1
    elseif run > 0 then self.damage:mark_range(base + column - run, run); self.text_damage:mark_range(base + column - run, run); run = 0 end
    column = column + 1
  end
  if run > 0 then self.damage:mark_range(base + column - run, run); self.text_damage:mark_range(base + column - run, run) end
  if changed > 0 then
    source.text_revision = (source.text_revision or 0) + changed
    self.stats.mutations = self.stats.mutations + changed
    self:invalidate_search()
  end
end

-- A row erased to its end no longer continues on the next one.
function State:erase_span(row, first, last, selective)
  if selective or self.text_counters or first > last then
    for column = first, last do self:erase_cell(column, row, selective) end
  else self:erase_cells(row, first, last) end
  if last == self.columns - 1 and not selective then self.active_screen.rows[row].wrapped = false end
end

function State:erase_in_line(mode, selective)
  local cursor = self.active_screen.cursor
  local first, last = cursor.column, self.columns - 1
  if mode == 1 then
    first, last = 0, cursor.column
  elseif mode == 2 then
    first, last = 0, self.columns - 1
  end
  self:erase_span(cursor.row, first, last, selective)
  cursor.pending_wrap = false
end

function State:erase_in_display(mode, selective)
  local cursor = self.active_screen.cursor
  -- Xterm ED 3 erases saved lines, leaving the screen and cursor intact.
  if mode == 3 then
    self:clear_scrollback()
    return
  end
  if mode == 2 then
    for row = 0, self.rows - 1 do self:erase_span(row, 0, self.columns - 1, selective) end
  elseif mode == 1 then
    for row = 0, cursor.row do
      self:erase_span(row, 0, row == cursor.row and cursor.column or self.columns - 1, selective)
    end
  else
    for row = cursor.row, self.rows - 1 do
      self:erase_span(row, row == cursor.row and cursor.column or 0, self.columns - 1, selective)
    end
  end
  if not selective and mode == 2 then self:clear_visible_kitty_placements() end
  cursor.pending_wrap = false
end

function State:set_character_protection(action)
  if #action.parameters > 1 then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  local mode = action.parameters[1] or 0
  if mode == 0 or mode == 2 then
    self.active_screen.attributes.protected = false
  elseif mode == 1 then
    self.active_screen.attributes.protected = true
  else
    self:record_unknown("csi", csi_detail(action))
  end
end

function State:erase_characters(count)
  local cursor = self.active_screen.cursor
  local last = math.min(self.columns - 1, cursor.column + (count or 1) - 1)
  if last >= cursor.column then self:erase_cells(cursor.row, cursor.column, last) end
  cursor.pending_wrap = false
end

function State:normalize_row(row_index)
  local row = self.active_screen.rows[row_index]
  for column = 0, self.columns - 1 do
    local cell = row.cells[column]
    if cell.continuation then
      local anchor = column > 0 and row.cells[column - 1] or nil
      if anchor == nil or anchor.continuation or anchor.width ~= 2 then
        self:set_cell(column, row_index, self:blank_cell())
      elseif cell.anchor_column ~= column - 1 then
        self:set_cell(column, row_index, {
          glyph = "",
          fg = anchor.fg,
          bg = anchor.bg,
          fg_slot = anchor.fg_slot,
          bg_slot = anchor.bg_slot,
          underline_style = anchor.underline_style,
          underline_color = anchor.underline_color,
          underline_slot = anchor.underline_slot,
          flags = anchor.flags,
          width = 0,
          continuation = true,
          anchor_column = column - 1,
          hyperlink_id = anchor.hyperlink_id,
        })
      end
    elseif cell.width == 2 then
      if column == self.columns - 1 then
        self:set_cell(column, row_index, {
          glyph = cell.glyph,
          fg = cell.fg,
          bg = cell.bg,
          fg_slot = cell.fg_slot,
          bg_slot = cell.bg_slot,
          underline_style = cell.underline_style,
          underline_color = cell.underline_color,
          underline_slot = cell.underline_slot,
          flags = cell.flags,
          codepoints = cell.codepoints,
          width = 1,
          display_text = cell.display_text,
          hyperlink_id = cell.hyperlink_id,
        })
      else
        local next_cell = row.cells[column + 1]
        if not next_cell.continuation or next_cell.anchor_column ~= column then
          self:set_cell(column + 1, row_index, {
            glyph = "",
            fg = cell.fg,
            bg = cell.bg,
            fg_slot = cell.fg_slot,
            bg_slot = cell.bg_slot,
            underline_style = cell.underline_style,
            underline_color = cell.underline_color,
            underline_slot = cell.underline_slot,
            flags = cell.flags,
            width = 0,
            continuation = true,
            anchor_column = column,
            hyperlink_id = cell.hyperlink_id,
          })
        end
      end
    end
  end
end

function State:normalize_screen(screen)
  local previous = self.active_screen
  self.active_screen = screen
  for row = 0, self.rows - 1 do
    self:normalize_row(row)
  end
  self.active_screen = previous
end

function State:insert_characters(count)
  self:clear_grapheme_context()
  local cursor = self.active_screen.cursor
  local left, right = self:horizontal_margins()
  if cursor.column < left or cursor.column > right then
    cursor.pending_wrap = false
    return
  end
  local row = self.active_screen.rows[cursor.row]
  count = math.min(count or 1, right - cursor.column + 1)
  for column = right, cursor.column + count, -1 do
    copy_cell(row.cells[column], row.cells[column - count])
  end
  for column = cursor.column, cursor.column + count - 1 do
    copy_cell(row.cells[column], self:cell_from_attributes(" "))
  end
  self:normalize_row(cursor.row)
  local first = self:index(cursor.column, cursor.row)
  local count = right - cursor.column + 1
  row.text_revision = (row.text_revision or 0) + 1
  self.damage:mark_range(first, count)
  self.text_damage:mark_range(first, count)
  cursor.pending_wrap = false
end

function State:delete_characters(count)
  self:clear_grapheme_context()
  local cursor = self.active_screen.cursor
  local left, right = self:horizontal_margins()
  if cursor.column < left or cursor.column > right then return end
  local row = self.active_screen.rows[cursor.row]
  count = math.min(count or 1, right - cursor.column + 1)
  for column = cursor.column, right - count do
    copy_cell(row.cells[column], row.cells[column + count])
  end
  for column = right - count + 1, right do
    copy_cell(row.cells[column], self:cell_from_attributes(" "))
  end
  self:normalize_row(cursor.row)
  local first = self:index(cursor.column, cursor.row)
  local count = right - cursor.column + 1
  row.text_revision = (row.text_revision or 0) + 1
  self.damage:mark_range(first, count)
  self.text_damage:mark_range(first, count)
  cursor.pending_wrap = false
end

function State:insert_lines(count)
  self:clear_grapheme_context()
  local cursor = self.active_screen.cursor
  local left, right = self:horizontal_margins()
  if cursor.row < self.active_screen.top_margin or cursor.row > self.active_screen.bottom_margin
    or cursor.column < left or cursor.column > right then
    return
  end
  local bottom = self.active_screen.bottom_margin
  count = clamp(count or 1, 1, bottom - cursor.row + 1)
  if left == 0 and right == self.columns - 1 then
    self.active_screen:scroll_down(cursor.row, bottom, count, discard_row)
    self:mark_region(cursor.row, bottom)
  else
    self.active_screen:scroll_rect_down(cursor.row, bottom, left, right, count, erased_cell)
    for row = cursor.row, bottom do self:normalize_row(row) end
    self:mark_rectangle(cursor.row, bottom, left, right)
  end
  self:set_cursor(left, cursor.row)
end

function State:delete_lines(count)
  self:clear_grapheme_context()
  local cursor = self.active_screen.cursor
  local left, right = self:horizontal_margins()
  if cursor.row < self.active_screen.top_margin or cursor.row > self.active_screen.bottom_margin
    or cursor.column < left or cursor.column > right then
    return
  end
  local bottom = self.active_screen.bottom_margin
  count = clamp(count or 1, 1, bottom - cursor.row + 1)
  if left == 0 and right == self.columns - 1 then
    self.active_screen:scroll_up(cursor.row, bottom, count, discard_row)
    self:mark_region(cursor.row, bottom)
  else
    self.active_screen:scroll_rect_up(cursor.row, bottom, left, right, count, erased_cell)
    for row = cursor.row, bottom do self:normalize_row(row) end
    self:mark_rectangle(cursor.row, bottom, left, right)
  end
  self:set_cursor(left, cursor.row)
end

function State:set_margins(top, bottom)
  if top == nil or top == 0 then top = 1 end
  if bottom == nil or bottom == 0 then bottom = self.rows end
  if top < 1 or bottom > self.rows or top >= bottom then
    return false
  end
  self.active_screen.top_margin = top - 1
  self.active_screen.bottom_margin = bottom - 1
  local left = self:horizontal_margins()
  self:set_cursor(self.modes.origin and left or 0, self.modes.origin and self.active_screen.top_margin or 0)
  return true
end

function State:reset_horizontal_margins(screen)
  screen = screen or self.active_screen
  screen.left_margin = 0
  screen.right_margin = self.columns - 1
end

function State:set_left_right_margins(left, right)
  if not self.modes.left_right_margin then return false end
  if left == nil or left == 0 then left = 1 end
  if right == nil or right == 0 then right = self.columns end
  if left < 1 or right > self.columns or left >= right then return false end
  local screen = self.active_screen
  screen.left_margin = left - 1
  screen.right_margin = right - 1
  self:clear_grapheme_context()
  self:set_cursor(self.modes.origin and screen.left_margin or 0, self.modes.origin and screen.top_margin or 0)
  return true
end

function State:move_cursor(row, column)
  row = row or 1
  column = column or 1
  if self.modes.origin then
    row = clamp(self.active_screen.top_margin + row - 1, self.active_screen.top_margin, self.active_screen.bottom_margin)
    column = clamp(self.active_screen.left_margin + column - 1, self.active_screen.left_margin, self.active_screen.right_margin)
    self:set_cursor(column, row)
    return
  end
  self:set_cursor(column - 1, row - 1)
end

function State:move_relative(row_delta, column_delta)
  local cursor = self.active_screen.cursor
  local minimum_row = self.modes.origin and self.active_screen.top_margin or 0
  local maximum_row = self.modes.origin and self.active_screen.bottom_margin or self.rows - 1
  local minimum_column, maximum_column = self:horizontal_motion_bounds(cursor)
  self:set_cursor(clamp(cursor.column + column_delta, minimum_column, maximum_column), clamp(cursor.row + row_delta, minimum_row, maximum_row))
end

function State:set_tab_stop()
  self.tab_stops[self.active_screen.cursor.column] = true
end

function State:clear_tab_stops(mode)
  if mode == 0 then
    self.tab_stops[self.active_screen.cursor.column] = nil
  elseif mode == 3 then
    self.tab_stops = {}
  end
end

function State:switch_alternate(enable, save_cursor)
  self:clear_grapheme_context()
  if self.modes.clipboard_paste_events then self:emit_effect("clipboard_paste_cancel", {}) end
  if enable then
    if save_cursor then
      self.primary.saved_cursor = {
        column = self.primary.cursor.column,
        row = self.primary.cursor.row,
        attributes = Attributes.copy(self.primary.attributes),
        hyperlink_id = self.primary.hyperlink_id,
        character_sets = copy_character_sets(self.character_sets),
      }
    end
    self.active_screen = self.alternate
    self.cursor = self.active_screen.cursor
    self.history_offset = 0
    self.history_fraction = nil
    if save_cursor then
      self:clear_kitty_placement_scope("alternate")
      self.alternate = self:new_screen()
      self.alternate.attributes = Attributes.default()
      self.active_screen = self.alternate
      self.cursor = self.active_screen.cursor
    end
  else
    self.active_screen = self.primary
    self.cursor = self.primary.cursor
    if save_cursor then
      self:restore_cursor()
    end
  end
  self:sync_keyboard_flags()
  self:reconcile_selection()
  self:sync_cursor_visibility()
  self.damage:mark_all()
  self.text_damage:mark_all()
end

function State:set_history_position(offset, fraction)
  if offset == self.history_offset and fraction == self.history_fraction then return false end
  local changed_rows = offset ~= self.history_offset
  self.history_offset, self.history_fraction = offset, fraction
  self.command_region_navigation = nil
  self:sync_cursor_visibility()
  if changed_rows then
    self.damage:mark_all()
    self.text_damage:mark_all()
  end
  return true
end

function State:scroll_history(lines)
  if self.active_screen ~= self.primary then return false end
  local offset = clamp(self:view_offset() + lines, 0, self:view_history_size())
  return self:set_history_position(Folds.document_offset(self, offset), nil)
end

-- Make a document row the top one, or as near as the history allows.
function State:show_row(index)
  local offset = clamp(self.scrollback:size() + 1 - index, 0, self.scrollback:size())
  return self:set_history_position(self.scrollback:size() + 1 - Folds.top(self, offset), nil)
end

function State:scroll_history_precisely(delta)
  if self.active_screen ~= self.primary then return false end
  local position = clamp(self:view_offset() + (self.history_fraction or 0) + delta, 0, self:view_history_size())
  local offset = math.floor(position + 1e-9)
  local fraction = position - offset
  return self:set_history_position(Folds.document_offset(self, offset), fraction > 1e-9 and fraction or nil)
end

function State:pop_responses()
  local responses = self.responses
  self.responses = {}
  return responses
end

function State:emit_effect(kind, value)
  if self.effect_sink then self.effect_sink(kind, value) end
end

function State:respond(value)
  assert(type(value) == "string", "terminal response must be a byte string")
  if self.queue_responses then self.responses[#self.responses + 1] = value end
  self:emit_effect("write_pty", { bytes = value })
end

function State:record_unknown(family, detail)
  self.stats.unknown[family] = (self.stats.unknown[family] or 0) + 1
  if #self.stats.unknown_samples < 16 then
    self.stats.unknown_samples[#self.stats.unknown_samples + 1] = {
      family = family,
      count = self.stats.unknown[family],
      detail = detail,
    }
  end
  self:emit_effect("unknown_sequence", { family = family, detail = detail })
end

function State:reset()
  self.command_table = nil
  self:clear_grapheme_context()
  self.kitty_placements:clear()
  self.kitty_graphics:clear()
  self.widgets = nil
  self.primary = self:new_screen()
  self.alternate = self:new_screen()
  self.primary.attributes = Attributes.default()
  self.alternate.attributes = Attributes.default()
  self.active_screen = self.primary
  self.cursor = self.primary.cursor
  self.character_sets = { g0 = "ascii", g1 = "ascii", gl = "g0" }
  self.modes.autowrap = true
  self.modes.origin = false
  self.modes.left_right_margin = false
  self.modes.insert = false
  self.modes.newline = false
  self.modes.cursor_visible = true
  self:reset_cursor_style()
  self.modes.cursor_blink = true
  self.modes.application_cursor = false
  self.modes.application_keypad = false
  self.modes.application_escape = false
  self.modes.color_scheme_reporting = false
  self.modes.backarrow = false
  self.modes.reverse_video = false
  self.modes.reverse_wrap = false
  self.modes.bracketed_paste = false
  self:set_clipboard_paste_events(false)
  self.modes.synchronized_output = false
  self.modes.visibility_reporting = false
  self.modes.mouse_tracking = "none"
  self.modes.mouse_x10 = false
  self.modes.mouse_normal = false
  self.modes.mouse_button = false
  self.modes.mouse_any = false
  self.modes.mouse_utf8 = false
  self.modes.mouse_sgr = false
  self.modes.mouse_pixels = false
  self.modes.mouse_urxvt = false
  self.modes.mouse_protocol = "x10"
  self.modes.alternate_scroll = false
  self.modes.focus_reporting = false
  self.modes.mouse_shift_escape = nil
  self.modes.mouse_generation = self.modes.mouse_generation + 1
  self.modes.keyboard_flags = 0
  self.modes.modify_other_keys = 0
  self.saved_private_modes = {}
  self:reset_tab_stops()
  self.scrollback:clear()
  local had_current_directory = self.shell.current_directory ~= nil
  self.shell:clear()
  if had_current_directory then self:emit_effect("pwd_changed", { cleared = true }) end
  self.command_regions:clear()
  self.restored_commands = nil
  self.command_region_navigation = nil
  self.hyperlinks = {}
  self.hyperlink_ids = {}
  self.next_hyperlink_id = 0
  self.title = nil
  self.icon_title = nil
  self.title_stacks = { icon = {}, window = {} }
  self.user_vars, self.user_var_count = {}, 0
  if self.program_status:clear() then self:emit_effect("program_status_changed", {}) end
  self:set_progress_report(nil)
  self:set_pointer_shape("default")
  self.last_print_glyph, self.last_print_codepoint = nil, nil
  self:clear_selection()
  self:clear_search()
  self.history_offset = 0
  self.history_fraction = nil
  self:sync_cursor_visibility()
  self.damage:mark_all()
  self.text_damage:mark_all()
end

function State:soft_reset()
  self:clear_grapheme_context()
  self.active_screen.attributes = Attributes.default()
  self.active_screen.hyperlink_id = nil
  self.active_screen.keyboard_flags = 0
  self.active_screen.keyboard_stack = {}
  self.modes.application_cursor = false
  self.modes.application_keypad = false
  self.modes.application_escape = false
  self.modes.color_scheme_reporting = false
  self.modes.backarrow = false
  self.modes.reverse_video = false
  self.modes.reverse_wrap = false
  self.modes.autowrap = true
  self.modes.origin = false
  self.modes.left_right_margin = false
  self.modes.insert = false
  self.modes.newline = false
  self.modes.cursor_visible = true
  self:reset_cursor_style()
  self.modes.cursor_blink = true
  self.modes.bracketed_paste = false
  self:set_clipboard_paste_events(false)
  self.modes.synchronized_output = false
  self.modes.visibility_reporting = false
  self.modes.mouse_tracking = "none"
  self.modes.mouse_x10 = false
  self.modes.mouse_normal = false
  self.modes.mouse_button = false
  self.modes.mouse_any = false
  self.modes.mouse_utf8 = false
  self.modes.mouse_sgr = false
  self.modes.mouse_pixels = false
  self.modes.mouse_urxvt = false
  self.modes.mouse_protocol = "x10"
  self.modes.alternate_scroll = false
  self.modes.focus_reporting = false
  self.modes.modify_other_keys = 0
  self.modes.mouse_generation = self.modes.mouse_generation + 1
  self.saved_private_modes = {}
  self.active_screen.top_margin = 0
  self.active_screen.bottom_margin = self.rows - 1
  self:reset_horizontal_margins(self.primary)
  self:reset_horizontal_margins(self.alternate)
  self:set_cursor(0, 0)
  self:sync_keyboard_flags()
  self:sync_cursor_visibility()
  self.last_print_glyph, self.last_print_codepoint = nil, nil
  self.damage:mark_all()
  self.text_damage:mark_all()
end

function State:screen_alignment_test()
  self:clear_grapheme_context()
  self.modes.origin = false
  self.active_screen.top_margin = 0
  self.active_screen.bottom_margin = self.rows - 1
  self:reset_horizontal_margins()
  for row = 0, self.rows - 1 do
    for column = 0, self.columns - 1 do
      self:set_cell(column, row, self:cell_from_attributes("E", { codepoints = ascii_codepoints[string.byte("E")], width = 1 }))
    end
    self.active_screen.rows[row].wrapped = false
  end
  self:set_cursor(0, 0)
  self.last_print_glyph, self.last_print_codepoint = "E", string.byte("E")
end

function State:is_reflow_blank(cell)
  return cell.glyph == " "
    and not cell.continuation
    and (cell.width == nil or cell.width == 1)
    and cell.codepoints == nil
    and cell.display_text == nil
    and cell.hyperlink_id == nil
    and cell.flags == 0
    and cell.underline_color == nil
    and cell.fg_slot == self.default_cell.fg_slot
    and cell.bg_slot == self.default_cell.bg_slot
    and (cell.fg_slot ~= nil or cell.fg == self.default_cell.fg)
    and (cell.bg_slot ~= nil or cell.bg == self.default_cell.bg)
end

function State:merge_reflow_row_metadata(target, source)
  if source.command_regions_truncated then target.command_regions_truncated = true end
  for _, id in ipairs(source.command_region_ids or {}) do
    local ids = target.command_region_ids
    if ids == nil then
      ids = {}
      target.command_region_ids = ids
    end
    local present = false
    for _, existing in ipairs(ids) do
      if existing == id then
        present = true
        break
      end
    end
    if not present then
      if #ids < self.command_regions.row_reference_limit then
        ids[#ids + 1] = id
      else
        target.command_regions_truncated = true
        self.command_regions:mark_row_reference_overflow(id)
      end
    end
  end
end

local function row_fits(self, row, columns)
  if row.wrapped then return false end
  for column = columns, self.columns - 1 do
    if not self:is_reflow_blank(row.cells[column]) then return false end
  end
  return true
end

function State:can_keep_primary_rows_on_resize(columns, rows)
  if rows ~= self.rows then return false end
  local primary = self.primary
  if primary.cursor.pending_wrap or primary.cursor.column >= columns or primary.saved_cursor.column >= columns then return false end
  if self.selection.scope == "primary" or #self.command_regions.regions > 0 or #self.shell.events > 0 or #self.kitty_placements.placements > 0 then return false end
  if not self.scrollback:fits(columns) then return false end
  for row = 0, self.rows - 1 do
    if not row_fits(self, primary.rows[row], columns) then return false end
  end
  return true
end

function State:resize_primary_without_reflow(columns, rows, blank)
  self.primary = self.primary:resize(columns, rows, blank)
  self.scrollback:set_columns(columns)
end

local function reflow_row(context)
  local row = context.primary:new_sparse_row()
  row.palette_generation = context.state.palette_generation
  return row
end

local function reflow_blank(cell, context)
  return context.state:is_reflow_blank(cell)
end

-- Cell-by-cell reflow, for a one-column screen and for rows whose cells the
-- compact format can hold but not split. Its rules define the compact path.
local function reflow_cells(self, primary, columns, rows)
  local source_document = {}
  for index = 1, self.scrollback:size() do source_document[index] = self.scrollback:peek(index) end
  for row = 0, self.rows - 1 do source_document[#source_document + 1] = self.primary.rows[row] end
  local history = self.scrollback:unbounded()
  local reflowed, map, membership = Reflow.transform(source_document, self.columns, columns, reflow_row, reflow_blank, {
    compact_map = true, retain_rows = self.scrollback.limit + rows, normalized_rows = true,
    blank_cell = function() return self:blank_cell() end, context = { state = self, primary = primary },
  })
  local rows_by_line_id = {}
  for _, row in ipairs(reflowed) do rows_by_line_id[row.line_id] = row end
  for _, source in ipairs(source_document) do
    if source.command_region_ids or source.command_regions_truncated then
      local target = rows_by_line_id[membership[source.line_id]]
      if target and target ~= source then self:merge_reflow_row_metadata(target, source) end
    end
  end
  for _, row in ipairs(reflowed) do history:push(row) end
  return history, function(line_id, column) return Reflow.remap_position(map, line_id, column) end
end

function State:reflow_primary(columns, rows)
  local old_primary = self.primary
  local old_cursor = old_primary.cursor
  local cursor_position = {
    column = old_cursor.column + (old_cursor.pending_wrap and 1 or 0),
    line_id = old_primary.rows[old_cursor.row].line_id,
    scope = "primary",
  }
  local old_saved = old_primary.saved_cursor
  local saved_position = {
    column = old_saved.column,
    line_id = old_primary.rows[old_saved.row].line_id,
    scope = "primary",
  }
  local viewport_position
  if self.active_screen == old_primary and self.history_offset > 0 then
    local document = self:document("primary")
    viewport_position = { column = 0, line_id = document:row(document:top()).line_id, scope = "primary" }
  end

  local lifted = self.widgets and Widgets.lift(self)
  -- Kitty placements own fixed cell rectangles. Reflow changes both axes, so
  -- keeping their old anchors would draw corrupted geometry; keep the decoded
  -- image cache but release the primary-screen placement records.
  self:clear_kitty_placement_scope("primary")

  local primary = Screen.new(columns, rows, State.blank_cell, State.allocate_line_id, self)
  primary.attributes = Attributes.copy(old_primary.attributes)
  primary.hyperlink_id = old_primary.hyperlink_id
  primary.keyboard_flags = old_primary.keyboard_flags
  for index, flags in ipairs(old_primary.keyboard_stack) do primary.keyboard_stack[index] = flags end

  -- Both paths produce history and screen as one document.
  local old_scrollback, limit = self.scrollback, self.scrollback.limit
  local scrollback, mapping, overflows = self.history_reflow.run(old_scrollback, {
    rows = old_primary.rows, row_count = self.rows, columns = columns, previous_columns = self.columns,
    needed = limit + rows, allocate = State.allocate_line_id, region_limit = self.command_regions.row_reference_limit,
  })
  local locate
  if scrollback then
    locate = function(line_id, column) return HistoryReflow.remap(mapping, line_id, column) end
    local retained = scrollback:size() - limit - rows
    for _, overflow in ipairs(overflows) do
      if overflow.row > retained then self.command_regions:mark_row_reference_overflow(overflow.id) end
    end
  else scrollback, locate = reflow_cells(self, primary, columns, rows) end

  local remap = function(position)
    local remapped = locate(position.line_id, position.column)
    if remapped then remapped.scope = position.scope end
    return remapped
  end
  self.selection:remap("primary", remap)
  self.vi:remap("primary", remap)
  self.command_regions:remap_positions("primary", remap)
  self.shell:remap_positions("primary", remap)
  for _, entry in ipairs(lifted or {}) do
    local position = remap(entry)
    entry.line_id, entry.column = position and position.line_id, position and position.column or 0
  end
  local mapped_cursor = remap(cursor_position)
  local mapped_saved = remap(saved_position)
  local mapped_viewport = viewport_position and remap(viewport_position) or nil
  if mapping then mapping.source:clear(); mapping.source, mapping.owner = nil, nil end -- compiled code may keep the mapping a while

  local history = math.max(0, scrollback:size() - rows)
  for index = history + 1, scrollback:size() do
    local row = scrollback:peek(index)
    local cells = {}
    for column = 0, columns - 1 do cells[column] = Cell.expand(row.cells[column]) end
    row.cells, row.palette_generation = cells, nil -- screen colours are kept current
    primary.rows[index - history - 1] = row
  end
  scrollback:truncate(history)
  scrollback.limit, scrollback.memory_limit = limit, old_scrollback.memory_limit
  while scrollback:trim() do end

  local function screen_location(position)
    if position == nil then return nil end
    for row = 0, rows - 1 do
      if primary.rows[row].line_id == position.line_id then
        return { column = clamp(position.column, 0, columns - 1), row = row }
      end
    end
    return nil
  end
  local cursor = screen_location(mapped_cursor)
  primary.cursor.column = cursor and cursor.column or 0
  primary.cursor.row = cursor and cursor.row or 0
  primary.cursor.pending_wrap = cursor ~= nil and mapped_cursor.column >= columns
  primary.cursor.visible = old_cursor.visible
  local saved = screen_location(mapped_saved)
  primary.saved_cursor = {
    attributes = Attributes.copy(old_saved.attributes or Attributes.default()),
    column = saved and saved.column or 0,
    hyperlink_id = old_saved.hyperlink_id,
    row = saved and saved.row or 0,
  }
  if old_saved.character_sets then primary.saved_cursor.character_sets = copy_character_sets(old_saved.character_sets) end

  local history_offset = 0
  if mapped_viewport then
    local position = scrollback:position(mapped_viewport.line_id)
    if position then history_offset = scrollback:size() - (position - 1) end
  end
  self.primary = primary
  self.scrollback = scrollback
  old_scrollback:clear()
  self.history_offset = history_offset
  return lifted
end

-- A lower screen loses rows at its bottom, so the rows with text move up into the history first, as far as the cursor allows.
function State:make_room_for_shrinking(rows)
  local screen, last = self.primary, self.primary.cursor.row
  for row = self.rows - 1, last + 1, -1 do
    if not row_fits(self, screen.rows[row], 0) then last = row; break end
  end
  local count = math.min(last - rows + 1, screen.cursor.row)
  if count <= 0 then return end
  for _ = 1, count do keep_top_row(self, screen) end
  screen.cursor.row = screen.cursor.row - count
  screen.saved_cursor.row = math.max(0, screen.saved_cursor.row - count)
  if self.history_offset > 0 then self.history_offset = self.history_offset + count end -- the same lines stay in view
end

function State:resize(columns, rows, options)
  self:clear_grapheme_context()
  assert(columns > 0 and rows > 0, "terminal dimensions must be positive")
  options = options or {}
  assert(type(options) == "table", "terminal resize options must be a table")
  assert(options.reflow == nil or type(options.reflow) == "boolean", "terminal resize reflow option must be a boolean")
  local reflow_primary = columns ~= self.columns and self.reflow_on_resize and options.reflow ~= false
  if rows < self.rows then
    if not reflow_primary then self:make_room_for_shrinking(rows) end
    for row = rows, self.rows - 1 do
      if not reflow_primary then self:release_kitty_placement_row("primary", self.primary.rows[row]) end
      self:release_kitty_placement_row("alternate", self.alternate.rows[row])
    end
  end
  local was_primary, lifted = self.active_screen == self.primary, nil
  local blank = State.blank_cell
  if reflow_primary then
    if self:can_keep_primary_rows_on_resize(columns, rows) then
      self:resize_primary_without_reflow(columns, rows, blank)
    else
      lifted = self:reflow_primary(columns, rows)
    end
  else
    self.primary = self.primary:resize(columns, rows, blank)
  end
  self.alternate = self.alternate:resize(columns, rows, blank)
  self.columns = columns
  self.rows = rows
  self:bind_scrollback()
  self.primary.top_margin = 0
  self.primary.bottom_margin = rows - 1
  self.alternate.top_margin = 0
  self.alternate.bottom_margin = rows - 1
  self.primary.left_margin = 0
  self.primary.right_margin = columns - 1
  self.alternate.left_margin = 0
  self.alternate.right_margin = columns - 1
  self.active_screen = was_primary and self.primary or self.alternate
  self.cursor = self.active_screen.cursor
  self:sync_keyboard_flags()
  self:normalize_screen(self.primary)
  self:normalize_screen(self.alternate)
  self.damage = Damage.new(columns * rows)
  self.text_damage = Damage.new(columns * rows)
  self.history_offset = clamp(self.history_offset, 0, self.scrollback:size())
  self.history_fraction = nil
  self:reconcile_selection()
  self:reconcile_command_regions()
  self:detach_kitty_placement_records(self.kitty_placements:resize_scope("primary", columns))
  self:detach_kitty_placement_records(self.kitty_placements:resize_scope("alternate", columns))
  self:release_orphaned_kitty_images()
  if self.widgets then Widgets.settle(self, lifted) end
  self:reset_tab_stops()
  self:sync_cursor_visibility()
  self.damage:mark_all()
  self.text_damage:mark_all()
  self:invalidate_search()
end

function State:mark_all_dirty()
  self.presentation_revision = (self.presentation_revision or 0) + 1
  self.damage:mark_all()
  self.text_damage:mark_all()
end

function State:set_cell_metrics(width, height)
  assert(valid_cell_metric(width), "terminal cell width must be a positive integer no greater than 65535")
  assert(valid_cell_metric(height), "terminal cell height must be a positive integer no greater than 65535")
  self.cell_width = width
  self.cell_height = height
end

local function parameter(parameters, index, fallback)
  local value = parameters[index]
  if value == nil or value == 0 then
    return fallback
  end
  return value
end

local function csi_detail(action)
  local parameters = {}
  for index, value in ipairs(action.parameters or {}) do
    parameters[index] = value
  end
  return {
    private = action.private or "",
    parameters = parameters,
    intermediates = action.intermediates or "",
    final = action.final or "",
    colon = action.colon or false,
  }
end

local function apply_colon_sgr(state, action)
  if action.private ~= "" or action.intermediates ~= "" or action.final ~= "m" then return false end
  local groups = action.parameter_groups
  if groups == nil then groups = { action.parameters } end
  local normalized, index = {}, 1
  while index <= #groups do
    local group = groups[index]
    if #group == 1 and (group[1] == 38 or group[1] == 48 or group[1] == 58) then
      local mode = groups[index + 1]
      if not mode or #mode ~= 1 or (mode[1] ~= 2 and mode[1] ~= 5) then return false end
      local count = mode[1] == 2 and 5 or 3
      local combined = { group[1] }
      for offset = 1, count - 1 do
        local part = groups[index + offset]
        if not part or #part ~= 1 then return false end
        combined[#combined + 1] = part[1]
      end
      group = combined
      index = index + count
    else
      index = index + 1
    end
    normalized[#normalized + 1] = group
  end
  local operations = {}
  for _, group in ipairs(normalized) do
    local first = group[1]
    if #group == 1 and first ~= 38 and first ~= 48 and first ~= 58 then
      operations[#operations + 1] = { kind = "sgr", value = first }
    elseif first == 4 and #group == 2 and group[2] >= 0 and group[2] <= 5 then
      operations[#operations + 1] = { kind = "underline", value = group[2] }
    elseif (first == 38 or first == 48 or first == 58) and group[2] == 5 and #group == 3 and group[3] >= 0 and group[3] <= 255 then
      operations[#operations + 1] = { channel = first == 38 and "fg" or first == 48 and "bg" or "underline_color", kind = "indexed", value = group[3] }
    elseif (first == 38 or first == 48 or first == 58) and group[2] == 2 then
      local offset = #group == 6 and group[3] == 0 and 4 or 3
      if #group ~= offset + 2 or group[offset] < 0 or group[offset] > 255 or group[offset + 1] < 0 or group[offset + 1] > 255 or group[offset + 2] < 0 or group[offset + 2] > 255 then
        return false
      end
      operations[#operations + 1] = {
        blue = group[offset + 2],
        channel = first == 38 and "fg" or first == 48 and "bg" or "underline_color",
        green = group[offset + 1],
        kind = "rgb",
        red = group[offset],
      }
    else
      return false
    end
  end
  local attributes = state.active_screen.attributes
  for _, operation in ipairs(operations) do
    if operation.kind == "sgr" then
      attributes = Attributes.apply_sgr(attributes, { operation.value })
    elseif operation.kind == "underline" then
      attributes.underline = operation.value ~= 0
      attributes.underline_style = operation.value ~= 0 and operation.value or nil
    elseif operation.kind == "indexed" then
      attributes[operation.channel] = { kind = "indexed", index = operation.value }
    else
      attributes[operation.channel] = { kind = "rgb", red = operation.red, green = operation.green, blue = operation.blue }
    end
  end
  state.active_screen.attributes = attributes
  return true
end

local function sgr_status(attributes)
  local parameters = {}
  if attributes.bold then parameters[#parameters + 1] = 1 end
  if attributes.faint then parameters[#parameters + 1] = 2 end
  if attributes.italic then parameters[#parameters + 1] = 3 end
  if attributes.underline then parameters[#parameters + 1] = (attributes.underline_style or 1) == 1 and 4 or "4:" .. attributes.underline_style end
  if attributes.inverse then parameters[#parameters + 1] = 7 end
  if attributes.concealed then parameters[#parameters + 1] = 8 end
  if attributes.strike then parameters[#parameters + 1] = 9 end
  local function append_colour(value, foreground)
    if value == nil then return end
    local base = foreground and 30 or 40
    local bright = foreground and 90 or 100
    if value.kind == "indexed" then
      if value.index < 8 then
        parameters[#parameters + 1] = base + value.index
      elseif value.index < 16 then
        parameters[#parameters + 1] = bright + value.index - 8
      else
        parameters[#parameters + 1] = foreground and 38 or 48
        parameters[#parameters + 1] = 5
        parameters[#parameters + 1] = value.index
      end
    elseif value.kind == "rgb" then
      parameters[#parameters + 1] = foreground and 38 or 48
      parameters[#parameters + 1] = 2
      parameters[#parameters + 1] = value.red
      parameters[#parameters + 1] = value.green
      parameters[#parameters + 1] = value.blue
    end
  end
  append_colour(attributes.fg, true)
  append_colour(attributes.bg, false)
  local underline = attributes.underline_color
  if underline then
    parameters[#parameters + 1] = underline.kind == "indexed" and ("58:5:" .. underline.index)
      or string.format("58:2::%d:%d:%d", underline.red, underline.green, underline.blue)
  end
  return #parameters == 0 and "0m" or table.concat(parameters, ";") .. "m"
end

function State:apply_execute(code)
  if code == 0 or code == 0x7f then
    return
  end
  if code == 0x07 then
    self.stats.bells = self.stats.bells + 1
    self:emit_effect("bell", {})
  elseif code == 0x08 then
    self:backspace()
  elseif code == 0x09 then
    self:tab()
  elseif code == 0x0a or code == 0x0b or code == 0x0c then
    self:line_feed()
  elseif code == 0x0d then
    self:carriage_return()
  elseif code == 0x0e then
    self:clear_grapheme_context()
    self.character_sets.gl = "g1"
  elseif code == 0x0f then
    self:clear_grapheme_context()
    self.character_sets.gl = "g0"
  else
    self:record_unknown("control", string.format("0x%02x", code))
  end
end

function State:apply_esc(action)
  if action.intermediates == "" and action.final == "D" then
    self:index_line()
  elseif action.intermediates == "" and action.final == "E" then
    self:carriage_return()
    self:index_line()
  elseif action.intermediates == "" and action.final == "M" then
    self:reverse_index()
  elseif action.intermediates == "" and action.final == "7" then
    self:save_cursor()
  elseif action.intermediates == "" and action.final == "8" then
    self:restore_cursor()
  elseif action.intermediates == "" and action.final == "H" then
    self:set_tab_stop()
  elseif action.intermediates == "" and action.final == "=" then
    self.modes.application_keypad = true
  elseif action.intermediates == "" and action.final == ">" then
    self.modes.application_keypad = false
  elseif (action.intermediates == "(" or action.intermediates == ")") and (action.final == "0" or action.final == "A" or action.final == "B") then
    local bank = action.intermediates == "(" and "g0" or "g1"
    self.character_sets[bank] = ({ ["0"] = "dec_special_graphics", A = "uk", B = "ascii" })[action.final]
  elseif action.intermediates == "#" and action.final == "8" then
    self:screen_alignment_test()
  elseif action.intermediates == "" and action.final == "c" then
    self:reset()
  else
    self:record_unknown("esc", action.intermediates .. action.final)
  end
end

function State:set_clipboard_paste_events(enabled)
  if not enabled and self.modes.clipboard_paste_events then self:emit_effect("clipboard_paste_cancel", {}) end
  self.modes.clipboard_paste_events = enabled or nil
end

function State:apply_private_mode(parameters, enabled)
  for _, mode in ipairs(parameters) do
    if mode == 1 then
      self.modes.application_cursor = enabled
    elseif mode == 5 then
      if self.modes.reverse_video ~= enabled then
        self.modes.reverse_video = enabled
        self.damage:mark_all()
        self.text_damage:mark_all()
      end
    elseif mode == 6 then
      self.modes.origin = enabled
      local left = self:horizontal_margins()
      self:set_cursor(enabled and left or 0, enabled and self.active_screen.top_margin or 0)
    elseif mode == 7 then
      self.modes.autowrap = enabled
      self.active_screen.cursor.pending_wrap = false
    elseif mode == 12 then
      self.modes.cursor_blink = enabled
    elseif mode == 45 then
      self.modes.reverse_wrap = enabled
    elseif mode == 67 then
      self.modes.backarrow = enabled
    elseif mode == 69 then
      self.modes.left_right_margin = enabled
      if not enabled then
        self:reset_horizontal_margins(self.primary)
        self:reset_horizontal_margins(self.alternate)
        self:clear_grapheme_context()
      end
    elseif mode == 25 then
      self.modes.cursor_visible = enabled
      self:sync_cursor_visibility()
      self.damage:mark(self:index(self.cursor.column, self.cursor.row))
    elseif mode == 47 or mode == 1047 then
      self:switch_alternate(enabled, false)
    elseif mode == 1048 then
      if enabled then
        self:save_cursor()
      else
        self:restore_cursor()
      end
    elseif mode == 1049 then
      self:switch_alternate(enabled, true)
    elseif mode == 2004 then
      if enabled and self.widgets then Widgets.stop_buttons(self) end -- shells do this at a prompt
      self.modes.bracketed_paste = enabled
    elseif mode == 5522 and self.clipboard_paste_supported then
      self:set_clipboard_paste_events(enabled)
    elseif mode == 2026 then
      self.modes.synchronized_output = enabled
    elseif mode == 2031 then
      self.modes.color_scheme_reporting = enabled
    elseif mode == 2033 and self.visibility_supported then
      self.modes.visibility_reporting = enabled
      if enabled then self:report_visibility() end
    elseif mode == 7727 then
      self.modes.application_escape = enabled
    elseif mode == 1000 then
      self:set_mouse_tracking("normal", enabled)
    elseif mode == 9 then
      self:set_mouse_tracking("x10", enabled)
    elseif mode == 1002 then
      self:set_mouse_tracking("button", enabled)
    elseif mode == 1003 then
      self:set_mouse_tracking("any", enabled)
    elseif mode == 1004 then
      self:set_focus_reporting(enabled)
    elseif mode == 1007 then
      self.modes.alternate_scroll = enabled
    elseif mode == 1006 then
      self:set_mouse_encoding("sgr", enabled)
    elseif mode == 1005 then
      self:set_mouse_encoding("utf8", enabled)
    elseif mode == 1015 then
      self:set_mouse_encoding("urxvt", enabled)
    elseif mode == 1016 then
      self:set_mouse_encoding("pixels", enabled)
    else
      self:record_unknown("csi", { private = "?", parameters = { mode }, intermediates = "", final = enabled and "h" or "l" })
    end
  end
end

function State:restorable_private_mode_value(mode)
  local status = self:mode_status("?", mode)
  if status == 1 then return true end
  if status == 2 then return false end
end

function State:save_private_modes(parameters, action)
  local saved = {}
  for _, mode in ipairs(parameters) do
    local value = self:restorable_private_mode_value(mode)
    if value == nil then
      self:record_unknown("csi", csi_detail(action))
      return
    end
    saved[mode] = value
  end
  for mode, value in pairs(saved) do self.saved_private_modes[mode] = value end
end

function State:restore_private_modes(parameters, action)
  local modes = {}
  for _, mode in ipairs(parameters) do
    if self:restorable_private_mode_value(mode) == nil then
      self:record_unknown("csi", csi_detail(action))
      return
    end
    modes[#modes + 1] = mode
  end
  for _, mode in ipairs(modes) do
    local saved = self.saved_private_modes[mode]
    if saved ~= nil then self:apply_private_mode({ mode }, saved) end
  end
end

function State:set_mouse_tracking(mode, enabled)
  local field = "mouse_" .. mode
  if self.modes[field] == enabled then return end
  if enabled then
    if self:scroll_history(0) then self.damage:mark_all() end
    self.modes.mouse_x10 = false
    self.modes.mouse_normal = false
    self.modes.mouse_button = false
    self.modes.mouse_any = false
  end
  self.modes[field] = enabled
  local next_mode = self.modes.mouse_any and "any"
    or self.modes.mouse_button and "button"
    or self.modes.mouse_normal and "normal"
    or self.modes.mouse_x10 and "x10"
    or "none"
  if self.modes.mouse_tracking ~= next_mode then
    self.modes.mouse_tracking = next_mode
  end
  self.modes.mouse_generation = self.modes.mouse_generation + 1
end

function State:set_mouse_encoding(encoding, enabled)
  local field = "mouse_" .. encoding
  if self.modes[field] == enabled then return end
  if enabled then
    self.modes.mouse_utf8 = false
    self.modes.mouse_sgr = false
    self.modes.mouse_pixels = false
    self.modes.mouse_urxvt = false
  end
  self.modes[field] = enabled
  self.modes.mouse_protocol = self.modes.mouse_pixels and "sgr-pixels"
    or self.modes.mouse_sgr and "sgr"
    or self.modes.mouse_urxvt and "urxvt"
    or self.modes.mouse_utf8 and "utf8"
    or "x10"
  self.modes.mouse_generation = self.modes.mouse_generation + 1
end

function State:set_focus_reporting(enabled)
  self.modes.focus_reporting = enabled
end

function State:set_mouse_shift_escape(action)
  local parameters = action.parameters
  if #parameters > 1 then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  local value = parameters[1] or 0
  if value ~= 0 and value ~= 1 then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  local enabled = value == 1
  if self.modes.mouse_shift_escape == enabled then return end
  self.modes.mouse_shift_escape = enabled
  self.modes.mouse_generation = self.modes.mouse_generation + 1
end

function State:input_modes()
  local modes = self.modes
  return {
    alternate_screen = self.active_screen == self.alternate,
    alternate_scroll = modes.alternate_scroll == true,
    application_cursor = modes.application_cursor == true,
    application_keypad = modes.application_keypad == true,
    application_escape = modes.application_escape == true,
    backarrow = modes.backarrow == true,
    bracketed_paste = modes.bracketed_paste == true,
    focus_reporting = modes.focus_reporting == true,
    keyboard_flags = modes.keyboard_flags,
    modify_other_keys = modes.modify_other_keys,
    mouse_protocol = modes.mouse_protocol,
    mouse_shift_escape = modes.mouse_shift_escape,
    mouse_tracking = modes.mouse_tracking,
  }
end

function State:sync_keyboard_flags()
  self.modes.keyboard_flags = self.active_screen.keyboard_flags
end

function State:set_keyboard_flags(flags)
  self.active_screen.keyboard_flags = flags
  self.modes.keyboard_flags = flags
end

function State:apply_keyboard_flags(flags, mode)
  if flags < 0 or flags > 31 or flags % 1 ~= 0 then
    self:record_unknown("csi", { private = "=", parameters = { flags, mode }, intermediates = "", final = "u" })
    return
  end
  flags = bit.band(flags, self.keyboard_supported_flags)
  local next_flags
  if mode == 1 then
    next_flags = flags
  elseif mode == 2 then
    next_flags = bit.bor(self.active_screen.keyboard_flags, flags)
  elseif mode == 3 then
    next_flags = bit.band(self.active_screen.keyboard_flags, bit.bnot(flags))
  elseif mode ~= 2 and mode ~= 3 then
    self:record_unknown("csi", { private = "=", parameters = { flags, mode }, intermediates = "", final = "u" })
    return
  end
  if bit.band(next_flags, 16) ~= 0 and bit.band(next_flags, 8) == 0 then next_flags = bit.band(next_flags, bit.bnot(16)) end
  self:set_keyboard_flags(next_flags)
end

function State:apply_keyboard_protocol(action)
  local parameters = action.parameters
  if action.private == "?" then
    if #parameters ~= 0 then
      self:record_unknown("csi", csi_detail(action))
      return
    end
    self:respond(string.format("\27[?%du", self.active_screen.keyboard_flags))
  elseif action.private == "=" then
    if #parameters > 2 then
      self:record_unknown("csi", csi_detail(action))
      return
    end
    local flags = parameters[1] or 0
    local mode = parameters[2] or 1
    if mode < 1 or mode > 3 then
      self:record_unknown("csi", csi_detail(action))
      return
    end
    self:apply_keyboard_flags(flags, mode)
  elseif action.private == ">" then
    if #parameters > 1 then
      self:record_unknown("csi", csi_detail(action))
      return
    end
    local stack = self.active_screen.keyboard_stack
    if #stack == 8 then table.remove(stack, 1) end
    stack[#stack + 1] = self.active_screen.keyboard_flags
    self:apply_keyboard_flags(parameters[1] or 0, 1)
  elseif action.private == "<" then
    if #parameters > 1 then
      self:record_unknown("csi", csi_detail(action))
      return
    end
    local count = parameters[1] or 1
    local stack = self.active_screen.keyboard_stack
    local target = #stack - math.max(0, count) + 1
    if target >= 1 then
      self:set_keyboard_flags(stack[target])
      for index = #stack, target, -1 do stack[index] = nil end
    elseif count > 0 then
      self:set_keyboard_flags(0)
      self.active_screen.keyboard_stack = {}
    end
  end
end

function State:set_modify_other_keys(action)
  local parameters = action.parameters
  if #parameters ~= 2 or parameters[1] ~= 4 or parameters[2] < 0 or parameters[2] > 3 then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  self.modes.modify_other_keys = parameters[2]
end

function State:set_cursor_style(action)
  if #action.parameters > 1 then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  local style = action.parameters[1] or 0
  if style == 0 then self:reset_cursor_style(); return end
  if style < 1 or style > 6 then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  self.modes.cursor_style, self.cursor_style_chosen = style, true
end

function State:reset_cursor_style()
  self.modes.cursor_style, self.cursor_style_chosen = self.default_cursor_style, false
end

-- The user's settings. A style the program chose stays until the program resets it.
function State:configure_appearance(cursor_style, minimum_contrast)
  self.default_cursor_style = cursor_style
  if not self.cursor_style_chosen then self.modes.cursor_style = cursor_style end
  self.minimum_contrast, self.contrast_cache = Contrast.level(minimum_contrast), {}
end

function State:apply_standard_mode(parameters, enabled)
  for _, mode in ipairs(parameters) do
    if mode == 4 then
      self.modes.insert = enabled
    elseif mode == 20 then
      self.modes.newline = enabled
    else
      self:record_unknown("csi", { private = "", parameters = { mode }, intermediates = "", final = enabled and "h" or "l" })
    end
  end
end

function State:mode_status(private, mode)
  local enabled
  if private == "" then
    if mode == 4 then
      enabled = self.modes.insert
    elseif mode == 20 then
      enabled = self.modes.newline
    else
      return 0
    end
  elseif private == "?" then
    local modes = self.modes
    if mode == 1 then
      enabled = modes.application_cursor
    elseif mode == 5 then
      enabled = modes.reverse_video
    elseif mode == 6 then
      enabled = modes.origin
    elseif mode == 7 then
      enabled = modes.autowrap
    elseif mode == 12 then
      enabled = modes.cursor_blink
    elseif mode == 45 then
      enabled = modes.reverse_wrap
    elseif mode == 67 then
      enabled = modes.backarrow
    elseif mode == 69 then
      enabled = modes.left_right_margin
    elseif mode == 25 then
      enabled = modes.cursor_visible
    elseif mode == 47 or mode == 1047 or mode == 1049 then
      enabled = self.active_screen == self.alternate
    elseif mode == 1000 then
      enabled = modes.mouse_normal
    elseif mode == 9 then
      enabled = modes.mouse_x10
    elseif mode == 1002 then
      enabled = modes.mouse_button
    elseif mode == 1003 then
      enabled = modes.mouse_any
    elseif mode == 1004 then
      enabled = modes.focus_reporting
    elseif mode == 1007 then
      enabled = modes.alternate_scroll
    elseif mode == 1006 then
      enabled = modes.mouse_sgr
    elseif mode == 1005 then
      enabled = modes.mouse_utf8
    elseif mode == 1015 then
      enabled = modes.mouse_urxvt
    elseif mode == 1016 then
      enabled = modes.mouse_pixels
    elseif mode == 2004 then
      enabled = modes.bracketed_paste
    elseif mode == 5522 and self.clipboard_paste_supported then
      enabled = modes.clipboard_paste_events
    elseif mode == 2026 then
      enabled = modes.synchronized_output
    elseif mode == 2031 then
      enabled = modes.color_scheme_reporting
    elseif mode == 2033 and self.visibility_supported then
      enabled = modes.visibility_reporting
    elseif mode == 7727 then
      enabled = modes.application_escape
    else
      return 0
    end
  else
    return 0
  end
  return enabled and 1 or 2
end

function State:report_mode(private, parameters, action)
  if #parameters > 1 then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  local mode = parameters[1] or 0
  local status = self:mode_status(private, mode)
  self:respond(string.format("\27[%s%d;%d$y", private, mode, status))
end

function State:set_title(kind, value)
  if kind == "icon" then
    self.icon_title = value
    return
  end
  if self.title == value then return end
  self.title = value
  self:emit_effect("title_changed", { title = value })
end

function State:push_title(kind)
  local stack = self.title_stacks[kind]
  if #stack == State.title_stack_limit then table.remove(stack, 1) end
  stack[#stack + 1] = { value = kind == "icon" and self.icon_title or self.title }
end

function State:pop_title(kind)
  local stack = self.title_stacks[kind]
  local saved = table.remove(stack)
  if saved ~= nil then self:set_title(kind, saved.value) end
end

function State:apply_title_stack_operation(parameters, action)
  if parameters[1] ~= 22 and parameters[1] ~= 23 then return false end
  if #parameters ~= 2 or parameters[2] < 0 or parameters[2] > 2 then
    self:record_unknown("csi", csi_detail(action))
    return true
  end
  local kinds = parameters[2] == 0 and { "icon", "window" }
    or parameters[2] == 1 and { "icon" }
    or { "window" }
  for _, kind in ipairs(kinds) do
    if parameters[1] == 22 then self:push_title(kind) else self:pop_title(kind) end
  end
  return true
end

function State:report_window_operation(parameters, action)
  if self:apply_title_stack_operation(parameters, action) then return end
  if #parameters ~= 1 then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  local operation = parameters[1]
  if operation == 18 then
    self:respond(string.format("\27[8;%d;%dt", self.rows, self.columns))
  elseif operation == 14 and self.cell_width ~= nil then
    self:respond(string.format("\27[4;%d;%dt", self.rows * self.cell_height, self.columns * self.cell_width))
  elseif operation == 16 and self.cell_width ~= nil then
    self:respond(string.format("\27[6;%d;%dt", self.cell_height, self.cell_width))
  else
    self:record_unknown("csi", csi_detail(action))
  end
end

function State:report_device_attributes(action)
  if action.intermediates ~= "" then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  if action.private == "" then
    if #action.parameters == 0 or (#action.parameters == 1 and action.parameters[1] == 0) then
      self:respond("\27[?1;0c")
    else
      self:record_unknown("csi", csi_detail(action))
    end
  elseif action.private == ">" then
    if #action.parameters == 0 or (#action.parameters == 1 and action.parameters[1] == 0) then
      -- Identify a minimal VT100-compatible device without claiming xterm,
      -- graphics, or any feature that Kiwi does not implement.
      self:respond("\27[>0;1;0c")
    else
      self:record_unknown("csi", csi_detail(action))
    end
  else
    self:record_unknown("csi", csi_detail(action))
  end
end

local function is_light(color)
  local value = Color.unpack(color)
  return 0.299 * value.red + 0.587 * value.green + 0.114 * value.blue >= 128
end

function State:report_color_scheme()
  -- Report the configured terminal palette, which may intentionally differ
  -- from the OS appearance. Application OSC colour changes do not notify.
  self:respond(is_light(self.colors.configured_background) and "\27[?997;2n" or "\27[?997;1n")
end

function State:report_visibility()
  self:respond(self.potentially_visible and "\27[?999;1n" or "\27[?999;2n")
end

function State:set_view_visibility(potentially_visible)
  if self.potentially_visible == potentially_visible then return end
  self.potentially_visible = potentially_visible
  if self.modes.visibility_reporting then self:report_visibility() end
end

function State:report_device_status(action)
  local parameters = action.parameters
  if #parameters ~= 1 then
    self:record_unknown("csi", csi_detail(action))
    return
  end

  local request = parameters[1]
  if action.private == "?" and request == 996 then
    self:report_color_scheme()
    return
  end
  if action.private == "?" and request == 998 and self.visibility_supported then
    self:report_visibility()
    return
  end
  if action.private == "" and request == 5 then
    self:respond("\27[0n")
    return
  end
  if request ~= 6 or (action.private ~= "" and action.private ~= "?") then
    self:record_unknown("csi", csi_detail(action))
    return
  end

  local row = self.cursor.row + 1
  local column = self.cursor.column + 1
  if self.modes.origin then
    row = row - self.active_screen.top_margin
    column = column - self.active_screen.left_margin
  end
  self:respond(string.format("\27[%s%d;%dR", action.private, row, column))
end

function State:apply_csi(action)
  if action.colon then
    if apply_colon_sgr(self, action) then return end
    self:record_unknown("csi", csi_detail(action))
    return
  end
  local parameters = action.parameters
  local final = action.final
  if action.intermediates == "$" and final == "p" and (action.private == "" or action.private == "?") then
    self:report_mode(action.private, parameters, action)
    return
  end
  if action.private == "?" and action.intermediates == "" and (final == "h" or final == "l") then
    self:apply_private_mode(parameters, final == "h")
    return
  end
  if action.private == ">" and action.intermediates == "" and final == "q" then
    if #parameters == 0 or (#parameters == 1 and parameters[1] == 0) then
      self:respond("\27P>|Kiwi(" .. self.terminal_version .. ")\27\\")
    else
      self:record_unknown("csi", csi_detail(action))
    end
    return
  end
  if action.private == ">" and action.intermediates == "" and final == "m" then
    self:set_modify_other_keys(action)
    return
  end
  if action.private == "?" and action.intermediates == "" and final == "m" then
    if #parameters == 1 and parameters[1] == 4 then
      self:respond(string.format("\27[>4;%dm", self.modes.modify_other_keys))
    else
      self:record_unknown("csi", csi_detail(action))
    end
    return
  end
  if action.private == ">" and action.intermediates == "" and final == "s" then
    self:set_mouse_shift_escape(action)
    return
  end
  if final == "u" and action.intermediates == "" and (action.private == "?" or action.private == "=" or action.private == ">" or action.private == "<") then
    self:apply_keyboard_protocol(action)
    return
  end
  if action.private == "" and action.intermediates == " " and final == "q" then
    self:set_cursor_style(action)
    return
  end
  if action.private == "" and action.intermediates == "\"" and final == "q" then
    self:set_character_protection(action)
    return
  end
  if action.private == "" and action.intermediates == "!" and final == "p" then
    if #parameters == 0 then
      self:soft_reset()
    else
      self:record_unknown("csi", csi_detail(action))
    end
    return
  end
  if final == "c" then
    self:report_device_attributes(action)
    return
  end
  if final == "n" and action.intermediates == "" and (action.private == "" or action.private == "?") then
    self:report_device_status(action)
    return
  end
  if action.private == "?" and action.intermediates == "" and (final == "J" or final == "K") then
    if final == "J" and parameters[1] == 3 then
      self:record_unknown("csi", csi_detail(action))
      return
    end
    if final == "J" then
      self:erase_in_display(parameters[1] or 0, true)
    else
      self:erase_in_line(parameters[1] or 0, true)
    end
    return
  end
  if action.private == "?" and action.intermediates == "" and (final == "s" or final == "r") then
    if final == "s" then
      self:save_private_modes(parameters, action)
    else
      self:restore_private_modes(parameters, action)
    end
    return
  end
  if action.private == "?" and action.intermediates == "" and final == "W" then
    if #parameters == 1 and parameters[1] == 5 then
      self:reset_tab_stops()
    else
      self:record_unknown("csi", csi_detail(action))
    end
    return
  end
  if action.private ~= "" or action.intermediates ~= "" then
    self:record_unknown("csi", csi_detail(action))
    return
  end
  if final == "A" then
    self:move_relative(-parameter(parameters, 1, 1), 0)
  elseif final == "B" then
    self:move_relative(parameter(parameters, 1, 1), 0)
  elseif final == "C" then
    self:move_relative(0, parameter(parameters, 1, 1))
  elseif final == "D" then
    self:move_relative(0, -parameter(parameters, 1, 1))
  elseif final == "E" then
    self:move_relative(parameter(parameters, 1, 1), 0)
    self:carriage_return()
  elseif final == "F" then
    self:move_relative(-parameter(parameters, 1, 1), 0)
    self:carriage_return()
  elseif final == "G" then
    if self.modes.origin then
      self:move_cursor(self.cursor.row - self.active_screen.top_margin + 1, parameter(parameters, 1, 1))
    else
      self:set_cursor(parameter(parameters, 1, 1) - 1, self.cursor.row)
    end
  elseif final == "`" then
    if self.modes.origin then
      self:move_cursor(self.cursor.row - self.active_screen.top_margin + 1, parameter(parameters, 1, 1))
    else
      self:set_cursor(parameter(parameters, 1, 1) - 1, self.cursor.row)
    end
  elseif final == "d" then
    local column = self.modes.origin and self.cursor.column - self.active_screen.left_margin + 1 or self.cursor.column + 1
    self:move_cursor(parameter(parameters, 1, 1), column)
  elseif final == "e" then
    self:move_relative(parameter(parameters, 1, 1), 0)
  elseif final == "a" then
    self:move_relative(0, parameter(parameters, 1, 1))
  elseif final == "H" or final == "f" then
    self:move_cursor(parameter(parameters, 1, 1), parameter(parameters, 2, 1))
  elseif final == "J" then
    self:erase_in_display(parameters[1] or 0)
  elseif final == "K" then
    self:erase_in_line(parameters[1] or 0)
  elseif final == "X" then
    self:erase_characters(parameter(parameters, 1, 1))
  elseif final == "@" then
    self:insert_characters(parameter(parameters, 1, 1))
  elseif final == "P" then
    self:delete_characters(parameter(parameters, 1, 1))
  elseif final == "L" then
    self:insert_lines(parameter(parameters, 1, 1))
  elseif final == "M" then
    self:delete_lines(parameter(parameters, 1, 1))
  elseif final == "S" then
    self:scroll_up(parameter(parameters, 1, 1))
  elseif final == "T" then
    self:scroll_down(parameter(parameters, 1, 1))
  elseif final == "I" then
    self:forward_tab(parameter(parameters, 1, 1))
  elseif final == "Z" then
    self:back_tab(parameter(parameters, 1, 1))
  elseif final == "b" then
    if not self:repeat_last_print(parameter(parameters, 1, 1)) then self:record_unknown("csi", csi_detail(action)) end
  elseif final == "r" then
    self:set_margins(parameters[1], parameters[2])
  elseif final == "m" then
    self.active_screen.attributes = Attributes.apply_sgr(self.active_screen.attributes, parameters)
  elseif final == "h" or final == "l" then
    self:apply_standard_mode(parameters, final == "h")
  elseif final == "g" then
    self:clear_tab_stops(parameters[1] or 0)
  elseif final == "s" then
    if self.modes.left_right_margin then
      if #parameters > 2 then
        self:record_unknown("csi", csi_detail(action))
      else
        self:set_left_right_margins(parameters[1], parameters[2])
      end
    else
      self:save_cursor()
    end
  elseif final == "u" then
    self:restore_cursor()
  elseif final == "t" then
    self:report_window_operation(parameters, action)
  else
    self:record_unknown("csi", csi_detail(action))
  end
end

function State:apply_dcs(action)
  local payload = action.payload
  local response
  if payload == "m" then
    response = sgr_status(self.active_screen.attributes)
  elseif payload == "r" then
    response = string.format("%d;%dr", self.active_screen.top_margin + 1, self.active_screen.bottom_margin + 1)
  elseif payload == "s" then
    response = string.format("%d;%ds", self.active_screen.left_margin + 1, self.active_screen.right_margin + 1)
  elseif payload == " q" then
    response = string.format("%d q", self.modes.cursor_style)
  elseif payload == "\"q" then
    response = string.format("%d\"q", self.active_screen.attributes.protected and 1 or 0)
  elseif payload == "t" then
    response = string.format("%dt", self.rows)
  end
  if response then
    self:respond("\27P1$r" .. response .. "\27\\")
  else
    self:respond("\27P0$r\27\\")
  end
end

local function decode_xtgettcap_name(value)
  if #value == 0 or #value % 2 ~= 0 or not value:match("^[%x]+$") then return nil end
  local bytes = {}
  for index = 1, #value, 2 do
    local byte = tonumber(value:sub(index, index + 1), 16)
    if byte < 0x20 or byte > 0x7e then return nil end
    bytes[#bytes + 1] = string.char(byte)
  end
  return table.concat(bytes)
end

local function hex_encode(value)
  return (value:gsub(".", function(character) return string.format("%02x", string.byte(character)) end))
end

function State:apply_xtgettcap(action)
  local names = {}
  for name in (action.payload .. ";"):gmatch("(.-);") do
    if #names >= 32 then
      self:respond("\27P0+r\27\\")
      return
    end
    names[#names + 1] = name
  end
  if #names == 0 then
    self:respond("\27P0+r\27\\")
    return
  end
  -- RGB reports the number of significant bits in each direct-colour channel,
  -- matching xterm and Ghostty's XTGETTCAP convention.
  local capabilities = { Co = "256", TN = "xterm-kiwi", RGB = "8" }
  local response = {}
  for _, encoded_name in ipairs(names) do
    local name = decode_xtgettcap_name(encoded_name)
    local value = name and capabilities[name]
    if value == nil then
      self:respond("\27P0+r\27\\")
      return
    end
    response[#response + 1] = encoded_name:lower() .. "=" .. hex_encode(value)
  end
  self:respond("\27P1+r" .. table.concat(response, ";") .. "\27\\")
end

local function parse_osc_colour(value)
  if type(value) ~= "string" then return nil end
  local red, green, blue = value:match("^#([%x][%x])([%x][%x])([%x][%x])$")
  if red then return Color.pack(tonumber(red, 16), tonumber(green, 16), tonumber(blue, 16), 0xff) end
  local components = { value:match("^rgb:([%x]+)/([%x]+)/([%x]+)$") }
  if #components ~= 3 then return nil end
  local channels = {}
  for index, component in ipairs(components) do
    if #component < 1 or #component > 4 then return nil end
    local maximum = 16 ^ #component - 1
    channels[index] = math.floor(tonumber(component, 16) * 255 / maximum + 0.5)
  end
  return Color.pack(channels[1], channels[2], channels[3], 0xff)
end

local function encode_osc_colour(value)
  local colour = Color.unpack(value)
  return string.format("rgb:%04x/%04x/%04x", colour.red * 0x101, colour.green * 0x101, colour.blue * 0x101)
end

local function osc_fields(payload)
  local fields = {}
  for field in (payload .. ";"):gmatch("(.-);") do fields[#fields + 1] = field end
  return fields
end

-- Free history as soon as its pane is gone, without waiting for the collector.
function State:release_history()
  self.scrollback:clear()
  self.history_offset, self.history_fraction = 0, nil
end

function State:resolve_history_row(row)
  if row.palette_generation == self.palette_generation then return end
  for _, cell in pairs(row.cells) do
    if cell.fg_slot ~= nil then
      cell.fg = cell.fg_slot == 0 and self.colors.foreground or self.colors:indexed(cell.fg_slot - 1)
    end
    if cell.bg_slot ~= nil then
      cell.bg = cell.bg_slot == 0 and self.colors.background or self.colors:indexed(cell.bg_slot - 1)
    end
    if cell.underline_slot and cell.underline_slot > 0 then
      cell.underline_color = self.colors:indexed(cell.underline_slot - 1)
    end
  end
  row.palette_generation = self.palette_generation
end

function State:bind_scrollback(owner)
  owner = owner or self
  self.scrollback.owner = owner
  self.scrollback.resolve_row = State.resolve_history_row
end

local function refresh_palette_cell(self, cell, change, changed_indexes, refresh_foreground, refresh_background)
  local changed = false
  if changed_indexes ~= nil then
    local foreground_index = cell.fg_slot and cell.fg_slot - 1
    local background_index = cell.bg_slot and cell.bg_slot - 1
    if foreground_index ~= nil and changed_indexes[foreground_index] then
      cell.fg = self.colors:indexed(foreground_index)
      changed = true
    end
    if background_index ~= nil and changed_indexes[background_index] then
      cell.bg = self.colors:indexed(background_index)
      changed = true
    end
    local underline_index = cell.underline_slot and cell.underline_slot - 1
    if underline_index ~= nil and changed_indexes[underline_index] then
      cell.underline_color = self.colors:indexed(underline_index)
      changed = true
    end
  end
  if refresh_foreground and cell.fg_slot == 0 then
    cell.fg = self.colors.foreground
    changed = true
  end
  if refresh_background and cell.bg_slot == 0 then
    cell.bg = self.colors.background
    changed = true
  end
  if change.all_indexed then
    if cell.fg_slot and cell.fg_slot > 0 then
      cell.fg = self.colors:indexed(cell.fg_slot - 1)
      changed = true
    end
    if cell.bg_slot and cell.bg_slot > 0 then
      cell.bg = self.colors:indexed(cell.bg_slot - 1)
      changed = true
    end
    if cell.underline_slot and cell.underline_slot > 0 then
      cell.underline_color = self.colors:indexed(cell.underline_slot - 1)
      changed = true
    end
  end
  return changed
end

function State:refresh_palette_slots(change)
  local changed_indexes = change.indexes
  if change.index ~= nil then changed_indexes = { [change.index] = true } end
  local refresh_foreground = change.channel == "foreground" or change.channels and change.channels.foreground == true
  local refresh_background = change.channel == "background" or change.channels and change.channels.background == true
  for _, screen in ipairs({ self.primary, self.alternate }) do
    for row = 0, self.rows - 1 do
      for column = 0, self.columns - 1 do
        refresh_palette_cell(self, screen.rows[row].cells[column], change, changed_indexes,
          refresh_foreground, refresh_background)
      end
    end
  end
  -- History is recoloured when read, using semantic palette slots. Retain
  -- only the latest generation, regardless of how many OSC updates arrive.
  self.palette_generation = self.palette_generation + 1
  if refresh_foreground then self.default_cell.fg = self.colors.foreground end
  if refresh_background then self.default_cell.bg = self.colors.background end
  if change.all_indexed or changed_indexes ~= nil or refresh_foreground or refresh_background then
    self.damage:mark_all()
    self.text_damage:mark_all()
    if not change.drift then self:invalidate_search() end
  end
end

function State:configure_palette(configuration)
  assert(type(configuration) == "table", "terminal palette configuration must be a table")
  local previous_foreground, previous_background = self.colors.foreground, self.colors.background
  local previous_indexed = {}
  for index = 0, 255 do previous_indexed[index] = self.colors:indexed(index) end
  self.colors:configure(configuration)
  self:refresh_palette_slots({ all_indexed = true, channels = { foreground = true, background = true } })
  self:emit_effect("palette_changed", { configuration = true })
  local changed = previous_foreground ~= self.colors.foreground or previous_background ~= self.colors.background
  for index = 0, 255 do if previous_indexed[index] ~= self.colors:indexed(index) then changed = true; break end end
  if changed and self.modes.color_scheme_reporting then self:report_color_scheme() end
end

-- Ambient mode's small steps: programs hear of one only when the background turns from light to dark or back.
function State:drift_palette(configuration)
  local before = self.colors.configured_background
  if not self.colors:drift(configuration) then return false end
  self:refresh_palette_slots({ all_indexed = true, channels = { foreground = true, background = true }, drift = true })
  if self.modes.color_scheme_reporting and is_light(before) ~= is_light(self.colors.configured_background) then self:report_color_scheme() end
  return true
end

function State:configure_osc52_write(enabled)
  assert(type(enabled) == "boolean", "terminal OSC 52 enablement must be a boolean")
  self.osc52_write = enabled
end

function State:configure_osc52_read(enabled)
  assert(type(enabled) == "boolean", "terminal OSC 52 read enablement must be a boolean")
  self.osc52_read = enabled
end

function State:configure_widgets(enabled)
  assert(type(enabled) == "boolean", "terminal widget enablement must be a boolean")
  self.widgets_enabled = enabled
end

function State:apply_osc_palette(payload)
  local fields = osc_fields(payload)
  if #fields == 0 or #fields % 2 ~= 0 then return false end
  local changes = {}
  for index = 1, #fields, 2 do
    local palette_index = tonumber(fields[index])
    if palette_index == nil or palette_index < 0 or palette_index > 255 or palette_index % 1 ~= 0 then return false end
    local value = fields[index + 1]
    if value == "?" then
      self:respond(string.format("\27]4;%d;%s\27\\", palette_index, encode_osc_colour(self.colors:indexed(palette_index))))
    else
      local colour = parse_osc_colour(value)
      if colour == nil then return false end
      changes[#changes + 1] = { index = palette_index, colour = colour }
    end
  end
  for _, change in ipairs(changes) do
    self.colors:set_indexed(change.index, change.colour)
    self:refresh_palette_slots({ index = change.index })
  end
  if #changes > 0 then self:emit_effect("palette_changed", { count = #changes }) end
  return true
end

function State:apply_osc_default_colour(channel, command, payload)
  if payload == "?" then
    local value = channel == "foreground" and self.colors.foreground or self.colors.background
    self:respond(string.format("\27]%d;%s\27\\", command, encode_osc_colour(value)))
    return true
  end
  local colour = parse_osc_colour(payload)
  if colour == nil then return false end
  self.colors:set_default(channel, colour)
  self:refresh_palette_slots({ channel = channel })
  self:emit_effect("palette_changed", { default = channel })
  return true
end

function State:apply_osc_cursor_colour(command, payload)
  if command == 112 then
    if payload ~= "" then return false end
    self.cursor_color = self.cursor_default_color
    self.damage:mark(self:index(self.cursor.column, self.cursor.row))
    self:emit_effect("cursor_color_changed", { reset = true })
    return true
  end
  if payload == "?" then
    self:respond(string.format("\27]12;%s\27\\", encode_osc_colour(self.cursor_color)))
    return true
  end
  local colour = parse_osc_colour(payload)
  if colour == nil then return false end
  self.cursor_color = colour
  self.damage:mark(self:index(self.cursor.column, self.cursor.row))
  self:emit_effect("cursor_color_changed", { reset = false })
  return true
end

local osc21_special_colours = {
  background = "background",
  cursor = "cursor",
  foreground = "foreground",
}

local function osc21_key(value)
  if type(value) ~= "string" or value == "" or not value:match("^[A-Za-z_0-9]+$") then return nil end
  if value:match("^%d+$") then
    local index = tonumber(value)
    if index == nil or index < 0 or index > 255 or index % 1 ~= 0 then return nil end
    return { index = index }
  end
  local special = osc21_special_colours[value]
  if special == nil then return nil end
  return { special = special }
end

function State:osc21_colour(key)
  if key.index ~= nil then return self.colors:indexed(key.index) end
  if key.special == "foreground" then return self.colors.foreground end
  if key.special == "background" then return self.colors.background end
  if key.special == "cursor" then return self.cursor_color end
  error("OSC 21 colour key is unsupported")
end

function State:apply_osc21(payload)
  if type(payload) ~= "string" or #payload == 0 or #payload > self.osc21_maximum_bytes then return false end
  local fields = osc_fields(payload)
  if #fields == 0 or #fields > self.osc21_maximum_fields then return false end
  local updates, queries = {}, {}
  for _, field in ipairs(fields) do
    if field == "" then return false end
    local separator = field:find("=", 1, true)
    local raw_key, value
    if separator then
      raw_key = field:sub(1, separator - 1)
      value = field:sub(separator + 1)
    else
      raw_key = field
    end
    local key = osc21_key(raw_key)
    if key == nil then
      if value == "?" and raw_key:match("^[A-Za-z_0-9]+$") then
        queries[#queries + 1] = { raw_key = raw_key }
      else
        return false
      end
    elseif value == "?" then
      queries[#queries + 1] = { key = key, raw_key = raw_key }
    elseif value == nil then
      updates[#updates + 1] = { key = key, reset = true }
    elseif value ~= "" then
      local colour = parse_osc_colour(value)
      if colour == nil then return false end
      updates[#updates + 1] = { colour = colour, key = key, reset = false }
    else
      -- Kitty uses an empty value for dynamic colours. Kiwi does not model the
      -- dynamic selection/cursor policy needed to render that honestly.
      return false
    end
  end

  local indexed, channels = {}, {}
  local palette_changes, cursor_changed, cursor_reset = 0, false, false
  for _, update in ipairs(updates) do
    local key = update.key
    if key.index ~= nil then
      if update.reset then self.colors:reset_indexed(key.index) else self.colors:set_indexed(key.index, update.colour) end
      indexed[key.index] = true
      palette_changes = palette_changes + 1
    elseif key.special == "foreground" or key.special == "background" then
      if update.reset then self.colors:reset_default(key.special) else self.colors:set_default(key.special, update.colour) end
      channels[key.special] = true
      palette_changes = palette_changes + 1
    elseif key.special == "cursor" then
      self.cursor_color = update.reset and self.cursor_default_color or update.colour
      cursor_changed = true
      cursor_reset = update.reset
    else
      return false
    end
  end
  if next(indexed) ~= nil or next(channels) ~= nil then
    self:refresh_palette_slots({ indexes = indexed, channels = channels })
    self:emit_effect("palette_changed", { count = palette_changes, kitty_osc21 = true })
  end
  if cursor_changed then
    self.damage:mark(self:index(self.cursor.column, self.cursor.row))
    self:emit_effect("cursor_color_changed", { kitty_osc21 = true, reset = cursor_reset })
  end
  if #queries > 0 then
    local response = {}
    for _, query in ipairs(queries) do
      local value = query.key and encode_osc_colour(self:osc21_colour(query.key)) or "?"
      response[#response + 1] = query.raw_key .. "=" .. value
    end
    self:respond("\27]21;" .. table.concat(response, ";") .. "\27\\")
  end
  return true
end

function State:set_pointer_shape(shape)
  assert(pointer_shapes[shape] == true, "terminal pointer shape is not supported")
  if self.pointer_shape == shape then return false end
  self.pointer_shape = shape
  self:emit_effect("pointer_shape_changed", { shape = shape })
  return true
end

function State:apply_osc_pointer_shape(payload)
  local shape = payload == "" and "default" or payload
  if pointer_shapes[shape] ~= true then return false end
  self:set_pointer_shape(shape)
  return true
end

function State:apply_osc52(payload)
  local selection, encoded = payload:match("^([^;]*);(.*)$")
  if selection == nil or #selection ~= 1 or selection:find("[^cps]", 1) then return false end
  if encoded == "?" then
    if not self.osc52_read then
      self:emit_effect("clipboard_read_denied", { reason = "disabled", selection = selection })
      return true
    end
    self:emit_effect("clipboard_read_requested", { maximum_bytes = self.osc52_maximum_bytes, selection = selection })
    return true
  end
  if encoded == "" then
    self:emit_effect("clipboard_write_denied", { reason = "clear-disabled", selection = selection })
    return true
  end
  if #encoded > math.floor((self.osc52_maximum_bytes + 2) / 3) * 4 then
    self:emit_effect("clipboard_write_denied", { reason = "over-limit", selection = selection })
    return true
  end
  local decoded_ok, text = pcall(Base64.decode, encoded)
  if not decoded_ok or #text > self.osc52_maximum_bytes or text:find("\0", 1, true) then
    self:emit_effect("clipboard_write_denied", { reason = "invalid", selection = selection })
    return true
  end
  if not self.osc52_write then
    self:emit_effect("clipboard_write_denied", { reason = "disabled", selection = selection })
    return true
  end
  self:emit_effect("clipboard_write_requested", { selection = selection, text = text })
  return true
end

function State:apply_osc9(payload)
  if #payload > 1024 then return false end
  local state, progress = payload:match("^4;([0-4]);(%d%d?%d?)$")
  if state then
    progress = tonumber(progress)
    if progress > 100 then return false end
    self:set_progress_report(tonumber(state), progress)
    self:emit_effect("progress_changed", { progress = progress, state = tonumber(state) })
    return true
  end
  state = payload:match("^4;([0-4])$")
  if state then
    state = tonumber(state)
    if state == 1 then return false end
    self:set_progress_report(state, nil)
    self:emit_effect("progress_changed", { progress = nil, state = state })
    return true
  end
  if payload:find("\0", 1, true) or payload:find("\r", 1, true) or payload:find("\n", 1, true) then return false end
  self:emit_effect("notification_requested", { body = payload })
  return true
end

-- The pane's latest OSC 9;4 progress: state 1 normal, 2 error,
-- 3 indeterminate, 4 paused; state 0 (or nil) clears it. A state without a
-- value keeps the last value, as hosts show it.
function State:set_progress_report(state, progress)
  local previous = self.progress_report
  if state == nil or state == 0 then
    self.progress_report = nil
  else
    if progress == nil and previous then progress = previous.progress end
    self.progress_report = { state = state, progress = progress }
  end
  local current = self.progress_report
  return (previous == nil) ~= (current == nil)
    or (previous and current and (previous.state ~= current.state or previous.progress ~= current.progress)) or false
end

-- OSC 7501: a status report, or "?" to ask whether it is supported.
function State:apply_osc7501(payload)
  local report, reason = ProgramStatus.parse(payload)
  if not report then return reason == "ignored" end
  if report.query then
    self:respond(ProgramStatus.reply)
  elseif self.program_status:apply(report) then
    self:emit_effect("program_status_changed", {})
  end
  return true
end

-- The pane's program exited: running and blocked work ends with it, and so
-- does any progress it reported.
function State:program_exited()
  if self.program_status:drop_transient() then self:emit_effect("program_status_changed", {}) end
  if self:set_progress_report(nil) then self:emit_effect("progress_changed", { state = 0 }) end
end

State.maximum_user_vars = 64
State.maximum_user_var_name_bytes = 64
State.maximum_user_var_value_bytes = 1024

-- iTerm2's OSC 1337 SetUserVar=NAME=BASE64. Only this subcommand is
-- supported; names are short identifiers and values are bounded text.
function State:apply_osc1337(payload)
  local name, encoded = payload:match("^SetUserVar=([^=]*)=(.*)$")
  if not name or #name == 0 or #name > State.maximum_user_var_name_bytes or not name:match("^[A-Za-z0-9_.%-]+$") then
    return false
  end
  if #encoded > math.ceil(State.maximum_user_var_value_bytes / 3) * 4 then return false end
  local value = ""
  if encoded ~= "" then
    local ok, decoded = pcall(Base64.decode, encoded)
    if not ok or decoded == nil or #decoded > State.maximum_user_var_value_bytes or decoded:find("%z") then return false end
    value = decoded
  end
  local previous = self.user_vars[name]
  if previous == nil and self.user_var_count >= State.maximum_user_vars then return false end
  if previous == nil then self.user_var_count = self.user_var_count + 1 end
  self.user_vars[name] = value
  if previous ~= value then self:emit_effect("user_var_changed", { name = name, value = value }) end
  return true
end

function State:apply_osc(action)
  if action.command == 0 then
    self:set_title("icon", action.payload)
    self:set_title("window", action.payload)
  elseif action.command == 1 then
    self:set_title("icon", action.payload)
  elseif action.command == 2 then
    self:set_title("window", action.payload)
  elseif action.command == 7 then
    local event = self.shell:apply_cwd(action.payload, self:shell_position())
    if event then
      self.command_regions:apply(event)
      local directory = self.shell.current_directory
      self:emit_effect("pwd_changed", {
        host = directory.host,
        path = directory.path,
        uri = directory.uri,
      })
    end
  elseif action.command == 8 then
    local parsed = Hyperlink.parse_osc8(action.payload, self.hyperlink_uri_maximum_bytes)
    if parsed == nil then
      self.active_screen.hyperlink_id = nil
      self.stats.hyperlinks.rejected = self.stats.hyperlinks.rejected + 1
    elseif parsed.kind == "close" then
      self.active_screen.hyperlink_id = nil
      self.stats.hyperlinks.closed = self.stats.hyperlinks.closed + 1
    else
      local existing = parsed.id and self.hyperlink_ids[parsed.id] or nil
      if existing and existing.uri ~= parsed.uri then
        self.active_screen.hyperlink_id = nil
        self.stats.hyperlinks.rejected = self.stats.hyperlinks.rejected + 1
      elseif existing then
        self.active_screen.hyperlink_id = existing.id
        self.stats.hyperlinks.opened = self.stats.hyperlinks.opened + 1
      elseif #self.hyperlinks >= self.hyperlink_limit then
        self.active_screen.hyperlink_id = nil
        self.stats.hyperlinks.rejected = self.stats.hyperlinks.rejected + 1
      else
        self.next_hyperlink_id = self.next_hyperlink_id + 1
        local link = { id = self.next_hyperlink_id, uri = parsed.uri }
        self.hyperlinks[link.id] = link
        if parsed.id then self.hyperlink_ids[parsed.id] = link end
        self.active_screen.hyperlink_id = link.id
        self.stats.hyperlinks.opened = self.stats.hyperlinks.opened + 1
      end
    end
  elseif action.command == 4 then
    if not self:apply_osc_palette(action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 10 then
    if not self:apply_osc_default_colour("foreground", 10, action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 11 then
    if not self:apply_osc_default_colour("background", 11, action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 12 or action.command == 112 then
    if not self:apply_osc_cursor_colour(action.command, action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 21 then
    if not self:apply_osc21(action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 22 then
    if not self:apply_osc_pointer_shape(action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 52 then
    if not self:apply_osc52(action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 5522 then
    self:emit_effect("clipboard_mime_packet", action)
  elseif action.command == 72 and self.drag_drop_supported then
    -- kitty drag-and-drop (kiwi.terminal.kitty_dnd); unknown where the host
    -- cannot deliver drops.
    self:emit_effect("drag_drop_packet", action)
  elseif action.command == 9 then
    if not self:apply_osc9(action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 7501 then
    if not self:apply_osc7501(action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == Widget.code and self.widgets_enabled then
    if not Widgets.receive(self, action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 5495 then -- kiwi browse; the host looks for the request of this name
    self:emit_effect("browse_requested", { name = action.payload })
  elseif action.command == 104 then
    if action.payload == "" then
      self.colors:reset_indexed()
      self:refresh_palette_slots({ all_indexed = true })
      self:emit_effect("palette_changed", { reset = "indexed" })
    else
      local palette_index = tonumber(action.payload)
      if palette_index == nil or palette_index < 0 or palette_index > 255 or palette_index % 1 ~= 0 then
        self:record_unknown("osc", { command = action.command })
      else
        self.colors:reset_indexed(palette_index)
        self:refresh_palette_slots({ index = palette_index })
        self:emit_effect("palette_changed", { reset = palette_index })
      end
    end
  elseif action.command == 110 or action.command == 111 then
    if action.payload ~= "" then
      self:record_unknown("osc", { command = action.command })
    else
      local channel = action.command == 110 and "foreground" or "background"
      self.colors:reset_default(channel)
      self:refresh_palette_slots({ channel = channel })
      self:emit_effect("palette_changed", { reset = channel })
    end
  elseif action.command == 1337 then
    if not self:apply_osc1337(action.payload) then self:record_unknown("osc", { command = action.command }) end
  elseif action.command == 133 then
    local event, _, command = self.shell:apply_marker(action.payload, self:shell_position(true))
    if event then
      local region = self.command_regions:apply(event)
      if command and region and region.state == "output" and not region.command_text then region.command_text = command end
      if region then self:attach_command_region(self.active_screen.rows[self.active_screen.cursor.row], region.id) end
      self:emit_effect("shell_marker", {
        column = event.column,
        exit_status = event.exit_status,
        kind = event.kind,
        line_id = event.line_id,
        scope = event.scope,
      })
      if event.kind == "command_finished" and self.fold_long_output > 0 then Folds.automatic(self, self.fold_long_output) end
      -- A new prompt ends any work a program reported as running or blocked.
      if event.kind == "prompt" and self.widgets then Widgets.prompt(self) end
      if event.kind == "prompt" and self.program_status:drop_transient() then
        self:emit_effect("program_status_changed", {})
      end
    end
  else
    self:record_unknown("osc", { command = action.command })
  end
end

function State:place_kitty_image(command)
  local log = not command.image and self.image_log -- rewind replays how text moved, not the image; a widget is replayed itself
  local column, row = self.cursor.column, self.cursor.row
  local screen = self.active_screen
  local bottom = self.rows - 1
  if command.advance and row >= screen.top_margin and row <= screen.bottom_margin
    and self:cursor_within_horizontal_margins(self.cursor) then
    bottom = screen.bottom_margin
    local rows = math.min(command.rows, bottom - screen.top_margin + 1)
    local scroll = row + rows - 1 - bottom
    if scroll > 0 then
      self:scroll_up(scroll)
      row = row - scroll
    end
    if log then log[log.count] = { scroll = math.max(0, scroll) } end
  end
  local placement, previous = self.kitty_placements:place(command, {
    column = column,
    columns = self.columns,
    image = command.image or self.kitty_graphics.images[command.image_id],
    row = row,
    rows = bottom + 1,
    scope = self:selection_scope(),
    screen = screen,
  })
  if not placement then return nil, previous end
  if previous then self:detach_kitty_placement_records({ previous }) end
  self:attach_kitty_placement(placement, screen, row)
  if command.advance then
    self:set_cursor(column + command.columns, math.min(bottom, row + command.rows - 1))
    if log then
      log[log.count] = log[log.count] or { scroll = 0 }
      log[log.count].column, log[log.count].row = self.cursor.column, self.cursor.row
    end
  end
  return placement
end

function State:apply_kitty_placement_action(controls)
  local quiet = KittyGraphics.quiet(controls.q)
  local function respond(status)
    local id = tonumber(controls.i) or 0
    local placement = tonumber(controls.p)
    local response = KittyGraphics.response(id >= 0 and id <= 0xffffffff and math.floor(id) or 0, status,
      quiet, placement and placement >= 1 and placement <= 0xffffffff and math.floor(placement) or nil)
    if response then self:respond(response) end
  end
  if quiet == nil then respond("EINVAL:invalid-quiet"); return end
  if controls.a == "p" and controls.U == "1" then
    if not self.kitty_graphics.unicode_placeholders then respond("EINVAL:unsupported-placeholder-mode"); return end
    for key in pairs(controls) do
      if key ~= "a" and key ~= "i" and key ~= "p" and key ~= "U" and key ~= "C"
        and key ~= "c" and key ~= "r" and key ~= "z" and key ~= "q" then
        respond("EINVAL:unsupported-placement-controls")
        return
      end
    end
    local id = controls.i and controls.i:match("^%d+$") and tonumber(controls.i)
    local image = id and id > 0 and id <= 0xffffffff and self.kitty_graphics.images[id]
    if not image then respond("ENOENT:unknown-image"); return end
    local placement, reason = self.kitty_placements:prepare_display(controls, image, id, self.cell_width, self.cell_height, self:selection_scope())
    if placement then placement, reason = self.kitty_placements:place_virtual(placement) end
    respond(placement and "OK" or "EINVAL:" .. reason)
    return
  end
  local command, reason = self.kitty_placements:parse(controls)
  if command == nil then
    respond("EINVAL:" .. reason)
    return
  end

  if command.kind == "place" then
    local failure
    if command.auto_size then
      local image = self.kitty_graphics.images[command.image_id]
      if not image then respond("ENOENT:unknown-image"); return end
      command, failure = self.kitty_placements:prepare_display(controls, image, command.image_id,
        self.cell_width, self.cell_height, self:selection_scope())
      if not command then respond(KittyGraphics.placement_status(false, failure)); return end
    end
    local placement
    placement, failure = self:place_kitty_image(command)
    respond(KittyGraphics.placement_status(placement, failure))
    return
  end

  if command.mode == "a" or command.mode == "A" then
    local visible = command.mode == "A" and self:kitty_placements_view(self:visible_kitty_virtual_origins())
    self:clear_visible_kitty_placements(visible, true)
    if visible then
      for _, placement in ipairs(visible.placements) do
        if placement.visible and not self.kitty_placements:has_image(placement.image_id)
          and not self.kitty_placements.virtual[placement.image_id] then
          self.kitty_graphics:delete_image(placement.image_id)
        end
      end
    end
    return
  end
  self:detach_kitty_placement_records(self.kitty_placements:delete(command, self:selection_scope()))
  self.kitty_placements:remove_virtual(command.image_id, command.placement_id)
  if command.mode == "I" and (not command.placement_id or not self.kitty_placements:has_image(command.image_id)
    and not self.kitty_placements.virtual[command.image_id]) then
    self.kitty_graphics:delete_image(command.image_id)
  end
end

function State:apply_apc(action)
  if self.image_log then self.image_log.count = self.image_log.count + 1 end
  local result = self.kitty_graphics:apply(action.payload, function(controls, image, id)
    return self.kitty_placements:prepare_display(controls, image, id, self.cell_width, self.cell_height, self:selection_scope())
  end)
  if result.placement then
    if result.placement.virtual then assert(self.kitty_placements:place_virtual(result.placement))
    else assert(self:place_kitty_image(result.placement)) end
  end
  if result.placement_action then self:apply_kitty_placement_action(result.controls) end
  self:release_orphaned_kitty_images()
  if result.response then self:respond(result.response) end
end

function State:apply(action)
  if action.kind == "print" then
    self:write_codepoint(action.text, action.codepoint)
  elseif action.kind == "execute" then
    self:apply_execute(action.code)
  elseif action.kind == "esc" then
    self:apply_esc(action)
  elseif action.kind == "csi" then
    self:apply_csi(action)
  elseif action.kind == "osc" then
    self:apply_osc(action)
  elseif action.kind == "apc" then
    self:apply_apc(action)
  elseif action.kind == "command_table" then
    self.command_table = require("kiwi.terminal.command_table").apply(self.command_table, action.payload)
  elseif action.kind == "dcs" then
    self:apply_dcs(action)
  elseif action.kind == "xtgettcap" then
    self:apply_xtgettcap(action)
  elseif action.kind == "ignore" then
    self:record_unknown(action.family, action.reason)
  else
    error("unknown terminal action: " .. tostring(action.kind))
  end
end

return State
