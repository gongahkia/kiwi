-- For `script = ` in the configuration: a Work menu in the menu bar. Change the commands to your own.
local commands = { { "Test", "make test", "cmd+shift+y" }, { "Build", "make" }, { "What Changed", "git status --short && git diff --stat" } }
local focus = false

local function show()
  local items = {}
  for index, command in ipairs(commands) do
    items[index] = { title = command[1], key = command[3], run = function(at) kiwi.send_text({ pane_id = at.pane_id, text = command[2], enter = true }) end }
  end
  items[#items + 1] = "separator"
  items[#items + 1] = { title = "Focus Time", checked = focus, run = function() -- a mark in the title until you turn it off
    focus = not focus
    kiwi.status(focus and "◉ focus" or nil, { name = "focus" })
    show()
  end }
  kiwi.menu("Work", items)
end
show()
