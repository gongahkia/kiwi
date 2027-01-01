local Assert = require("tests.assert")
local Commands = require("kiwi.app.command_actions")
local Parser = require("kiwi.terminal.parser")
local Pin = require("kiwi.app.pin")
local State = require("kiwi.terminal.state")
local Watch = require("kiwi.app.watch")

local function lines(text) return select(2, Watch.lines(text)) end

return {
  watch_keeps_colors_and_drops_what_moves_the_cursor = function()
    local styled, plain = Watch.lines("a\tb\27[31mred\27[0m\r\n10%\r20%\r\n\27[2J\27[Hdone\27]0;title\7\n\n")
    Assert.equal(table.concat(plain, "|"), "a       bred|20%|done")
    Assert.equal(styled[1], "a       b\1" .. "31mred\1" .. "0m")
    Assert.equal(Watch.text("\27[32mok\27[3Jx\r\n"), "\27[32mokx\27[0m\r\n")
  end,

  watch_finds_changed_words_and_lines = function()
    local function ranges(old, new)
      local parts = {}
      for row = 1, #new do for _, range in ipairs(Watch.differences(old, new)[row] or {}) do parts[#parts + 1] = row .. ":" .. new[row]:sub(range[1], range[2]) end end
      return table.concat(parts, "|")
    end
    Assert.equal(ranges({ "cpu 10 %", "same" }, { "cpu 12 %", "same" }), "1:12")
    Assert.equal(ranges({ "a", "b" }, { "a", "new line", "b" }), "2:new line")
    Assert.equal(ranges({ "up 3 days now" }, { "up 3 days, 1 min now" }), "1:days, 1 min")
    Assert.equal(ranges({ "a b c" }, { "a c" }), "")
    Assert.equal(ranges(nil, { "x" }), "")
    local long = {}
    for index = 1, Watch.compared_lines + 1 do long[index] = "x" end
    Assert.equal(next(Watch.differences(long, { "y" })), nil)
  end,

  watch_paints_ranges_within_the_width = function()
    local state = State.new(10, 1)
    Parser.new(state):feed(Watch.paint("cpu \1" .. "31m12\1" .. "0m 日本語", { { 5, 6 } }, 10))
    local text, marked = {}, {}
    for column = 0, 9 do
      local cell = state:get(column, 0)
      text[#text + 1] = cell.glyph
      if cell.bg ~= state.default_cell.bg then marked[#marked + 1] = cell.glyph end
    end
    Assert.equal(table.concat(marked), "12")
    Assert.truthy(table.concat(text):find("^cpu 12 日.*…"))
  end,

  watch_charts_the_number_that_changes = function()
    local series = Watch.Series.new()
    for run = 1, 6 do
      series:add(lines(("12:00:0%d up 3 days, load average: %d.5, 2.5\nMem 4,0%d0 MB used\n192.168.1.%d\n"):format(run, run % 4, run < 3 and 1 or 2, run)))
    end
    local name, unit = Watch.name(series.shown)
    Assert.equal(name, "load average"); Assert.equal(unit, "")
    Assert.equal(table.concat(series.shown.values, " "), "1.5 2.5 3.5 0.5 1.5 2.5")
    Assert.equal(series.by_key["#"], nil)
    series:next(); name, unit = Watch.name(series.shown)
    Assert.equal(name .. "/" .. unit, "Mem/MB"); Assert.equal(series.shown.values[6], 4020)
    series:add(lines("nothing here")); Assert.truthy(series.shown) -- the user chose it, so it waits
    for _ = 1, Watch.kept_values do series:add(lines("nothing here")) end
    Assert.equal(series.shown, nil); Assert.equal(#series.order, 0)
    for run = 1, 3 do local many = {} for index = 1, 500 do many[index] = "row" .. ("x"):rep(index % 50) .. " " .. index .. "a " .. run end series:add(many) end
    Assert.truthy(#series.order <= Watch.maximum_series)
  end,

  watch_chart_is_a_widget_the_terminal_takes = function()
    local series = Watch.Series.new()
    for run = 1, 200 do series:add({ "späti; 100% of " .. run * 1e9 .. " jobs" }) end
    local bytes = Watch.chart(series.shown, 40, 3)
    Assert.truthy(#bytes <= 4096)
    local state = State.new(40, 6)
    Parser.new(state):feed(bytes)
    Assert.equal(#state.widgets.list, 1)
    Parser.new(state):feed(Watch.chart(series.shown, 40, 3, true)); Assert.equal(#state.widgets.list, 1)
    Assert.equal(Watch.sparkline({ 1, 2, 3 }, 2), "▁█"); Assert.equal(Watch.sparkline({ 5, 5 }, 9), "▁▁")
  end,

  watch_schedule_rests_after_a_slow_run_and_waits_while_hidden = function()
    local schedule = Pin.Schedule.new({ every = 5 })
    Assert.equal(schedule:wait(0), 0); Assert.truthy(schedule:begin(0))
    Assert.equal(schedule:wait(3), nil); Assert.equal(schedule:begin(20), false) -- never two at once
    schedule:finish(1); Assert.equal(schedule:wait(1), 4)
    schedule:begin(5); schedule:finish(25); Assert.equal(schedule:wait(25), Pin.after_run)
    schedule.hidden = true; Assert.equal(schedule:wait(100), nil)
    schedule.hidden = false; Assert.equal(schedule:wait(100), 0)
    schedule:toggle(); Assert.equal(schedule:wait(100), nil)
  end,

  watch_definitions_survive_a_project_and_reject_nonsense = function()
    local watch = assert(Pin.watching("date", "/work", 5))
    Assert.equal(Pin.saved(watch, { kiwi_pin_every = "30" }).every, 30)
    Assert.equal(Pin.saved(watch, { kiwi_pin_every = "0.1" }).every, 5)
    local file = assert(Pin.following("/var/log/it's.log"))
    Assert.equal(file.command, [[tail -F '/var/log/it'\''s.log']]); Assert.equal(file.directory, "/var/log")
    for _, every in ipairs({ 0, 0.5, 86401, "5" }) do Assert.equal(Pin.watching("date", "/work", every), nil) end
    Assert.equal(Pin.following("relative.log"), nil); Assert.equal(Pin.following("/a\nb"), nil)
    Assert.equal(Pin.validate({ version = 1, command = "x", directory = "/", every = 5, file = "/a" }), nil)
    local Projects = require("kiwi.app.projects")
    local pin = Projects.pin("/new", { version = 1, command = "x", directory = ".", file = "log/app.log" })
    Assert.equal(pin.file, "/new/log/app.log")
    Assert.equal(Projects.pin("/new", { version = 1, command = "x", directory = ".", every = 10 }).every, 10)
    local Json = require("kiwi.json")
    local command = Pin.with_settings(Pin.command(watch, nil, "luajit", "main.lua"), { watch_highlight = "off", watch_chart = false, watch_pause_hidden = true })
    local value = Json.decode(command[4])
    Assert.equal(value.settings.highlight, "off"); Assert.equal(value.settings.pause_hidden, true); Assert.equal(value.definition.every, 5)
    Assert.equal(Pin.with_settings(nil, {}), nil)
  end,

  watch_and_follow_start_only_from_what_the_user_points_at = function()
    local state, said, opened, asked = State.new(60, 10), {}, nil, 0
    local commands = Commands.new({ state = function() return state end, changed = function() end, say = function(kind) said[#said + 1] = kind end, interval = function() return 7 end,
      open_pin = function(definition, last) opened = { definition, last }; return true end, choose_file = function() asked = asked + 1; return false end })
    Assert.equal(commands:perform("watch-command"), nil); Assert.equal(said[1], "pin_none")
    Parser.new(state):feed("\27]7;file:///work\7\27]133;A\7$ \27]133;B\7ls\r\n\27]133;C;cmdline_url=ls\7a\r\n\27]133;D;0\7")
    Assert.truthy(commands:perform("watch-command"))
    Assert.equal(opened[1].command, "ls"); Assert.equal(opened[1].every, 7); Assert.equal(opened[2], nil)
    opened = nil; commands:perform("follow-file"); Assert.equal(asked, 1); Assert.equal(opened, nil)
    local root = io.popen("pwd -P"):read("*l")
    Assert.equal(Commands.named_file(" 'src/kiwi/app/watch.lua:12' ", root), root .. "/src/kiwi/app/watch.lua")
    Assert.equal(Commands.named_file("src/kiwi", root), nil); Assert.equal(Commands.named_file("src/kiwi/app/watch.lua", nil), nil)
  end,
}
