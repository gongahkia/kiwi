local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Mascot = require("kiwi.app.mascot")
local Settings = require("kiwi.app.settings")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")

local function world(lines)
  local w = { now = 100, log = {} }
  local terminal = Terminal.new({ columns = 80, rows = 24, state_options = { command_regions = { clock = function() return w.now end } } })
  w.state, w.configuration = Terminal.state(terminal), Config.parse("mascot = true\n" .. (lines or ""), "test")
  local panes = { { session = { terminal = terminal } } }
  local function log(text) w.log[#w.log + 1] = text end
  w.mascot = Mascot.new({ mascot_place = function(_, place, x, y, side, mirrored, level, sleep) log(("place %d %g %g %d %s %d %d"):format(place, x, y, side, mirrored and "mirrored" or "plain", level, sleep)) end,
    mascot_show = function(_, shown) log(shown and "show" or "hide") end, mascot_tell = function(_, resting, moment) log("tell " .. resting .. (moment and " " .. moment or "")) end })
  function w.feed(text) terminal:write(text); Status.observe(w.state, Status.new_history()) end
  function w.start(command) w.feed("\27]133;A\7$ \27]133;B\7\27]133;C;cmdline_url=" .. command .. "\7") end
  function w.finish(status) w.feed("\27]133;D;" .. status .. "\7") end
  function w.step(seconds, blocked)
    w.now, w.log = w.now + (seconds or 0), {}
    w.mascot:step({ panes = panes, state = w.state, viewport = { x = 20, y = 20, width = 1600, height = 960 }, font = { content_scale = 2, cell_width = 20, cell_height = 40 },
      configuration = w.configuration, now = w.now, blocked = blocked })
    return table.concat(w.log, "; ")
  end
  return w
end

return {
  mascot_settings_are_off_and_checked = function()
    local config = Config.parse("", "test"); Assert.equal(config.mascot, false); Assert.equal(config.mascot_place, "pane"); Assert.equal(config.mascot_sleep, 300)
    config = Config.parse("mascot-reacts = results, bells\nmascot-size = 64", "test"); Assert.equal(config.mascot_reacts.running, false); Assert.equal(config.mascot_reacts.bells, true); Assert.equal(config.mascot_size, 64)
    Assert.equal(Config.parse("mascot-reacts = none", "test").mascot_reacts.results, false)
    for _, line in ipairs({ "mascot = yes", "mascot-place = dock", "mascot-corner = middle", "mascot-size = 5", "mascot-liveliness = wild", "mascot-reacts = cats", "mascot-sleep = -1", "mascot-hat = true" }) do
      Assert.equal(pcall(Config.parse, line, "test"), false, line)
    end
    Assert.equal(Settings.text(Settings.find("mascot-reacts.bells"), "false", Config.parse("", "test")), "running, results, agents")
  end,

  mascot_is_absent_until_asked_for = function()
    local w = world(); w.configuration.mascot = false
    Assert.equal(w.step(), ""); w.configuration.mascot = true
    Assert.equal(w.step(), "place 1 756 442 48 plain 1 300; show; tell idle")
    Assert.equal(w.step(1), ""); Assert.equal(w.mascot.due, nil) -- nothing to wake up for
    w.configuration.mascot = false; Assert.equal(w.step(), "place 0 0 0 0 plain 0 0"); Assert.equal(w.step(), "")
  end,

  mascot_reacts_to_builds = function()
    local w = world(); w.step()
    w.start("make"); Assert.equal(w.step(1), ""); Assert.equal(w.mascot.due, w.now + 2) -- not yet three seconds
    Assert.equal(w.step(2), "tell watching")
    w.now = w.now + 5; w.finish(0); Assert.equal(w.step(), "tell idle celebrating"); Assert.equal(w.step(1), "")
    w.start("make"); w.now = w.now + 9; w.finish(2); Assert.equal(w.step(), "tell idle sad")
    w.start("make"); w.now = w.now + 9; w.finish(130); Assert.equal(w.step(30), "tell idle") -- Control-C; it only stays awake
    w.start("ls"); w.finish(1); Assert.equal(w.step(1), "") -- too quick to matter
    w = world("mascot-reacts = none"); w.step(); w.start("make"); Assert.equal(w.step(9), ""); w.finish(0); Assert.equal(w.step(30), "tell idle")
  end,

  mascot_reacts_to_agents_and_bells = function()
    local w = world(); w.step()
    w.feed("\27]7501;state=working:app=claude-code\7"); Assert.equal(w.step(), "tell watching")
    w.feed("\27]7501;state=blocked:kind=question:app=claude-code\7"); Assert.equal(w.step(), "tell waiting")
    w.feed("\27]7501;state=working:app=claude-code\7"); w.step(); w.feed("\27]7501;state=done:app=claude-code\7"); Assert.equal(w.step(), "tell idle celebrating")
    w.feed("\7"); Assert.equal(w.step(1), "tell idle waiting"); w.feed("\7"); Assert.equal(w.step(0.5), "") -- one reaction to a run of bells
  end,

  mascot_never_stands_on_text = function()
    local w = world(); w.step()
    w.feed("\27[24;78Hx"); Assert.equal(w.step(1), "hide")
    w.feed("\27[24;78H \27[1;1H"); Assert.equal(w.step(1), ""); Assert.equal(w.mascot.due, w.now + Mascot.returns)
    Assert.equal(w.step(Mascot.returns), "show")
    w.feed("\27[23;77H"); Assert.equal(w.step(1), "hide") -- the cursor itself
    w.feed("\27[1;1H"); w.step(1); Assert.equal(w.step(1), "show")
    w.feed("\27[23;77H\27[41m \27[0m\27[1;1H"); Assert.equal(w.step(1), "hide") -- a colored blank is part of a picture
    w.feed("\27[2J"); w.step(1); Assert.equal(w.step(1), "show")
    w.feed("\27[?1049h"); Assert.equal(w.step(1), "hide"); w.feed("\27[?1049l"); w.step(1); Assert.equal(w.step(1), "show") -- an editor owns its screen
    Assert.equal(w.step(1, true), "hide")
  end,

  mascot_lives_in_every_corner = function()
    for corner, wanted in pairs({ ["bottom-left"] = "place 1 16 442 48 mirrored", ["top-right"] = "place 1 756 16 48 plain" }) do
      local w = world("mascot-corner = " .. corner); w.feed("\27[12;1H"); Assert.equal(w.step():sub(1, #wanted), wanted)
    end
    local w = world("mascot-place = title"); w.feed("\27[24;1H" .. ("x"):rep(80)); Assert.equal(w.step(), "place 2 0 0 48 plain 1 300; show; tell idle")
    Assert.equal(world("mascot-place = notch").step(), "") -- the notch panel has its own
  end,
}
