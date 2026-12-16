local Activity = require("kiwi.app.activity")
local Layout = require("kiwi.app.pane_layout")
local Terminal = require("kiwi.session.terminal")

local Tabs = {}
Tabs.__index = Tabs

function Tabs.new(window, workspace, window_id, action)
  local self = setmetatable({ window = window, window_id = window_id, entries = {}, marks = {} }, Tabs)
  self.handler = function(kind, id, target, flag, source)
    if kind == "select" then
      local anchor = self:anchor_for(workspace)
      self.anchor = flag and anchor or id
      self.marks = {}
      if flag then
        local in_range = false
        for _, tab in ipairs(workspace.tabs) do
          if tab.id == anchor or tab.id == id then
            self.marks[tab.id] = true
            if tab.id == anchor and tab.id == id then break end
            in_range = not in_range
            if not in_range then break end
          elseif in_range then
            self.marks[tab.id] = true
          end
        end
      end
      self.active = id
    elseif kind == "reorder" then
      if workspace:move_tabs(self.marks[id] and self.marks or { [id] = true }, target, flag) then action("reordered") end
      return true
    end
    return action(kind, id, target, flag, source)
  end
  return self
end

function Tabs:anchor_for(workspace)
  if self.active == workspace.active_tab_id and workspace:tab(self.anchor) then return self.anchor end
  return workspace.active_tab_id
end

-- `indicators` prefixes each title with what its panes' programs report.
function Tabs:sync(workspace, indicators)
  local width, height = self.window.width, self.window.height
  local selected = workspace.active_tab_id
  if self.active ~= selected then
    self.marks, self.anchor, self.active = {}, selected, selected
  else
    for id in pairs(self.marks) do
      if not workspace:tab(id) then self.marks[id] = nil end
    end
  end
  local changed = self.width ~= width or self.height ~= height
    or self.selected ~= selected or #self.entries ~= #workspace.tabs
  for index, tab in ipairs(workspace.tabs) do
    local session = workspace.panes[tab.active_pane_id].session
    local state = Terminal.state(session.terminal)
    local directory = state.shell.current_directory
    local title = state.title
    if title and title:match("^[^%s@]+@[^:%s]+:[~/]") then title = nil end
    title = session.control_title or (session.profile and session.profile.label) or title
    if not title or title == "" then
      title = directory and directory.path:match("([^/]+)/?$") or "Tab " .. index
    end
    if indicators then
      local states = {}
      for _, pane in pairs(workspace.panes) do
        if pane.tab_id == tab.id then states[#states + 1] = Terminal.state(pane.session.terminal) end
      end
      title = Activity.badge(states) .. title
    end
    local entry = self.entries[index]
    local marked = self.marks[tab.id] == true
    if not entry or entry.title ~= title or entry.id ~= tab.id or entry.marked ~= marked then
      self.entries[index] = { title = title, id = tab.id, marked = marked }
      changed = true
    end
  end
  if not changed or #workspace.tabs == 0 then return end
  for index = #self.entries, #workspace.tabs + 1, -1 do self.entries[index] = nil end
  self.width, self.height, self.selected = width, height, selected
  self.window:sync_workspace_tabs(self.entries, selected, Layout.tab_bar_extent(height, 1), self.window_id, self.handler)
end

return Tabs
