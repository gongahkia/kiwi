-- Widgets a program draws in the terminal: OSC 5494 (KIWI on a phone keypad).
-- This file reads and checks the sequence, holds a widget's values, and says
-- what a widget reads as in plain text. kiwi.terminal.widgets places them.
--
--   ESC ] 5494 ; key=value ; key=value ... ST
--
-- Everything in it is untrusted: any file that is printed can contain one.
-- Text is percent-encoded, checked and cut to a length; numbers are finite.
-- A sequence with one bad field is ignored whole, an unknown field alone.
local bit = require("bit")

local Widget = { code = 5494 }
Widget.limits = {
  columns = 240, rows = 24, label_bytes = 256, label_characters = 80, items = 24, buttons = 9,
  values = 512, keep = 120, magnitude = 1e15,
}
Widget.types = { progress = 1, ring = 2, spark = 3, line = 4, bar = 5, card = 6, buttons = 7 }
Widget.type_names = { "progress", "ring", "spark", "line", "bar", "card", "buttons" }
Widget.colors = { blue = 4, green = 2, yellow = 3, red = 1, magenta = 5, cyan = 6 }
Widget.reply = "\27[?5494:1n" -- the version; a button's reply has one number more. Without `;` a shell cannot split it

local actions = { place = true, show = true, update = true, append = true, remove = true }
local charts = { spark = true, line = true, bar = true }
local limits = Widget.limits

-- Direction overrides, invisible formatting, line separators and tag characters.
local invisible = {
  "\226\128[\139-\143]", "\226\128[\168-\174]", "\226\129[\160-\175]", "\239\187\191", "\216\156",
  "\243\160[\128-\129][\128-\191]", "\194[\128-\159]", "[%z\1-\31\127]",
}

local function sequence_width(text, index)
  local byte, second = text:byte(index, index + 1)
  local width = byte < 0x80 and 1 or byte >= 0xc2 and byte <= 0xdf and 2 or byte >= 0xe0 and byte <= 0xef and 3
    or byte >= 0xf0 and byte <= 0xf4 and 4
  if not width or index + width - 1 > #text then return nil end
  for offset = 1, width - 1 do if bit.band(text:byte(index + offset), 0xc0) ~= 0x80 then return nil end end
  if byte == 0xe0 and second < 0xa0 or byte == 0xed and second > 0x9f or byte == 0xf0 and second < 0x90
    or byte == 0xf4 and second > 0x8f then return nil end
  return width
end

-- Text that is safe to show, cut to its limits, or nil when it is not UTF-8.
function Widget.clean(text)
  local index, characters, cut = 1, 0, nil
  while index <= #text do
    local width = sequence_width(text, index)
    if not width then return nil end
    index, characters = index + width, characters + 1
    if characters <= limits.label_characters and index - 1 <= limits.label_bytes then cut = index - 1 end
  end
  text = text:sub(1, cut or 0)
  for _, pattern in ipairs(invisible) do text = text:gsub(pattern, "") end
  return text
end

function Widget.escape(text)
  return (text:gsub("[^%w%._/ +()@!?*#$&<>|~'\"-]", function(byte) return ("%%%02X"):format(byte:byte()) end))
end

local function unescape(text)
  if text:gsub("%%%x%x", ""):find("%", 1, true) then return nil end
  return (text:gsub("%%(%x%x)", function(pair) return string.char(tonumber(pair, 16)) end))
end

local function text_value(raw)
  local text = unescape(raw)
  return text and Widget.clean(text)
end

function Widget.number(raw)
  if not raw:match("^[+-]?%d*%.?%d*$") and not raw:match("^[+-]?%d*%.?%d*[eE][+-]?%d+$") then return nil end
  local value = tonumber(raw)
  if value and value == value and math.abs(value) <= limits.magnitude then return value end
end

local function whole(raw, minimum, maximum)
  local value = raw:match("^%d+$") and #raw <= 9 and tonumber(raw)
  if value and value >= minimum and value <= maximum then return value end
end

local function list(raw, maximum, read)
  local result = {}
  for part in (raw .. ","):gmatch("([^,]*),") do
    if #result == maximum then return nil end
    local value = read(part)
    if value == nil then return nil end
    result[#result + 1] = value
  end
  return result
end

local function one_of(names) return function(raw) return names[raw] and raw or nil end end
local fields = {
  a = one_of(actions), type = one_of(Widget.types), color = one_of(Widget.colors),
  cursor = one_of({ next = true, stay = true }),
  id = function(raw) return #raw <= 32 and raw:match("^[%w_.-]+$") end,
  cols = function(raw) return whole(raw, 1, limits.columns) end,
  rows = function(raw) return whole(raw, 1, limits.rows) end,
  keep = function(raw) return whole(raw, 2, limits.values) end,
  ref = function(raw) return whole(raw, 0, 65535) end,
  done = function(raw) return whole(raw, 0, limits.buttons) end,
  label = text_value, text = text_value, unit = text_value,
  value = Widget.number, max = Widget.number,
  min = Widget.number,
  values = function(raw) return raw == "" and {} or list(raw, limits.values, Widget.number) end,
  items = function(raw) return list(raw, limits.items, text_value) end,
}

-- The checked fields of a payload, { query = true }, or nil when it is malformed.
function Widget.parse(payload)
  if payload == "?" then return { query = true } end
  local patch = {}
  for pair in (payload .. ";"):gmatch("([^;]*);") do
    local key, raw = pair:match("^(%l+)=(.*)$")
    if not key and pair ~= "" then return nil end
    local read = key and fields[key]
    if read then
      local value = read(raw)
      if not value then return nil end
      patch[key] = value
    end
  end
  patch.a = patch.a or "show"
  if patch.a ~= "place" and patch.a ~= "show" and not patch.id then return nil end
  return patch
end

-- The sequence for a list of { key, value } pairs; values are already encoded.
function Widget.encode(pairs_list)
  local parts = {}
  for _, pair in ipairs(pairs_list) do parts[#parts + 1] = pair[1] .. "=" .. pair[2] end
  return "\27]5494;" .. table.concat(parts, ";") .. "\27\\"
end

local function append(widget, values)
  local series = widget.values
  for _, value in ipairs(values) do series[#series + 1] = value end
  local extra = #series - widget.keep
  if extra <= 0 then return end
  local kept = {}
  for index = extra + 1, #series do kept[#kept + 1] = series[index] end
  widget.values = kept
end

-- Put a patch's fields into a widget. False when they do not suit its type.
function Widget.apply(widget, patch)
  if patch.type and widget.type and patch.type ~= widget.type then return false end
  local kind = widget.type or patch.type
  if patch.items and kind == "buttons" and #patch.items > limits.buttons then return false end
  widget.type = kind
  for _, key in ipairs({ "label", "text", "unit", "value", "max", "min", "color", "items", "ref", "done", "keep" }) do
    if patch[key] ~= nil then widget[key] = patch[key] end
  end
  if patch.items and patch.done == nil then widget.done = nil end
  if charts[kind] then
    widget.keep, widget.values = widget.keep or limits.keep, widget.values or {}
    if patch.values and patch.a ~= "append" then widget.values = {} end
    append(widget, patch.values or {})
  end
  return true
end

-- New widget from a patch, or nil when it names no type.
function Widget.new(patch)
  local widget = {}
  if not patch.type or not Widget.apply(widget, patch) then return nil end
  local size = Widget.default_size(widget, patch.cols)
  widget.columns, widget.rows = patch.cols or size.columns, patch.rows or size.rows
  return widget
end

local function decode(text)
  local Utf8, codepoints, index = require("kiwi.terminal.utf8"), {}, 1
  while index <= #text do
    local width = sequence_width(text, index)
    codepoints[#codepoints + 1], index = Utf8.decode_one(text:sub(index, index + width - 1)), index + width
  end
  return codepoints
end

-- { glyph, codepoints, width } for each cluster. codepoints is nil for a space.
function Widget.clusters(text, policy)
  local result = {}
  if not text:find("[\128-\255]") then
    for index = 1, #text do
      local glyph = text:sub(index, index)
      result[index] = { glyph = glyph, codepoints = glyph ~= " " and { glyph:byte() } or nil, width = 1 }
    end
    return result
  end
  local Utf8, Width = require("kiwi.terminal.utf8"), require("kiwi.terminal.width")
  for _, codepoints in ipairs(require("kiwi.unicode.grapheme").segment(decode(text))) do
    local glyph = {}
    for index, codepoint in ipairs(codepoints) do glyph[index] = Utf8.encode(codepoint) end
    glyph = table.concat(glyph)
    if #codepoints <= 8 then
      result[#result + 1] = { glyph = glyph, codepoints = glyph ~= " " and codepoints or nil,
        width = math.max(1, Width.columns(codepoints, policy)) }
    end
  end
  return result
end

function Widget.width(text, policy)
  if not text:find("[\128-\255]") then return #text end
  local width = 0
  for _, cluster in ipairs(Widget.clusters(text, policy)) do width = width + cluster.width end
  return width
end

function Widget.format(value)
  if value == math.floor(value) then return ("%.0f"):format(value) end
  local size = math.abs(value)
  local text = (size >= 100 and "%.1f" or size >= 0.01 and "%.2f" or "%.2g"):format(value)
  return text:find("e", 1, true) and text or (text:gsub("0+$", ""):gsub("%.$", ""))
end

local function with_unit(widget, value)
  local unit = widget.unit or ""
  return Widget.format(value) .. (unit ~= "" and not unit:match("^[%%°]") and " " or "") .. unit
end

-- How full a bar or ring is, from 0 to 1, or nil before it has a value.
function Widget.fraction(widget)
  if not widget.value then return nil end
  local low, high = widget.min or 0, widget.max or 100
  if high <= low then return widget.value >= high and 1 or 0 end
  return math.max(0, math.min(1, (widget.value - low) / (high - low)))
end

-- The figure beside a widget: a percentage, or a chart's last value.
function Widget.figure(widget)
  if widget.values then
    return #widget.values > 0 and with_unit(widget, widget.values[#widget.values]) or "no data"
  end
  local fraction = Widget.fraction(widget)
  if not fraction then return nil end
  return (fraction >= 1 and 100 or math.min(99, math.floor(fraction * 100 + 0.5))) .. "%"
end

-- The lowest and highest value a chart shows, and the ends of its axis.
function Widget.range(widget)
  local low, high = math.huge, -math.huge
  for _, value in ipairs(widget.values) do low, high = math.min(low, value), math.max(high, value) end
  if low > high then low, high = 0, 0 end
  local bottom, top = widget.min or widget.type == "bar" and math.min(0, low) or low, widget.max or widget.type == "bar" and math.max(0, high) or high
  if top <= bottom then
    local pad = math.max(1, math.abs(bottom) * 0.1)
    if widget.min == nil then bottom = bottom - pad end
    top = math.max(top, bottom) + pad
  end
  return low, high, bottom, top
end

-- Where each button goes, in cells. A button is its label with two columns on each side.
function Widget.buttons(widget, columns, policy)
  local result, column, row = {}, 0, 0
  if (widget.label or "") ~= "" then column = Widget.width(widget.label, policy) + 1 end
  for index, label in ipairs(widget.items or {}) do
    local width = Widget.width(label, policy) + 4
    if column > 0 and column + width > columns then column, row = 0, row + 1 end
    result[index] = { column = column, row = row, width = math.min(width, columns), label = label }
    column = column + width + 1
  end
  return result, row + 1
end

function Widget.default_size(widget, columns)
  local kind = widget.type
  if kind == "ring" then return { columns = 24, rows = 3 } end
  if kind == "line" or kind == "bar" then return { columns = 60, rows = 6 } end
  if kind == "card" then
    return { columns = 40, rows = math.min(limits.rows, math.max(1, math.ceil(#(widget.items or {}) / 2) + ((widget.label or "") ~= "" and 1 or 0))) }
  end
  if kind == "buttons" then
    if not columns then
      columns = 1
      for _, button in ipairs(Widget.buttons(widget, math.huge)) do columns = math.max(columns, button.column + button.width) end
      columns = math.min(80, columns)
    end
    local _, rows = Widget.buttons(widget, columns)
    return { columns = columns, rows = math.min(limits.rows, rows) }
  end
  return { columns = 40, rows = 1 }
end

function Widget.card_key_width(widget, policy)
  local width = 0
  for index = 1, #(widget.items or {}), 2 do width = math.max(width, Widget.width(widget.items[index], policy)) end
  return width
end

-- What the widget says, one string for each of its rows that has text. This is
-- what is copied, searched and read aloud.
function Widget.lines(widget, columns, policy)
  local label, kind = widget.label or "", widget.type
  local lines = {}
  if kind == "card" then
    if label ~= "" then lines[1] = label end
    local width = Widget.card_key_width(widget, policy)
    for index = 1, #(widget.items or {}), 2 do
      local name = widget.items[index]
      lines[#lines + 1] = name .. (" "):rep(width - Widget.width(name, policy) + 2) .. (widget.items[index + 1] or "")
    end
  elseif kind == "buttons" then
    lines[1] = label
    for index, button in ipairs(Widget.buttons(widget, columns, policy)) do
      local line = lines[button.row + 1] or ""
      local chosen = widget.done == index
      lines[button.row + 1] = line .. (" "):rep(button.column - Widget.width(line, policy)) .. (chosen and "[✓" or "[ ") .. button.label .. " ]"
    end
  else
    local figure, note = Widget.figure(widget), widget.text or ""
    if label ~= "" then lines[1] = label .. ((figure or note ~= "") and ":" or "") end
    if figure then lines[1] = (lines[1] and lines[1] .. " " or "") .. figure end
    if widget.values and #widget.values > 1 then
      local low, high = Widget.range(widget)
      note = ("(min %s, max %s, %d values)"):format(Widget.format(low), Widget.format(high), #widget.values) .. (note ~= "" and " " or "") .. note
    end
    if note ~= "" then
      if widget.rows > 1 and lines[1] then lines[2] = note else lines[1] = (lines[1] and lines[1] .. " " or "") .. note end
    end
    lines[1] = lines[1] or ""
  end
  return lines
end

local blocks = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

-- The same text with a bar or sparkline, for terminals without widgets.
function Widget.drawing(widget, columns)
  local lines = Widget.lines(widget, columns)
  local fraction = not widget.values and Widget.fraction(widget)
  if fraction then
    local size = math.max(5, math.min(24, columns - Widget.width(lines[1]) - 3))
    local filled = math.floor(fraction * size + 0.5)
    lines[1] = "[" .. ("#"):rep(filled) .. ("-"):rep(size - filled) .. "] " .. lines[1]
  elseif widget.values and #widget.values > 0 then
    local _, _, bottom, top = Widget.range(widget)
    local size = math.max(5, math.min(widget.columns, columns - Widget.width(lines[1]) - 1))
    local drawn = {}
    for index = math.max(1, #widget.values - size + 1), #widget.values do
      local level = (widget.values[index] - bottom) / (top - bottom)
      drawn[#drawn + 1] = blocks[math.max(1, math.min(8, math.floor(level * 8) + 1))]
    end
    lines[1] = table.concat(drawn) .. " " .. lines[1]
  end
  return lines
end

return Widget
