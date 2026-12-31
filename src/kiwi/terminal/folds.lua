-- Folded command output: a view over history, never a change to it.
--
-- Two row numberings meet here. A document row counts every retained row, and
-- search, selection, copying and command regions use it. A view row counts what
-- is shown, where the rows of a folded command are one line. `history_offset`
-- stays in document rows; only drawing, scrolling and the pointer convert.
-- Only history folds. A program addresses the rows on screen, so they stay.
local Folds = { minimum_rows = 2, fold_all_rows = 5, error_rows = 5000 }
Folds.__index = Folds
local none = { hidden = 0 }

function Folds.new() return setmetatable({ count = 0 }, Folds) end

local function finished(region)
  local start, finish = region.output_start, region.finish
  return start and finish and region.state ~= "output" and start.scope == "primary" and finish.scope == "primary"
end

-- Where a region's position is now. The remembered place is right until something other than scrolling moves rows.
local function locate(state, document, region, field)
  local places, position = region.places or {}, region[field]
  local first = state.scrollback.first
  local row = document:position(position.line_id, places[field] and places[field] - first + 1)
  places[field], region.places = row and row + first - 1, places
  return row
end

-- The oldest row left of an output whose first rows left the history.
local function evicted_start(state, document, region)
  if state.scrollback:size() == 0 or state.scrollback:line_id(1) < region.output_start.line_id then return nil end
  local first = 1
  for _, other in ipairs(state.command_regions.regions) do
    if other.id >= region.id then break end
    if other.finish and other.finish.scope == "primary" then first = math.max(first, locate(state, document, other, "finish") or 1) end
  end
  return first
end

-- The document rows of a finished command's output, whether folded or not.
local function output_rows(state, document, region)
  if not finished(region) then return nil end
  local last = locate(state, document, region, "finish")
  if not last then return nil end
  local first = locate(state, document, region, "output_start")
  if first and region.output_start.column > 0 then first = first + 1 end -- the row the command is on
  first = first or evicted_start(state, document, region)
  if first then return first, last - 1 end -- the last row belongs to the next prompt
end

-- Folded outputs in document order as { first, last, shift, region }; `shift` rows are hidden above each.
function Folds:ranges(state)
  if self.count == 0 then return none end
  local history, regions = state.scrollback, state.command_regions
  if self.history == history and self.first == history.first and self.size == history.count and self.revision == regions.revision then return self.list end
  local list, document, count, hidden, previous = { opened = {} }, state:document("primary"), 0, 0, 0
  for _, region in ipairs(regions.regions) do
    if region.fold then
      count = count + 1
      local first, last = output_rows(state, document, region)
      if first then
        last = math.min(last, history.count)
        if first > previous and last - first + 1 >= Folds.minimum_rows then
          local range = { first = first, last = last, shift = hidden, region = region }
          previous = last
          if region.fold == "closed" then list[#list + 1], hidden = range, hidden + last - first
          elseif first > 1 then list.opened[first - 1] = range end
        end
      end
    end
  end
  list.hidden = hidden
  self.count, self.list = count, list
  self.history, self.first, self.size, self.revision = history, history.first, history.count, regions.revision
  return list
end

local function active(state) return state.folds and state.folds.count > 0 and state.active_screen == state.primary end

-- The fold a document row is in, or nil.
function Folds.at(state, index)
  if not active(state) then return nil end
  local list = state.folds:ranges(state)
  local low, high = 1, #list
  while low <= high do
    local middle = math.floor((low + high) / 2)
    local range = list[middle]
    if index < range.first then high = middle - 1 elseif index > range.last then low = middle + 1 else return range end
  end
end

local function to_view(list, index)
  local low, high = 0, #list
  while low < high do
    local middle = math.floor((low + high + 1) / 2)
    if list[middle].first <= index then low = middle else high = middle - 1 end
  end
  local range = list[low]
  if not range then return index end
  return index <= range.last and range.first - range.shift or index - range.shift - range.last + range.first
end

local function to_document(list, row)
  local low, high = 0, #list
  while low < high do
    local middle = math.floor((low + high + 1) / 2)
    if list[middle].first - list[middle].shift <= row then low = middle else high = middle - 1 end
  end
  local range = list[low]
  if not range then return row end
  if row == range.first - range.shift then return range.first, range end
  return row + range.shift + range.last - range.first
end

-- The document row shown at the top for a scroll position.
function Folds.top(state, offset)
  local top = state.scrollback:size() - offset + 1
  if offset == 0 or not active(state) then return top end
  local range = Folds.at(state, top)
  return range and range.first or top
end

-- The document as shown, for code that counts cells down the view. `source` gives a row's place in the real one.
local Shown = {}
Shown.__index = Shown
function Folds.document(state, scope)
  local document = state:document(scope)
  if not active(state) then return document end
  local list = state.folds:ranges(state)
  return list.hidden == 0 and document or setmetatable({ state = state, document = document, list = list }, Shown)
end
function Shown:count() return self.document:count() - self.list.hidden end
function Shown:top() return to_view(self.list, self.document:top()) end
function Shown:source(row) return (to_document(self.list, row)) end
function Shown:position(line_id)
  local index = self.document:position(line_id)
  return index and to_view(self.list, index)
end
function Shown:row(row)
  if row < 1 then return nil end
  local index, range = to_document(self.list, row)
  if not range then return self.document:row(index) end
  local header = Folds.header(self.state, range)
  return { line_id = self.state.scrollback:line_id(range.first), row = header }
end

-- The document row `delta` shown rows away, and its fold when that row stands for one.
function Folds.step(state, index, delta)
  if not active(state) then return index + delta end
  local list = state.folds:ranges(state)
  return to_document(list, math.max(1, to_view(list, index) + delta))
end

-- How many shown rows `index` is below `from`.
function Folds.distance(state, from, index)
  if not active(state) then return index - from end
  local list = state.folds:ranges(state)
  return to_view(list, index) - to_view(list, from)
end

-- A document row counted from the oldest shown one.
function Folds.shown(state, index) return active(state) and to_view(state.folds:ranges(state), index) or index end

-- The history's size, and a scroll position, in shown rows.
function Folds.size(state) return state.scrollback:size() - (active(state) and state.folds:ranges(state).hidden or 0) end
function Folds.offset(state, offset)
  if offset == 0 or not active(state) then return offset end
  return Folds.distance(state, Folds.top(state, offset), state.scrollback:size() + 1)
end
function Folds.document_offset(state, shown)
  if shown == 0 or not active(state) then return shown end
  return state.scrollback:size() + 1 - (Folds.step(state, state.scrollback:size() + 1, -shown))
end

local function thousands(count)
  local text = tostring(count)
  while true do
    local grouped, changed = text:gsub("^(%d+)(%d%d%d)", "%1,%2")
    text = grouped
    if changed == 0 then return text end
  end
end

local function is_error(line)
  if line:find("[Ee]rror[:%[]") or line:find("%f[%u]ERROR%f[%U]") or line:find("^%s*FAILE?D?%f[%A]") or line:find("^%-%-%- FAIL") then return true end
  return line:find("%f[%a]fatal:") ~= nil or line:find("%f[%a]panic:") ~= nil or line:find("^npm ERR!") ~= nil
end

-- Lines, and errors when the output is short enough to read at once.
local function measure(state, range)
  local region, base = range.region, state.scrollback.first
  local key = base + range.first .. ":" .. base + range.last .. ":" .. state.columns
  local known = region.fold_measure
  if known and known.key == key then return known end
  known = { key = key, lines = state.scrollback:count_lines(range.first, range.last) }
  if range.last - range.first < Folds.error_rows then
    local text = state:range_text({ scope = "primary", start = { row_index = range.first, column = 0 },
      finish = { row_index = range.last, column = state.columns } }, 1024 * 1024)
    if text then
      known.errors = 0
      for line in text:gmatch("[^\n]+") do if is_error(line) then known.errors = known.errors + 1 end end
    end
  end
  region.fold_measure = known
  return known
end

function Folds.lines(state, range) return measure(state, range).lines end

function Folds.summary(state, range)
  local known, region = measure(state, range), range.region
  local parts = { thousands(known.lines) .. (known.lines == 1 and " line" or " lines") }
  if (known.errors or 0) > 0 then parts[#parts + 1] = thousands(known.errors) .. (known.errors == 1 and " error" or " errors") end
  if region.exit_status and region.exit_status ~= 0 then parts[#parts + 1] = "exit " .. region.exit_status end
  return table.concat(parts, " · "), parts
end

local faint = require("kiwi.terminal.attributes").flags.faint
local Utf8 = require("kiwi.terminal.utf8")
local function put(state, cells, column, text)
  local blank = state.default_cell
  local decoder = Utf8.Decoder.new(function(point, glyph)
    cells[column] = { glyph = glyph, codepoints = { point }, width = 1, flags = faint, fg = blank.fg, bg = blank.bg, fg_slot = 0, bg_slot = 0 }
    column = column + 1
  end)
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
end
local function width(text) return select(2, text:gsub("[^\128-\191]", "")) end

local function row_key(state, text) return table.concat({ text, state.columns, state.palette_generation, state.default_cell.fg, state.default_cell.bg }, "\0") end

-- The line that stands for a folded output. Its row is not in the history.
function Folds.header(state, range)
  local region, summary, parts = range.region, Folds.summary(state, range)
  local id = -state.scrollback:line_id(range.first)
  local key = row_key(state, id .. summary)
  local known = region.fold_row
  if known and known.key == key then return known.row end
  local text = "▸ " .. summary .. " · click to open"
  while width(text) > state.columns and #parts > 0 do
    text = "▸ " .. table.concat(parts, " · ")
    parts[#parts] = nil
  end
  local cells, blank = {}, state.default_cell
  if width(text) <= state.columns then put(state, cells, 0, text) else put(state, cells, 0, "▸") end
  for column = 0, state.columns - 1 do cells[column] = cells[column] or blank end
  local row = { cells = cells, line_id = id, wrapped = false, text_revision = text, command_region_ids = { region.id }, palette_generation = state.palette_generation }
  region.fold_row = { key = key, row = row }
  return row
end

-- Where the mark that closes an output again goes: the free end of its command's last line.
local function mark_place(state, row, range)
  local text = "▾ " .. thousands(Folds.lines(state, range)) .. " lines"
  local first = state.columns - 2 - width(text) -- clear of the scroll bar
  if first < 1 then return nil end
  for column = first - 1, state.columns - 1 do
    local cell = row.cells[column]
    if not cell or cell.glyph ~= " " or cell.codepoints or cell.continuation then return nil end
  end
  return first, text
end

function Folds.marked(state, row, range)
  local first, text = mark_place(state, row, range)
  if not first then return row end
  local region, key = range.region, row_key(state, text .. (row.text_revision or 0))
  local known = region.fold_mark
  if known and known.key == key and known.line_id == row.line_id then return known.row end
  local cells, copy = {}, {}
  for column, cell in pairs(row.cells) do cells[column] = cell end
  for name, value in pairs(row) do copy[name] = value end
  put(state, cells, first, text)
  copy.cells, copy.text_revision = cells, text
  region.fold_mark = { key = key, line_id = row.line_id, row = copy }
  return copy
end

-- The row shown `row` rows below the top. Called only while something is folded or was, and the view is scrolled up.
function Folds.visible_row(state, row)
  local history = state.scrollback:size()
  local list, folds = state.folds:ranges(state), state.folds
  if folds.shown_list ~= list or folds.shown_offset ~= state.history_offset or folds.shown_colors ~= state.palette_generation then
    folds.shown_list, folds.shown_offset, folds.shown_colors, folds.shown = list, state.history_offset, state.palette_generation, {} -- drawing asks once for each cell
  end
  local place = folds.shown[row]
  if not place then
    place = { Folds.step(state, Folds.top(state, state.history_offset), row) }
    folds.shown[row] = place
  end
  local index, range = place[1], place[2]
  if place.row then return place.row end
  if range then place.row = Folds.header(state, range); return place.row end
  if index > history then return state.primary.rows[index - history - 1] end
  local source, opened = state.scrollback:get(index), list.opened and list.opened[index]
  if not opened then return source end
  place.row = Folds.marked(state, source, opened)
  return place.row
end

-- The command to open or close for a click: anywhere on a folded line, or on an open one's mark.
function Folds.clicked(state, row, column)
  if state.history_offset == 0 or not active(state) or row < 0 or row >= state.rows then return nil end
  local index, range = Folds.step(state, Folds.top(state, state.history_offset), row)
  if range then return range.region end
  range = (state.folds:ranges(state).opened or {})[index]
  local first = range and mark_place(state, state.scrollback:peek(index), range)
  if first and column >= first and column < state.columns - 2 then return range.region end
end

-- The finished command a document row belongs to: its prompt, command or output.
function Folds.region_at(state, index)
  local document, found = state:document("primary"), nil
  for _, region in ipairs(state.command_regions.regions) do
    if finished(region) then
      local place = region.prompt_start or region.start
      local first = place.scope == "primary" and document:position(place.line_id) or output_rows(state, document, region)
      if first and first > index then break end
      local _, last = output_rows(state, document, region)
      if first and last and last >= index then found = region end
    end
  end
  return found
end

-- The command a key means: the vi cursor's, the topmost one shown while scrolled up, else the last one.
function Folds.current(state)
  if state.active_screen ~= state.primary then return nil end
  if state.vi.active then return Folds.region_at(state, state.vi.cursor.row_index) end
  local document, regions = state:document("primary"), state.command_regions.regions
  if state.history_offset == 0 then
    for index = #regions, 1, -1 do if finished(regions[index]) and regions[index].state == "completed" then return regions[index] end end
    return nil
  end
  local top = document:top()
  local bottom = Folds.step(state, top, state.rows - 1)
  for _, region in ipairs(regions) do
    local first, last = output_rows(state, document, region)
    if first and last - first + 1 >= Folds.minimum_rows and last >= top and first <= bottom then return region end
  end
end

local function changed(state)
  state.command_regions:changed()
  state:mark_all_dirty()
end

-- Close or open one command. Returns "closed" or "opened" and how many rows that hides now; or nil and why.
function Folds.set(state, region, closed)
  if state.active_screen ~= state.primary then return nil, "alternate-screen" end
  if not region or not finished(region) then return nil, "no-completed-output" end
  local document = state:document("primary")
  local first, last = output_rows(state, document, region)
  if not first then return nil, "output-no-longer-retained" end
  if last - first + 1 < Folds.minimum_rows then return nil, "output-too-short" end
  if (region.fold == "closed") == closed then return closed and "closed" or "opened", 0 end
  local top = state.history_offset > 0 and document:top()
  region.fold, state.folds.count = closed and "closed" or "open", state.folds.count + 1 -- counted again with the ranges
  changed(state)
  if closed and top and top > first and top <= last then Folds.show(state, region) end -- keep the command in sight
  return closed and "closed" or "opened", math.max(0, math.min(last, state.scrollback:size()) - first + 1)
end

-- Scroll to a command so that its folded line is in view.
function Folds.show(state, region)
  local first = output_rows(state, state:document("primary"), region)
  return first ~= nil and state:show_row(math.max(1, first - 1))
end

function Folds.toggle(state, region)
  if state.active_screen ~= state.primary then return nil, "alternate-screen" end
  region = region or Folds.current(state)
  if not region then return nil, "no-completed-output" end
  return Folds.set(state, region, region.fold ~= "closed")
end

-- Close every finished output of a few lines or more; when all of them are closed, open them.
function Folds.toggle_all(state)
  if state.active_screen ~= state.primary then return nil, "alternate-screen" end
  local document, open, shut = state:document("primary"), {}, {}
  for _, region in ipairs(state.command_regions.regions) do
    local first, last = output_rows(state, document, region)
    if first and region.fold == "closed" then shut[#shut + 1] = region
    elseif first and last - first + 1 >= Folds.fold_all_rows then open[#open + 1] = region end
  end
  local close = #open > 0
  if not close then open = shut end
  if #open == 0 then return nil, "no-completed-output" end
  local top = state.history_offset > 0 and document:top()
  for _, region in ipairs(open) do region.fold = close and "closed" or "open" end
  state.folds.count = state.folds.count + #open
  changed(state)
  local range = close and top and Folds.at(state, top)
  if range and range.first < top then state:show_row(math.max(1, range.first - 1)) end
  return close and "closed" or "opened", #open
end

-- Open the fold a row is hidden in, as finding text there does.
function Folds.reveal(state, index)
  local range = Folds.at(state, index)
  if not range then return false end
  range.region.fold = "open"
  changed(state)
  return true
end

-- Called when a command finishes. Folds earlier long successes, and only while the user is at the
-- prompt with nothing selected, searched or navigated. A command the user opened stays open.
function Folds.automatic(state, lines)
  local anchor, focus = state.selection.anchor, state.selection.focus
  local selected = anchor and focus and (anchor.line_id ~= focus.line_id or anchor.column ~= focus.column) -- a plain click leaves an empty one
  if state.active_screen ~= state.primary or state.history_offset ~= 0 or state.history_fraction or selected
    or state.vi.active or state.hints.active or state.search.editing or state.search.query ~= "" then return 0 end
  local document, regions, folded = state:document("primary"), state.command_regions.regions, 0
  local latest
  for index = #regions, 1, -1 do
    local region = regions[index]
    if finished(region) and region.state == "completed" then
      if not latest then latest = region
      elseif region.fold == nil and not region.fold_seen then
        local first, last = output_rows(state, document, region)
        if first and region.exit_status == 0 and last - first + 1 >= lines then region.fold, folded = "closed", folded + 1 end
        region.fold_seen = true
      end
    end
  end
  if folded > 0 then
    state.folds.count = state.folds.count + folded
    state.command_regions:changed()
  end
  return folded
end

return Folds
