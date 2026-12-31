local ffi = require("ffi")
local Assert = require("tests.assert")
local Manager = require("kiwi.app.window_manager")
local Overview = require("kiwi.app.overview")
local Terminal = require("kiwi.session.terminal")

local function session(output, columns, rows)
  local clock = { now = 0 }
  local terminal = Terminal.new({ columns = columns or 12, rows = rows or 3 })
  Terminal.state(terminal).command_regions.clock = function() return clock.now end
  if output then terminal:write(output) end
  return { terminal = terminal, clock = clock, pty = { fd = 1, bytes_read = #(output or ""), is_foreground = function() return true end } }
end

local function leaf(id) return { kind = "leaf", pane_id = id } end
local function osc(text) return "\27]" .. text .. "\27\\" end

-- A manager with windows made of { group, index, selected, sessions = {...} }, and what Swift was told.
local function world(specs)
  local w = { now = 100, calls = {}, events = {}, screens = {}, controllers = {} }
  local function note(...) w.calls[#w.calls + 1] = table.concat({ ... }, " ") end
  local api = {
    clock = function() return w.now end, wait_events_for = function() end, poll_events_for = function() end,
    overview_watch_pinch = function(wanted) note("pinch", tostring(wanted)) end,
    overview_take = function() local event = table.remove(w.events, 1); if event then return event[1], event[2] end end,
    overview_begin = function(window) note("begin", window.id); return true end,
    overview_update = function(json) w.json = json; w.updates = (w.updates or 0) + 1 end,
    overview_place = function(pane, _, x, _, width) note("place", pane, x, width) end,
    overview_screen = function(pane, cells, columns, rows) w.screens[#w.screens + 1] = { pane = pane, first = cells[0], columns = columns, rows = rows } end,
    overview_present = function(fingers) note("present", tostring(fingers)) end,
    overview_close = function(pane) note("close", pane) end,
  }
  local manager = Manager.new(function() end, {}, { window_api = api })
  manager.controllers, manager.clock = {}, function() return w.now end
  for id, spec in ipairs(specs) do
    local panes, tabs = {}, {}
    for pane_id, item in ipairs(spec.sessions) do panes[pane_id] = { session = item, tab_id = 1 } end
    local root = leaf(1)
    for pane_id = 2, #spec.sessions do root = { kind = "split", first = root, second = leaf(pane_id) } end
    tabs[1] = { id = 1, root = root, active_pane_id = 1 }
    local window = { id = id, handle = {}, should_close = function() return false end, is_active = function() return id == (w.active or 1) end }
    manager.controllers[id] = { id = id, window = window, options = { quick_terminal = spec.quick }, adapter = {
      native_tab = spec.group and function() return spec.group, spec.index, 1, spec.selected end or nil,
      overview = {
        view = function() return { workspace = { tabs = tabs, panes = panes, active_tab_id = 1 }, font = { font_path = "font", content_scale = 2, cell_width = 16, cell_height = 34 },
          layouts = { { viewport = { x = 10, y = 20, width = 200, height = 100 } } } } end,
        focus = function(pane) note("focus", id, pane); return true end,
        raise = function() note("raise", id) end,
      } } }
  end
  w.overview = manager:pane_overview()
  w.manager = manager
  return w
end

return {
  overview_says_waiting_first_and_names_the_agent = function()
    local pane = session(osc("7501;state=blocked:kind=permission:app=agent"))
    local card = Overview.describe(pane, 5)
    Assert.equal(card.state, "waiting"); Assert.equal(card.title, "agent"); Assert.equal(card.note, "needs your permission")
    Assert.truthy(card.label:find("agent, waiting for you, needs your permission", 1, true), card.label)
  end,

  overview_reads_running_failed_and_finished_commands = function()
    local pane = session(osc("133;A") .. "$ " .. osc("133;B") .. "make" .. osc("133;C"))
    local state = Terminal.state(pane.terminal)
    require("kiwi.terminal.command_status").observe(state, require("kiwi.terminal.command_status").new_history())
    local card = Overview.describe(pane, 72)
    Assert.equal(card.state, "running"); Assert.equal(card.title, "make"); Assert.equal(card.time, "1m 12s")
    pane.clock.now = 12
    pane.terminal:write(osc("133;D;2"))
    card = Overview.describe(pane, 500)
    Assert.equal(card.state, "failed"); Assert.equal(card.note, "Exit 2"); Assert.equal(card.time, "12s")
    local stopped = session(osc("133;A") .. osc("133;B") .. "x" .. osc("133;C") .. osc("133;D;130"))
    Assert.equal(Overview.describe(stopped, 1).state, "idle")
  end,

  overview_without_shell_integration_asks_who_has_the_terminal = function()
    local pane = session("hello")
    Assert.equal(Overview.describe(pane, 1).state, "idle")
    pane.pty.is_foreground = function() return false end
    Assert.equal(Overview.describe(pane, 1).state, "running")
  end,

  overview_cleans_titles_and_shows_short_times = function()
    Assert.equal(Overview.clean("a\27[31m\nb  \255 é"), "a [31m b ? é")
    Assert.equal(Overview.clean(("é"):rep(500)), ("é"):rep(Overview.maximum_text))
    Assert.equal(Overview.clean("\237\160\128"), "???") -- a surrogate is not a character
    for seconds, text in pairs({ [0] = "0s", [59.9] = "59s", [61] = "1m 01s", [1560] = "26m", [3900] = "1h 05m" }) do Assert.equal(Overview.time(seconds), text) end
  end,

  overview_packs_cells_with_their_colors_and_styles = function()
    local pane = session("\27[1;4;31mA\27[0m漢\27[8mx", 5, 2)
    local cells = ffi.new("uint32_t[30]")
    local state = Terminal.state(pane.terminal)
    local base = Overview.pack(state, cells)
    Assert.equal(cells[0], 65 + 0x200000 + 0x1000000)
    Assert.truthy(cells[1] ~= cells[4], "red differs from the default color")
    Assert.equal(cells[3], 0x6f22 + 0x4000000); Assert.equal(cells[6], 0) -- wide, then its other half
    Assert.equal(cells[9], 0) -- concealed text stays secret
    Assert.equal(cells[29], base); Assert.equal(tonumber(cells[27]) == 32 or cells[27] == 0, true)
  end,

  overview_groups_tabs_by_window_and_opens_with_pictures = function()
    local w = world({ { group = "g", index = 2, sessions = { session("b") } }, { group = "g", index = 1, selected = true, sessions = { session("a"), session("c") } },
      { sessions = { session("d") } }, { quick = true, sessions = { session("e") } } })
    Assert.equal(w.overview:open(2, false), true)
    local content = require("kiwi.json").decode(w.json)
    Assert.equal(#content.panes, 4); Assert.equal(#content.groups, 2) -- the quick terminal was never shown
    Assert.equal(content.panes[1].tab, 0); Assert.equal(content.panes[3].tab, 1); Assert.equal(content.panes[4].group, 1)
    Assert.equal(content.panes[1].current, true); Assert.equal(content.panes[2].current, false)
    Assert.equal(content.groups[1].detail, "2 tabs")
    Assert.equal(#w.screens, 4)
    Assert.equal(w.calls[1], "begin 2"); Assert.equal(w.calls[2], "place " .. content.panes[1].id .. " 5 100"); Assert.equal(w.calls[#w.calls], "present false")
    w.manager.quick = { shown = true }
    w.overview:update()
    Assert.equal(require("kiwi.json").decode(w.json).groups[3].title, "Quick Terminal")
  end,

  overview_draws_only_what_changed_and_sleeps_when_closed = function()
    local a, b = session("a"), session("b")
    local w = world({ { sessions = { a, b } } })
    Assert.equal(w.overview:timeout(60), 60)
    w.overview:pump()
    Assert.equal(#w.calls, 0)
    w.overview:open(1, false)
    Assert.equal(#w.screens, 2)
    Assert.equal(w.overview:timeout(60), Overview.refresh_seconds)
    w.overview:pump()
    Assert.equal(w.updates, 1)
    w.now = w.now + 0.25
    w.overview:pump()
    Assert.equal(#w.screens, 2); Assert.equal(w.updates, 1) -- nothing new
    b.terminal:write("x"); b.pty.bytes_read = 2; w.now = w.now + 0.25
    w.overview:pump()
    Assert.equal(#w.screens, 3)
    w.events = { { "closed", 0 } }
    w.overview:pump()
    Assert.equal(w.overview.active, nil); Assert.equal(w.overview:timeout(60), 60)
  end,

  overview_goes_to_the_chosen_pane_or_back = function()
    local w = world({ { sessions = { session("a") } }, { sessions = { session("b"), session("c") } } })
    w.events = { { "pinch", 0 } }
    w.overview:pump()
    Assert.equal(w.calls[#w.calls], "present true")
    local chosen = require("kiwi.json").decode(w.json).panes[3].id
    w.calls, w.events = {}, { { "choose", chosen } }
    w.overview:pump()
    Assert.equal(table.concat(w.calls, ", "), "focus 2 2, raise 2, place " .. chosen .. " 0 0, close " .. chosen)
    w.calls, w.events = {}, { { "choose", 99 } }
    w.overview:pump()
    Assert.equal(w.calls[1], "close 0")
    w.calls = {}
    w.overview:toggle(1)
    Assert.equal(w.calls[1], "close 0")
  end,

  overview_action_menu_and_pinch_setting = function()
    local Actions, Config, glfw = require("kiwi.app.actions"), require("kiwi.config"), require("kiwi.ffi.glfw").constants
    Assert.equal(Actions.new({}, glfw, "OSX"):menu_shortcuts()["show-overview"].key, "\\")
    Assert.equal(Config.parse("", "test").overview_pinch, true); Assert.equal(Config.parse("overview-pinch = false", "test").overview_pinch, false)
    local w = world({ { sessions = { session("a") } } })
    w.manager:configure_overview({ overview_pinch = true }); w.manager:configure_overview({ overview_pinch = true }); w.manager:configure_overview({ overview_pinch = false })
    Assert.equal(table.concat(w.calls, ", "), "pinch true, pinch false")
  end,
}
