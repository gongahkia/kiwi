local Assert = require("tests.assert")
local Tuning = require("kiwi.tuning")
local ClosedPanes = require("kiwi.app.closed_panes")
local Workspace = require("kiwi.session.workspace")

local function fixture(options)
  options = options or {}
  local workspace = Workspace.new()
  local log = { destroyed = {}, parked = {}, restored = {}, focused = {} }
  local clock = { now = 0 }
  local closes = ClosedPanes.new({
    workspace = function() return workspace end,
    seconds = function() return options.seconds or 10 end,
    now = function() return clock.now end,
    size = function() return 80, 24 end,
    busy = function(pane) return pane.session.busy == true end,
    park = function(session) log.parked[#log.parked + 1] = session.name end,
    destroy = function(session) log.destroyed[#log.destroyed + 1] = session.name end,
    restore = function(session) log.restored[#log.restored + 1] = session.name end,
    restored = function(pane_id) log.focused[#log.focused + 1] = pane_id end,
  })
  return workspace, closes, log, clock
end

local function session(name) return { name = name } end

local function shape(workspace)
  local function walk(node)
    if node.kind == "leaf" then return workspace.panes[node.pane_id].session.name end
    return "(" .. node.direction:sub(1, 1) .. " " .. walk(node.first) .. " " .. walk(node.second) .. ")"
  end
  local parts = {}
  for _, tab in ipairs(workspace.tabs) do parts[#parts + 1] = walk(tab.root) end
  return table.concat(parts, " | ")
end

return {
  closed_pane_returns_beside_its_neighbour = function()
    local workspace, closes, log = fixture()
    workspace:new_tab(session("a"))
    local b = workspace:split("vertical", session("b"))
    workspace:split("horizontal", session("c"), { target_pane_id = b.id, ratio = 0.3 })
    Assert.equal(shape(workspace), "(v a (h b c))")
    local c
    for _, pane in pairs(workspace.panes) do if pane.session.name == "c" then c = pane end end
    Assert.equal(closes:close_pane(c), true)
    Assert.equal(shape(workspace), "(v a b)")
    Assert.equal(log.parked[1], "c")
    Assert.equal(#log.destroyed, 0)
    local pane_id = assert(closes:undo())
    Assert.equal(shape(workspace), "(v a (h b c))")
    Assert.equal(workspace.panes[pane_id].session.name, "c")
    Assert.equal(log.restored[1], "c")
    Assert.equal(log.focused[1], pane_id)
    local tab = workspace:active_tab()
    Assert.equal(tab.root.second.ratio, 0.3)
    Assert.equal(closes:count(), 0)
    local _, reason = closes:undo()
    Assert.equal(reason, "nothing-to-undo")
  end,

  first_child_returns_first = function()
    local workspace, closes = fixture()
    local a = workspace:new_tab(session("a"))
    workspace:split("vertical", session("b"))
    assert(closes:close_pane(workspace.panes[a.id]))
    Assert.equal(shape(workspace), "b")
    assert(closes:undo())
    Assert.equal(shape(workspace), "(v a b)")
  end,

  pane_whose_neighbour_left_returns_in_a_new_tab = function()
    local workspace, closes = fixture()
    workspace:new_tab(session("a"))
    local b = workspace:split("vertical", session("b"))
    local c = workspace:split("vertical", session("c"), { target_pane_id = b.id })
    assert(closes:close_pane(workspace.panes[c.id]))
    assert(workspace:close_pane(b.id))
    assert(closes:undo())
    Assert.equal(shape(workspace), "a | c")
  end,

  closed_tab_returns_with_its_layout_in_place = function()
    local workspace, closes, log = fixture()
    workspace:new_tab(session("one"))
    local two = workspace:new_tab(session("two-a"))
    workspace:split("horizontal", session("two-b"))
    workspace:new_tab(session("three"))
    Assert.equal(closes:close_tab(two.tab_id), true)
    Assert.equal(shape(workspace), "one | three")
    Assert.equal(#log.parked, 2)
    assert(closes:undo())
    Assert.equal(shape(workspace), "one | (h two-a two-b) | three")
    Assert.equal(#log.restored, 2)
  end,

  last_pane_of_a_tab_closes_and_restores_the_tab = function()
    local workspace, closes = fixture()
    workspace:new_tab(session("one"))
    local two = workspace:new_tab(session("two"))
    assert(closes:close_pane(workspace.panes[two.id]))
    Assert.equal(shape(workspace), "one")
    assert(closes:undo())
    Assert.equal(shape(workspace), "one | two")
  end,

  busy_last_disabled_or_only_tab_is_not_kept = function()
    local workspace, closes = fixture()
    local only = workspace:new_tab(session("only"))
    Assert.equal(closes:close_tab(only.tab_id), false)
    local busy = workspace:split("vertical", { name = "busy", busy = true })
    Assert.equal(closes:close_pane(workspace.panes[busy.id]), false)
    Assert.equal(shape(workspace), "(v only busy)")
    local disabled_workspace, disabled = fixture({ seconds = 0 })
    disabled_workspace:new_tab(session("a"))
    local b = disabled_workspace:split("vertical", session("b"))
    Assert.equal(disabled:close_pane(disabled_workspace.panes[b.id]), false)
  end,

  kept_closes_expire_are_capped_and_undo_newest_first = function()
    local workspace, closes, log, clock = fixture()
    workspace:new_tab(session("base"))
    for index = 1, Tuning.undo_close_count + 2 do
      local pane = workspace:split("vertical", session("p" .. index))
      clock.now = index
      assert(closes:close_pane(workspace.panes[pane.id]))
    end
    Assert.equal(closes:count(), Tuning.undo_close_count)
    Assert.equal(table.concat(log.destroyed, ","), "p1,p2")
    local pane_id = assert(closes:undo())
    Assert.equal(workspace.panes[pane_id].session.name, "p" .. (Tuning.undo_close_count + 2))
    assert(workspace:close_pane(pane_id))
    clock.now = 13.5
    closes:expire()
    Assert.equal(table.concat(log.destroyed, ","), "p1,p2,p3")
    closes:discard_all()
    Assert.equal(closes:count(), 0)
    Assert.equal(#log.destroyed, Tuning.undo_close_count + 1)
  end,
}
