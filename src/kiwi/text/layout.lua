local Utf8 = require("kiwi.terminal.utf8")
local Grapheme = require("kiwi.unicode.grapheme")
local Placeholders = require("kiwi.terminal.kitty_placeholders")
local Width = require("kiwi.terminal.width")
local bit = require("bit")
local Decoration = require("kiwi.text.decoration")
local ShapeCache = require("kiwi.text.shape_cache")

local Layout = {}
Layout.__index = Layout

local function rgba(value)
  return value
end

local function add_cluster_offsets(offsets, text, byte_offset, column)
  local index = 1
  while index <= #text do
    offsets[byte_offset + index - 1] = column
    local first = text:byte(index)
    local length = first <= 0x7f and 1 or first <= 0xdf and 2 or first <= 0xef and 3 or 4
    index = index + length
  end
end

local function cluster_codepoints(cell)
  if cell.codepoints then return cell.codepoints end
  return { Utf8.decode_one(cell.glyph) }
end

local function visible_cells(state, row)
  local visible = state.visible_row and state:visible_row(row)
  return visible and visible.cells
end

local function cell_at(state, column, row, cells)
  if cells then return cells[column] or state.default_cell end
  if state.cell_at_index then return state:cell_at_index(state:index(column, row)) end
  return state.cells[state:index(column, row)]
end

function Layout.new(font_system)
  return setmetatable({
    font_system = assert(font_system, "text layout needs a font system"),
    rows = {},
    generation = 0,
    stats = {},
    shape_cache = ShapeCache.new(),
  }, Layout)
end

function Layout:invalidate_all()
  self.generation = self.generation + 1
end

function Layout:set_font_system(font_system)
  self.font_system.glyph_cache:retain(self, {})
  self.font_system = assert(font_system, "text layout needs a font system")
  self.shape_cache:clear()
  self:invalidate_all()
end

function Layout:destroy()
  if self.font_system.glyph_cache then self.font_system.glyph_cache:retain(self, {}) end
  self.rows = {}
  self.shape_cache:clear()
end

function Layout:begin_frame()
  self.stats = {
    rows_invalidated = 0,
    rows_reused_on_scroll = 0,
    rows_reshaped = 0,
    runs_reshaped = 0,
    runs_built = 0,
    run_cache_hits = 0,
    clusters_examined = 0,
    codepoints_shaped = 0,
    glyphs_produced = 0,
    run_build_cpu_ms = 0,
    shaping_cpu_ms = 0,
    visible_runs = 0,
    visible_glyphs = 0,
    cache_hits = 0,
    cache_misses = 0,
    missing_clusters = 0,
  }
end

function Layout:row_is_dirty(state, row, remapped)
  if self.rows[row] == nil or self.rows[row].generation ~= self.generation or self.rows[row].text_generation ~= self.font_system.text_generation then return true end
  if self.rows[row].capacity_limited and self.rows[row].availability_generation ~= self.font_system.glyph_cache.availability_generation then return true end
  if remapped then return false end
  local damage = state.text_damage or state.damage
  if damage.full then return true end
  for _, range in ipairs(damage:ranges()) do
    local first_row = math.floor(range.first / state.columns)
    local last_row = math.floor((range.first + range.count - 1) / state.columns)
    if row >= first_row and row <= last_row then return true end
  end
  return false
end

-- A viewport-only history scroll changes row positions but leaves shaped cells
-- intact. Drop anything whose document identity or presentation inputs changed.
function Layout:remap_scrolled_rows(state)
  if not state.visible_row or state.history_offset == nil then return false end
  local previous = self.viewport
  local moved_output = previous and state.row_motion_revision ~= previous.motion
  self.viewport = {
    state = state, screen = state.active_screen, generation = state.search_generation,
    offset = state.view_offset and state:view_offset() or state.history_offset, palette = state.palette_generation, columns = state.columns, rows = state.rows,
    reverse = state.modes.reverse_video, width_policy = state.width_policy,
    motion = state.row_motion_revision, presentation = state.presentation_revision,
  }
  if not previous or previous.state ~= state or previous.screen ~= state.active_screen
    or previous.palette ~= state.palette_generation or previous.presentation ~= state.presentation_revision
    or previous.reverse ~= state.modes.reverse_video or previous.width_policy ~= state.width_policy
    or previous.columns ~= state.columns or previous.rows ~= state.rows then return false end
  if moved_output then
    local by_line, moved = {}, {}
    for _, candidate in pairs(self.rows) do
      if candidate.line_id then by_line[candidate.line_id] = candidate end
    end
    for row = 0, state.rows - 1 do
      local visible = state:visible_row(row)
      local candidate = visible and by_line[visible.line_id]
      if candidate and candidate.text_revision == visible.text_revision then moved[row] = candidate end
    end
    self.rows = moved
    return true
  end
  if previous.generation ~= state.search_generation then return false end
  local shift = self.viewport.offset - previous.offset
  if shift == 0 or math.abs(shift) >= state.rows then return false end
  local moved = {}
  for row = 0, state.rows - 1 do
    local candidate = self.rows[row - shift]
    local visible = state:visible_row(row)
    if candidate and visible and candidate.line_id == visible.line_id then
      moved[row] = candidate
    end
  end
  self.rows = moved
  return true
end

function Layout:append_glyph(state, output, face, shaped, column, row, cell, pen_x)
  local cached, reason = self.font_system.glyph_cache:get_or_insert(face, shaped.glyph_id, self)
  if reason == "empty-bitmap" then return end
  if cached == nil then
    local fallback_face = self.font_system:face_for_cluster({ string.byte("?") }, cell.flags) or self.font_system.primary
    local fallback_id = fallback_face:glyph_index(string.byte("?"))
    cached = self.font_system.glyph_cache:get_or_insert(fallback_face, fallback_id, self)
    if cached == nil then
      self.stats.missing_clusters = self.stats.missing_clusters + 1
      return
    end
    reason = reason or "missing-glyph"
  end
  local bitmap = cached.bitmap
  local metrics = self.font_system.metrics
  local x = (pen_x + shaped.x_offset / 64 + bitmap.left) / metrics.cell_width
  local y = row + (metrics.baseline - bitmap.top - shaped.y_offset / 64) / metrics.cell_height
  local width, height = bitmap.width / metrics.cell_width, bitmap.height / metrics.cell_height
  if bitmap.color then
    local fit = math.min(1, (cell.width or 1) / width, 1 / height)
    width, height = width * fit, height * fit
    x, y = column + ((cell.width or 1) - width) / 2, row + (1 - height) / 2
  end
  output[#output + 1] = {
    x = x, y = y, width = width, height = height,
    u0 = cached.u0,
    v0 = cached.v0,
    u1 = cached.u1,
    v1 = cached.v1,
    fg = rgba(state.presentation_colors and select(1, state:presentation_colors(cell)) or cell.fg),
    flags = bit.bor(cell.flags or 0, bitmap.color and 0x20000000 or 0),
    glyph_id = cached.glyph_id,
    face_id = cached.face_id,
    cluster_column = column,
    atlas_page = 0,
    cache_entry = cached,
    missing_reason = reason,
    row = row,
    shape_cluster = shaped.cluster,
    x_advance = shaped.x_advance,
    y_advance = shaped.y_advance,
    x_offset = shaped.x_offset,
    y_offset = shaped.y_offset,
  }
end

function Layout:shape_run(state, run, row, output)
  local started = os.clock()
  local shaped, hit = self.shape_cache:shape(run.face, run.text, self.font_system.shape_options)
  self.stats.shaping_cpu_ms = self.stats.shaping_cpu_ms + (os.clock() - started) * 1000
  if hit then
    self.stats.run_cache_hits = self.stats.run_cache_hits + 1
  else
    self.stats.runs_reshaped = self.stats.runs_reshaped + 1
    self.stats.codepoints_shaped = self.stats.codepoints_shaped + run.codepoint_count
  end
  self.stats.glyphs_produced = self.stats.glyphs_produced + #shaped
  local pen_x = run.column * self.font_system.metrics.cell_width
  local previous_column
  for _, glyph in ipairs(shaped) do
    local column = run.offset_columns[glyph.cluster] or run.column
    -- A fallback font's advance is not the terminal grid's cell width.
    -- Keep marks in their shaped cluster, but anchor each new cluster to its
    -- terminal column. This also preserves the columns following ligatures.
    if column ~= previous_column then pen_x = column * self.font_system.metrics.cell_width end
    previous_column = column
    local cell = run.cells[column]
    if cell then self:append_glyph(state, output, run.face, glyph, column, row, cell, pen_x) end
    pen_x = pen_x + glyph.x_advance / 64
  end
end

function Layout:build_runs(state, row, cells)
  local started = os.clock()
  cells = cells or visible_cells(state, row)
  local runs, run = {}, nil
  local function flush()
    if run then
      run.text = table.concat(run.text_parts)
      runs[#runs + 1] = run
    end
    run = nil
  end
  local placeholder = state.kitty_graphics and state.kitty_graphics.unicode_placeholders and Placeholders.codepoint
  for column = 0, state.columns - 1 do
    local cell = cell_at(state, column, row, cells)
    if not cell.continuation and cell.glyph ~= " " and cell.glyph ~= ""
      and not (placeholder and cell.codepoints and cell.codepoints[1] == placeholder) then
      self.stats.clusters_examined = self.stats.clusters_examined + 1
      local codepoints = cluster_codepoints(cell)
      local face = self.font_system:face_for_cluster(codepoints, cell.flags)
      local missing = face == nil
      local width = cell.width or 1
      if face == nil then
        flush()
        self.stats.missing_clusters = self.stats.missing_clusters + 1
        face = self.font_system.primary
      elseif run and (run.face ~= face or run.next_column ~= column) then
        flush()
      end
      if face then
        if run == nil then
          run = { face = face, text_parts = {}, byte_length = 0, offset_columns = {}, cells = {},
            column = column, next_column = column, codepoint_count = 0 }
        end
        local display_text = missing and "?" or cell.display_text or cell.glyph
        local byte_offset = run.byte_length
        run.text_parts[#run.text_parts + 1] = display_text
        run.byte_length = run.byte_length + #display_text
        add_cluster_offsets(run.offset_columns, display_text, byte_offset, column)
        run.cells[column] = cell
        run.codepoint_count = run.codepoint_count + #codepoints
        run.next_column = column + width
      end
    else
      flush()
    end
  end
  flush()
  self.stats.runs_built = self.stats.runs_built + #runs
  self.stats.run_build_cpu_ms = self.stats.run_build_cpu_ms + (os.clock() - started) * 1000
  return runs
end

function Layout:shape_runs(state, runs, row)
  local output = {}
  for _, run in ipairs(runs) do self:shape_run(state, run, row, output) end
  return output
end

function Layout:shape_row(state, row)
  -- Resolve the history row and its palette once for both shaping passes.
  local cells = visible_cells(state, row)
  local output = self:shape_runs(state, self:build_runs(state, row, cells), row)
  for column = 0, state.columns - 1 do self:append_decorations(state, output, column, row, cell_at(state, column, row, cells)) end
  return output
end

local function append_decoration(layout, output, column, row, flags, style, color, hyperlink)
  local system = layout.font_system
  local cached = system.glyph_cache:get_or_insert(system.decoration_face, style, layout)
  if not cached then return end
  output[#output + 1] = {
    x = column, y = row, width = 1, height = 1,
    u0 = cached.u0, v0 = cached.v0, u1 = cached.u1, v1 = cached.v1,
    fg = color, flags = bit.bor(bit.band(flags, 0x08), hyperlink and Decoration.hyperlink_flag or 0),
    glyph_id = cached.glyph_id, face_id = 0, cluster_column = column,
    atlas_page = 0, cache_entry = cached, row = row, decoration = style,
  }
end

function Layout:append_decorations(state, output, column, row, cell)
  local flags = cell.flags or 0
  if bit.band(flags, 0x80) ~= 0 or bit.band(flags, 0x320) == 0 then return end
  local system = self.font_system
  if not system.decoration_face then system.decoration_face = Decoration.new(system.metrics) end
  local foreground = state.presentation_colors and select(1, state:presentation_colors(cell)) or cell.fg
  if bit.band(flags, 0x20) ~= 0 then
    append_decoration(self, output, column, row, flags, cell.underline_style or 1, cell.underline_color or foreground)
  end
  if bit.band(flags, 0x100) ~= 0 then append_decoration(self, output, column, row, flags, Decoration.strike, foreground) end
  if bit.band(flags, 0x200) ~= 0 then append_decoration(self, output, column, row, flags, 1, foreground, true) end
end

function Layout:append_preedit(state, output)
  local preedit = state.ime_preedit
  if type(preedit) ~= "table" or type(preedit.text) ~= "string" or #preedit.text == 0 then return end
  if type(preedit.column) ~= "number" or type(preedit.row) ~= "number" then return end
  local codepoints = {}
  local valid = true
  local decoder = Utf8.Decoder.new(function(codepoint, _, replaced)
    if replaced then valid = false else codepoints[#codepoints + 1] = codepoint end
  end)
  for index = 1, #preedit.text do decoder:feed_byte(preedit.text:byte(index)) end
  decoder:finish()
  if not valid or #codepoints == 0 then return end

  local column = math.max(0, math.floor(preedit.column))
  local row = math.max(0, math.floor(preedit.row))
  local metrics = self.font_system.metrics
  local cell = { bg = state.default_cell.bg, fg = state.default_cell.fg, flags = 0x20 }
  for _, cluster in ipairs(Grapheme.segment(codepoints)) do
    if column >= state.columns then
      column = 0
      row = row + 1
    end
    if row >= state.rows then break end
    local face = self.font_system:face_for_cluster(cluster)
    local cluster_width = Width.columns(cluster, state.width_policy)
    cell.width = cluster_width
    if face ~= nil then
      local text_parts = {}
      for _, codepoint in ipairs(cluster) do text_parts[#text_parts + 1] = Utf8.encode(codepoint) end
      local shaped = face:shape(table.concat(text_parts), self.font_system.shape_options)
      local pen_x = column * metrics.cell_width
      for _, glyph in ipairs(shaped) do
        self:append_glyph(state, output, face, glyph, column, row, cell, pen_x)
        pen_x = pen_x + glyph.x_advance / 64
      end
      self.stats.glyphs_produced = self.stats.glyphs_produced + #shaped
    end
    for offset = 0, math.min(cluster_width, state.columns - column) - 1 do
      self:append_decorations(state, output, column + offset, row, cell)
    end
    column = column + cluster_width
  end
end

function Layout:update(state, pack_offsets)
  self:begin_frame()
  if self.shape_generation ~= self.font_system.text_generation then
    self.shape_cache:clear()
    self.shape_generation = self.font_system.text_generation
  end
  local cache = self.font_system.glyph_cache
  local remapped = self:remap_scrolled_rows(state)
  local dirty, retained = {}, {}
  for row = 0, state.rows - 1 do
    dirty[row] = self:row_is_dirty(state, row, remapped)
    if not dirty[row] then
      if remapped then self.stats.rows_reused_on_scroll = self.stats.rows_reused_on_scroll + 1 end
      for _, glyph in ipairs(self.rows[row].glyphs) do retained[#retained + 1] = glyph end
    end
  end
  cache:retain(self, retained)
  for row in pairs(self.rows) do if row >= state.rows then self.rows[row] = nil end end
  local glyphs, offsets = {}, pack_offsets and {} or nil
  for row = 0, state.rows - 1 do
    if dirty[row] then
      self.stats.rows_invalidated = self.stats.rows_invalidated + 1
      self.stats.cache_misses = self.stats.cache_misses + 1
      local runs_before = self.stats.runs_built
      local failures_before = cache.stats.capacity_failures
      local glyphs = self:shape_row(state, row)
      local visible = state.visible_row and state:visible_row(row)
      self.rows[row] = {
        generation = self.generation,
        text_generation = self.font_system.text_generation,
        glyphs = glyphs,
        line_id = visible and visible.line_id,
        text_revision = visible and visible.text_revision,
        shaped_row = row,
        runs = self.stats.runs_built - runs_before,
        capacity_limited = cache.stats.capacity_failures > failures_before,
        availability_generation = cache.availability_generation,
      }
      self.stats.rows_reshaped = self.stats.rows_reshaped + 1
    else
      self.stats.cache_hits = self.stats.cache_hits + 1
    end
    local entry = self.rows[row]
    self.stats.visible_runs = self.stats.visible_runs + entry.runs
    local shift = row - entry.shaped_row
    for _, glyph in ipairs(entry.glyphs) do
      local index = #glyphs + 1
      if shift == 0 then glyphs[index] = glyph
      elseif offsets then
        glyphs[index], offsets[index] = glyph, shift
      else
        local shifted = {}
        for key, value in pairs(glyph) do shifted[key] = value end
        shifted.y, shifted.row = glyph.y + shift, row
        glyphs[index] = shifted
      end
    end
  end
  self:append_preedit(state, glyphs)
  self.stats.visible_glyphs = #glyphs
  if state.text_damage then state.text_damage:clear() end
  return glyphs, offsets
end

return Layout
