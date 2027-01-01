local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Json = require("kiwi.json")
local Notch = require("kiwi.app.notch")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")

local function world(count, show, always)
  local w = { now = 100, sent = {}, log = {}, history = Status.new_history() }
  local panes = {}
  for id = 1, count do
    panes[id] = { session = { terminal = Terminal.new({ columns = 60, rows = 10, state_options = { command_regions = { clock = function() return w.now end } } }),
      pty = { is_reading_secret = function(self) return self.secret == true end } } }
  end
  w.panes = panes
  function w.feed(id, text) panes[id].session.terminal:write(text); Status.observe(Terminal.state(panes[id].session.terminal), w.history) end
  function w.start(id, command) w.feed(id, "\27]133;A\7$ \27]133;B\7\27]133;C;cmdline_url=" .. command:gsub(" ", "%%20") .. "\7") end
  function w.finish(id, status) w.feed(id, "\27]133;D;" .. status .. "\7") end
  local controller = { adapter = { workspace = function() return { panes = panes } end, looked_at = function() return w.looked_at end,
    focus_pane = function(id) w.log[#w.log + 1] = "focus " .. id; return true end, bring_forward = function() w.log[#w.log + 1] = "forward" end } }
  w.manager = { controllers = { controller }, command_history = w.history, toggle_quick_terminal = function() w.log[#w.log + 1] = "quick"; return true end }
  w.notch = Notch.new(w.manager, { notch_set = function(text) w.sent[#w.sent + 1] = text and Json.decode(text) or "removed" end,
    notch_take = function() local choice = w.choice; w.choice = nil; return choice end, clock = function() return w.now end })
  local chosen = {}
  for name, on in pairs(Notch.defaults) do chosen[name] = on end
  for name, on in pairs(show or {}) do chosen[name] = on end
  w.notch:configure(true, chosen, always == true, true)
  function w.step(seconds) w.now = w.now + seconds; w.notch:update(); return w.sent[#w.sent] end
  return w
end

return {
  notch_settings_have_sensible_defaults = function()
    local config = Config.parse("", "test")
    Assert.equal(config.notch_panel, false)
    Assert.equal(config.notch_when, "away")
    for name, on in pairs(Notch.defaults) do Assert.equal(config.notch_show[name], on, name) end
    config = Config.parse('notch-panel = true\nnotch-show = "bells, agents"\nnotch-when = always', "test")
    Assert.equal(config.notch_show.agents, true)
    Assert.equal(config.notch_show.commands, false)
    for text, reason in pairs({ ["notch-show = everything"] = "notch%-show lists commands", ["notch-when = never"] = "must be away or always" }) do
      local ok, message = pcall(Config.parse, text, "test")
      Assert.truthy(not ok and tostring(message):find(reason), tostring(message))
    end
  end,

  notch_settings_say_how_it_looks_and_opens = function()
    local look = Notch.look(Config.parse("", "test"))
    Assert.equal(table.concat(look.beside, " "), "mark time"); Assert.equal(table.concat(look.buttons, " "), "new-window quick-terminal overview")
    Assert.equal(look.open, "hover"); Assert.equal(look.delay, 0.15); Assert.equal(look.stay, 4); Assert.equal(look.width, 420)
    Assert.equal(look.haptics, true); Assert.equal(look.moves, true); Assert.equal(look.display, "notch"); Assert.equal(look.fullScreen, true)
    look = Notch.look(Config.parse("notch-beside = none\nnotch-buttons = settings\nnotch-open = click\nnotch-hover-delay = 0.5\nnotch-in-full-screen = false", "test"))
    Assert.equal(#look.beside, 0); Assert.equal(table.concat(look.buttons, " "), "settings"); Assert.equal(look.open, "click"); Assert.equal(look.delay, 0.5); Assert.equal(look.fullScreen, false)
    for text, reason in pairs({ ["notch-open = never"] = "must be hover or click", ["notch-hover-delay = 3"] = "0 to 2 seconds", ["notch-hover-delay = nan"] = "0 to 2 seconds",
      ["notch-width = 900"] = "out%-of%-range", ["notch-after = 0"] = "out%-of%-range", ["notch-beside = all"] = "lists mark, time and name" }) do
      local ok, message = pcall(Config.parse, text, "test")
      Assert.truthy(not ok and tostring(message):find(reason), tostring(message))
    end
  end,

  notch_waits_as_long_as_asked_and_sends_a_changed_look = function()
    local w = world(1)
    w.notch:configure(true, w.notch.show, false, true, 30, { width = 420 })
    w.start(1, "make")
    Assert.equal(#w.step(20).items, 0)
    Assert.equal(#w.step(10).items, 1)
    w.notch:configure(true, w.notch.show, false, true, 30, { width = 500 })
    Assert.equal(w.step(1).look.width, 500)
    w = world(1)
    w.notch:configure(true, w.notch.show, false, true, 2)
    w.start(1, "make"); w.step(3); w.finish(1, 1)
    Assert.equal(w.step(1).items[1].kind, "failed", "a short one counts too")
  end,

  notch_settings_button_opens_settings = function()
    local w = world(1)
    w.manager.show_settings = function() w.log[#w.log + 1] = "settings"; return true end
    w.step(1); w.choice = "settings"; w.notch:pump()
    Assert.equal(w.log[#w.log], "settings")
  end,

  notch_and_menu_bar_item_stay_with_a_start_folder_but_not_for_one_command = function()
    local Manager = require("kiwi.app.window_manager")
    local config = Config.parse("notch-panel = true\nmenu-bar-item = true", "test")
    for _, case in ipairs({ { {}, true }, { { initial_cwd = "/tmp" }, true }, { { command = { "ls" } }, false }, { { record = "/x" }, false } }) do
      local seen = {}
      local part = function(name) return { configure = function(_, wanted) seen[name] = wanted end } end
      local manager = setmetatable({ options = case[1], window_api = { notch_set = function() end }, notch = part("notch"), menu_bar = part("menu_bar") }, { __index = Manager })
      manager:configure_notch(config); manager:configure_menu_bar(config)
      Assert.equal(seen.notch, case[2]); Assert.equal(seen.menu_bar, case[2])
    end
  end,

  notch_shows_a_slow_command_and_opens_when_it_ends = function()
    local w = world(1)
    Assert.equal(#w.step(1).items, 0)
    w.start(1, "make all")
    Assert.equal(#w.step(1).items, 0)
    Assert.truthy(w.notch:timeout(math.huge) <= 9)
    local sent = w.step(9)
    Assert.equal(sent.items[1].title, "make all")
    Assert.equal(sent.items[1].kind, "running")
    Assert.equal(sent.lead, 1)
    Assert.equal(sent.flash, nil)
    local count = #w.sent
    w.step(5)
    Assert.equal(#w.sent, count, "time passing sends nothing")
    w.finish(1, 2)
    sent = w.step(1)
    Assert.equal(sent.items[1].kind, "failed")
    Assert.equal(sent.items[1].note, "Exit 2 after 15 s")
    Assert.equal(sent.flash, 1)
    Assert.equal(w.step(1).serial, 1, "it opens once")
    w.looked_at = w.panes[1].session
    Assert.equal(#w.step(1).items, 0)
    w.looked_at = nil
    Assert.equal(#w.step(1).items, 0, "a result that was seen stays away")
  end,

  notch_leaves_out_quick_commands_and_interrupted_ones = function()
    local w = world(1)
    w.step(1)
    w.start(1, "false"); w.now = w.now + 2; w.finish(1, 1)
    Assert.equal(#w.step(1).items, 0)
    w.start(1, "sleep 60"); w.now = w.now + 20; w.finish(1, 130)
    Assert.equal(#w.step(1).items, 0)
  end,

  notch_leaves_out_the_pane_being_looked_at_unless_asked = function()
    for _, always in ipairs({ false, true }) do
      local w = world(1, nil, always)
      w.looked_at = w.panes[1].session
      w.start(1, "make")
      Assert.equal(#w.step(20).items, always and 1 or 0)
    end
  end,

  notch_tells_a_password_prompt_first_and_never_what_was_typed = function()
    local w = world(2)
    w.start(1, "make"); w.start(2, "sudo ls")
    w.step(20)
    w.panes[2].session.pty.secret = true
    local sent = w.step(1)
    Assert.equal(sent.items[sent.lead].kind, "password")
    Assert.equal(sent.items[sent.lead].note, "sudo ls")
    Assert.equal(sent.flash, 2)
  end,

  notch_opens_when_a_pinned_command_changes_and_not_for_each_run = function()
    local w = world(1)
    w.panes[1].session.pin = { command = "make test" }
    w.step(1)
    local function run(status) w.start(1, "make test"); w.now = w.now + 1; w.finish(1, status); return w.step(1) end
    Assert.equal(run(0).serial, 0)
    Assert.equal(w.sent[#w.sent].lead, nil, "a passing pin stays out of the way")
    Assert.equal(run(1).serial, 1)
    Assert.equal(w.sent[#w.sent].items[1].kind, "pin_failed")
    Assert.equal(run(1).serial, 1)
    Assert.equal(run(0).serial, 2)
  end,

  notch_shows_progress_at_once_and_a_server_no_longer_after_an_hour = function()
    local w = world(1)
    w.start(1, "brew upgrade"); w.feed(1, "\27]9;4;1;40\7")
    Assert.equal(w.step(1).items[1].progress, 40)
    w = world(1)
    w.start(1, "npm run dev")
    Assert.equal(w.step(20).lead, 1)
    Assert.equal(w.step(3600).lead, nil)
    Assert.equal(#w.sent[#w.sent].items, 1)
  end,

  notch_shows_agents_and_bells_only_when_asked = function()
    local w = world(1)
    w.start(1, "agent"); w.feed(1, "\27]7501;state=blocked:kind=permission\27\\")
    Assert.equal(#w.step(20).items, 0)
    w = world(1, { bells = true })
    w.step(1); w.feed(1, "\7")
    Assert.equal(w.step(1).items[1].kind, "bell")
    w.looked_at = w.panes[1].session; w.step(1); w.looked_at = nil
    Assert.equal(#w.step(1).items, 0)
  end,

  notch_shows_a_question_whole_or_offers_no_answer = function()
    for _, size in ipairs({ 900, 1500 }) do
      local w = world(1, { agents = true })
      w.manager.agents = { question = function() return 7 end }
      w.start(1, "agent")
      w.feed(1, "Run it?\r\n\226\157\175 1. Yes\r\n  2. No\r\n\27]7501;state=blocked:kind=permission:msg=" .. require("kiwi.terminal.base64").encode(("x"):rep(size)) .. "\27\\")
      local item = w.step(20).items[1]
      Assert.equal(item.kind, "waiting")
      Assert.equal(item.token, size == 900 and 7 or nil)
      if item.token then Assert.truthy(item.note:find(("x"):rep(size), 1, true), "the whole command is shown")
      else Assert.equal(item.options, nil) end
    end
  end,

  notch_choices_go_to_the_pane_or_the_quick_terminal = function()
    local w = world(2)
    w.start(2, "make"); w.step(20)
    w.choice = "1"; w.notch:pump()
    Assert.equal(table.concat(w.log, ","), "focus 2,forward")
    w.choice = "quick-terminal"; w.notch:pump()
    Assert.equal(w.log[3], "quick")
    w.notch:toggle()
    Assert.equal(w.sent[#w.sent], "removed")
  end,
}
