local Compositor = require("kiwi.renderer.compositor")
local Window = require("kiwi.platform.window")

local function row_text(model, row)
  local cells = {}
  for column = 0, model.columns - 1 do cells[#cells + 1] = model:get(column, row).glyph end
  return table.concat(cells)
end

-- Report Find status from whichever bar presents it: the Kiwi-drawn bar on
-- hosts without native controls, or the native AppKit field on Cocoa.
return function()
  local render, update_bar, hide_bar = Compositor.render, Window.update_output_bar, Window.hide_output_bar
  local status, native = "", false
  Compositor.render = function(self, entries, ...)
    local ok, reason = render(self, entries, ...)
    if ok and not native then
      status = ""
      for _, entry in ipairs(entries) do
        local model = entry.model
        if model.rows == 2 and row_text(model, 0):sub(1, 5) == " Find" then status = row_text(model, 1) end
      end
    end
    return ok, reason
  end
  if update_bar then
    Window.update_output_bar = function(self, command, query, bar_status, ...)
      -- Scrollback Find uses an empty command; Command Output passes its heading.
      -- Native Find spells counts "Match 1 of 3"; the drawn bar shows "1/3".
      if command == "" then
        native, status = true, (tostring(bar_status or ""):gsub("^Match (%d+) of (%d+)", "%1/%2"))
      end
      return update_bar(self, command, query, bar_status, ...)
    end
    Window.hide_output_bar = function(self, ...)
      native, status = false, ""
      return hide_bar(self, ...)
    end
  end
  return function() return status end, function()
    Compositor.render, Window.update_output_bar, Window.hide_output_bar = render, update_bar, hide_bar
  end
end
