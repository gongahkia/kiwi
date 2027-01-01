-- For `script = ` in the configuration: Control-Shift-T, the palette or the right-click menu opens a pane
-- beside the active one and runs the project's tests there.
local command = "make test"

kiwi.action("test-beside", {
  title = "Run Tests Beside", description = "Open a pane here and run " .. command .. ".", key = "ctrl+shift+t", menu = true,
  run = function(context)
    local opened, reason = kiwi.split({ pane_id = context.pane_id, direction = "right" })
    if not opened then return kiwi.log("no room:", reason) end
    kiwi.rename({ pane_id = opened.pane_id, title = "Tests" })
    kiwi.send_text({ pane_id = opened.pane_id, text = command .. "\r", paste = false })
    kiwi.focus({ pane_id = context.pane_id })
  end,
})
