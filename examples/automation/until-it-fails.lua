-- Runs a command again and again in a pane until it fails, to catch a test that fails only sometimes. Then it puts
-- the end of the output in your notes and notifies you. Stop it with Control-C here.
--   kiwi ctl NAME lua until-it-fails.lua PANE COMMAND [HOW_OFTEN]
local kiwi, pane, command, most = ...
pane, most = assert(tonumber(pane), "give a pane and a command"), tonumber(most) or 100

local window
for _, item in ipairs(assert(kiwi:list()).windows) do
  for _, tab in ipairs(item.tabs) do for _, found in ipairs(tab.panes) do if found.id == pane then window = item.id end end end
end
for run = 1, most do
  local ran = assert(kiwi:run_command({ pane_id = pane, command = command, timeout = 60, maximum = 4000 }))
  while not ran.finished do -- it takes longer than one request may
    local ended, reason = kiwi:wait({ pane_id = pane, ["for"] = "command", after = ran.cursor, timeout = 60 })
    if ended then ran = { finished = true, exit_status = ended.exit_status, output = assert(kiwi:command_output({ pane_id = pane, maximum = 4000 })).output }
    else assert(reason:find("nothing happened", 1, true), reason) end
  end
  if ran.exit_status and ran.exit_status ~= 0 then
    kiwi:notes_add({ window_id = window, text = ("%s failed on run %d with exit %d:\n%s"):format(command, run, ran.exit_status, ran.output) })
    kiwi:notify({ pane_id = pane, title = "Failed on run " .. run, text = command:sub(1, 200) })
    return
  end
end
print("It passed " .. most .. " times.")
