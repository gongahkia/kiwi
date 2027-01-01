-- What the command palette offers besides the actions in kiwi.app.actions: recent commands, open tabs,
-- saved projects and the pages of Settings. native/palette.swift searches and draws it.
local Settings = require("kiwi.app.settings")
local ShellIntegration = require("kiwi.terminal.shell_integration")
local WindowTitle = require("kiwi.app.window_title")

local Palette = { maximum_commands = 5000, maximum_projects = 50 }

local icons = { -- the first word found in the action's name
  { "quick%-terminal", "rectangle.topthird.inset.filled" }, { "notch", "macbook" }, { "menu%-bar", "menubar.rectangle" }, { "inbox", "tray.full" }, { "overview", "square.grid.2x2" },
  { "stats", "chart.bar.xaxis" }, { "settings", "gearshape" }, { "configuration", "doc.text" }, { "config", "arrow.clockwise" }, { "template", "doc.badge.plus" }, { "project", "folder" }, { "agent", "sparkles" }, { "waiting", "bell" },
  { "profile", "person.crop.rectangle" }, { "reconnect", "link" }, { "url", "link" }, { "search", "magnifyingglass" }, { "font", "textformat.size" }, { "fold", "chevron.right.circle" },
  { "rewind", "clock.arrow.circlepath" }, { "undo", "arrow.uturn.backward" }, { "zoom", "arrow.up.left.and.arrow.down.right" }, { "split", "rectangle.split.2x1" }, { "resize", "arrow.left.and.right" },
  { "pane", "rectangle.split.2x1" }, { "window", "macwindow" }, { "tab", "macwindow" }, { "copy", "doc.on.doc" }, { "paste", "doc.on.clipboard" }, { "select", "selection.pin.in.out" }, { "scroll", "arrow.up.and.down" },
  { "prompt", "chevron.right" }, { "compose", "square.and.pencil" }, { "secure", "lock" }, { "pin", "pin" }, { "output", "text.alignleft" }, { "table", "tablecells" }, { "block", "text.alignleft" }, { "command", "terminal" },
}
function Palette.icon(action)
  for _, pair in ipairs(icons) do if action:find(pair[1]) then return pair[2] end end
  return action:find("^lua:") and "curlybraces" or "command"
end

-- `entries`: Actions.palette_entries. `view`: manager, id (the window's controller), configuration, directory (the
-- pane's folder), type (puts text at the prompt; nil when there is no prompt), record (whether --record runs).
-- Returns the list, and a function that carries out a choice: true when it did, nil when the choice is an action.
function Palette.items(entries, view)
  local manager, configuration, show = view.manager, view.configuration, view.configuration.palette_show
  local list, run, home = {}, {}, os.getenv("HOME")
  local function add(kind, item, perform)
    item.kind, item.action = kind, "palette:" .. #list + 1
    list[#list + 1], run[item.action] = item, perform
  end

  local recent = configuration.palette_recent_commands
  if recent > 0 and view.type and manager.command_log then
    for index, entry in ipairs(manager.command_log:recent(Palette.maximum_commands)) do
      local near = entry.directory ~= "" and entry.directory == view.directory
      add("command", { title = entry.command, description = entry.directory ~= "" and WindowTitle.fallback(entry.directory, home) or "", icon = entry.status and entry.status ~= 0 and "exclamationmark.circle" or "terminal",
        weight = math.max(0, 16 - math.floor(index / 8)) + math.min(entry.count, 8) + (near and 12 or 0), hidden = index > recent }, function() return view.type(entry.command) end)
    end
  end
  if show.tabs and manager.pane_overview then
    local _, panes = manager:pane_overview():collect()
    for _, pane in ipairs(panes) do
      local active = pane.controller.id == view.id and pane.view.workspace:active_pane()
      if not active or active.id ~= pane.pane_id then
        local card = pane.card
        add("tab", { title = card.title, description = card.place ~= card.title and card.place or "", icon = "macwindow", weight = 8 }, function()
          local adapter = pane.controller.adapter
          if not adapter then return nil, "the tab has closed" end
          local focused, reason = adapter.focus_pane(pane.pane_id)
          if focused then adapter.bring_forward() end
          return focused, reason
        end)
      end
    end
  end
  local uses = manager.palette_uses or {}
  for _, entry in ipairs(entries) do
    entry.kind, entry.icon, entry.weight = "action", Palette.icon(entry.action), uses[entry.action] and 24 or 10
    list[#list + 1] = entry
  end
  if show.projects and manager.projects and not view.record then
    local projects = manager:projects()
    local spaces = projects.store:list()
    for index = 1, math.min(#spaces, Palette.maximum_projects) do
      local folder = spaces[index].folder
      add("project", { title = folder:match("[^/]+$") or folder, description = WindowTitle.fallback(folder, home), icon = "folder", weight = 6 }, function()
        projects.queue[#projects.queue + 1] = { kind = "open", folder = folder, id = view.id }
        return true
      end)
    end
  end
  if show.settings and manager.settings_window then
    for _, page in ipairs(Settings.pages) do
      local titles = {}
      for _, group in ipairs(page.groups) do for _, item in ipairs(group.items) do titles[#titles + 1] = item.title end end
      add("setting", { title = page.title:find("Settings") and page.title or page.title .. " Settings", description = table.concat(titles, ", "), icon = page.icon }, function() return manager:show_settings(page.id) end)
    end
  end
  return list, function(action)
    local perform = run[action]
    if not perform then
      manager.palette_uses = uses
      uses[action] = true
      return nil
    end
    local done, reason = perform()
    if not done then io.stderr:write("Kiwi command palette: ", tostring(reason), "\n") end
    return true
  end
end

-- The folder of a pane on this Mac, as the command log writes it.
function Palette.directory(state, hostname)
  local current = state.shell.current_directory
  return current and (ShellIntegration.local_path(current, hostname) or current.host .. ":" .. current.path)
end

return Palette
