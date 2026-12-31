local Terminal = require("kiwi.session.terminal")
local StateTransaction = require("kiwi.terminal.state_transaction")
local Config = require("kiwi.config")

local Reload = {}
Reload.__index = Reload

local function dispose(value, errors)
  if not value then return end
  local ok, message = pcall(value.destroy, value)
  if not ok then errors[#errors + 1] = tostring(message) end
end

function Reload:abort()
  if self.finished then return {} end
  assert(not self.activated, "cannot abort an activated configuration")
  self.finished = true
  local errors = {}
  for index = #self.entries, 1, -1 do
    local entry = self.entries[index]
    dispose(entry.renderer, errors)
    if entry.transaction then entry.transaction:abort() end
  end
  if self.owns_font then dispose(self.font, errors) end
  return errors
end

function Reload.prepare(options)
  local current, candidate = options.current, options.candidate
  if current.ambiguous_width ~= candidate.ambiguous_width or current.scrollback_limit ~= candidate.scrollback_limit
    or current.scrollback_memory ~= candidate.scrollback_memory then
    return nil, "ambiguous-width, scrollback-limit and scrollback-memory require a new terminal session"
  end
  local self = setmetatable({ entries = {}, previous_font = options.font, font = options.font }, Reload)
  local ok, message = pcall(function()
    self.owns_font = options.force_font == true or current.font_size ~= candidate.font_size
      or current.font_path ~= candidate.font_path or current.font_family ~= candidate.font_family
      or current.font_family_bold ~= candidate.font_family_bold or current.font_family_italic ~= candidate.font_family_italic
      or current.font_family_bold_italic ~= candidate.font_family_bold_italic or current.font_features_text ~= candidate.font_features_text
      or current.ligatures ~= candidate.ligatures or current.contextual_alternates ~= candidate.contextual_alternates
    -- Do not own the original font if its replacement constructor throws.
    if self.owns_font then self.font = nil; self.font = assert(options.new_font(candidate)) end
    self.columns, self.rows = options.dimensions(self.font)
    assert(self.columns and options.workspace:fits(self.columns, self.rows),
      "font size leaves insufficient space for the current pane layout")
    self.layout = assert(options.workspace:layout(self.columns, self.rows))
    local placements, ids = {}, {}
    for _, placement in ipairs(self.layout) do placements[placement.pane_id] = placement end
    for id in pairs(options.workspace.panes) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local session = options.workspace.panes[id].session
      local original = Terminal.state(session.terminal)
      local placement = placements[id]
      local entry = { session = session,
        previous_renderer = session.renderer, columns = original.columns, rows = original.rows,
        metrics_changed = original.cell_width ~= self.font.cell_width or original.cell_height ~= self.font.cell_height }
      self.entries[#self.entries + 1] = entry
      if placement and options.pane_dimensions then
        entry.columns, entry.rows = options.pane_dimensions(placement, self.font, self.columns, self.rows)
      elseif placement then entry.columns, entry.rows = placement.width, placement.height end
      entry.resized = original.columns ~= entry.columns or original.rows ~= entry.rows
      local transaction = StateTransaction.new(original, { columns = entry.columns, rows = entry.rows })
      entry.transaction = transaction
      local state = transaction.state
      state:set_cell_metrics(self.font.cell_width, self.font.cell_height)
      state:configure_palette(Config.profile_colors(candidate, session.profile))
      state:configure_appearance(Config.cursor_style(candidate), candidate.minimum_contrast)
      state.fold_long_output = candidate.fold_long_output or 0
      state:configure_osc52_read(candidate.osc52_read == "allow")
      state:configure_osc52_write(candidate.osc52_write)
      state:configure_widgets(candidate.widgets ~= false)
      if state.hints.action == "regex" and state.hints.active then state.hints:clear() end
      state:mark_all_dirty()
      -- Replacement textures own independent residency, even when the decoded
      -- pixels and image generations are unchanged.
      for image_id, image in pairs(state.kitty_graphics.images) do
        state.kitty_graphics:release_gpu_upload(image_id, image.generation, "configuration")
      end
      entry.renderer = assert(options.new_renderer(self.font, state, options.renderer_options))
      entry.renderer:invalidate("configuration")
      transaction:seal()
    end
  end)
  if not ok then
    local cleanup = self:abort()
    return nil, tostring(message) .. (#cleanup > 0 and ("; cleanup: " .. table.concat(cleanup, "; ")) or "")
  end
  return self
end

-- No native allocation, parser callbacks or child I/O during activation.
-- The caller installs the configuration and pane projections before finish().
function Reload:activate()
  assert(not self.finished and not self.activated, "configuration reload already activated")
  for _, entry in ipairs(self.entries) do
    entry.transaction:commit()
    entry.session.renderer = entry.renderer
    entry.session.metrics.font = self.font
  end
  self.activated = true
end

function Reload:finish()
  assert(self.activated and not self.finished, "configuration reload must be activated exactly once")
  self.finished = true
  local errors = {}
  for _, entry in ipairs(self.entries) do
    entry.transaction:publish_effects()
    local pty = entry.session.pty
    if pty and (entry.resized or entry.metrics_changed) then
      local ok, message = pcall(pty.resize, pty, entry.columns, entry.rows,
        self.font.cell_width, self.font.cell_height)
      if not ok then errors[#errors + 1] = "PTY resize: " .. tostring(message) end
    end
    dispose(entry.previous_renderer, errors)
  end
  if self.owns_font then dispose(self.previous_font, errors) end
  return errors
end

return Reload
