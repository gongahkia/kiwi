local Compositor = require("kiwi.renderer.compositor")

local function row_text(model, row)
  local cells = {}
  for column = 0, model.columns - 1 do cells[#cells + 1] = model:get(column, row).glyph end
  return table.concat(cells)
end

return function()
  local render, status = Compositor.render, ""
  Compositor.render = function(self, entries, ...)
    local ok, reason = render(self, entries, ...)
    if ok then
      status = ""
      for _, entry in ipairs(entries) do
        local model = entry.model
        if model.rows == 2 and row_text(model, 0):sub(1, 5) == " Find" then status = row_text(model, 1) end
      end
    end
    return ok, reason
  end
  return function() return status end, function() Compositor.render = render end
end
