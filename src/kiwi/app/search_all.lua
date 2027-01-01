-- Searches the history of every pane at once, for the sidebar. The panes are read one after
-- another between frames, the one in front first, and nothing that is found is kept longer
-- than the search.
local HistoryText = require("kiwi.terminal.history_text")
local Tuning = require("kiwi.tuning")
local Terminal = require("kiwi.session.terminal")

local SearchAll = { maximum_counted = 9999, maximum_query = 200, before = 24, after = 120, budget = 0.006 }
SearchAll.__index = SearchAll

-- `options`: panes() lists { session = …, adapter = …, id = … }, clock()
function SearchAll.new(options)
  return setmetatable({ panes = options.panes, clock = options.clock, results = {}, query = "", version = 0 }, SearchAll)
end

-- Text typed without capitals also finds capitals, as in Find.
function SearchAll:start(query)
  query = query:gsub("%c", " "):sub(1, SearchAll.maximum_query)
  self.query, self.results, self.version = query, {}, self.version + 1
  self.exact = query:find("%u") ~= nil
  self.left = query:find("%S") and self.panes() or nil
end

function SearchAll:pending() return self.left ~= nil end

local function row_of(offsets, count, offset)
  local low, high = 0, count - 1
  while low < high do
    local middle = math.floor((low + high + 1) / 2)
    if offsets[middle] <= offset then low = middle else high = middle - 1 end
  end
  return low
end

local function on_boundary(text, at) -- not inside a character
  while at > 1 and at <= #text and text:byte(at) >= 0x80 and text:byte(at) < 0xc0 do at = at - 1 end
  return at
end

-- The line around a match, cut to what a row of the sidebar shows, and where the match is in it.
local function excerpt(text, first, last)
  local line_first, line_last = first, text:find("\n", last, true) or #text + 1
  while line_first > 1 and first - line_first < 400 and text:byte(line_first - 1) ~= 10 do line_first = line_first - 1 end
  line_first = line_first + #text:match("^ *", line_first)
  if line_first > first then line_first = first end
  local from = line_first
  if first - from > SearchAll.before then from = on_boundary(text, first - SearchAll.before) end
  local to = on_boundary(text, math.min(line_last, last + 1 + SearchAll.after)) - 1
  local lead = from > line_first and "…" or ""
  return lead .. text:sub(from, to), #lead + first - from, last - first + 1
end

-- Every match in one pane, the newest first.
function SearchAll:scan(state)
  local needle, exact = self.exact and self.query or self.query:lower(), self.exact
  local found, total = {}, 0
  local tail = "" -- the start of the newer part, for a line that runs over the border
  local scope = state.active_screen == state.primary and "primary" or "alternate"
  HistoryText.each(state, scope, function(text, offsets, first, count)
    local length = #text
    local joined = text:byte(length) ~= 10 and text .. tail or text
    local hay, at, spots = exact and joined or joined:lower(), 1, {}
    while true do
      local start, finish = hay:find(needle, at, true)
      if not start or start > length then break end
      spots[#spots + 1], at = start, finish + 1
    end
    for index = #spots, 1, -1 do
      total = total + 1
      if #found < Tuning.search_all_length then
        local row = row_of(offsets, count, spots[index] - 1)
        local line, match, size = excerpt(joined, spots[index], spots[index] + #needle - 1)
        local entry = state:document(scope):row(first + row)
        found[#found + 1] = { text = line, match = match, length = size, line_id = entry.line_id, offset = spots[index] - 1 - offsets[row], scope = scope }
      end
      if total >= SearchAll.maximum_counted then return false end
    end
    tail = (joined:match("^[^\n]*\n?") or ""):sub(1, 1024)
  end)
  return found, total
end

-- Reads panes until the time is used up. True when there is something new to show.
function SearchAll:step()
  if not self.left then return false end
  local stop = self.clock() + SearchAll.budget
  repeat
    local pane = table.remove(self.left, 1)
    if not pane then self.left = nil; break end
    local matches, total = self:scan(Terminal.state(pane.session.terminal))
    if total > 0 then self.results[#self.results + 1] = { pane = pane, matches = matches, total = total } end
  until self.clock() >= stop
  if self.left and #self.left == 0 then self.left = nil end
  self.version = self.version + 1
  return true
end

-- Scrolls `state` to a match and selects it. Nil and why when its line has left the history.
function SearchAll.reveal(state, match, bytes)
  local scope = state.active_screen == state.primary and "primary" or "alternate"
  if scope ~= match.scope then return nil, "another program has the screen now" end
  local document = state:document(scope)
  local row = document:position(match.line_id)
  if not row then return nil, "that line is no longer in the history" end
  local function place(at, offset) -- the row and column where a byte of the line stands
    local seen = 0
    while true do
      local entry = document:row(at)
      if not entry then return nil end
      local cells = entry.row.cells
      for column = 0, cells[0] and #cells or -1 do
        local glyph = cells[column].continuation and "" or cells[column].glyph
        if seen + #glyph > offset then return { line_id = entry.line_id, row_index = at, column = column }, math.max(1, cells[column].width or 1) end
        seen = seen + #glyph
      end
      if not entry.row.wrapped then return nil end
      at = at + 1
    end
  end
  local start = place(row, match.offset)
  local finish, width = place(row, match.offset + bytes - 1)
  if not start or not finish then return nil, "that line has changed" end
  finish.column = finish.column + width
  if scope == "primary" then state:reveal_search_match({ line_id = start.line_id, row_index = start.row_index }) end
  state.selection:set(scope, start, finish, document, state.columns)
  state.damage:mark_all()
  return true
end

return SearchAll
