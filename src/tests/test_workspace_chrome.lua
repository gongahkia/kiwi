local Assert = require("tests.assert")
local Chrome = require("kiwi.app.workspace_chrome")
local PaneLayout = require("kiwi.app.pane_layout")
local Terminal = require("kiwi.session.terminal")

return {
  workspace_chrome_projects_retina_controls_and_releases_them_when_hidden = function()
    local terminal = Terminal.new({ columns = 20, rows = 10 })
    local state = Terminal.state(terminal)
    state:scroll_up(2)
    state.hints.active = true
    state.hints.selected = 3
    state.hints.labels = function() return { { index = 3, first = 21, code = "a", selected = true } } end
    local pane = { id = 7, session = { terminal = terminal } }
    local workspace = { panes = { [7] = pane }, active_pane = function() return pane end }
    local font = { cell_width = 18, cell_height = 34, content_scale = 2 }
    local viewport = { x = 20, y = 12, width = 360, height = 340 }
    local split = { vertical = true, at = 20, from = 0, to = 10 }
    local spec = {
      workspace = workspace, state = state, layouts = { [7] = { viewport = viewport, rows = 10 } },
      font = font, dividers = { split }, inset = viewport.x, inset_y = viewport.y, visible = true, scrollbar = "always",
    }
    local frames = {}
    local callback = function() end
    local chrome = Chrome.new({ sync_workspace_chrome = function(_, items, handler)
      Assert.equal(handler, callback)
      frames[#frames + 1] = items
    end })
    chrome:sync(spec, callback)
    local scrollbar, divider, hint = unpack(frames[1])
    Assert.equal(scrollbar.kind, Chrome.scrollbar)
    Assert.equal(scrollbar.id, 7)
    Assert.equal(scrollbar.width, 14)
    Assert.equal(scrollbar.height, 170)
    Assert.equal(scrollbar.value, 2)
    Assert.equal(scrollbar.upper, 12)
    Assert.equal(hint.x, 19)
    Assert.equal(hint.y, 23)
    Assert.equal(hint.label, "a")
    Assert.equal(hint.value, 1)
    local scale = font.content_scale
    local x, y = (divider.x + divider.width / 2) * scale, (divider.y + divider.height / 2) * scale
    Assert.equal(PaneLayout.divider_at(spec.dividers, x, y, font, spec.inset, spec.inset_y), split)

    chrome:sync(spec, callback)
    Assert.equal(#frames, 1)
    -- A bar that stays visible sits in the gutter: at the window edge, or
    -- before the divider of a pane with a neighbour to its right.
    spec.gutter, spec.width = 28, 440
    chrome:sync(spec, callback)
    Assert.equal(frames[2][1].x, 206)
    spec.layouts = { [7] = { viewport = viewport, rows = 10, scrollbar_right = 400 } }
    chrome:sync(spec, callback)
    Assert.equal(frames[3][1].x, 186)
    spec.gutter = 0
    chrome:sync(spec, callback)
    Assert.equal(frames[4][1].x, 176)
    frames = { frames[1] }
    font.content_scale = 1
    chrome:sync(spec, callback)
    Assert.equal(frames[2][1].height, 340)
    spec.visible = false
    chrome:sync(spec, callback)
    Assert.equal(#frames[3], 0)
    chrome:sync(spec, callback)
    Assert.equal(#frames, 3)
  end,

  command_map_sits_beside_the_text_and_syncs_only_when_it_changes = function()
    local terminal = Terminal.new({ columns = 20, rows = 10 })
    local state = Terminal.state(terminal)
    local pane = { id = 7, session = { terminal = terminal } }
    local font = { cell_width = 18, cell_height = 34, content_scale = 2 }
    local spec = {
      workspace = { panes = { [7] = pane }, active_pane = function() return pane end }, state = state, dividers = {},
      layouts = { [7] = { viewport = { x = 20, y = 12, width = 360, height = 340 }, rows = 10 } }, font = font,
      inset = 20, inset_y = 12, visible = true, scrollbar = "always", command_map = true, gutter = 44, width = 440, now = 1,
    }
    local frames = {}
    local chrome = Chrome.new({ sync_workspace_chrome = function(_, items) frames[#frames + 1] = items end })
    local function sync() chrome:sync(spec, function() end); return #frames end
    sync()
    Assert.equal(#frames[1], 0)
    terminal:write("\27]133;A\7$ make\r\n\27]133;B\7\27]133;C\7oops\r\n\27]133;D;2\7")
    require("kiwi.terminal.command_status").observe(state, require("kiwi.terminal.command_status").new_history())
    Assert.equal(sync(), 2); Assert.equal(sync(), 2)
    local map = frames[2][1]
    Assert.equal(map.kind, Chrome.map); Assert.equal(map.x, 190); Assert.equal(map.width, PaneLayout.map_width); Assert.equal(map.height, 170)
    Assert.equal(map.marks[1].kind, "failed"); Assert.equal(map.marks[1].label, "$ make\nExit 2")
    -- New output moves the marks at most ten times a second, and asks to be woken for the rest.
    terminal:write(string.rep("\r\n", 20))
    spec.scrollbar = "never"; sync()
    Assert.equal(frames[#frames][1].marks, map.marks); Assert.equal(chrome.map_due, 1 + Chrome.map_seconds)
    spec.now = 2; sync()
    Assert.truthy(frames[#frames][1].marks ~= map.marks); Assert.equal(chrome.map_due, nil)
    -- A bar that stays visible keeps the window's edge, right of the map.
    spec.scrollbar = "always"; sync()
    local shown = frames[#frames]
    Assert.equal(shown[1].kind, Chrome.map); Assert.equal(shown[2].kind, Chrome.scrollbar)
    Assert.truthy(shown[1].x + shown[1].width <= shown[2].x)
    terminal:write("\27[?1049h"); sync()
    Assert.equal(#frames[#frames], 0)
    terminal:write("\27[?1049l"); sync()
    Assert.equal(#frames[#frames], 2)
    spec.layouts = { [7] = { viewport = spec.layouts[7].viewport, rows = 10, scrollbar_right = 390 } }; sync() -- no room: never over text
    Assert.equal(frames[#frames][1].kind, Chrome.scrollbar)
    spec.command_map, spec.gutter = false, 28; sync()
    Assert.equal(#frames[#frames], 1)
  end,

  command_map_and_scroll_bar_reserve_room_apart = function()
    local both = { command_map = true, scrollbar = "always" }
    Assert.equal(PaneLayout.gutter(both, 2, true), 44); Assert.equal(PaneLayout.gutter(both, 2, false), 16)
    Assert.equal(PaneLayout.gutter({ command_map = true, scrollbar = "never" }, 1, true), 8)
    Assert.equal(PaneLayout.gutter({ command_map = false, scrollbar = "always" }, 2, false), 0)
  end,

  panes_keep_text_clear_of_a_scroll_bar_that_stays_visible = function()
    local font = { cell_width = 17, cell_height = 37, content_scale = 2 }
    local gutter = PaneLayout.scrollbar_width * 2
    local left, right = { x = 0, y = 0, width = 50, height = 30 }, { x = 50, y = 0, width = 50, height = 30 }
    local plain, pane = PaneLayout.project(left, font, 100, 30, 12, 12), PaneLayout.project(left, font, 100, 30, 12, 12, gutter)
    Assert.equal(pane.columns, plain.columns - 2)
    Assert.truthy(pane.viewport.x + pane.viewport.width <= pane.scrollbar_right - gutter)
    Assert.equal(pane.scrollbar_right, plain.viewport.x + plain.viewport.width)
    -- The grid itself leaves room at the window's right edge.
    Assert.equal(PaneLayout.project(right, font, 100, 30, 12, 12, gutter).columns, plain.columns)
    Assert.equal(PaneLayout.project({ x = 0, y = 0, width = 2, height = 30 }, font, 100, 30, 12, 12, gutter).columns, 1)
  end,

  a_line_along_the_top_shows_each_panes_progress = function()
    local left, right = Terminal.new({ columns = 10, rows = 10 }), Terminal.new({ columns = 10, rows = 10 })
    local workspace = { panes = { { id = 1, session = { terminal = left } }, { id = 2, session = { terminal = right } } } }
    workspace.active_pane = function() return workspace.panes[1] end
    local font = { cell_width = 18, cell_height = 34, content_scale = 2 }
    local function layout(x) return { viewport = { x = x, y = 12, width = 180, height = 340 }, bounds = { x = x, y = 12, width = 180, height = 340 }, rows = 10 } end
    local spec = { workspace = workspace, state = Terminal.state(left), layouts = { layout(20), layout(200) }, font = font, dividers = {},
      inset = 20, inset_y = 12, width = 400, visible = true, scrollbar = "never", progress_bar = true }
    local sent = 0
    local shown
    local chrome = Chrome.new({ sync_workspace_chrome = function(_, items)
      sent, shown = sent + 1, {}
      for _, item in ipairs(items) do
        if item.kind == Chrome.progress then shown[item.id] = table.concat({ item.x, item.y, item.width, item.height, item.upper, item.value }, " ") end
      end
    end })
    local function sync() chrome:sync(spec, function() end); return shown end
    Assert.equal(next(sync()), nil)
    left:write("\27]9;4;1;40\7"); right:write("\27]9;4;3\7")
    sync(); Assert.equal(shown[1], "0 0 100 3 1 40"); Assert.equal(shown[2], "100 0 100 3 1 -1")
    local before = sent
    sync(); Assert.equal(sent, before) -- a moving segment needs nothing from here
    left:write("\27]9;4;2;40\7"); right:write("\27]9;4;4;70\7")
    sync(); Assert.equal(shown[1], "0 0 100 3 2 40"); Assert.equal(shown[2], "100 0 100 3 3 70")
    left:write("\27]9;4;0\7"); right:write("\27]9;4;0\7\27]7501;state=working\7") -- a coding agent at work
    sync(); Assert.equal(shown[1], nil); Assert.equal(shown[2], "100 0 100 3 1 -1")
    right:write("\27]7501;state=blocked:kind=question\7")
    sync(); Assert.equal(shown[2], "100 0 100 3 3 -1")
    right:write("\27]7501;state=done\7")
    sync(); Assert.equal(shown[2], nil)
    left:write("\27]9;4;3\7"); spec.progress_bar = false
    sync(); Assert.equal(shown[1], nil)
  end,
}
