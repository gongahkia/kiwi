local Window = require("kiwi.platform.window")

local window
local ok, message = xpcall(function()
  window = Window.new(320, 200, "Kiwi clipboard qualification", { release_mode = true, visible = false })
  local copied, status = window:cocoa_private_clipboard_round_trip("kiwi-compatibility-clipboard-✓")
  assert(copied, "Cocoa private pasteboard round trip failed: " .. tostring(status))
end, debug.traceback)
if window then window:destroy() end
assert(ok, message)
io.stdout:write("Kiwi clipboard qualification passed: private Cocoa pasteboard round trip.\n")
