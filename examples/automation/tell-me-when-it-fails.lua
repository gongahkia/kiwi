-- Shows a notification when a command fails in any pane, with the last line it printed.
--   kiwi ctl NAME lua tell-me-when-it-fails.lua [HOW_MANY]     (without a number it goes on until Kiwi quits)
local kiwi, count = ...
count = tonumber(count)

kiwi:on("command-finished", function(event)
  if not event.exit_status or event.exit_status == 0 or event.exit_status == 130 then return end -- 130 is Control-C
  local found = kiwi:command_output({ pane_id = event.pane_id })
  local last = "no output"
  for line in (found and found.output or ""):gmatch("[^\n]*%S[^\n]*") do last = line end
  kiwi:notify({ pane_id = event.pane_id, title = "Exit " .. event.exit_status, text = (last:gsub("%c", " "):sub(1, 400)) })
  count = count and count - 1
  if count == 0 then return false end
end)
assert(kiwi:run())
