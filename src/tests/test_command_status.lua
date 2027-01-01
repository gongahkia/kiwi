local Actions = require("kiwi.terminal.actions")
local Assert = require("tests.assert")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local Status = require("kiwi.terminal.command_status")
local Timer = require("kiwi.app.command_timer")

local function session(columns, rows, options)
  local clock = { now = 100 }
  options = options or {}
  options.command_regions = { clock = function() return clock.now end, limit = options.limit }
  local state = State.new(columns or 40, rows or 10, options)
  local parser = Parser.new(state)
  local shell = { state = state, clock = clock, regions = state.command_regions }
  function shell.feed(text) parser:feed(text) end
  function shell.start(line, encoded)
    parser:feed("\27]133;A\7$ " .. line .. "\r\n\27]133;B\7\27]133;C" .. (encoded and ";cmdline_url=" .. encoded or "") .. "\7")
  end
  function shell.finish(seconds, status) clock.now = clock.now + seconds; parser:feed("\27]133;D;" .. status .. "\7") end
  function shell.run(line, seconds, status, encoded) shell.start(line, encoded); shell.finish(seconds, status) end
  return shell
end

local function kinds(marks)
  local names = {}
  for index, mark in ipairs(marks) do names[index] = mark.kind .. "@" .. mark.y end
  return table.concat(names, " ")
end

return {
  command_status_names_times_and_ranks_commands = function()
    local shell, history = session(), Status.new_history()
    Assert.equal(Status.current(shell.regions, 0, history), nil)
    shell.feed("\27]7;file:///work\7")
    shell.run("false", 2, 1, "false%3B%20x")
    shell.feed("\27]133;A\7$ \r\n\27]133;D;0\7") -- an empty line runs nothing
    shell.start("make  all")
    shell.clock.now = shell.clock.now + 3
    Assert.truthy(Status.observe(shell.state, history))
    Assert.equal(Status.observe(shell.state, history), false)
    local running = Status.running(shell.regions)
    Assert.equal(running.title, "$ make  all") -- read off the screen, with its prompt
    Assert.equal(running.directory, "file:///work")
    Assert.equal(Status.elapsed(running, shell.clock.now), 3)
    local failure = Status.last(shell.regions, "failed")
    Assert.equal(failure.title, "false; x")
    Assert.equal(Status.elapsed(failure), 2)
    Assert.equal(shell.state.shell.events[4].command, nil)
    Assert.equal(Status.last(shell.regions), failure)
    Assert.equal(Status.current(shell.regions, shell.clock.now, history).outcome, "running")
    shell.feed("\27[?1049h")
    Status.observe(shell.state, history)
    Assert.equal(Status.timer(Status.current(shell.regions, 999, history), 5), nil) -- an editor is not timed
  end,

  command_status_ignores_unusable_reported_command_lines = function()
    for _, encoded in ipairs({ "%zz", "%00", "%ff", string.rep("a", 1025), "" }) do
      local shell = session()
      shell.start("typed", encoded)
      Status.observe(shell.state, Status.new_history())
      Assert.equal(Status.running(shell.regions).title, "$ typed")
    end
    local shell = session()
    shell.start("typed", "a%0Ab%1B%5B31m")
    Status.observe(shell.state, Status.new_history())
    Assert.equal(Status.running(shell.regions).title, "a b [31m")
  end,

  command_status_estimates_from_enough_successful_runs_of_the_same_line_and_directory = function()
    local shell, history = session(), Status.new_history()
    local function estimate()
      Status.observe(shell.state, history)
      return Status.current(shell.regions, shell.clock.now, history).estimate
    end
    shell.feed("\27]7;file:///work\7")
    shell.run("make", 100, 0, "make"); Assert.equal(estimate(), nil)
    shell.run("make", 1, 2, "make") -- failures teach nothing
    shell.run("make", 140, 0, "make"); Assert.equal(estimate(), nil)
    shell.run("make", 900, 0, "make"); Assert.equal(estimate(), 140)
    shell.start("make", "make"); Assert.equal(estimate(), 140)
    shell.finish(120, 0); Assert.equal(estimate(), 130)
    shell.start("make x", "make%20x"); Assert.equal(estimate(), nil)
    shell.finish(1, 0)
    shell.feed("\27]7;file:///other\7")
    shell.start("make", "make"); Assert.equal(estimate(), nil)
  end,

  command_status_history_is_bounded_and_drops_the_least_recent = function()
    local history = Status.new_history(2)
    for _ = 1, 3 do history:add("a", 1) end
    for _ = 1, 3 do history:add("b", 2) end
    history:add("a", 1); history:add("c", 3)
    Assert.equal(history.count, 2)
    Assert.equal(history:estimate("a"), 1); Assert.equal(history:estimate("b"), nil)
    for _ = 1, 20 do history:add("a", 9) end
    Assert.equal(#history.entries.a, Status.sample_limit)
  end,

  command_status_timer_says_when_its_text_changes = function()
    local function timer(outcome, elapsed, estimate) return Status.timer({ outcome = outcome, elapsed = elapsed, estimate = estimate }, 5) end
    local function check(expected_text, expected_wait, text, wait)
      Assert.equal(text, expected_text)
      if expected_wait then Assert.truthy(math.abs(wait - expected_wait) < 1e-6) else Assert.equal(wait, nil) end
    end
    check(nil, 3.5, timer("running", 1.5))
    check("0:07", 0.75, timer("running", 7.25))
    check("1:12 of about 2:30", 1, timer("running", 72, 151.4))
    check("0:07 of about 0:42", 1, timer("running", 7, 41.8))
    check("3:10, usually about 2:30", 1, timer("running", 190, 150))
    check("1h 05m", 55, timer("running", 3905))
    check("Took 1:12", nil, timer("succeeded", 72.9))
    check("Took 7.5 s", nil, timer("unknown", 7.5))
    check("Failed after 42 s", nil, timer("failed", 42))
    check(nil, nil, timer("succeeded", 4))
    check(nil, nil, Status.timer(nil, 5))
  end,

  command_map_places_commands_at_their_history_and_drops_evicted_ones = function()
    local shell = session(20, 5, { scrollback_limit = 15 })
    shell.run("a", 1, 0)
    shell.feed(string.rep("\r\n", 7))
    shell.run("b", 1, 3)
    shell.feed("\r\n")
    shell.start("c")
    -- a is on row 1, b on row 9 and c on row 11 of 12.
    Assert.equal(shell.state.scrollback:size() + 5, 12)
    Assert.equal(kinds(Status.marks(shell.state, 120)), "succeeded@0 failed@80 running@100")
    Assert.equal(kinds(Status.marks(shell.state, 3)), "")
    shell.feed(string.rep("\r\n", 12))
    Assert.equal(kinds(Status.marks(shell.state, 200)), "failed@40 running@60")
    shell.feed("\27[?1049h")
    Assert.equal(#Status.marks(shell.state, 200), 0)
    shell.feed("\27[?1049l\27c")
    Assert.equal(#Status.marks(shell.state, 200), 0)
  end,

  command_map_keeps_failures_when_commands_share_a_place = function()
    local shell = session(20, 4, { scrollback_limit = 2000 })
    for index = 1, 200 do shell.run("x", 1, index == 50 and 1 or 0); shell.feed("\r\n") end
    local marks = Status.marks(shell.state, 40)
    Assert.equal(#marks, 10)
    local failed, total = 0, 0
    for _, mark in ipairs(marks) do total = total + mark.count; if mark.kind == "failed" then failed = failed + 1 end end
    Assert.equal(failed, 1); Assert.equal(total, 200)
    shell.run("x", 1, 1); shell.start("x") -- the running command does not hide the failure before it
    Assert.truthy(kinds(Status.marks(shell.state, 40)):find("failed@32 running@36", 1, true))
  end,

  command_map_click_scrolls_to_the_command_and_continues_prompt_navigation = function()
    local shell = session(20, 4)
    shell.run("first", 1, 0); shell.feed("\r\n")
    shell.run("second", 1, 1); shell.feed(string.rep("\r\n", 20))
    Assert.truthy(shell.state:reveal_command(2))
    Assert.equal(shell.state:visible_row(0).cells[2].glyph, "s")
    Assert.equal(assert(shell.state:navigate_command_region("prompt", "backward")).id, 1)
    Assert.equal(shell.state:reveal_command(99), false)
    shell.feed("\27[?1049h")
    Assert.equal(shell.state:reveal_command(1), false)
  end,

  command_timer_reports_a_command_once_whoever_looks_first = function()
    local state, heard = State.new(20, 3), {}
    local terminal = { _state = state, assert_open = function() end }
    local timer = Timer.new({}, Status.new_history(), function(region) heard[#heard + 1] = region.exit_status end)
    Parser.new(state):feed("\27]133;A\a$ \27]133;B\amake\r\n\27]133;C\a\27]133;D;3\a")
    timer:observe(state) -- the title is asked first for the pane in front
    timer:step({ { session = { terminal = terminal } } }, state, {}, 1, true)
    Assert.equal(table.concat(heard, ","), "3")
  end,

  command_timer_wakes_only_for_a_visible_running_command = function()
    local shell, texts, covered = session(), {}, false
    local window = { set_subtitle = function(_, text) texts[#texts + 1] = text end, is_covered = function() return covered end }
    local terminal = { _state = shell.state, assert_open = function() end }
    local panes, configuration = { { session = { terminal = terminal } } }, { command_timer = true, command_timer_after = 5 }
    local timer = Timer.new(window, Status.new_history())
    local function step(visible) timer:step(panes, shell.state, configuration, shell.clock.now, visible ~= false); return timer.due and timer.due - shell.clock.now end
    Assert.equal(step(), nil)
    shell.start("make"); Assert.equal(step(), 5); Assert.equal(#texts, 0)
    shell.clock.now = shell.clock.now + 6
    Assert.equal(step(), 1); Assert.equal(texts[1], "0:06")
    step(); Assert.equal(#texts, 1)
    Assert.equal(step(false), nil)
    covered = true; Assert.equal(step(), Timer.covered_seconds)
    covered = false; configuration.command_timer = false
    Assert.equal(step(), nil); Assert.equal(texts[2], "")
    configuration.command_timer = true
    shell.finish(66, 0)
    Assert.equal(step(), nil); Assert.equal(texts[3], "Took 1:12")
    shell.start("ls"); step(); Assert.equal(texts[4], "")
  end,
}
