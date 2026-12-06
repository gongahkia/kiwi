local Layout = require("kiwi.app.pane_layout")
local Terminal = require("kiwi.session.terminal")

local Tabs = {}
Tabs.__index = Tabs

function Tabs.new(window, handler)
  return setmetatable({ window = window, handler = handler, entries = {} }, Tabs)
end

function Tabs:sync(workspace, edge)
  local width, height = self.window.width, self.window.height
  local selected = workspace.active_tab_id
  local changed = self.width ~= width or self.height ~= height or self.edge ~= edge
    or self.selected ~= selected or #self.entries ~= #workspace.tabs
  for index, tab in ipairs(workspace.tabs) do
    local session = workspace.panes[tab.active_pane_id].session
    local state = Terminal.state(session.terminal)
    local directory = state.shell.current_directory
    local title = state.title
    if title and title:match("^[^%s@]+@[^:%s]+:[~/]") then title = nil end
    title = session.control_title or title
    if not title or title == "" then
      title = directory and directory.path:match("([^/]+)/?$") or "Tab " .. index
    end
    local entry = self.entries[index]
    if not entry or entry.title ~= title or entry.id ~= tab.id then
      self.entries[index] = { title = title, id = tab.id }
      changed = true
    end
  end
  if not changed or #workspace.tabs == 0 then return end
  for index = #self.entries, #workspace.tabs + 1, -1 do self.entries[index] = nil end
  self.width, self.height, self.edge, self.selected = width, height, edge, selected
  self.window:sync_workspace_tabs(self.entries, selected, edge, Layout.tab_bar_extent(width, height, 1, edge), self.handler)
end

return Tabs
