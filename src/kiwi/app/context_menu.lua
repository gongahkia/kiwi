-- The macOS terminal context menu: which clicks open it and what it offers.
local ContextMenu = {}

local right_button, left_button = 1, 0
ContextMenu.script_base = 100000

function ContextMenu.chosen(items, identifier, actions)
  local item = identifier > ContextMenu.script_base and items[identifier - ContextMenu.script_base]
  return item and item.action or actions[identifier]
end

-- A secondary click, or Control-click as on every Mac, opens the menu unless a
-- program in the terminal is tracking the mouse and should receive the click.
function ContextMenu.requested(event, mouse_tracking, glfw)
  if event.kind ~= "button" or event.action ~= "press" then return false end
  if mouse_tracking ~= nil and mouse_tracking ~= "none" then return false end
  local modifiers = event.modifiers or 0
  if event.button == right_button then return true end
  return event.button == left_button and bit.band(modifiers, glfw.mod_control) ~= 0
    and bit.band(modifiers, bit.bor(glfw.mod_shift, glfw.mod_super)) == 0
end

-- The items, in Terminal's order. Copy is available only with a selection, and the last group over a finished command.
function ContextMenu.items(has_selection, command, link)
  local items = {
    { action = "copy", title = "Copy", enabled = has_selection == true },
    { action = "paste", title = "Paste", enabled = true },
    { action = "select-all", title = "Select All", enabled = true },
    "separator",
    { action = "split-right", title = "Split Right", enabled = true },
    { action = "split-down", title = "Split Down", enabled = true },
    "separator",
    { action = "search", title = "Find…", enabled = true },
    { action = "clear-scrollback", title = "Clear Scrollback", enabled = true },
  }
  if link then
    table.insert(items, 1, { action = "preview-link", title = "Open in Preview", enabled = true })
    table.insert(items, 2, "separator")
  end
  if command then
    items[#items + 1] = "separator"
    items[#items + 1] = { action = "toggle-fold", title = command.fold == "closed" and "Open Output" or "Fold Output", enabled = true }
    items[#items + 1] = { action = "pin-command", title = "Pin Command", enabled = command.command_text ~= nil }
    items[#items + 1] = { action = "watch-command", title = "Watch Command", enabled = command.command_text ~= nil }
  end
  if has_selection or command then
    items[#items + 1] = "separator"
    items[#items + 1] = { action = "compare-from", title = "Compare From Here", enabled = true }
    items[#items + 1] = { action = "compare-with", title = "Compare With This", enabled = true }
    items[#items + 1] = { action = "compare-clipboard", title = "Compare With Clipboard", enabled = true }
    items[#items + 1] = { action = "add-to-notes", title = "Add to Notes", enabled = true }
  end
  return items
end

-- Encode items for the native menu as "id<TAB>enabled<TAB>title" lines, with "-"
-- for a separator. Actions without a menu identifier are left out.
function ContextMenu.spec(items, identifiers)
  local lines = {}
  for place, item in ipairs(items) do
    if item == "separator" then
      if #lines > 0 and lines[#lines] ~= "-" then lines[#lines + 1] = "-" end
    else
      local identifier = identifiers[item.action]
      if not identifier and item.action:find("^lua:") then identifier = ContextMenu.script_base + place end -- by its place; ContextMenu.chosen reads it back
      if identifier then
        assert(not item.title:find("[\t\n]"), "context menu titles cannot contain tabs or newlines")
        lines[#lines + 1] = identifier .. "\t" .. (item.enabled and "1" or "0") .. "\t" .. item.title
      end
    end
  end
  if lines[#lines] == "-" then lines[#lines] = nil end
  return table.concat(lines, "\n")
end

return ContextMenu
