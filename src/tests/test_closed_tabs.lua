local Assert = require("tests.assert")
local ClosedPanes = require("kiwi.app.closed_panes")
local Manager = require("kiwi.app.window_manager")
local Workspace = require("kiwi.session.workspace")

local function session(name, log)
  return { name = name, pty = { name = name }, terminal = { close = function() log[#log + 1] = name end } }
end

-- Windows in one tab group, in order. `close` does what a window's teardown does.
local function fixture(names)
  local ended, clock, tabs = {}, { now = 0 }, {}
  local manager = Manager.new(function() end, {})
  manager.stop_child = function() end
  local group = {}
  function group.add(name, position)
    local controller = assert(manager:_start({}))
    local workspace = Workspace.new()
    assert(workspace:new_tab(session(name, ended)))
    local tab = { controller = controller, workspace = workspace, id = controller.id }
    table.insert(tabs, position or #tabs + 1, tab)
    controller.window = { should_close = function() return tab.closing == true end }
    assert(manager:register_controller(controller.id, { snapshot = function() end, native_tab = function()
      if #tabs < 2 then return nil end
      for index, candidate in ipairs(tabs) do if candidate == tab then return "group", index, #tabs, false end end
    end }))
    return tab
  end
  function group.close(tab)
    tab.closing = true
    local place = manager.closed_tabs:place(tab.id)
    local entry = place and ClosedPanes.new({
      workspace = function() return tab.workspace end, seconds = function() return 10 end, now = function() return clock.now end,
      busy = function(pane) return pane.session.busy == true end, park = function() end,
    }):take_window()
    if entry then manager.closed_tabs:keep(tab.id, place, entry) end
    for index, candidate in ipairs(tabs) do if candidate == tab then table.remove(tabs, index) break end end
    for index, controller in ipairs(manager.controllers) do
      if controller == tab.controller then table.remove(manager.controllers, index) break end
    end
    return entry
  end
  local out = {}
  for _, name in ipairs(names) do out[#out + 1] = group.add(name) end
  return manager, group, out, ended, clock
end

return {
  closed_tab_reopens_beside_its_neighbour_with_its_split_and_shells = function()
    local manager, group, tabs = fixture({ "a", "b", "c" })
    local second = session("split", {})
    assert(tabs[2].workspace:split("vertical", second, { ratio = 0.3 }))
    local shell = tabs[2].workspace.panes[1].session
    assert(group.close(tabs[2]))
    local opened, id = assert(manager:reopen_tab(tabs[1].id, "/kiwi.conf"))
    Assert.equal(opened, true)
    local options = manager:controller(id).options
    Assert.equal(options.host_tab_source_id, tabs[1].id)
    Assert.equal(options.config, "/kiwi.conf")
    local entry = options.reopened_tab
    local anchor, before = manager.closed_tabs:anchor(entry)
    Assert.equal(anchor.id, tabs[3].id)
    Assert.equal(before, true)
    local workspace = Workspace.new()
    local tab = assert(workspace:adopt_live_tab(entry.tabs[entry.active], nil, nil, 80, 24))
    Assert.equal(tab.root.ratio, 0.3)
    Assert.equal(workspace.panes[tab.root.first.pane_id].session, shell)
    Assert.equal(workspace:active_pane().session, second)
    local again, reason = manager:reopen_tab(tabs[1].id)
    Assert.equal(again, nil)
    Assert.equal(reason, "nothing-to-undo")
  end,

  closed_tabs_reopen_newest_first_and_stay_reachable_as_the_group_changes = function()
    local manager, group, tabs, ended, clock = fixture({ "a", "b" })
    assert(group.close(tabs[2]))
    local later = group.add("d")
    clock.now = 1
    assert(group.close(tabs[1])) -- the only tab "b" was closed beside
    manager.closed_tabs:expire(2)
    Assert.equal(#ended, 0)
    Assert.equal(manager.closed_tabs:take(later.id).sessions[1].name, "a")
    Assert.equal(manager.closed_tabs:take(later.id).sessions[1].name, "b")
  end,

  closed_tabs_end_their_shells_once_when_time_or_the_group_runs_out = function()
    local manager, group, tabs, ended, clock = fixture({ "a", "b", "c" })
    local entry = assert(group.close(tabs[3]))
    Assert.equal(manager.closed_tabs:expire(4), 6)
    Assert.equal(manager.closed_tabs:expire(10), math.huge)
    manager.closed_tabs:discard(entry)
    Assert.equal(table.concat(ended, ","), "c")
    -- A shell that was reopened and closed again is still ended.
    clock.now = 20
    tabs[2].workspace.panes[1].session.adopted = true
    assert(group.close(tabs[2]))
    Assert.equal(group.close(tabs[1]), nil) -- the last tab is not kept
    manager.closed_tabs:expire(21)
    Assert.equal(table.concat(ended, ","), "c,b")
  end,

  closed_tabs_do_not_keep_busy_shells_or_reopen_past_the_window_limit = function()
    local manager, group, tabs = fixture({ "a", "b", "c" })
    tabs[3].workspace.panes[1].session.busy = true
    Assert.equal(group.close(tabs[3]), nil)
    Assert.equal(tabs[3].workspace:pane_count(), 1)
    assert(group.close(tabs[2]))
    manager.maximum_windows = 1
    local opened, reason = manager:reopen_tab(tabs[1].id)
    Assert.equal(opened, nil)
    Assert.equal(reason, "window-limit")
    Assert.truthy(manager.closed_tabs:newest(tabs[1].id))
  end,

  closed_tabs_end_the_shells_of_a_window_that_failed_to_open = function()
    local manager, group, tabs, ended = fixture({ "a", "b" })
    assert(group.close(tabs[2]))
    assert(manager:reopen_tab(tabs[1].id))
    manager:_remove(#manager.controllers)
    Assert.equal(table.concat(ended, ","), "b")
  end,
}
