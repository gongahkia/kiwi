-- Keeps text readable: a color too close to its background moves toward white or
-- black until it reaches the wanted WCAG contrast ratio.
local Color = require("kiwi.renderer.color")
local Contrast = {}

local linear = {}
for value = 0, 255 do
  local part = value / 255
  linear[value] = part <= 0.04045 and part / 12.92 or ((part + 0.055) / 1.055) ^ 2.4
end

local function luminance(red, green, blue)
  return 0.2126 * linear[red] + 0.7152 * linear[green] + 0.0722 * linear[blue]
end

-- True when white text reads better than black on this color.
function Contrast.is_dark(color)
  local value = Color.unpack(color)
  return (luminance(value.red, value.green, value.blue) + 0.05) ^ 2 < 1.05 * 0.05
end

local function ratio(left, right)
  if left < right then left, right = right, left end
  return (left + 0.05) / (right + 0.05)
end

function Contrast.level(value) return value and value > 1 and value or nil end

-- Box drawing, blocks and Powerline shapes are meant to match what is beside them.
function Contrast.is_drawing(cell)
  local codepoint = cell.codepoints and cell.codepoints[1]
  return codepoint ~= nil and ((codepoint >= 0x2500 and codepoint <= 0x259f) or (codepoint >= 0xe0b0 and codepoint <= 0xe0d7))
end

local function compute(foreground, background, minimum)
  local front, back = Color.unpack(foreground), Color.unpack(background)
  local behind = luminance(back.red, back.green, back.blue)
  if ratio(luminance(front.red, front.green, front.blue), behind) >= minimum then return foreground end
  local target = ratio(1, behind) >= ratio(0, behind) and 255 or 0
  local red, green, blue
  for step = 1, 16 do
    local amount = step / 16
    red = math.floor(front.red + (target - front.red) * amount + 0.5)
    green = math.floor(front.green + (target - front.green) * amount + 0.5)
    blue = math.floor(front.blue + (target - front.blue) * amount + 0.5)
    if ratio(luminance(red, green, blue), behind) >= minimum then break end
  end
  return Color.pack(red, green, blue, front.alpha)
end

-- `cache` belongs to one minimum. Programs with true color can use many pairs, so it is bounded.
function Contrast.adjust(foreground, background, minimum, cache)
  local row = cache[background]
  local result = row and row[foreground]
  if result then return result end
  if not row or (cache.count or 0) >= 4096 then
    if (cache.count or 0) >= 4096 then for key in pairs(cache) do cache[key] = nil end end
    row = {}
    cache[background] = row
  end
  result = compute(foreground, background, minimum)
  row[foreground], cache.count = result, (cache.count or 0) + 1
  return result
end

return Contrast
