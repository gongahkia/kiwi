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
}
