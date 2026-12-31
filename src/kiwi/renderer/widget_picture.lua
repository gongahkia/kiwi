-- Draws a widget (kiwi.terminal.widget) into pixels with native/widgets.swift.
local ffi = require("ffi")
local Color = require("kiwi.terminal.color")
local Widget = require("kiwi.terminal.widget")

ffi.cdef[[int kiwi_widget_draw(const int32_t *numbers, const double *values, int32_t value_count,
  const char *text, int32_t text_bytes, uint8_t *pixels);]]

local root = os.getenv("KIWI_ROOT") or "."
local native = ffi.load(os.getenv("KIWI_SURFACE_LIB") or root .. "/.build/native/libkiwi_surface.dylib")
local limits = Widget.limits
-- Reused for every draw, so a live chart makes no garbage. The order matches widgets.swift.
local numbers = ffi.new("int32_t[?]", 24 + limits.buttons * 3)
local values = ffi.new("double[?]", 8 + limits.values)

local Picture = {}

local function channels(index, color)
  local value = Color.unpack(color)
  numbers[index], numbers[index + 1], numbers[index + 2] = value.red, value.green, value.blue
end

-- Fill the picture's pixels, making them when it has none. Returns them.
function Picture.draw(widget, picture, look)
  local kind = Widget.types[widget.type]
  local items = widget.items or {}
  local buttons = widget.type == "buttons" and Widget.buttons(widget, look.columns, look.policy) or {}
  numbers[0], numbers[1], numbers[2], numbers[3], numbers[4] = kind, picture.width, picture.height, look.columns, look.rows
  numbers[5], numbers[6], numbers[7], numbers[8] = look.live and 1 or 0, look.hover, look.pressed, widget.done or 0
  numbers[9] = widget.type == "card" and Widget.card_key_width(widget, look.policy) or 0
  channels(10, look.foreground); channels(13, look.background); channels(16, look.accent)
  numbers[19] = Widget.fraction(widget) and 1 or 0
  numbers[20] = #buttons
  for index, button in ipairs(buttons) do
    local at = 21 + (index - 1) * 3
    numbers[at], numbers[at + 1], numbers[at + 2] = button.column, button.row, button.width
  end
  local series, count, bottom, top = widget.values or {}, 0, 0, 0
  if widget.values then
    local _
    _, _, bottom, top = Widget.range(widget)
    count = #series
  end
  values[0], values[1], values[2], values[3], values[4] = look.cell_width, look.cell_height, Widget.fraction(widget) or 0, bottom, top
  for index = 1, count do values[4 + index] = series[index] end
  local figure = Widget.figure(widget)
  local text = { widget.label or "", figure or "", widget.text or "", Widget.format(top), Widget.format(bottom), unpack(items) }
  local joined = table.concat(text, "\0")
  picture.pixels = picture.pixels or ffi.new("uint8_t[?]", picture.bytes)
  if native.kiwi_widget_draw(numbers, values, count, joined, #joined, picture.pixels) == 0 then
    ffi.fill(picture.pixels, picture.bytes) -- blank rather than wrong
  end
  return picture.pixels
end

return Picture
