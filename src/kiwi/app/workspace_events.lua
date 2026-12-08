local Events = {}

Events.kinds = {
  ["command-finished"] = true,
  ["pane-closed"] = true,
  ["tab-activated"] = true,
  ["tab-closed"] = true,
  ["tab-opened"] = true,
  ["window-closed"] = true,
  ["window-opened"] = true,
}

function Events.capture(controllers, pane_id)
  local state = { ids = {}, windows = {} }
  for _, controller in ipairs(controllers) do
    local adapter = controller.adapter and controller.adapter.control
    if adapter then
      local workspace = adapter.workspace()
      local window = { ids = {}, active = workspace.active_tab_id, panes = {} }
      if controller.adapter.native_tab then
        local group, _, _, selected = controller.adapter.native_tab()
        if group and not selected then window.active = nil end
      end
      for _, tab in ipairs(workspace.tabs) do
        window.ids[#window.ids + 1] = tab.id
        window.panes[tab.id] = pane_id(workspace.panes[tab.active_pane_id].session)
      end
      state.ids[#state.ids + 1] = controller.id
      state.windows[controller.id] = window
    end
  end
  return state
end

function Events.publish_changes(previous, current, publish)
  local old_windows = previous and previous.windows or {}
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
      if not old or not old.panes[tab_id] then publish("tab-opened", id, tab_id, window.panes[tab_id]) end
    end
    if window.active and (not old or old.active ~= window.active) then
      publish("tab-activated", id, window.active, window.panes[window.active])
    end
  end
end

return Events
