local Paths = require("kiwi.paths")

local Defaults = { family = "JetBrains Mono" }

function Defaults.face(style)
  local bold = style and style.bold
  local italic = style and style.italic
  local suffix = bold and (italic and "BoldItalic" or "Bold") or (italic and "Italic" or "Regular")
  return {
    path = Paths.lua_root() .. "/kiwi/font/jetbrains-mono/JetBrainsMono-" .. suffix .. ".ttf",
    index = 0,
    bundled = true,
  }
end

return Defaults
