local Generated = require("kiwi.unicode.generated")

local Properties = {
  version = Generated.version,
  grapheme_break = {
    other = 0,
    cr = 1,
    lf = 2,
    control = 3,
    extend = 4,
    zwj = 5,
    regional_indicator = 6,
    prepend = 7,
    spacing_mark = 8,
    l = 9,
    v = 10,
    t = 11,
    lv = 12,
    lvt = 13,
  },
  indic_conjunct_break = {
    none = 0,
    consonant = 1,
    linker = 2,
    extend = 3,
  },
  east_asian_width = {
    neutral = 0,
    fullwidth = 1,
    wide = 2,
    ambiguous = 3,
  },
}

local function index_ranges(ranges, stride)
  local first, last = {}, {}
  for offset = 1, #ranges, stride do
    local row = (offset - 1) / stride + 1
    for page = math.floor(ranges[offset] / 256), math.floor(ranges[offset + 1] / 256) do
      if first[page] == nil then first[page] = row end
      last[page] = row
    end
  end
  return { ranges = ranges, stride = stride, first = first, last = last }
end

local grapheme_break = index_ranges(Generated.grapheme_break, 3)
local indic_conjunct_break = index_ranges(Generated.indic_conjunct_break, 3)
local east_asian_width = index_ranges(Generated.east_asian_width, 3)
local flags = {}
for name, ranges in pairs(Generated) do
  if type(ranges) == "table" and name ~= "sources" and name ~= "grapheme_break"
      and name ~= "indic_conjunct_break" and name ~= "east_asian_width" then
    flags[name] = index_ranges(ranges, 2)
  end
end

local function value_for(index, codepoint, default)
  -- Most pages have no non-default ranges. A populated page only searches
  -- the handful of ranges that intersect its 256 code points.
  local page = math.floor(codepoint / 256)
  local first = index.first[page]
  if first == nil then return default end
  local last, flat_ranges, stride = index.last[page], index.ranges, index.stride
  while first <= last do
    local middle = math.floor((first + last) / 2)
    local offset = (middle - 1) * stride + 1
    local lower, upper = flat_ranges[offset], flat_ranges[offset + 1]
    if codepoint < lower then
      last = middle - 1
    elseif codepoint > upper then
      first = middle + 1
    else
      if stride == 2 then return true end
      return flat_ranges[offset + 2]
    end
  end
  return default
end

function Properties.gcb(codepoint)
  return value_for(grapheme_break, codepoint, Properties.grapheme_break.other)
end

function Properties.incb(codepoint)
  return value_for(indic_conjunct_break, codepoint, Properties.indic_conjunct_break.none)
end

function Properties.east_asian_width_of(codepoint)
  return value_for(east_asian_width, codepoint, Properties.east_asian_width.neutral)
end

function Properties.has(name, codepoint)
  local index = flags[name]
  if not index then error("unknown boolean Unicode property: " .. tostring(name)) end
  return value_for(index, codepoint, false)
end

function Properties.is_private_use(codepoint)
  return (codepoint >= 0xe000 and codepoint <= 0xf8ff)
    or (codepoint >= 0xf0000 and codepoint <= 0xffffd)
    or (codepoint >= 0x100000 and codepoint <= 0x10fffd)
end

function Properties.is_control(codepoint)
  local gcb = Properties.gcb(codepoint)
  return gcb == Properties.grapheme_break.cr or gcb == Properties.grapheme_break.lf or gcb == Properties.grapheme_break.control
end

return Properties
