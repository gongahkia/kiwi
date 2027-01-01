-- Workspace and terminal events for the control socket and Lua hooks.
-- Structural events (windows, tabs, panes, focus) come from comparing
-- workspace snapshots at loop boundaries; terminal events (title, bell, ...)
-- are published by the host controller as the terminal reports them.
local Schema = require("kiwi.app.control_schema")

local Events = {}

Events.kinds = {}
for _, event in ipairs(Schema.events) do Events.kinds[event.name] = true end

function Events.capture(controllers, pane_id)
  local state = { ids = {}, windows = {}, panes = {} }
  for _, controller in ipairs(controllers) do
    local adapter = controller.adapter and controller.adapter.control
    if adapter then
      local workspace = adapter.workspace()
      local window = { ids = {}, active = workspace.active_tab_id, panes = {}, zoomed = {} }
      if controller.adapter.native_tab then
        local group, _, _, selected = controller.adapter.native_tab()
        if group and not selected then window.active = nil end
      end
      for _, tab in ipairs(workspace.tabs) do
        window.ids[#window.ids + 1] = tab.id
        window.panes[tab.id] = pane_id(workspace.panes[tab.active_pane_id].session)
        window.zoomed[tab.id] = tab.zoomed == true
      end
      local all = {}
      for _, pane in pairs(workspace.panes) do
        local id = pane_id(pane.session)
        all[#all + 1] = id
        state.panes[id] = { window_id = controller.id, tab_id = pane.tab_id, title = pane.session.control_title }
      end
      table.sort(all)
      window.all = all
      local active_tab = workspace.active_tab_id and workspace:tab(workspace.active_tab_id)
      window.focused = active_tab and window.panes[active_tab.id] or nil
      state.ids[#state.ids + 1] = controller.id
      state.windows[controller.id] = window
    end
  end
  return state
end

function Events.publish_changes(previous, current, publish)
  local old_windows = previous and previous.windows or {}
  local old_panes = previous and previous.panes or {}
  for _, id in ipairs(previous and previous.ids or {}) do
    local old, window = old_windows[id], current.windows[id]
    for _, tab_id in ipairs(old.ids) do
      if not window or not window.panes[tab_id] then
        publish("tab-closed", id, tab_id, old.panes[tab_id])
      end
    end
    if not window then publish("window-closed", id) end
  end
  for _, id in ipairs(current.ids) do
    local old, window = old_windows[id], current.windows[id]
    if not old then publish("window-opened", id) end
    for _, tab_id in ipairs(window.ids) do
      if not old or not old.panes[tab_id] then publish("tab-opened", id, tab_id, window.panes[tab_id])
      elseif old.zoomed[tab_id] ~= window.zoomed[tab_id] then publish("pane-zoomed", id, tab_id, window.panes[tab_id], { zoomed = window.zoomed[tab_id] }) end
    end
    for _, pane in ipairs(window.all) do
      local now, before = current.panes[pane], old_panes[pane]
      if not before then
        publish("pane-opened", id, now.tab_id, pane)
      elseif before.window_id ~= id or before.tab_id ~= now.tab_id then
        publish("pane-moved", id, now.tab_id, pane, { from_window_id = before.window_id, from_tab_id = before.tab_id })
      end
      if before and before.title ~= now.title then publish("pane-renamed", id, now.tab_id, pane) end
    end
    if window.active and (not old or old.active ~= window.active) then
      publish("tab-activated", id, window.active, window.panes[window.active])
    end
    if window.focused and (not old or old.focused ~= window.focused) then
      publish("pane-focused", id, window.active, window.focused)
    end
  end
end

return Events
