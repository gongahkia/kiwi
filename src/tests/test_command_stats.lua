local Assert = require("tests.assert")
local Json = require("kiwi.json")
local Log = require("kiwi.session.command_log")
local Stats = require("kiwi.session.command_stats")
local View = require("kiwi.app.command_stats")

local now = os.time({ year = 2027, month = 3, day = 15, hour = 15 })
local function entry(command, seconds, status, hours, directory, full_screen)
  return { command = command, seconds = seconds, status = status, at = now - (hours or 1) * 3600, directory = directory or "/work", full_screen = full_screen }
end
local function compute(entries, query)
  local asked = { period = "week", sort = "used", by = "command" }
  for key, value in pairs(query or {}) do asked[key] = value end
  return Stats.compute(entries, asked, now)
end
local function names(rows) local found = {}; for index, row in ipairs(rows) do found[index] = row.name end; return table.concat(found, "|") end

return {
  command_stats_count_time_and_judge_commands = function()
    local found = compute({ entry("make", 10, 0), entry("make", 30, 2), entry("make", 20, 130), entry("vim x", 900, 0, 1, nil, true), entry("ls", 0.1, nil) })
    Assert.equal(found.totals.count, 5); Assert.equal(found.totals.different, 3)
    Assert.equal(found.totals.judged, 3, "Control-C and an unknown status are no verdict"); Assert.equal(found.totals.failed, 1)
    Assert.truthy(math.abs(found.totals.seconds - 60.1) < 1e-6, "an editor is not time spent waiting")
    Assert.equal(found.rows[1].name, "make"); Assert.equal(found.rows[1].typical, 20); Assert.equal(found.rows[1].failed, 1); Assert.equal(found.rows[1].judged, 2)
  end,

  command_stats_order_by_what_was_asked = function()
    local entries = { entry("often", 1, 0), entry("often", 1, 0), entry("often", 1, 1), entry("slow", 50, 0), entry("edit", 500, 0, 1, nil, true), entry("broken", 2, 1), entry("steady", 30, 0), entry("steady", 30, 0) }
    Assert.equal(names(compute(entries).rows), "often|steady|broken|edit|slow")
    Assert.equal(names(compute(entries, { sort = "slow" }).rows), "slow|steady|broken|often")
    Assert.equal(names(compute(entries, { sort = "failed" }).rows), "broken|often", "as many failures in fewer runs is worse")
    Assert.equal(names(compute(entries, { sort = "time" }).rows), "steady|slow|often|broken")
  end,

  command_stats_keep_to_a_period_and_a_folder = function()
    local entries = { entry("today", 1, 0, 2), entry("yesterday", 1, 0, 20), entry("old", 1, 0, 24 * 8), entry("older", 1, 1, 24 * 40), entry("below", 1, 0, 1, "/work/a"), entry("beside", 1, 0, 1, "/workshop") }
    Assert.equal(names(compute(entries, { period = "day" }).rows), "below|beside|today")
    Assert.equal(compute(entries).totals.count, 4); Assert.equal(compute(entries, { period = "month" }).totals.count, 5); Assert.equal(compute(entries, { period = "all" }).totals.count, 6)
    Assert.equal(names(compute(entries, { period = "day", folder = "/work" }).rows), "below|today")
    Assert.equal(#compute(entries, { folder = "/work" }).folders, 3, "other folders can still be chosen")
  end,

  command_stats_chart_covers_the_period_and_loses_nothing = function()
    local entries = {}
    for index = 0, 399 do entries[index + 1] = entry("x", 1, index % 4 == 0 and 1 or 0, index * 12) end
    for period, bars in pairs({ day = 16, week = 7, month = 30 }) do Assert.equal(#compute(entries, { period = period }).chart, bars, period) end
    for _, period in ipairs(Stats.periods) do
      local found, count, failed, last = compute(entries, { period = period }), 0, 0, 0
      for _, bar in ipairs(found.chart) do Assert.truthy(bar.from > last); count, failed, last = count + bar.count, failed + bar.failed, bar.from end
      Assert.equal(count, found.totals.count, period); Assert.equal(failed, found.totals.failed, period); Assert.truthy(last <= now)
    end
    Assert.equal(#compute({}, { period = "all" }).chart, 7)
  end,

  command_stats_name_the_program_behind_a_command = function()
    for command, program in pairs({ ["git status"] = "git", ["FOO=1 sudo -E /usr/bin/git x"] = "git", ["time make"] = "make", ["./script/build"] = "build", ["(cd x; ls)"] = "cd", ["A=1"] = "A=1" }) do
      Assert.equal(Stats.program(command), program, command)
    end
    Assert.equal(compute({ entry("git a", 1, 0), entry("git b", 1, 0) }, { by = "program" }).rows[1].count, 2)
  end,

  command_stats_window_asks_and_is_answered = function()
    local clock, sent, choice, typed, kept, prompt = 0, {}, nil, {}, nil, true
    local log = Log.new({ path = "/nonexistent/history" })
    local manager = { command_log = log, settings_window = { set = function(_, name, value) kept = name .. "=" .. value; return true end },
      controller = function(_, id) return id == 7 and { adapter = { type_command = function(text) typed[#typed + 1] = text; return prompt end, bring_forward = function() end } } or nil end }
    local view = View.new(manager, { stats_show = function(text, front) sent[#sent + 1] = Json.decode(text); sent[#sent].front = front end, stats_take = function() local now_ = choice; choice = nil; return now_ end }, function() return clock end)
    view:pump(); Assert.equal(#sent, 0)
    log:add({ command = "echo a\necho b", directory = "/work", seconds = 1, status = 0 })
    view:show(7)
    Assert.equal(sent[1].front, true); Assert.equal(sent[1].rows[1].name, "echo a echo b"); Assert.equal(sent[1].mode, "session")
    local function ask(request) choice = request; view:pump(); return sent[#sent] end
    ask("type 1"); Assert.equal(typed[1], "echo a\necho b")
    prompt = false; Assert.truthy(ask("type 1").problem:find("prompt", 1, true))
    Assert.equal(ask("query all failed program /a b").folder, "/a b"); Assert.equal(sent[#sent].sort, "failed")
    ask("keep saved"); Assert.equal(kept, "command-history=saved")
    local count = #sent
    log:add({ command = "ls", directory = "/work", seconds = 1, status = 0 }); view:pump()
    Assert.equal(#sent, count, "at most once a second"); Assert.equal(view:timeout(9), 1)
    clock = 2; view:pump(); Assert.equal(#sent, count + 1); Assert.equal(view:timeout(9), 9)
    ask("clear"); Assert.equal(#log:list(), 0)
    ask("closed"); count = #sent; log:add({ command = "ls", directory = "/work", seconds = 1, status = 0 }); clock = 9; view:pump(); Assert.equal(#sent, count)
  end,
}
