local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Json = require("kiwi.json")
local MenuBar = require("kiwi.app.menu_bar")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")
local WindowTitle = require("kiwi.app.window_title")

-- A manager with one window of `count` panes over a pretend clock and menu bar.
local Base64 = require("kiwi.terminal.base64")
local function world(count, commands)
  local w = { now = 100, sent = {}, log = {}, history = Status.new_history() }
  local panes = {}
  for id = 1, count do
    local terminal = Terminal.new({ columns = 60, rows = 10, state_options = { command_regions = { clock = function() return w.now end } } })
    panes[id] = { session = { terminal = terminal } }
  end
  w.panes = panes
  function w.feed(id, text) panes[id].session.terminal:write(text); Status.observe(Terminal.state(panes[id].session.terminal), w.history) end
  function w.start(id, command) w.feed(id, "\27]133;A\7$ \27]133;B\7\27]133;C;cmdline_url=" .. command:gsub(" ", "%%20") .. "\7") end
  function w.finish(id, status) w.feed(id, "\27]133;D;" .. status .. "\7") end
  local controller = { id = 1, options = {}, adapter = {
    workspace = function() return { panes = panes } end, looked_at = function() return w.looked_at end,
    focus_pane = function(id) if not panes[id] then return nil, "unknown-pane" end w.log[#w.log + 1] = "focus " .. id; return true end,
    bring_forward = function() w.log[#w.log + 1] = "forward" end,
  } }
  w.manager = { controllers = { controller }, command_history = w.history,
    request_window = function(_, _, request) w.log[#w.log + 1] = "window " .. request.kind; return true end,
    toggle_quick_terminal = function() w.log[#w.log + 1] = "quick"; return true end }
  w.bar = MenuBar.new(w.manager, {
    clock = function() return w.now end,
    menu_bar_set = function(text) w.sent[#w.sent + 1] = text and Json.decode(text) or "removed" end,
    menu_bar_take = function() local choice = w.choice; w.choice = nil; return choice end,
    menu_bar_checked = function(shown) w.checked = shown end,
  })
  w.bar:configure(true, commands ~= false)
  function w.step(seconds) w.now = w.now + seconds; w.bar:update(); return w.sent[#w.sent] end
  return w
end

return {
  menu_bar_settings_are_off_and_show_commands_by_default = function()
    local config = Config.parse("", "test")
    Assert.equal(config.menu_bar_item, false)
    Assert.equal(config.menu_bar_commands, true)
    config = Config.parse("menu-bar-item = true\nmenu-bar-commands = false", "test")
    Assert.equal(config.menu_bar_item, true)
    Assert.equal(config.menu_bar_commands, false)
    Assert.truthy(not pcall(Config.parse, "menu-bar-item = maybe", "test"))
  end,

  menu_bar_settings_say_how_it_looks = function()
    local look = MenuBar.look(Config.parse("", "test"))
    Assert.equal(look.icon, "filled"); Assert.equal(look.badge, "color"); Assert.equal(look.text, "none"); Assert.equal(look.moves, true)
    Assert.equal(look.length, 8); Assert.equal(look.failedFor, 600); Assert.equal(look.hides, false)
    Assert.equal(table.concat(look.show, " "), "waiting running failed show-kiwi new-window quick-terminal overview about")
    look = MenuBar.look(Config.parse("menu-bar-icon = outline\nmenu-bar-show = failed , new-window\nmenu-bar-failed-minutes = 0\nmenu-bar-list-length = 2", "test"))
    Assert.equal(look.icon, "outline"); Assert.equal(table.concat(look.show, " "), "failed new-window"); Assert.equal(look.failedFor, 0); Assert.equal(look.length, 2)
    Assert.equal(#MenuBar.look(Config.parse("menu-bar-show = none", "test")).show, 0)
    for text, reason in pairs({ ["menu-bar-icon = round"] = "menu%-bar%-icon must be filled or outline", ["menu-bar-text = all"] = "must be none, count or time",
      ["menu-bar-states = idle"] = "menu%-bar%-states lists waiting, failed and running", ["menu-bar-list-length = 0"] = "out%-of%-range" }) do
      local ok, message = pcall(Config.parse, text, "test")
      Assert.truthy(not ok and tostring(message):find(reason), tostring(message))
    end
  end,

  menu_bar_icon_shows_only_the_states_asked_for = function()
    local w = world(2)
    w.start(1, "false"); w.finish(1, 1); w.start(2, "make")
    local sent = w.step(3)
    Assert.equal(sent.icon, "failed"); Assert.equal(sent.count, 1); Assert.equal(sent.idle, false)
    w.bar:configure(true, true, nil, { waiting = true, failed = false, running = true })
    Assert.equal(w.step(1).icon, "running")
    w.bar:configure(true, true, nil, { waiting = true, failed = false, running = false })
    sent = w.step(1)
    Assert.equal(sent.icon, "idle"); Assert.equal(sent.idle, false, "something still goes on"); Assert.truthy(sent.summary:find("1 failed", 1, true))
    w = world(1)
    Assert.equal(w.step(1).idle, true)
  end,

  menu_bar_menu_follows_its_settings = function()
    local Window = require("kiwi.platform.window")
    local items = {}
    for index = 1, 3 do items[index] = { id = index, group = "running", kind = "running", title = "job " .. index, elapsed = 60 * index } end
    items[4] = { id = 4, group = "failed", kind = "failed", title = "lint", note = "Exit 1", ago = 300, seen = true }
    local function menu(settings)
      return Window.menu_bar_test("menu " .. Json.encode({ icon = "running", summary = "", count = 3, idle = false, look = MenuBar.look(Config.parse(settings, "test")), items = Json.array(items) }))
    end
    local text = menu("")
    Assert.equal((text:match("About.*"):gsub("|", "")), "About Kiwi\nSettings…\nQuit Kiwi")
    for _, title in ipairs({ "job 3", "lint", "Show Kiwi", "New Window", "Quick Terminal", "Pane Overview" }) do Assert.truthy(text:find("\n" .. title, 1, true), title) end
    Assert.equal(text:sub(1, 1), "\n")
    text = menu("menu-bar-text = time\nmenu-bar-list-length = 2\nmenu-bar-failed-minutes = 4\nmenu-bar-show = running, failed")
    Assert.equal(text:match("^[^\n]*"), "3:00")
    Assert.truthy(text:find("1 more", 1, true)); Assert.truthy(not text:find("lint", 1, true)); Assert.truthy(not text:find("New Window", 1, true))
    Assert.truthy(text:find("Settings…", 1, true) and text:find("Quit Kiwi", 1, true), "these always stay")
    Assert.equal(menu("menu-bar-text = count"):match("^[^\n]*"), "3")
    Assert.equal((menu("menu-bar-show = none"):gsub("|", "")), "\nSettings…\nQuit Kiwi")
  end,

  menu_bar_buttons_do_what_they_say = function()
    local w = world(1)
    local function did(name) return function() w.log[#w.log + 1] = name; return true end end
    w.manager.show_windows, w.manager.show_settings, w.manager.quit = did("show"), did("settings"), did("quit")
    w.manager.pane_overview = function() return { toggle = did("overview") } end
    w.step(1)
    for _, choice in ipairs({ "show-kiwi", "settings", "overview", "quit" }) do w.choice = choice; w.bar:pump() end
    Assert.equal(table.concat(w.log, " "), "show settings overview quit")
  end,

  menu_bar_show_kiwi_brings_back_the_window_used_last = function()
    local Manager = require("kiwi.app.window_manager")
    local log, manager = {}, setmetatable({ controllers = {} }, { __index = Manager })
    for id = 1, 3 do manager.controllers[id] = { options = { quick_terminal = id == 3 }, adapter = { bring_forward = function() log[#log + 1] = id end } } end
    manager.last_used = manager.controllers[2]; manager:show_windows()
    manager.last_used = manager.controllers[3]; manager:show_windows()
    Assert.equal(table.concat(log, " "), "2 1", "never the quick terminal")
  end,

  menu_bar_groups_what_waits_runs_and_failed = function()
    local w = world(5)
    w.feed(1, "\27]7;file:///work/app\7"); w.start(1, "make all")
    w.start(2, "agent"); w.feed(2, "\27]7501;state=blocked:kind=permission:app=claude\27\\")
    w.start(3, "npm test"); w.now = w.now + 1; w.finish(3, 1)
    w.start(4, "sleep 9"); w.finish(4, 130) -- Control-C
    w.start(5, "agent"); w.feed(5, "\27]7501;state=done:app=codex\27\\")
    local listing = w.step(3)
    Assert.equal(listing.icon, "waiting")
    Assert.equal(listing.summary, "2 waiting, 1 failed, 1 running")
    Assert.equal(#listing.items, 4)
    local running, blocked, failed, done = unpack(listing.items)
    Assert.equal(running.group, "running"); Assert.equal(running.title, "make all"); Assert.equal(running.elapsed, 4); Assert.equal(running.place, "/work/app")
    Assert.equal(blocked.group, "waiting"); Assert.equal(blocked.title, "claude"); Assert.equal(blocked.note, "Needs your permission")
    Assert.equal(failed.group, "failed"); Assert.equal(failed.note, "Exit 1"); Assert.equal(failed.ago, 3)
    Assert.equal(done.group, "waiting"); Assert.equal(done.kind, "done"); Assert.equal(done.title, "codex")
  end,

  menu_bar_is_quiet_while_nothing_changes = function()
    local w = world(1)
    w.step(0)
    Assert.equal(w.sent[1].icon, "idle"); Assert.equal(w.bar:timeout(math.huge), math.huge)
    w.start(1, "make")
    w.step(1)
    Assert.equal(#w.sent, 1) -- too short to mention, and one wake is due when it no longer is
    Assert.near(w.bar:timeout(math.huge), 1, 1e-6)
    w.step(1)
    Assert.equal(#w.sent, 2); Assert.equal(w.sent[2].icon, "running")
    Assert.equal(w.bar:timeout(math.huge), math.huge) -- no wakes for seconds passing
    for _ = 1, 50 do w.step(1) end
    Assert.equal(#w.sent, 2)
    w.finish(1, 0); w.bar:update()
    Assert.equal(#w.sent, 2) -- held back, with a wake to catch up
    Assert.truthy(w.bar:timeout(math.huge) <= MenuBar.interval)
    w.step(MenuBar.interval)
    Assert.equal(w.sent[3].icon, "idle")
  end,

  menu_bar_estimates_and_leaves_editors_and_idle_agents_out = function()
    local w = world(3)
    for _ = 1, 3 do w.start(1, "make"); w.now = w.now + 65; w.finish(1, 0) end
    w.start(1, "make")
    w.start(2, "vim"); w.feed(2, "\27[?1049h")
    w.start(3, "agent"); w.feed(3, "\27]7501;state=idle:app=claude\27\\")
    local listing = w.step(5)
    Assert.equal(#listing.items, 1)
    Assert.equal(listing.items[1].note, "usually 1:05")
  end,

  menu_bar_failures_stop_alerting_once_seen = function()
    local w = world(2)
    w.start(1, "make"); w.now = w.now + 1; w.finish(1, 2)
    Assert.equal(w.step(1).icon, "failed")
    w.looked_at = w.panes[1].session
    local listing = w.step(1)
    Assert.equal(listing.icon, "idle"); Assert.equal(listing.items[1].seen, true)
    w.looked_at = w.panes[2].session
    w.start(1, "make"); w.finish(1, 2)
    Assert.equal(w.step(1).icon, "failed") -- the next failure is news again
  end,

  menu_bar_offers_the_choices_a_program_shows = function()
    local w = world(3)
    local asked, answers = {}, {}
    w.manager.agents = { question = function(_, session) asked[#asked + 1] = session; if session ~= w.panes[2].session then return 7, "permission" end end }
    w.manager.answer = function(_, token, text) answers[#answers + 1] = token .. ":" .. text; return true end
    for id = 1, 2 do w.start(id, "agent"); w.feed(id, "\27]7501;state=blocked:kind=permission:app=claude\27\\") end
    w.start(3, "agent"); w.feed(3, "\27]7501;state=done:app=claude\27\\")
    local item = w.step(3).items[1]
    Assert.equal(item.token, 7); Assert.equal(item.options, nil)
    w.feed(1, "\r\n ❯ 1. Yes\r\n   2. No") -- it draws the question after it reports it
    local listing = w.step(1)
    Assert.equal(table.concat(listing.items[1].options, "|"), "Yes|No")
    Assert.equal(listing.items[2].token, nil); Assert.equal(listing.items[3].token, nil)
    Assert.equal(#asked, 4) -- never for finished work
    w.choice = "answer 7 2"; w.bar:pump()
    w.choice = "answer 7 use port 80: yes"; w.bar:pump()
    Assert.equal(table.concat(answers, ","), "7:2,7:use port 80: yes"); Assert.equal(#w.log, 0)
    w.bar:configure(true, false) -- choices can hold paths and commands
    item = w.step(1).items[1]
    Assert.equal(item.token, 7); Assert.equal(item.options, nil)
  end,

  menu_bar_never_sends_command_text_when_told_not_to = function()
    local w = world(3, false)
    w.start(1, "deploy --token s3cret")
    w.start(2, "deploy --token s3cret"); w.now = w.now + 1; w.finish(2, 1)
    w.start(3, "agent"); w.feed(3, "\27]7501;state=blocked:kind=question:app=claude:msg=" .. "czNjcmV0" .. "\27\\") -- "s3cret"
    local text = Json.encode(w.step(3))
    Assert.equal(text:find("s3cret", 1, true), nil)
    Assert.equal(text:find("deploy", 1, true), nil)
    Assert.truthy(text:find("Has a question", 1, true))
    local shown = world(1)
    shown.start(1, "deploy --token s3cret")
    local listing = shown.step(3)
    Assert.equal(listing.items[1].title, "deploy --token s3cret")
    Assert.equal(listing.summary:find("s3cret", 1, true), nil) -- the tooltip only counts
  end,

  menu_bar_choices_reach_the_listed_pane_wherever_it_went = function()
    local w = world(2)
    w.start(2, "make"); w.step(3)
    w.choice = "1"; w.bar:pump()
    Assert.equal(table.concat(w.log, ", "), "focus 2, forward")
    w.log, w.panes[7], w.panes[2] = {}, w.panes[2], nil -- moved in its workspace since the menu opened
    w.choice = "1"; w.bar:pump()
    w.choice = "new-window"; w.bar:pump()
    w.choice = "quick-terminal"; w.bar:pump()
    Assert.equal(table.concat(w.log, ", "), "focus 7, forward, window standalone, quick")
  end,

  menu_bar_toggle_lasts_until_the_setting_changes = function()
    local w = world(1)
    w.step(0)
    w.bar:toggle()
    Assert.equal(w.sent[#w.sent], "removed"); Assert.equal(w.checked, false)
    w.bar:configure(true, true) -- another window applies the same configuration
    Assert.equal(w.bar:shown(), false)
    w.bar:configure(false, true); w.bar:toggle()
    Assert.equal(w.bar:shown(), true)
    w.bar:configure(true, true); w.bar:configure(false, true)
    Assert.equal(w.bar:shown(), false)
  end,

  menu_bar_long_text_is_cut_between_characters = function()
    local w = world(1)
    w.start(1, string.rep("%C3%A9", 150))
    local title = w.step(3).items[1].title
    Assert.truthy(#title <= MenuBar.maximum_bytes + 3)
    Assert.equal(title:sub(-5), "é…")
    Assert.equal(WindowTitle.fallback("/home/me/x", "/home/me"), "~/x")
  end,

  menu_bar_shows_a_question_whole_or_offers_no_answer = function()
    for _, size in ipairs({ 900, 1500 }) do
      local w = world(1)
      w.manager.agents = { question = function() return 7 end }
      local option = "Yes, and always allow " .. ("y"):rep(250)
      w.start(1, "agent")
      w.feed(1, "\27]7501;state=blocked:kind=permission:msg=" .. Base64.encode(("x"):rep(size)) .. "\27\\")
      w.panes[1].session.terminal = Terminal.new({ columns = 300, rows = 10 }) -- wide enough for the long choice
      w.feed(1, "\27]7501;state=blocked:kind=permission:msg=" .. Base64.encode(("x"):rep(size)) .. "\27\\\r\n \226\157\175 1. Yes\r\n   2. " .. option)
      local item = w.step(1).items[1]
      Assert.equal(item.token, size == 900 and 7 or nil)
      if size == 900 then
        Assert.truthy(item.note:find(("x"):rep(size), 1, true))
        Assert.equal(item.options[2], option)
      else Assert.equal(item.options, nil); Assert.truthy(#item.note < 250) end
    end
  end,
}
