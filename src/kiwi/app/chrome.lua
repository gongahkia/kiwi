local Color = require("kiwi.terminal.color")
local Utf8 = require("kiwi.terminal.utf8")

local Chrome = {}

function Chrome.tint(background, foreground, amount)
  local base, ink = Color.unpack(background), Color.unpack(foreground)
  return {
    kind = "rgb",
    red = math.floor(base.red + (ink.red - base.red) * amount + 0.5),
    green = math.floor(base.green + (ink.green - base.green) * amount + 0.5),
    blue = math.floor(base.blue + (ink.blue - base.blue) * amount + 0.5),
  }
end

function Chrome.write(model, row, column, text, background, bold, preserve_line)
  local attributes = model.active_screen.attributes
  attributes.bg, attributes.bold = background, bold == true
  model:set_cursor(column, row)
  if column == 0 and not preserve_line then model:erase_in_line(2) end
  local decoder = Utf8.Decoder.new(function(point, glyph) model:write_codepoint(glyph, point) end)
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
end

return Chrome
