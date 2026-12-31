-- The terminal keeps integer document rows. A fractional WGPU view adds one
-- history row above them and shifts the drawing inside the original pane.
local Damage = require("kiwi.terminal.damage")
local Folds = require("kiwi.terminal.folds")
local ScrollView = {}

local function document_top(document)
  return Folds.top(document.state, document.scroll_offset)
end

local function visible_document(view, scope)
  local document = view.scroll_source:document(scope)
  if document.scope == "primary" then
    document.scroll_offset, document.top = view.history_offset, document_top
  end
  return document
end

local function selection_rows(view, scope, metadata_only)
  return view.scroll_source:selection_rows(scope, metadata_only)
end

function ScrollView.new(model)
  local view = setmetatable({
    scroll_source = model,
    rows = model.rows + 1,
    scroll_viewport_rows = model.rows,
    cursor = { column = 0, row = 0, visible = false },
    vi_view = false,
    ime_preedit = false,
    document = visible_document,
    selection_rows = selection_rows,
    damage = Damage.new(model.columns * (model.rows + 1)),
    text_damage = Damage.new(model.columns * (model.rows + 1)),
  }, { __index = model })
  view:bind_cells()
  return view
end

function ScrollView.shift(model)
  local fraction = model.history_fraction
  if not fraction or model.active_screen ~= model.primary or Folds.offset(model, model.history_offset) >= Folds.size(model) then
    return nil
  end
  local visible_pixels = math.floor(fraction * model.cell_height + 0.5)
  if visible_pixels < 1 then return nil end
  return 1 - visible_pixels / model.cell_height
end

function ScrollView.update(view, model, shift)
  local offset = Folds.document_offset(model, Folds.offset(model, model.history_offset) + 1)
  if view.history_offset ~= offset or model.damage.dirty_count > 0 then view.damage:mark_all() end
  if view.history_offset ~= offset or model.text_damage.dirty_count > 0 then view.text_damage:mark_all() end
  view.history_offset = offset
  view.scroll_row_shift = shift
end

return ScrollView
