-- The widgets of one pane: where they are, their text, and their buttons.
--
-- A widget is a Kitty placement whose image Kiwi draws itself, so scrolling,
-- history, clipping and clearing are the image code's. Under it, its cells hold
-- what it says as concealed text, which selection, search and VoiceOver read
-- like any other. Those cells also tell whether it is still there: when a
-- program erases or writes over one, the widget goes and the rest is shown.
--
-- state.widgets exists only once a pane has had a widget. Nothing here keeps a
-- reference to a State: configuration reloads copy the whole state.
local Attributes = require("kiwi.terminal.attributes")
local Cell = require("kiwi.terminal.cell")
local Contrast = require("kiwi.terminal.contrast")
local KittyGraphics = require("kiwi.terminal.kitty_graphics")
local Widget = require("kiwi.terminal.widget")
local bit = require("bit")

local Widgets = { maximum = 64, maximum_widget_bytes = 8 * 1024 * 1024, maximum_pane_bytes = 32 * 1024 * 1024 }
local concealed = Attributes.flags.concealed
local pictures = 0

local function live_rows(state, scope)
  local screen = scope == "primary" and state.primary or state.alternate
  local rows = {}
  for index = 0, state.rows - 1 do rows[screen.rows[index].line_id] = screen.rows[index] end
  return rows
end

local function find_row(state, scope, rows, line_id)
  if rows[line_id] then return rows[line_id] end
  local index = scope == "primary" and state.scrollback:position(line_id)
  return index and state.scrollback:get(index)
end

-- Ask for a frame that shows a widget's rows again.
local function touch(state, widget)
  local record = widget.record
  if not record or record.scope ~= state:selection_scope() then return end
  if state.history_offset > 0 then return state:mark_all_dirty() end
  local wanted = {}
  for _, reference in ipairs(record.rows) do wanted[reference.line_id] = true end
  for index = 0, state.rows - 1 do
    if wanted[state.active_screen.rows[index].line_id] then
      state.damage:mark_range(index * state.columns, state.columns)
      state.text_damage:mark_range(index * state.columns, state.columns)
    end
  end
end

local function blank(state, flags)
  local base = state.default_cell
  return { glyph = " ", fg = base.fg, bg = base.bg, fg_slot = base.fg_slot, bg_slot = base.bg_slot, flags = flags or 0, width = 1 }
end

local function put(cells, column, cell)
  local old = cells[column]
  if old.glyph == cell.glyph and old.flags == cell.flags and old.width == cell.width and old.continuation == cell.continuation
    and old.fg == cell.fg and old.bg == cell.bg and old.fg_slot == cell.fg_slot and old.bg_slot == cell.bg_slot
    and old.hyperlink_id == nil and old.underline_style == nil then return false end
  if Cell.is_compact(old) then cells[column] = Cell.pack(cell) else Cell.copy_into(old, cell) end
  return true
end

-- Fill part of a row with a widget's text, or with blanks when text is nil.
local function write_row(state, row, column, columns, text)
  local cells, changed, last = row.cells, false, column + columns - 1
  local flags = text and concealed or 0
  if cells[column].continuation then changed = put(cells, column - 1, blank(state)) end
  if cells[last + 1] and cells[last + 1].continuation then changed = put(cells, last + 1, blank(state)) or changed end
  local at = column
  for _, cluster in ipairs(text and Widget.clusters(text, state.width_policy) or {}) do
    if at + cluster.width - 1 > last then break end
    local cell = blank(state, flags)
    cell.glyph, cell.codepoints, cell.width = cluster.glyph, cluster.codepoints, cluster.width
    changed = put(cells, at, cell) or changed
    if cluster.width == 2 then
      local rest = blank(state, flags)
      rest.glyph, rest.width, rest.continuation, rest.anchor_column = "", 0, true, at
      changed = put(cells, at + 1, rest) or changed
    end
    at = at + cluster.width
  end
  for index = at, last do changed = put(cells, index, blank(state, flags)) or changed end
  if changed then
    row.text_revision = (row.text_revision or 0) + 1
    state:invalidate_search()
  end
end

local function write_text(state, widget)
  local record = widget.record
  local rows, lines = live_rows(state, record.scope), Widget.lines(widget, record.columns, state.width_policy)
  for _, reference in ipairs(record.rows) do
    local row = find_row(state, record.scope, rows, reference.line_id)
    local text = lines[reference.source_row + 1] or ""
    -- A row that says the same and was not written to since is left alone.
    if row and (reference.text ~= text or reference.columns ~= record.columns or reference.revision ~= row.text_revision) then
      write_row(state, row, record.column, record.columns, text)
      reference.revision, reference.text, reference.columns = row.text_revision, text, record.columns
    end
  end
  touch(state, widget)
end

-- Whether a row still holds the widget's own cells.
local function row_is_whole(record, reference, row)
  if row.text_revision == reference.revision and reference.revision then return true end
  for column = record.column, record.column + record.columns - 1 do
    local cell = row.cells[column]
    if not cell or bit.band(cell.flags, concealed) == 0 then return false end
  end
  reference.revision = row.text_revision
  return true
end

local function is_whole(state, widget)
  local record = widget.record
  local rows = live_rows(state, record.scope)
  for _, reference in ipairs(record.rows) do
    local row = find_row(state, record.scope, rows, reference.line_id)
    if not row or not row_is_whole(record, reference, row) then return false end
  end
  return true
end

local function forget(store, widget)
  for index = #store.list, 1, -1 do if store.list[index] == widget then table.remove(store.list, index) end end
  if store.by_id[widget.id] == widget then store.by_id[widget.id] = nil end
  store.by_image[widget.image_id] = nil
  if store.hover and store.hover.widget == widget then store.hover = nil end
  if store.pressed and store.pressed.widget == widget then store.pressed = nil end
end

-- Placements are also removed by scrolling, erasing and resetting.
local function prune(store)
  for index = #store.list, 1, -1 do
    if not store.list[index].record.index then forget(store, store.list[index]) end
  end
end

-- Take a widget away. Its text stays, now visible, unless erase is set.
local function drop(state, widget, erase)
  local record = widget.record
  if record.index then
    touch(state, widget)
    local rows = live_rows(state, record.scope)
    for _, reference in ipairs(record.rows) do
      local row = find_row(state, record.scope, rows, reference.line_id)
      if row and erase then write_row(state, row, record.column, record.columns)
      elseif row then
        for column = record.column, record.column + record.columns - 1 do
          local cell = row.cells[column]
          if cell and bit.band(cell.flags, concealed) ~= 0 then cell.flags = cell.flags - concealed end
        end
        row.text_revision = (row.text_revision or 0) + 1
      end
    end
    state:detach_kitty_placement_records({ (state.kitty_placements:remove(record, "widget-removed")) })
  end
  forget(state.widgets, widget)
end

-- Whether naming this widget again means it, and not one from an earlier run. A
-- shell that marks its prompts tells runs apart; otherwise it must be on screen.
local function is_current(state, widget)
  if widget.earlier then return false end -- put back by rewind
  if #state.command_regions.regions > 0 then return widget.prompts == state.widgets.prompts end
  local rows = live_rows(state, widget.record.scope)
  for _, reference in ipairs(widget.record.rows) do if not rows[reference.line_id] then return false end end
  return true
end

local function on_screen(state, widget)
  local rows = live_rows(state, widget.record.scope)
  for _, reference in ipairs(widget.record.rows) do if not rows[reference.line_id] then return false end end
  return #widget.record.rows == widget.record.row_count
end

local function own(state, widget)
  local host = state.widget_host and state.widget_host()
  widget.owner = host and host:foreground_group() or nil
  -- A shell that runs $(...) at its prompt is its own foreground program. It may only
  -- be answered while it says that a command runs, never when it is reading a command.
  local open = state.command_regions.open
  if host and host:is_shell(widget.owner) and not (open and open.state == "output") then widget.owner = nil end
end

local function store_of(state)
  if not state.widgets then
    state.widgets = { list = {}, by_id = {}, by_image = {}, prompts = 0, contrast = {} }
  end
  return state.widgets
end

local image = { width = 1, height = 1 } -- placing needs an image; the real one is drawn when shown

local function place(state, patch)
  local widget = Widget.new(patch)
  if not widget then return false end
  local store = store_of(state)
  if #store.list >= Widgets.maximum then drop(state, store.list[1]) end
  state.widget_serial = (state.widget_serial or 0) + 1
  widget.image_id = KittyGraphics.widget_image_ids + state.widget_serial
  local cursor = state.active_screen.cursor
  local columns = math.min(widget.columns, state.columns - cursor.column)
  local rows = math.min(widget.rows, state.rows)
  local stays = patch.cursor == "stay"
  local record = state:place_kitty_image({
    kind = "place", image = image, image_id = widget.image_id, placement_id = 0, z = 0, columns = columns, rows = rows,
    draw = { x = 0, y = 0, width = columns, height = rows }, advance = not stays,
  })
  if not record then return false end
  record.widget, widget.record, widget.id, widget.revision, widget.prompts = true, record, patch.id, 1, store.prompts
  store.list[#store.list + 1], store.by_image[widget.image_id] = widget, widget
  if patch.id then store.by_id[patch.id] = widget end -- an older widget of that name stays as it is
  own(state, widget)
  write_text(state, widget)
  if not stays then
    state:set_cursor(state:carriage_return_column(), state.active_screen.cursor.row)
    state:index_line()
  end
  return true
end

-- Handle one OSC 5494 payload. False when it is malformed.
function Widgets.receive(state, payload)
  local patch = Widget.parse(payload)
  if not patch then return false end
  if patch.query then
    state:respond(Widget.reply)
    return true
  end
  local store = state.widgets
  if store then prune(store) end
  if patch.a == "place" then return place(state, patch) end
  local widget = store and patch.id and store.by_id[patch.id]
  if widget and state.image_log and not on_screen(state, widget) then state.widget_unseen = true end -- rewind keeps only the screen
  if widget and not is_whole(state, widget) then
    drop(state, widget)
    widget = nil
  end
  if patch.a == "show" and (not widget or not is_current(state, widget) or patch.type and patch.type ~= widget.type) then
    return place(state, patch)
  end
  if not widget then return true end -- it scrolled away or was erased
  if patch.a == "remove" then
    drop(state, widget, true)
    return true
  end
  if not Widget.apply(widget, patch) then return false end
  widget.revision = widget.revision + 1
  if widget.type == "buttons" then own(state, widget) end
  write_text(state, widget)
  return true
end

-- A new shell prompt: what asked before it no longer reads an answer.
function Widgets.prompt(state)
  state.widgets.prompts = state.widgets.prompts + 1
  Widgets.stop_buttons(state)
end

function Widgets.stop_buttons(state)
  for _, widget in ipairs(state.widgets.list) do
    if widget.type == "buttons" and widget.owner then
      widget.owner = nil
      if widget.record.index then touch(state, widget) end
    end
  end
end

-- Whether a click may be answered: the program that asked is in the foreground
-- and reads single keys, so the reply cannot be left for a shell to read later.
function Widgets.is_live(state, widget)
  if not widget.owner or widget.done then return false end
  local host = state.widget_host and state.widget_host()
  if not host then return false end
  if not host:group_exists(widget.owner) then
    widget.owner = nil
    return false
  end
  return host:reads_keys(widget.owner)
end

-- Before the primary screen is wrapped to a new width: lift its widgets off, so
-- their text is not wrapped. Cells are replaced, not changed: a configuration
-- reload shares them with the live screen.
function Widgets.lift(state)
  local store = state.widgets
  if not store then return end
  prune(store)
  local lifted, rows = {}, live_rows(state, "primary")
  for index = #store.list, 1, -1 do
    local widget = store.list[index]
    local record = widget.record
    if record.scope == "primary" then
      if is_whole(state, widget) then
        for _, reference in ipairs(record.rows) do
          local row, cells = find_row(state, "primary", rows, reference.line_id), {}
          for column = 0, state.columns - 1 do
            local cell = row.cells[column]
            local inside = column >= record.column and column < record.column + record.columns
            cells[column] = inside and (Cell.is_compact(cell) and Cell.pack(blank(state)) or blank(state)) or cell
          end
          row.cells, row.text_revision = cells, (row.text_revision or 0) + 1
        end
        table.insert(lifted, 1, { widget = widget, line_id = record.rows[1].line_id, column = record.column, scope = "primary",
          source_row = record.rows[1].source_row, count = #record.rows })
      else drop(state, widget) end
    end
  end
  return lifted
end

local function fit(state, widget)
  local record = widget.record
  record.columns = math.min(widget.columns, state.columns - record.column)
  record.draw = { x = 0, y = 0, width = record.columns, height = record.row_count }
  write_text(state, widget)
end

-- After a resize: put lifted widgets back where their first row went, and give
-- every widget the width it asked for as far as the pane has it.
function Widgets.settle(state, lifted)
  local store = state.widgets
  if not store then return end
  for _, entry in ipairs(lifted or {}) do
    local widget, document = entry.widget, state:document("primary")
    local position = document:position(entry.line_id)
    local rows, history = {}, state.scrollback:size()
    if position then
      for offset = 0, math.min(entry.count, document:count() - position + 1) - 1 do
        local index = position + offset
        rows[offset] = index <= history and state.scrollback:get(index) or state.primary.rows[index - history - 1]
      end
    end
    local column = math.max(0, math.min(state.columns - 1, entry.column))
    local record = rows[0] and state.kitty_placements:place({
      image_id = widget.image_id, placement_id = 0, z = 0, columns = widget.columns, rows = widget.record.row_count, draw = widget.record.draw,
    }, { column = column, columns = state.columns, image = image, row = 0, rows = #rows + 1, scope = "primary", screen = { rows = rows } })
    if record then
      state:attach_kitty_placement(record, { rows = rows }, 0)
      for _, reference in ipairs(record.rows) do reference.source_row = reference.source_row + entry.source_row end
      record.widget, widget.record = true, record
    end
  end
  prune(store)
  local placed = {}
  for _, entry in ipairs(lifted or {}) do placed[entry.widget] = true end
  for index = #store.list, 1, -1 do
    local widget = store.list[index]
    if placed[widget] or is_whole(state, widget) then fit(state, widget) else drop(state, widget) end
  end
end

local saved_fields = { "id", "type", "label", "text", "unit", "value", "max", "min", "color", "items", "ref", "done", "keep", "columns", "rows", "revision" }

-- The widgets on screen, for rewind: enough to put them back in another State.
function Widgets.save(state)
  local store = state.widgets
  if not store then return end
  prune(store)
  local saved, bytes = {}, 0
  for _, widget in ipairs({ unpack(store.list) }) do
    local record = widget.record
    local screen, entry = state[record.scope], nil
    for index = 0, state.rows - 1 do
      for _, reference in ipairs(record.rows) do
        if reference.line_id == screen.rows[index].line_id then
          entry = entry or { row = index, source_row = reference.source_row, count = 0, texts = {} }
          entry.count = entry.count + 1
          entry.texts[reference.source_row] = reference.text
        end
      end
    end
    if entry and not is_whole(state, widget) then drop(state, widget) -- written over; drawing it does the same
    elseif entry then
      entry.scope, entry.column, entry.columns, entry.row_count = record.scope, record.column, record.columns, record.row_count
      entry.named, entry.earlier, entry.fields = store.by_id[widget.id] == widget, not is_current(state, widget), {}
      for _, field in ipairs(saved_fields) do entry.fields[field] = widget[field] end
      if widget.values then entry.fields.values = { unpack(widget.values) } end
      saved[#saved + 1], bytes = entry, bytes + 700 + 16 * #(widget.values or {})
    end
  end
  return saved[1] and saved, bytes
end

function Widgets.restore(state, saved)
  local store = store_of(state)
  for _, entry in ipairs(saved) do
    local widget = {}
    for field, value in pairs(entry.fields) do widget[field] = value end
    if widget.values then widget.values = { unpack(widget.values) } end
    state.widget_serial = (state.widget_serial or 0) + 1
    widget.image_id, widget.prompts, widget.earlier = KittyGraphics.widget_image_ids + state.widget_serial, 0, entry.earlier
    local record = state.kitty_placements:place({
      image_id = widget.image_id, placement_id = 0, z = 0, columns = entry.columns, rows = entry.row_count,
      draw = { x = 0, y = 0, width = entry.columns, height = entry.row_count },
    }, { column = entry.column, columns = state.columns, image = image, row = entry.row, rows = entry.row + entry.count, scope = entry.scope, screen = state[entry.scope] })
    if record then
      state:attach_kitty_placement(record, state[entry.scope], entry.row)
      for index, reference in ipairs(record.rows) do
        reference.source_row = reference.source_row + entry.source_row
        reference.text, reference.columns, reference.revision = entry.texts[reference.source_row], entry.columns, state[entry.scope].rows[entry.row + index - 1].text_revision
      end
      record.widget, widget.record = true, record
      store.list[#store.list + 1], store.by_image[widget.image_id] = widget, widget
      if entry.named then store.by_id[widget.id] = widget end
    end
  end
end

local function contrast_color(state, index)
  local background = state.colors.background
  return Contrast.adjust(index and state.colors:indexed(index) or state.colors.foreground, background, 3, state.widgets.contrast)
end

-- Draw the widgets that are in view and changed. Hides nothing else: `view` is
-- the pane's list of placements for this frame.
function Widgets.prepare(state, view, draw)
  local store = state.widgets
  if #store.list == 0 then return end
  prune(store)
  local shown, bytes = {}, 0
  for index = #view.placements, 1, -1 do -- the newest widget wins when memory runs out
    local placement = view.placements[index]
    local widget = placement.visible and store.by_image[placement.image_id]
    if widget then
      local record, whole = widget.record, true
      local revisions = {}
      for _, reference in ipairs(record.rows) do revisions[reference.source_row] = reference end
      for _, row in ipairs(placement.rows) do
        whole = whole and row_is_whole(record, revisions[row.source_row], state:visible_row(row.row))
      end
      local width, height = record.columns * (state.cell_width or 0), record.row_count * (state.cell_height or 0)
      local scale = math.min(1, math.sqrt(Widgets.maximum_widget_bytes / math.max(1, width * height * 4)))
      width, height = math.floor(width * scale), math.floor(height * scale)
      if not whole or width < 1 or height < 1 or bytes + width * height * 4 > Widgets.maximum_pane_bytes then
        if width >= 1 and height >= 1 then drop(state, widget) end
        placement.visible = false
      else
        shown[widget], bytes = true, bytes + width * height * 4
        local live = widget.type == "buttons" and Widgets.is_live(state, widget)
        local hover = store.hover and store.hover.widget == widget and store.hover.index or 0
        local pressed = store.pressed and store.pressed.widget == widget and store.pressed.inside and store.pressed.index or 0
        local accent = contrast_color(state, Widget.colors[widget.color or "blue"])
        local key = table.concat({ widget.revision, record.columns, state.cell_width, state.cell_height, state.colors.foreground,
          state.colors.background, accent, live and 1 or 0, hover, pressed }, ":")
        local picture = widget.picture
        if not picture or picture.key ~= key then
          if not picture or picture.width ~= width or picture.height ~= height then
            pictures = pictures + 1 -- never the same in two States: rewind shows several in one pane
            picture = { id = widget.image_id, generation = pictures, frame_revision = 0, width = width, height = height,
              bytes = width * height * 4, frame_bytes = width * height * 4 }
            widget.picture = picture
          end
          picture.key, picture.frame_revision = key, picture.frame_revision + 1
          picture.pixels = (draw or require("kiwi.renderer.widget_picture").draw)(widget, picture, {
            columns = record.columns, rows = record.row_count, cell_width = state.cell_width * scale, cell_height = state.cell_height * scale,
            foreground = state.colors.foreground, background = state.colors.background, accent = accent,
            live = live, hover = live and hover or 0, pressed = live and pressed or 0, policy = state.width_policy,
          })
        end
      end
    end
  end
  for _, widget in ipairs(store.list) do if not shown[widget] then widget.picture = nil end end
end

function Widgets.picture(state, image_id)
  local widget = state.widgets and state.widgets.by_image[image_id]
  return widget and widget.picture
end

local function button_at(state, row, column)
  local line_id = state:visible_row(row).line_id
  for index = #state.widgets.list, 1, -1 do
    local widget = state.widgets.list[index]
    local record = widget.record
    if widget.type == "buttons" and record.index and record.scope == state:selection_scope()
      and column >= record.column and column < record.column + record.columns then
      for _, reference in ipairs(record.rows) do
        if reference.line_id == line_id then
          for number, button in ipairs(Widget.buttons(widget, record.columns, state.width_policy)) do
            local x = column - record.column
            if button.row == reference.source_row and x >= button.column and x < button.column + button.width then return widget, number end
          end
          return
        end
      end
    end
  end
end

-- A mouse event over the pane. Returns whether a button took it, and whether to
-- draw again. The reply names a button by number and is the only thing sent: it
-- has the form of a terminal's own report, without text or a line ending.
function Widgets.pointer(state, event)
  local store = state.widgets
  if not store or #store.list == 0 or event.kind ~= "button" and event.kind ~= "motion" then return false, false end
  local widget, index = button_at(state, event.selection_row, event.selection_column)
  if widget and not Widgets.is_live(state, widget) then widget = nil end
  local held = store.pressed
  if event.kind == "button" and event.button == 0 and event.action == "press" and widget then
    store.pressed = { widget = widget, index = index, inside = true }
    touch(state, widget)
    return true, true
  end
  if held then
    local inside = widget == held.widget and index == held.index
    if event.kind == "button" and event.button == 0 then
      store.pressed = nil
      if held.widget.record.index then touch(state, held.widget) end
      if event.action ~= "release" then return false, true end
      if inside then state.widget_host():enqueue(("\27[?%d:%d:%dn"):format(Widget.code, widget.ref or 0, index)) end
      return true, true
    end
    if held.inside ~= inside then held.inside = inside; if held.widget.record.index then touch(state, held.widget) end; return true, true end
    return true, false
  end
  local old = store.hover
  if (old and old.widget) == widget and (not widget or old.index == index) then return false, false end
  if old and old.widget.record.index then touch(state, old.widget) end
  store.hover = widget and { widget = widget, index = index } or nil
  if widget then touch(state, widget) end
  return false, true
end

-- The pointer went to another pane or left the window.
function Widgets.leave(state)
  local hover = state.widgets and state.widgets.hover
  if not hover then return false end
  state.widgets.hover = nil
  if hover.widget.record.index then touch(state, hover.widget) end
  return true
end

return Widgets
