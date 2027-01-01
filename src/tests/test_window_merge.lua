local Assert = require("tests.assert")
local Merge = require("kiwi.app.window_merge")

-- Two windows of 800 by 600 points on a Retina screen; the target has a pane on each side.
local function setup(options)
  options = options or {}
  local moved, dirty, fits = {}, 0, options.fits ~= false
  local function window(panes, tabs)
    local set = {}
    for _, id in ipairs(panes) do set[id] = {} end
    return { workspace = function() return { panes = set, tab_count = function() return tabs or 1 end, pane_count = function() return #panes end } end,
      accept_transfer = function() end, can_accept_split = function() return fits end }
  end
  local source, target = window(options.source or { 9 }, options.source_tabs), window({ 1, 2 })
  target.overview = { view = function()
    return { font = { content_scale = 2 }, layouts = { { bounds = { x = 0, y = 0, width = 800, height = 1200 } }, { bounds = { x = 800, y = 0, width = 800, height = 1200 } } } }
  end }
  if options.quick then source.accept_transfer = nil end
  local controllers = { [3] = { id = 3, adapter = source }, [4] = { id = 4, adapter = target } }
  local merge = Merge.new({ controller = function(_, id) return controllers[id] end, mark_layout_dirty = function() dirty = dirty + 1 end,
    move_active_to_window = function(_, from, to, placement)
      if options.refuse then return nil, "window-closing" end
      moved[#moved + 1] = { from, to, placement }
      return true
    end })
  return merge, moved, function() return dirty end
end

return {
  a_drop_near_a_side_splits_that_pane_and_elsewhere_adds_a_tab = function()
    local merge = setup()
    local function at(x, y) return (merge:offer(3, 4, x, y, true, true)) end
    Assert.equal(at(20, 300), "left"); Assert.equal(at(380, 300), "right"); Assert.equal(at(420, 300), "left"); Assert.equal(at(790, 300), "right")
    Assert.equal(at(200, 20), "up"); Assert.equal(at(600, 590), "down")
    Assert.equal(at(200, 300), "tab"); Assert.equal(at(200, -10), "tab") -- the middle of a pane, the title bar
    local name, place, placement = merge:offer(3, 4, 790, 300, true, true)
    Assert.equal(name .. " " .. table.concat({ place.x, place.y, place.width, place.height }, " "), "right 600 0 200 600")
    Assert.equal(placement.source_pane_id, 9); Assert.equal(placement.target_pane_id, 2)
    Assert.equal(placement.direction, "vertical"); Assert.equal(placement.before, false)
    _, place, placement = merge:offer(3, 4, 200, 20, true, true)
    Assert.equal(table.concat({ place.x, place.y, place.width, place.height }, " "), "0 0 400 300")
    Assert.equal(placement.direction, "horizontal"); Assert.equal(placement.before, true)
  end,
  only_a_window_with_one_pane_can_become_a_split = function()
    Assert.equal((setup({ source = { 8, 9 } }):offer(3, 4, 20, 300, true, true)), "tab")
    Assert.equal((setup({ source_tabs = 2 }):offer(3, 4, 20, 300, true, true)), "tab")
    Assert.equal((setup():offer(3, 4, 20, 300, false, true)), "tab") -- it has other tabs
    Assert.equal((setup({ fits = false }):offer(3, 4, 20, 300, true, true)), "tab")
    Assert.equal(setup({ fits = false }):offer(3, 4, 20, 300, true, false), nil) -- tabs are off
    Assert.equal(setup({ quick = true }):offer(3, 4, 20, 300, true, true), nil)
    Assert.equal(setup():offer(3, 3, 20, 300, true, true), nil); Assert.equal(setup():offer(3, 7, 20, 300, true, true), nil)
  end,
  a_drop_moves_the_program_once_and_only_where_it_was_shown = function()
    local merge, moved, dirty = setup()
    local rect = { [0] = 0, 0, 0, 0 }
    Assert.equal(merge:handle("offer", 3, 4, 790, 300, 3, rect), Merge.landings.right)
    Assert.equal(rect[0], 600); Assert.equal(rect[3], 600); Assert.equal(#moved, 0)
    rect[0] = Merge.landings.right
    Assert.equal(merge:handle("drop", 3, 4, 790, 300, 3, rect), 1)
    Assert.equal(#moved, 1); Assert.equal(moved[1][1], 3); Assert.equal(moved[1][2], 4); Assert.equal(moved[1][3].target_pane_id, 2)
    rect[0] = Merge.landings.left
    Assert.equal(merge:handle("drop", 3, 4, 790, 300, 3, rect), 0); Assert.equal(#moved, 1)
    Assert.equal(merge:handle("joined", 3, 4, 0, 0, 0, rect), 1); Assert.equal(dirty(), 1)
    local refusing = setup({ refuse = true })
    rect[0] = Merge.landings.right
    Assert.equal(refusing:handle("drop", 3, 4, 790, 300, 3, rect), 0) -- the manager has put the program back
  end,
}
