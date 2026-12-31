local ffi = require("ffi")
local Assert = require("tests.assert")
local Color = require("kiwi.terminal.color")
local Picture = require("kiwi.renderer.widget_picture")
local Widget = require("kiwi.terminal.widget")

local function draw(payload, look)
  local widget = assert(Widget.new(assert(Widget.parse("a=place;" .. payload), payload)), payload)
  local picture = { width = widget.columns * 16, height = widget.rows * 34 }
  picture.bytes = picture.width * picture.height * 4
  look = look or {}
  Picture.draw(widget, picture, {
    columns = widget.columns, rows = widget.rows, cell_width = 16, cell_height = 34, foreground = Color.pack(255, 255, 255, 255),
    background = Color.pack(0, 0, 0, 255), accent = Color.pack(0, 0, 255, 255), live = look.live == true, hover = look.hover or 0, pressed = look.pressed or 0,
  })
  local inked, accented = 0, 0
  for offset = 0, picture.bytes - 4, 4 do
    if picture.pixels[offset + 3] > 0 then inked = inked + 1 end
    if picture.pixels[offset + 3] == 255 and picture.pixels[offset] < 8 and picture.pixels[offset + 2] > 247 then accented = accented + 1 end
  end
  return inked, accented, ffi.string(picture.pixels, picture.bytes)
end

return {
  widget_picture_draws_every_type_at_any_size = function()
    for _, kind in ipairs({ "progress;value=40", "ring;value=40", "spark;values=1,3,2", "line;values=1,3,2", "bar;values=1,-3,2", "card;items=a,b", "buttons;items=Yes,No" }) do
      Assert.truthy(draw("label=Name;text=note;type=" .. kind) > 0, kind)
      for _, size in ipairs({ "cols=1;rows=1", "cols=2;rows=9", "cols=240;rows=1" }) do draw("label=Name;type=" .. kind .. ";" .. size) end
    end
    for _, values in ipairs({ "", "5", "0,0,0", "1e15,-1e15", "1e-9,2e-9" }) do draw("type=line;values=" .. values); draw("type=bar;values=" .. values) end
  end,

  widget_picture_shows_the_value = function()
    local _, low = draw("type=progress;value=10")
    local _, high = draw("type=progress;value=90")
    Assert.truthy(high > low * 5, "the bar did not grow")
    Assert.equal(select(2, draw("type=progress;value=0")), 0)
  end,

  widget_picture_tells_live_from_inert_buttons = function()
    local live, _, one = draw("type=buttons;items=Yes,No", { live = true })
    local inert, _, two = draw("type=buttons;items=Yes,No")
    Assert.truthy(live > inert * 2 and one ~= two)
    Assert.truthy(select(3, draw("type=buttons;items=Yes,No", { live = true, hover = 1 })) ~= one)
    Assert.truthy(select(2, draw("type=buttons;items=Yes,No", { live = true, pressed = 1 })) > 500)
  end,
}
