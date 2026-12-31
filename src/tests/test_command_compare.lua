local Assert = require("tests.assert")
local Compare = require("kiwi.app.command_compare")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local TestResults = require("kiwi.app.test_results")

local function marker(value) return "\27]133;" .. value .. "\7" end

-- as zsh does it: B and C arrive together, after the echoed line
local function run(prompt, command, output, status, silent)
  return marker("A") .. prompt .. command .. "\r\n" .. marker("B")
    .. marker(silent and "C" or "C;cmdline_url=" .. command:gsub("[^%w]", function(byte) return ("%%%02X"):format(byte:byte()) end))
    .. output:gsub("\n", "\r\n") .. marker("D;" .. status)
end

local function terminal(...)
  local state = State.new(80, 10, { scrollback_limit = 1000 })
  Parser.new(state):feed(table.concat({ ... }))
  return state
end

local function build(state, id, limit) return Compare.build(state, id, limit or 65536) end

return {
  compare_shows_the_change_since_the_previous_run_across_other_commands = function()
    local state = terminal(run("9:01 $ ", "make test", "one ok 5ms\ntwo ok\n3 failed\n", 1), run("9:02 $ ", "ls", "file\n", 0),
      run("9:03 $ ", "make test", "one ok 7ms\ntwo ok\n2 failed\n", 0))
    local text, _, details = build(state)
    Assert.equal(text, "1 line added, 1 removed, 2 unchanged since the previous run.\n\n  one ok 7ms\n  two ok\n- 3 failed\n+ 2 failed")
    Assert.equal(details.label, "make test")
    Assert.equal(details.exit_status, 0)
    Assert.equal(details.previous_exit_status, 1)
    Assert.equal(details.added, 1)
    Assert.equal(details.removed, 1)
    Assert.equal(details.tones[5], "removed")
    Assert.equal(details.tones[6], "added")
    Assert.equal(details.tones[1], nil)
  end,
  compare_falls_back_to_the_echoed_line_when_the_shell_sends_no_command = function()
    local state = terminal(run("$ ", "make", "a\n", 0, true), run("$ ", "make", "b\n", 0, true))
    Assert.truthy(build(state):find("\n- a\n+ b", 1, true))
    state = terminal(run("9:01 $ ", "make", "a\n", 0, true), run("9:02 $ ", "make", "b\n", 0, true)) -- a clock hides the match
    Assert.equal(build(state), "No earlier run of this command in this pane.")
    state = terminal(marker("A") .. marker("C") .. "a" .. marker("D;0") .. "\r\n" .. marker("A") .. marker("C") .. "b" .. marker("D;0"))
    Assert.equal(assert(state:command_blocks()).rows[1][1], "#2")
    Assert.equal(build(state), "No earlier run of this command in this pane.")
  end,
  compare_follows_the_navigated_command_and_reports_a_missing_one = function()
    local state = terminal(run("$ ", "t", "a\n", 0), run("$ ", "t", "b\n", 0), run("$ ", "t", "c\n", 0))
    state.command_region_navigation = { id = 2 }
    Assert.truthy(build(state):find("\n- a\n+ b", 1, true))
    Assert.truthy(build(state, 3):find("\n- b\n+ c", 1, true))
    local text, reason = build(state, 99)
    Assert.equal(text, nil)
    Assert.equal(reason, "no-completed-output")
    text, reason = build(terminal())
    Assert.equal(text, nil)
    Assert.equal(reason, "no-completed-output")
  end,
  compare_uses_restored_blocks_as_earlier_runs = function()
    local state = terminal(run("$ ", "make", "new\n", 0))
    state.restored_commands = { { label = "make", output = "old", exit_status = 2 } }
    local text, _, details = build(state)
    Assert.truthy(text:find("\n- old\n+ new", 1, true))
    Assert.equal(details.previous_exit_status, 2)
  end,
  compare_explains_why_there_is_nothing_to_show = function()
    Assert.equal(build(terminal(run("$ ", "t", "a\n", 0), run("$ ", "t", "a\n", 0))), "Nothing changed since the previous run.")
    Assert.equal(build(terminal(run("$ ", "t", "a 1s\n", 0), run("$ ", "t", "a 2s\n", 0))),
      "Nothing changed since the previous run, apart from times, dates or addresses.")
    Assert.equal(build(terminal(run("$ ", "true", "", 0), run("$ ", "true", "", 0))), "Nothing changed since the previous run.")
    local many, other = {}, {}
    for index = 1, 300 do many[index], other[index] = "old" .. index, "new" .. index end
    local state = terminal(run("$ ", "t", table.concat(many, "\n"), 0), run("$ ", "t", table.concat(other, "\n"), 0))
    Assert.equal(build(state), "The two runs are too different to compare line by line.")
    Assert.equal(build(state, nil, 1024), "The output is too long to compare (over 1 KiB).")
    state = State.new(80, 4, { scrollback_limit = 4 })
    Parser.new(state):feed(run("$ ", "t", "a\n", 0) .. run("$ ", "ls", ("x\n"):rep(12), 0) .. run("$ ", "t", "b\n", 0))
    Assert.equal(build(state), "The earlier run has scrolled out of this pane's history.")
  end,
  compare_says_when_the_previous_run_was_in_another_directory = function()
    local function at(path) return "\27]7;file://" .. path .. "\7" end
    local state = terminal(at("/a"), run("$ ", "ls", "x\n", 0), at("/a"), run("$ ", "ls", "y\n", 0), at("/b"), run("$ ", "ls", "z\n", 0))
    Assert.equal(build(state, 2):find("The previous run was in", 1, true), nil)
    Assert.truthy(build(state, 3):find("\nThe previous run was in /a\n", 1, true))
  end,
  compare_names_tests_that_newly_fail_and_newly_pass = function()
    local state = terminal(run("$ ", "t", "PASS one\nPASS two\nFAIL three\n", 1), run("$ ", "t", "PASS one\nFAIL two\nPASS three\nFAIL new\n", 1))
    local text, _, details = build(state)
    Assert.truthy(text:find("\nNewly failing (1): two\nNewly passing (1): three\n\n", 1, true))
    Assert.equal(details.tones[2], "removed")
    Assert.equal(details.tones[3], "added")
  end,
  test_results_read_common_runners_and_need_a_clear_result_in_both_runs = function()
    local function changes(old, new)
      local failing = TestResults.changes({ old }, { new })
      local _, passing = TestResults.changes({ new }, { old })
      Assert.equal(failing[1], passing[1])
      return failing[1]
    end
    Assert.equal(changes("--- PASS: TestA (0.00s)", "--- FAIL: TestA (0.10s)"), "TestA")
    Assert.equal(changes("    --- PASS: TestA/sub_1 (0.00s)", "    --- FAIL: TestA/sub_1 (0.00s)"), "TestA/sub_1")
    Assert.equal(changes("test tests::adds ... ok", "test tests::adds ... FAILED"), "tests::adds")
    Assert.equal(changes("t/test_a.py::test_x[a b] PASSED   [ 50%]", "t/test_a.py::test_x[a b] FAILED   [100%]"), "t/test_a.py::test_x[a b]")
    Assert.equal(changes("[gw0] [ 50%] PASSED t.py::test_x", "[gw3] [ 90%] ERROR t.py::test_x"), "t.py::test_x")
    Assert.equal(changes("test_x (mod.Case.test_x) ... ok", "test_x (mod.Case.test_x) ... FAIL"), "test_x (mod.Case.test_x)")
    Assert.equal(changes("Test Case '-[App.T testX]' passed (0.1 seconds).", "Test Case '-[App.T testX]' failed (0.1 seconds)."), "-[App.T testX]")
    Assert.equal(changes("ok 1 - adds # time=1ms", "not ok 2 - adds"), "adds")
    Assert.equal(changes("PASS src/a.test.js", "FAIL src/a.test.js"), "src/a.test.js")
    for _, pair in ipairs({ { "ok 1 - adds # SKIP", "not ok 1 - adds" }, { "test a ... ignored", "test a ... FAILED" }, { "", "FAIL a" } }) do
      Assert.equal(changes(pair[1], pair[2]), nil)
    end
    Assert.equal(#TestResults.changes({ "PASS a", "PASS a" }, { "PASS a", "FAIL a" }), 0) -- one name, two tests
  end,
}
