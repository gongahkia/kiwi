local bit = require("bit")
local Clipboard = require("kiwi.input.clipboard")
local Chrome = require("kiwi.app.chrome")
local SelectionPointer = require("kiwi.input.selection_pointer")
local OutputSearch = require("kiwi.app.command_output_search")
local Grapheme = require("kiwi.unicode.grapheme")
local State = require("kiwi.terminal.state")
local Wheel = require("kiwi.input.scrollback_wheel")
local Utf8 = require("kiwi.terminal.utf8")
local Width = require("kiwi.terminal.width")

local Panel = { edit_limit = 8192, output_limit = 256 * 1024, query_limit = 256 }
Panel.__index = Panel

local function clusters(text)
  local output, tail = {}, {}
  local byte = 1
  local decoder = Utf8.Decoder.new(function(point, glyph)
    if Grapheme.should_break(tail, point) then
      tail = {}
      output[#output + 1] = { codepoints = tail, start = byte, finish = byte - 1 }
    end
    tail[#tail + 1] = point
    byte = byte + #glyph
    output[#output].finish = byte - 1
  end)
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
  return output
end

local function grapheme_gap(text, gap)
  if gap <= 1 or gap > #text then return gap end
  for _, cluster in ipairs(clusters(text)) do
    if cluster.start >= gap then break end
    if cluster.finish >= gap then return cluster.finish + 1 end
  end
  return gap
end

local function clip(text, columns, policy, offset)
  offset = offset or 0
  if offset > 0 then
    if not text:find("[\128-\255]") then text = text:sub(offset + 1)
    else
      local skip = 0
      local start = #text + 1
      for _, cluster in ipairs(clusters(text)) do
        if skip >= offset then start = cluster.start; break end
        skip = skip + Width.columns(cluster.codepoints, policy)
      end
      text, offset = text:sub(start), skip
    end
  end
  if not text:find("[\128-\255]") then
    return text:sub(1, columns):gsub("%c", " "), math.min(#text, columns), offset
  end
  local parts, width = {}, 0
  for _, cluster in ipairs(clusters(text)) do
    local size = Width.columns(cluster.codepoints, policy)
    if width + size > columns then break end
    local point = cluster.codepoints[1]
    parts[#parts + 1] = (point < 32 or (point >= 127 and point <= 159)) and " " or text:sub(cluster.start, cluster.finish)
    width = width + size
  end
  return table.concat(parts), width, offset
end

local function match_columns(text, first, last, policy)
  if not text:find("[\128-\255]") then return first - 1, last end
  local start, column = nil, 0
  for _, cluster in ipairs(clusters(text)) do
    if not start and cluster.finish >= first then start = column end
    column = column + Width.columns(cluster.codepoints, policy)
    if cluster.finish >= last then return start, column end
  end
end

function Panel.new(kind, value, details)
  local panel = setmetatable({ kind = kind, text = "", gap = 1, offset = 0, index = 1, column = 1, dirty = true, wheel = Wheel.new() }, Panel)
  if kind == "output" then
    panel.output, panel.lines, panel.output_details = value, {}, details
    for line in (value .. "\n"):gmatch("([^\n]*)\n") do panel.lines[#panel.lines + 1] = line end
  elseif kind == "table" then
    panel.result = value
  elseif kind == "view" then
    panel.view_model, panel.status, panel.clicks = value, value.status, SelectionPointer.new()
  end
  return panel
end

function Panel:output_matches()
  if not self.matches then self.matches = OutputSearch.collect(self.lines, self.text) end
  return self.matches
end

function Panel:output_rows()
  if self.filter_output and self.text ~= "" then return self:output_matches().rows end
end

function Panel:query_changed()
  self.filtered, self.index = nil, 1
  if self.kind ~= "output" then self.offset = 0 end
  if self.kind == "output" then
    self.matches, self.match_position, self.status, self.reveal_match = nil, nil, nil, true
  end
end

function Panel:begin_output_search()
  if self.search_output then return end
  self.browse_offset, self.browse_horizontal = self.offset, self.horizontal
  self.search_output, self.status, self.dirty = true, nil, true
end

function Panel:set_output_query(text)
  self:begin_output_search()
  local previous, gap = self.text, self.gap
  self.text, self.gap = "", 1
  if not self:insert(text) then
    self.text, self.gap, self.dirty = previous, gap, true
  end
end

local function normalized_text(text, kind)
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
  if kind ~= "edit" then text = text:gsub("[\n\t]", " ") end
  return text
end

local function valid_text(text)
  return not text:find("[%z\1-\8\11-\31\127]") and not text:find("\194[\128-\159]") and Clipboard.valid_utf8(text)
end

function Panel:insert(text)
  if self.kind == "view" then return false end
  text = normalized_text(text, self.kind)
  local limit = self.kind == "edit" and Panel.edit_limit or Panel.query_limit
  if (self.kind == "output" and not self.search_output) or #self.text + #text > limit or not valid_text(text) then return false end
  self.text = self.text:sub(1, self.gap - 1) .. text .. self.text:sub(self.gap)
  self.gap = grapheme_gap(self.text, self.gap + #text)
  self.dirty = true
  if self.kind ~= "edit" then self:query_changed() end
  return true
end

-- The open prompt, or nil. `scrolled`: even when the view is further up.
function Panel.prompt(state, foreground, scrolled)
  if state.active_screen ~= state.primary or state.history_offset ~= 0 and not scrolled or not foreground then return nil end
  local region = state.command_regions.open
  -- Some shells mark the input boundary as soon as they display the prompt.
  if region and (region.state == "prompt" or (region.state == "command" and region.prompt_start)) then return region end
end

function Panel:submission(state, prompt, foreground, run, draft)
  if self.kind ~= "edit" or not prompt or Panel.prompt(state, foreground) ~= prompt then return nil, "Prompt changed" end
  if not state.modes.bracketed_paste then return nil, "Shell needs bracketed paste" end
  local text = draft and normalized_text(draft, "edit") or self.text
  if not valid_text(text) then return nil, "Invalid command text" end
  local paste, reason = Clipboard.prepare_paste(text, state.modes, Panel.edit_limit)
  if not paste then return nil, reason == "empty" and "Enter a command" or "Invalid command text" end
  return run and paste .. "\r" or paste
end

function Panel:table_rows()
  local source = self.result.rows
  if self.filtered and self.source == source and self.count == #source then return self.filtered end
  local first, result = 1, {}
  if not self.sort and self.filtered and self.source == source then first, result = self.count + 1, self.filtered end
  local query = self.text:lower()
  for index = first, #source do
    local row = source[index]
    for _, field in ipairs(row) do
      if query == "" or field:lower():find(query, 1, true) then result[#result + 1] = row; break end
    end
  end
  local sort = self.sort
  if sort then
    local order, keys = {}, {}
    for index, row in ipairs(result) do order[row], keys[row] = index, row[sort]:lower() end
    table.sort(result, function(a, b)
      local left, right = keys[a], keys[b]
      if left == right then return order[a] < order[b] end
      return left < right
    end)
  end
  self.filtered, self.source, self.count = result, source, #source
  return result
end

function Panel:copy_text(whole)
  if self.kind == "output" then return self.output end
  if self.kind == "edit" then return self.text end
  if self.kind == "view" then
    local row = self.view_model.rows[self.index]
    return row and row.text
  end
  local row = self:table_rows()[self.index]
  if row then return whole and table.concat(row, "\t") or row[self.column] end
end

function Panel:edit_grid(columns, policy)
  local lines, positions = { "" }, {}
  local row, column = 1, 0
  local parts = {}
  local function next_line()
    lines[row], row, column, parts = table.concat(parts), row + 1, 0, {}
  end
  for _, cluster in ipairs(clusters(self.text)) do
    local glyph = self.text:sub(cluster.start, cluster.finish)
    local size = Width.columns(cluster.codepoints, policy)
    if glyph ~= "\n" and column + size > columns and column > 0 then next_line() end
    positions[#positions + 1] = { row = row, column = column, gap = cluster.start }
    if glyph == "\n" then next_line()
    else parts[#parts + 1] = glyph; column = column + size end
  end
  positions[#positions + 1] = { row = row, column = column, gap = #self.text + 1 }
  lines[row] = table.concat(parts)
  return lines, positions
end

local function closest(positions, row, column)
  local best, distance
  for _, position in ipairs(positions) do
    if position.row == row then
      local delta = math.abs(position.column - column)
      if not distance or delta < distance then best, distance = position, delta end
    end
  end
  return best
end

function Panel:pointer(row, column, event)
  if self.kind == "edit" and self.positions then
    local position = closest(self.positions, row - 1 + self.offset, column)
    if position then self.gap, self.dirty = position.gap, true end
  elseif self.kind == "view" then
    local index = row - 1 + self.offset
    if row < 2 or row >= self.model.rows - 1 or not self.view_model.rows[index] then self.clicks:reset(); return end
    local again = self.clicks:next_click(event) == 2 and self.index == index
    self.index, self.status, self.dirty = index, nil, true
    if again then return "enter" end
  elseif self.kind == "output" and row == 1 then
    self:begin_output_search()
  elseif self.kind == "table" and row >= 2 and row < self.model.rows - 1 then
    self.index = math.max(1, math.min(#self:table_rows(), self.offset + row - 1))
    if self.visible_columns then
      for index, field in ipairs(self.visible_columns) do
        self.column = field
        column = column - self.column_widths[index]
        if column < 0 then break end
      end
    end
    self.dirty = true
  end
end

function Panel:scroll(lines)
  local page = self.page or 1
  if self.kind == "table" then
    self.index = math.max(1, math.min(#self:table_rows(), self.index + lines))
  elseif self.kind == "view" then
    self.index, self.status = math.max(1, math.min(#self.view_model.rows, self.index + lines)), nil
  elseif self.kind == "output" then
    local filtered = self:output_rows()
    self.offset = math.max(0, math.min(math.max(0, #(filtered or self.lines) - page), self.offset + lines))
  end
  self.dirty = true
end

function Panel:scroll_wheel(event)
  local lines = self.wheel:consume(event, { mouse_tracking = "none" })
  if lines then self:scroll(-lines) end
end

-- Letters act only without modifiers, so shortcuts never run a command.
function Panel:view_key(key, modifiers, keys, clipboard)
  local page = self.page or 1
  local step = key == keys.key_up and -1 or key == keys.key_down and 1 or key == keys.key_page_up and -page or key == keys.key_page_down and page
  if step then self:scroll(step)
  elseif bit.band(modifiers, bit.bor(keys.mod_control, keys.mod_super)) ~= 0 and key == string.byte("C") then
    local text = self:copy_text()
    self.status, self.dirty = text and clipboard:copy_text(text) and "Copied" or "Nothing copied", true
  elseif bit.band(modifiers, 15) ~= 0 then return
  elseif key == keys.key_home or key == keys.key_end then self:scroll(key == keys.key_home and -#self.view_model.rows or #self.view_model.rows)
  elseif key == keys.key_left or key == keys.key_right then
    if self.view_model:move_part(self.index, key == keys.key_left and -1 or 1) then self.status, self.dirty = nil, true end
  elseif key == keys.key_enter or key == keys.key_kp_enter then return "act", "enter"
  elseif key >= 48 and key <= 90 then
    local name = string.char(key):lower()
    if name:match("%w") then return "act", name end
  end
end

function Panel:view_text(text)
  if text:match("^[a-z0-9]$") then return "act", text end
end

function Panel:key(key, modifiers, keys, clipboard)
  if self.kind == "view" and key ~= keys.key_escape then return self:view_key(key, modifiers, keys, clipboard) end
  local command = bit.band(modifiers, bit.bor(keys.mod_control, keys.mod_super)) ~= 0
  local shift = bit.band(modifiers, keys.mod_shift) ~= 0
  local output = self.kind == "output"
  local left_or_right = key == keys.key_left or key == keys.key_right
  if key == keys.key_escape then
    if not self.search_output then return "close" end
    self.search_output, self.filter_output, self.status = nil, nil, nil
    self.text, self.gap, self.offset, self.horizontal = "", 1, self.browse_offset, self.browse_horizontal
    self:query_changed()
    self.dirty = true
    return
  end
  if command and key == string.byte("C") then
    local text = self:copy_text(shift)
    self.status = text and clipboard:copy_text(text) and "Copied" or "Nothing copied"
  elseif command and key == string.byte("V") and (not output or self.search_output) then
    local text = clipboard.bridge:clipboard_read(Panel.edit_limit)
    if type(text) == "string" and self:insert(text) then self.status = nil
    else self.status = "Clipboard text unavailable or too large" end
  elseif output and command and key == string.byte("F") then
    self:begin_output_search()
  elseif self.search_output and command and key == string.byte("L") then
    self.filter_output, self.reveal_match, self.status = not self.filter_output, true, nil
  elseif self.search_output and (key == keys.key_enter or key == keys.key_kp_enter) then
    local count = #self:output_matches().starts
    if count > 0 then
      self.index = (self.index - 1 + (shift and -1 or 1)) % count + 1
      self.match_position, self.reveal_match, self.status = nil, true, nil
    end
  elseif self.kind == "edit" and key == keys.key_enter then
    if command then return shift and "run" or "insert" end
    self:insert("\n")
  elseif self.kind == "table" and self.result.region_ids and key == keys.key_enter then
    local selected = self:table_rows()[self.index]
    if selected then return "open-block", self.result.region_ids[selected] end
  elseif (not output or self.search_output and not self.native_rows and not (shift and left_or_right))
    and (left_or_right or key == keys.key_backspace or key == keys.key_delete) then
    if self.kind == "table" and (key == keys.key_left or key == keys.key_right) then
      self.column = math.max(1, math.min(#self.result.columns, self.column + (key == keys.key_left and -1 or 1)))
    else
      local before, after = 1, #self.text + 1
      for _, cluster in ipairs(clusters(self.text)) do
        if cluster.start < self.gap then before = cluster.start end
        if cluster.finish + 1 > self.gap then after = cluster.finish + 1; break end
      end
      if key == keys.key_left then self.gap = before
      elseif key == keys.key_right then self.gap = after
      else
        local start, finish = self.gap, after
        if key == keys.key_backspace then start, finish = before, self.gap end
        self.text = self.text:sub(1, start - 1) .. self.text:sub(finish)
        self.gap = grapheme_gap(self.text, start)
        self:query_changed()
      end
    end
  elseif self.kind == "edit" and self.positions then
    local current = self.caret
    if not current then return end
    local candidate
    if key == keys.key_up or key == keys.key_down then
      candidate = closest(self.positions, current.row + (key == keys.key_up and -1 or 1), current.column)
    elseif key == keys.key_home or key == keys.key_end then
      candidate = closest(self.positions, current.row, key == keys.key_home and 0 or math.huge)
      if key == keys.key_end then
        for _, item in ipairs(self.positions) do if item.row == current.row then candidate = item end end
      end
    end
    if candidate then self.gap = candidate.gap end
  elseif self.kind == "table" and command and key == string.byte("S") then
    self.sort, self.filtered, self.index, self.offset = self.column, nil, 1, 0
  elseif self.search_output and not self.native_rows and (key == keys.key_home or key == keys.key_end) then
    self.gap = key == keys.key_home and 1 or #self.text + 1
  elseif output and (left_or_right or key == keys.key_home) then
    local step = key == keys.key_left and -8 or 8
    self.horizontal = key == keys.key_home and 0 or math.max(0, math.min(Panel.output_limit, (self.horizontal or 0) + step))
  elseif key == keys.key_up or key == keys.key_down or key == keys.key_page_up or key == keys.key_page_down then
    local page = (key == keys.key_page_up or key == keys.key_page_down) and (self.page or 1) or 1
    self:scroll((key == keys.key_up or key == keys.key_page_up) and -page or page)
  else return end
  self.dirty = true
end

local function table_columns(panel, columns, policy)
  local labels = panel.result.columns
  local shown = math.max(1, math.min(#labels, math.floor(columns / 12)))
  local first = math.max(1, panel.column - shown + 1)
  local fields, widths = {}, {}
  local remaining = columns
  for field = first, first + shown - 1 do
    local _, width = clip(labels[field], 40, policy)
    for index = 1, math.min(#panel.result.rows, 32) do
      local _, sample_width = clip(panel.result.rows[index][field], 40, policy)
      width = math.max(width, sample_width)
    end
    local available = remaining - (first + shown - 1 - field) * 10
    local allocated = field == first + shown - 1 and available or math.min(available, math.max(10, width + 3))
    fields[#fields + 1], widths[#widths + 1] = field, allocated
    remaining = remaining - allocated
  end
  return fields, widths
end

function Panel:output_heading()
  local details = self.output_details
  if not details then return "" end
  local parts, before, after = {}, details.previous_exit_status, details.exit_status
  if details.title and self.native_rows then parts[1] = details.title end -- the drawn header adds its own title
  if after ~= nil then parts[#parts + 1] = "Exit " .. (before ~= nil and before ~= after and before .. " → " or "") .. after end
  if details.added then parts[#parts + 1] = "+" .. details.added .. " −" .. details.removed end
  parts[#parts + 1] = details.label
  return table.concat(parts, "  ·  ")
end

local tone_colors = { added = { kind = "indexed", index = 2 }, removed = { kind = "indexed", index = 1 } }

function Panel:line_color(index)
  local tones = self.output_details and self.output_details.tones
  local visible = index - (self.native_rows or 2)
  if not tones or visible < 1 or visible > self.page then return end
  local filtered, row = self:output_rows(), self.offset + visible
  return tone_colors[tones[filtered and filtered[row] or not filtered and row]]
end

function Panel:output_search_status()
  if self.status then return self.status end
  if not self.search_output or self.text == "" then return "" end
  local matches = self:output_matches()
  local count = #matches.starts
  local status = count > 0 and string.format("%d/%d matches", self.index, count) or "No matches"
  if self.native_rows and count > 0 then status = string.format("Match %d of %d", self.index, count) end
  if self.filter_output then status = status .. "  ·  " .. #matches.rows .. " matching lines" end
  return status
end

function Panel:layout_output(lines, columns, policy, modifier)
  if not self.native_rows then
    local heading = self:output_heading()
    local title = self.output_details and self.output_details.title or "Command Output"
    lines[1] = heading == "" and title or (title .. "  ·  " .. heading)
    lines[2] = modifier .. "F  Find in output"
  end
  local header_rows = self.native_rows or 2
  local filtered = self:output_rows()
  local line_count = #(filtered or self.lines)
  local last_offset = math.max(0, line_count - self.page)
  local caret, highlight, position
  if self.search_output then
    local matches = self:output_matches()
    local count = #matches.starts
    if not self.native_rows then
      local status = self.text == "" and "Type to find" or self:output_search_status()
      local prefix = "Find "
      local status_width = math.min(#status, math.floor(columns / 2))
      local query_width = math.max(1, columns - #prefix - status_width - 2)
      local _, before = clip(self.text:sub(1, self.gap - 1), Panel.query_limit, policy)
      local query, width, skipped = clip(self.text, query_width, policy, math.max(0, before - query_width + 1))
      lines[2] = prefix .. query .. string.rep(" ", math.max(2, query_width - width + 2)) .. status
      caret = { column = math.min(columns - 1, #prefix + before - skipped) }
    end
    if count > 0 then
      if not self.match_position then
        local match_row = OutputSearch.row_for_match(matches.ends, self.index)
        local line, first = matches.rows[match_row], matches.starts[self.index]
        local start, finish = match_columns(self.lines[line], first, first + #self.text - 1, policy)
        self.match_position = { row = match_row, line = line, start = start, finish = finish }
      end
      position = self.match_position
      if self.reveal_match then
        local row = filtered and position.row or position.line
        self.offset = math.max(row - self.page, math.min(self.offset, row - 1))
        local horizontal = self.horizontal or 0
        self.horizontal = math.min(position.start, math.max(horizontal, position.finish - columns))
      end
    end
  end
  self.reveal_match = nil
  self.offset = math.min(last_offset, self.offset)
  for index = 1, self.page do
    local row = self.offset + index
    local line = filtered and filtered[row] or (not filtered and row)
    local text = line and self.lines[line]
    if text then
      local visible, width, skipped = clip(text, columns, policy, self.horizontal)
      lines[index + header_rows] = visible
      if position and position.line == line then
        local first = math.max(0, position.start - skipped)
        local last = math.min(width, position.finish - skipped)
        if last > first then highlight = { row = index + header_rows, first = first, last = last } end
      end
    end
  end
  return caret, highlight
end

function Panel:layout_view(lines, columns, rows, policy, modifier, enter)
  local model = self.view_model
  self.index = math.max(1, math.min(self.index, #model.rows))
  self.offset = math.max(0, math.min(self.offset, self.index - 1), self.index - self.page)
  lines[1] = ("%s  %d/%d  ·  %s"):format(model.title, math.min(self.index, #model.rows), #model.rows, model.label)
  local legend, parts = {}, { "Esc  Close" }
  for _, key in ipairs(model:keys(self.index)) do
    if model.view.own_keys or key.key ~= "i" and key.key ~= "y" then
      legend[#legend + 1] = (key.key == "enter" and enter or key.key) .. " " .. key.title .. ((key.confirm or model.unsure and not key.action) and "…" or "")
    end
  end
  lines[2] = #legend > 0 and table.concat(legend, "   ") or "Nothing to do for this row"
  for index = 1, rows - 3 do
    local row = model.rows[self.offset + index]
    lines[index + 2] = row and row.text
  end
  local data, row = model:data(self.index), model.rows[self.index]
  local highlight
  if data and data.item then
    parts[2] = (model.view.own_keys and "" or "y Copy   i Insert   ") .. data.item
    if #row.parts > 1 then table.insert(parts, 2, ("←→ %d/%d"):format(row.part, #row.parts)) end
    local first, last = row.text:find(data.item, 1, true)
    if first then
      local start, finish = match_columns(row.text, first, last, policy)
      finish = math.min(finish or 0, columns)
      if start < finish then highlight = { row = self.index - self.offset + 2, first = start, last = finish } end
    end
  end
  lines[rows] = self.status or table.concat(parts, "   ")
  return nil, highlight
end

function Panel:layout(columns, rows, policy, platform)
  local lines, caret, highlight = {}, nil, nil
  local modifier, enter, shift = "Ctrl+", "Enter", "Shift+"
  if platform == "OSX" then modifier, enter, shift = "⌘", "↩", "⇧" end
  self.page = math.max(1, rows - (self.native_rows or 3))
  if self.kind == "edit" then
    local content, positions = self:edit_grid(columns, policy)
    self.positions = positions
    for _, position in ipairs(positions) do if position.gap <= self.gap then caret = position end end
    self.caret = caret
    self.offset = math.max(0, math.min(self.offset, caret.row - 1))
    self.offset = math.max(self.offset, caret.row - self.page)
    lines[1] = "Compose Command"
    lines[2] = self.status or (enter .. " New line   " .. modifier .. enter .. " Insert   " .. modifier .. shift .. enter .. " Run")
    for index = 1, rows - 3 do lines[index + 2] = content[self.offset + index] end
  elseif self.kind == "output" then
    caret, highlight = self:layout_output(lines, columns, policy, modifier)
  elseif self.kind == "view" then
    caret, highlight = self:layout_view(lines, columns, rows, policy, modifier, enter)
  else
    local view, labels = self:table_rows(), self.result.columns
    self.visible_columns, self.column_widths = table_columns(self, columns, policy)
    local function row_text(row)
      local parts = {}
      for column, index in ipairs(self.visible_columns) do
        local allocated = self.column_widths[column]
        local text, width = clip(row[index], allocated - 1, policy)
        parts[#parts + 1] = text .. string.rep(" ", allocated - width)
      end
      return table.concat(parts)
    end
    self.index = math.max(1, math.min(self.index, #view))
    self.offset = math.max(0, math.min(self.offset, self.index - 1), self.index - self.page)
    local status = self.result.finished and "" or "  Streaming"
    if self.result.truncated then status = status .. "  Partial" end
    local title = self.result.region_ids and "Command Blocks" or "Result Table"
    lines[1] = string.format("%s  %d/%d  Filter %s%s", title, #view, #self.result.rows, self.text, status)
    lines[2] = row_text(labels)
    for index = 1, rows - 3 do
      local row = view[self.offset + index]
      if row then lines[index + 2] = row_text(row) end
    end
  end
  if rows >= 3 and not self.native_rows and self.kind ~= "view" then
    local help = "Esc  Close"
    if self.kind == "table" then
      local selected = self:table_rows()[self.index]
      local region = selected and self.result.region_ids and self.result.region_ids[selected]
      help = region and ("Esc  Close   " .. enter .. " Page output   ·   Block #" .. region)
        or ("Esc  Close   " .. modifier .. "C  Copy " .. self.result.columns[self.column] .. "   " .. modifier .. "S  Sort")
    elseif self.kind == "output" then
      help = self.search_output and (enter .. " / " .. shift .. enter .. "  Next / previous   " .. modifier
        .. "L  " .. (self.filter_output and "Show all" or "Matching lines") .. "   Esc  Clear Find")
        or ("Page Up / Down   " .. modifier .. "C  Copy output   Esc  Close")
    end
    lines[rows] = self.kind ~= "edit" and self.status or help
  end
  return lines, caret, highlight
end

function Panel:draw(source, configuration, platform)
  local model = self.model
  if not model or model.columns ~= source.columns or model.rows ~= source.rows then
    model = State.new(source.columns, source.rows, { scrollback_limit = 0, ambiguous_width = configuration.ambiguous_width,
      colors = { foreground = configuration.foreground, background = configuration.background, palette = configuration.palette } })
    self.model, self.previous = model, {}
    self.match_position = nil
    model.modes.autowrap = false
  end
  local policy = model.width_policy
  local lines, caret, highlight = self:layout(model.columns, model.rows, policy, platform)
  local background, foreground = model.colors.background, model.colors.foreground
  local heading, footer = Chrome.tint(background, foreground, 0.12), Chrome.tint(background, foreground, 0.07)
  local selection, field = Chrome.tint(background, foreground, 0.14), Chrome.tint(background, foreground, 0.30)
  for index = 1, model.rows do
    local text = lines[index] or ""
    local selected = (self.kind == "table" or self.kind == "view") and index >= 3 and index <= model.rows - 1 and index - 2 + self.offset == self.index and lines[index] ~= nil
    local active_field = selected and self.column or 0
    local match = highlight and index == highlight.row and highlight
    local color = self:line_color(index)
    local signature = (color and color.index or "") .. ":" .. (match and (match.first .. ":" .. match.last .. ":" .. text) or (active_field .. ":" .. text))
    if self.previous[index] ~= signature then
      local band = selected and selection or not self.native_rows
        and (index == 1 and heading or (index == 2 or index == model.rows) and footer)
      model.active_screen.attributes.fg = color
      Chrome.write(model, index - 1, 0, clip(text, model.columns, policy), band or nil, index == 1)
      model.active_screen.attributes.fg = nil
      if match then
        Chrome.write(model, index - 1, match.first, clip(text, match.last - match.first, policy, match.first), field, true, true)
      end
      if selected and self.kind == "table" then
        local start = 0
        local row = self:table_rows()[self.index]
        for slot, column in ipairs(self.visible_columns) do
          local allocated = self.column_widths[slot]
          if column == self.column then
            local value, width = clip(row[column], allocated - 1, policy)
            if start > 0 then
              Chrome.write(model, index - 1, start, value .. string.rep(" ", allocated - width), field)
            else
              Chrome.write(model, index - 1, 0, value .. string.rep(" ", allocated - width), field)
              Chrome.write(model, index - 1, allocated, clip(text, model.columns - allocated, policy, allocated), selection)
            end
            break
          end
          start = start + allocated
        end
      end
      self.previous[index] = signature
    end
  end
  model.modes.cursor_visible = caret ~= nil and model.rows >= 4
  local caret_row = caret and (self.kind == "output" and 1 or caret.row - self.offset + 1) or 0
  model:set_cursor(caret and caret.column or 0, caret_row)
  self.dirty = false
  return model
end

return Panel
