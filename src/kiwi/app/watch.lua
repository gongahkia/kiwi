-- What a watched command's pane shows: its output in place, what changed since an earlier run, and a
-- number in it over time. No clock and no processes; pin_runner.lua has those.
local LineDiff = require("kiwi.app.line_diff")
local Utf8 = require("kiwi.terminal.utf8")
local Width = require("kiwi.terminal.width")

local Watch = { kept_values = 120, maximum_series = 256, compared_lines = 2000, highlights = { last = true, start = true, off = true } }

-- Output without anything that moves the cursor. Colors stay, with \1 for their first two bytes.
local function clean(output)
  return (output:gsub("\27%][^\7\27]*\7", ""):gsub("\27%][^\7\27]*\27\\", ""):gsub("\27[PX^_].-\27\\", "")
    :gsub("\27%[([0-?]*)([ -/]*)([@-~])", function(parameters, between, final)
      return final == "m" and between == "" and not parameters:find("[^%d;:]") and "\1" .. parameters .. "m" or ""
    end):gsub("\27[ -/]*[0-~]", ""):gsub("\r+\n", "\n"):gsub("[%z\2-\8\11\12\14-\31\127]", ""))
end

-- Whole lines of a file, ready to write.
function Watch.text(lines) return (clean(lines):gsub("\r", ""):gsub("\n", "\27[0m\r\n"):gsub("\1", "\27[")) end

-- Lines as they would look, and the same lines as plain text.
function Watch.lines(output)
  output = clean(output)
  local styled, plain = {}, {}
  for line in (output .. "\n"):gmatch("([^\n]*)\n") do
    line = line:match("([^\r]*)\r*$")
    if line:find("\t", 1, true) then
      local column, parts = 0, {}
      for before, tab in line:gmatch("([^\t]*)(\t?)") do
        column = column + #(before:gsub("\1[^m]*m", ""):gsub("[\128-\191]", ""))
        local fill = tab == "" and 0 or 8 - column % 8
        parts[#parts + 1], column = before .. (" "):rep(fill), column + fill
      end
      line = table.concat(parts)
    end
    styled[#styled + 1], plain[#plain + 1] = line, (line:gsub("\1[^m]*m", ""))
  end
  while #plain > 0 and not plain[#plain]:find("%S") do plain[#plain], styled[#styled] = nil, nil end
  return styled, plain
end

local function words(line)
  local found = {}
  for from, word, to in line:gmatch("()(%S+)()") do found[#found + 1] = { from, to - 1, word } end
  return found
end

-- The byte ranges of `new` that differ from `old`: by word when both have as many, else from the first to the last difference.
function Watch.changed(old, new)
  local a, b = words(old), words(new)
  local ranges = {}
  if #a == #b then
    for index, word in ipairs(b) do if a[index][3] ~= word[3] then ranges[#ranges + 1] = { word[1], word[2] } end end
    return ranges
  end
  local first, last = 1, 0
  while a[first] and b[first] and a[first][3] == b[first][3] do first = first + 1 end
  while #a - last >= first and #b - last >= first and a[#a - last][3] == b[#b - last][3] do last = last + 1 end
  if b[first] and #b - last >= first then ranges[1] = { b[first][1], b[#b - last][2] } end
  return ranges
end

-- For each new line its changed ranges, or nil when there is nothing to compare with.
function Watch.differences(old, new)
  local marks = {}
  if not old or #old > Watch.compared_lines or #new > Watch.compared_lines then return marks end
  local operations = LineDiff.compare(old, new, { max_edits = 300 })
  if not operations then -- too different to align, so row by row
    for index, line in ipairs(new) do if old[index] ~= line then marks[index] = Watch.changed(old[index] or "", line) end end
    return marks
  end
  local row, removed = 0, {}
  for _, operation in ipairs(operations) do
    if operation.kind == "removed" then removed[#removed + 1] = operation.text
    else
      row = row + 1
      if operation.kind == "same" then removed = {}
      else marks[row] = Watch.changed(table.remove(removed, 1) or "", operation.text) end
    end
  end
  return marks
end

-- One line cut to the width, changed parts in reverse video. Colors after the cut still count for the next line.
function Watch.paint(styled, ranges, columns)
  local parts, at, width, full, on, place = {}, 1, 0, false, false, 1
  local function toggle(wanted)
    if wanted ~= on then parts[#parts + 1], on = wanted and "\27[7m" or "\27[27m", wanted end
  end
  local glyphs = {}
  local decoder = Utf8.Decoder.new(function(point, glyph) glyphs[#glyphs + 1] = { glyph, Width.columns({ point }) } end)
  for piece, style in (styled .. "\1"):gmatch("([^\1]*)\1([^m\1]*m?)") do
    glyphs = {}
    for index = 1, #piece do decoder:feed_byte(piece:byte(index)) end
    for _, glyph in ipairs(glyphs) do
      while ranges and ranges[place] and at > ranges[place][2] do place = place + 1 end
      local marked = ranges and ranges[place] and at >= ranges[place][1] or false
      at = at + #glyph[1]
      if not full and width + glyph[2] > columns then full = true; toggle(false) end
      if not full then toggle(marked); parts[#parts + 1], width = glyph[1], width + glyph[2] end
    end
    if style ~= "" then parts[#parts + 1], on = "\27[" .. style, on and not (style == "m" or style:find("^0*[m;]") or style:find(";0*[m;]")) end
  end
  toggle(false)
  if full then parts[#parts + 1] = "\27[" .. columns .. "G\27[2m…\27[22m" end
  return table.concat(parts)
end

-- The words that name a number: those since the number, comma or bar before it, or else the last ones there are.
local function name_before(text)
  text = text:gsub("[%s:=|(%[]+$", "")
  local near, earlier = text:match("[^%d|,;@]*$"), text:find("%d") ~= nil
  if earlier then near = near:gsub("^%.?%s*%a?%a?%a?%%?%s+(%S)", "%1") end -- the unit of the number before
  if not near:find("%a") then near = text:gsub("[%d.,@]+%S*%s*", " "):gsub("[%s:=|(%[]+$", ""):match("[^|,;]*$") end
  return (near:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "))
end

-- Numbers that could be worth a chart, each under the text around it. Times, dates and addresses are none.
local function numbers(lines, visit)
  local seen = {}
  for row, line in ipairs(lines) do
    if line:find("%d") and #line <= 1000 then
      local text = line:gsub("%f[%w]0x%x+", "@"):gsub("%f[%w]%d%d%d%d%-%d%d%-%d%d[T ]?[%d:.,]*", "@"):gsub("%f[%w]%d%d?:%d%d[%d:.,]*", "@"):gsub("%f[%w]%d+%.%d+%.%d+[%d.:/]*", "@")
      local key = text:gsub("%f[%w.]%-?%d[%d,]*%.?%d*", "#"):gsub("%s+", " ")
      seen[key] = (seen[key] or 0) + 1
      local place = 0
      for from, sign, number, to in text:gmatch("()%f[%w.%-](%-?)(%d[%d,]*%.?%d*)()") do
        place = place + 1
        local value = tonumber((number:gsub(",", "")))
        if value and value < 1e15 then
          local before = name_before(text:sub(1, from - 1))
          local after = text:sub(to):match("^%s?([%a%%][%w%%/]*)") or ""
          visit(key .. "\0" .. seen[key] .. "\0" .. place, sign == "-" and -value or value, { before = before, after = after, row = row })
        end
      end
    end
  end
end

-- The numbers of every run so far.
local Series = {}
Series.__index = Series
Watch.Series = Series

function Series.new() return setmetatable({ by_key = {}, order = {}, runs = 0 }, Series) end

function Series:add(lines)
  self.runs = self.runs + 1
  numbers(lines, function(key, value, about)
    local series = self.by_key[key]
    if not series then
      if #self.order >= Watch.maximum_series then return end
      series = { key = key, values = {}, changes = 0 }
      self.by_key[key], self.order[#self.order + 1] = series, series
    end
    local values = series.values
    if values[#values] and values[#values] ~= value then series.changes = series.changes + 1 end
    values[#values + 1] = value
    if #values > Watch.kept_values then table.remove(values, 1) end
    series.about, series.run = about, self.runs
  end)
  for index = #self.order, 1, -1 do
    local series = self.order[index]
    if self.runs - series.run >= Watch.kept_values then self.by_key[series.key] = nil; table.remove(self.order, index) end
  end
  if self.shown and (not self.by_key[self.shown.key] or self.shown.run < self.runs and not self.chosen) then self.shown = nil end
  if not self.shown then -- it stays once shown, or the chart would jump about
    for _, series in ipairs(self.order) do
      if series.run == self.runs and series.changes > (self.shown and self.shown.changes or 0) then self.shown = series end
    end
  end
  return self.shown
end

-- The next number that has changed, in the order of the output.
function Series:next()
  local candidates, current = {}, 0
  for _, series in ipairs(self.order) do
    if series.changes > 0 and series.run == self.runs then
      candidates[#candidates + 1] = series
      if series == self.shown then current = #candidates end
    end
  end
  if #candidates == 0 then return nil end
  self.shown, self.chosen = candidates[current % #candidates + 1], true
  return self.shown
end

local function short(value)
  if value % 1 == 0 and math.abs(value) < 1e15 then return ("%d"):format(value) end
  return (("%.2f"):format(value):gsub("0+$", ""))
end

local function cut(text, maximum) -- whole characters from the end
  if #text <= maximum then return text end
  return (text:sub(-maximum):gsub("^[\128-\191]+", ""))
end

-- A name for a series and its unit, from the text before and after the number.
function Watch.name(series)
  local about = series.about
  local name, unit = cut(about.before, 40), about.after
  if name == "" then name, unit = unit, "" end
  if #unit > 6 then name, unit = name .. " " .. unit, "" end
  return name ~= "" and name or "Line " .. about.row, unit
end

local bars = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
function Watch.sparkline(values, columns)
  local first = math.max(1, #values - columns + 1)
  local low, high, parts = math.huge, -math.huge, {}
  for index = first, #values do low, high = math.min(low, values[index]), math.max(high, values[index]) end
  for index = first, #values do parts[#parts + 1] = bars[high > low and math.floor((values[index] - low) / (high - low) * 7 + 0.5) + 1 or 1] end
  return table.concat(parts)
end

local function encode(text) return (text:gsub("[^%w%-%._~ ]", function(byte) return ("%%%02X"):format(byte:byte()) end)) end

-- The sequence that draws a chart where the cursor is, or changes the one that is there.
function Watch.chart(series, columns, rows, update)
  local name, unit = Watch.name(series)
  local values, bytes = {}, 0
  for index = #series.values, 1, -1 do
    local value = ("%.10g"):format(series.values[index])
    if value:find("e") then value = ("%.0f"):format(series.values[index]) end
    bytes = bytes + #value + 1
    if bytes > 3200 then break end
    table.insert(values, 1, value)
  end
  return "\27]5494;id=watch;" .. (update and "a=update" or ("type=%s;cols=%d;rows=%d;cursor=stay;keep=%d"):format(rows == 1 and "spark" or "line", math.min(columns, 240), rows, Watch.kept_values))
    .. ";label=" .. encode(name) .. ";unit=" .. encode(unit) .. ";values=" .. table.concat(values, ",") .. "\27\\"
end

-- The same as one line of text, for a pane without widgets.
function Watch.text_chart(series, columns)
  local name, unit = Watch.name(series)
  local text = " " .. cut(name, math.max(8, math.floor(columns / 3))) .. " " .. short(series.values[#series.values]) .. ((unit == "%" or unit == "") and "" or " ") .. unit
  return Watch.sparkline(series.values, math.max(1, columns - #text - 1)) .. text
end

return Watch
