local Assert = require("tests.assert")
local Json = require("kiwi.json")
local Commands = require("kiwi.app.command_actions")
local Compare = require("kiwi.app.command_compare")
local Parser = require("kiwi.terminal.parser")
local Pin = require("kiwi.app.pin")
local State = require("kiwi.terminal.state")

local function actions(state)
  local seen = { said = {} }
  local clock = 100
  seen.commands = Commands.new({ state = function() return state end, changed = function() end, clock = function() return clock end,
    say = function(kind) seen.said[#seen.said + 1] = kind end,
    open_pin = function(definition, last, bytes)
      if seen.full then return nil, "insufficient-space" end
      seen.definition, seen.last, seen.bytes = definition, last, bytes
      return true
    end })
  return seen
end

return {
  pin_takes_the_command_its_folder_and_its_output = function()
    local state = State.new(40, 10, { command_regions = { clock = function() return 40 end } })
    local parser, seen = Parser.new(state), actions(state)
    Assert.equal(seen.commands:perform("pin-command"), nil)
    local function run(command, output, status, reported)
      parser:feed("\27]133;A\7$ \27]133;B\7" .. command .. "\r\n\27]133;C" .. (reported and ";cmdline_url=" .. Pin.percent(command) or "") .. "\7" .. output .. "\27]133;D;" .. status .. "\7")
    end
    run("make", "x\r\n", 0)
    Assert.equal(seen.commands:perform("pin-command"), nil) -- the shell did not say what ran
    run("make", "x\r\n", 0, true)
    Assert.equal(seen.commands:perform("pin-command"), nil) -- or where
    parser:feed("\27]7;file://elsewhere.example/srv\7")
    run("make", "x\r\n", 0, true)
    Assert.equal(seen.commands:perform("pin-command"), nil)
    parser:feed("\27]7;file:///work/my%20app\7")
    run("make 'a b' && echo 100%", "one\r\n\27[31mtwo\27[0m\r\n", 2, true)
    Assert.truthy(seen.commands:perform("pin-command"))
    Assert.equal(table.concat(seen.said, " "), "pin_none pin_unknown pin_elsewhere pin_elsewhere")
    Assert.equal(seen.definition.command, "make 'a b' && echo 100%"); Assert.equal(seen.definition.directory, "/work/my app")
    Assert.equal(seen.last.status, 2); Assert.near(seen.last.at, os.time() - 60, 2)
    -- The new pane starts with that run, as a command of its own.
    local pane = State.new(40, 10)
    Parser.new(pane):feed(seen.bytes)
    local region = pane.command_regions.regions[1]
    Assert.equal(region.command_text, seen.definition.command); Assert.equal(region.exit_status, 2)
    Assert.equal((pane:command_output(100, region.id)), "one\ntwo\n")
    seen.full = true
    Assert.equal(seen.commands:perform("pin-command"), nil)
    Assert.equal(seen.said[#seen.said], "pin_room")
  end,
  pin_is_a_key_in_command_views = function()
    local CommandView = require("kiwi.app.command_view")
    local state = State.new(60, 10)
    Parser.new(state):feed("\27]7;file:///work\7\27]133;A\7$ \27]133;B\7ls\r\n\27]133;C;cmdline_url=ls\7a.txt\r\nb.txt\r\n\27]133;D;0\7\27]133;A\7$ ")
    local model = CommandView.open(state, nil, { exists = function() return nil end })
    local bytes, reason, follow, region = CommandView.perform(model, "w", 1, { state = state })
    Assert.equal(bytes, nil); Assert.equal(reason, nil); Assert.equal(follow, nil)
    Assert.equal(state.command_regions.by_id[region].command_text, "ls")
  end,
  pin_keeps_a_pause_when_saved = function()
    local pin = Pin.definition("make", "/w")
    Assert.equal(Pin.saved(pin, {}).automatic, true)
    Assert.equal(Pin.saved(pin, { kiwi_pin = "paused" }).automatic, false)
    pin.automatic = false
    Assert.equal(Pin.saved(pin, { kiwi_pin = "watching" }).automatic, true)
    Assert.equal(Pin.saved(pin, { kiwi_pin = "rm -rf /" }).command, "make")
  end,
  pin_summarises_what_changed = function()
    Assert.equal(Compare.summary("ok 1.2 s\n", "ok 3.4 s\n"), nil)
    Assert.equal(Compare.summary("a\nb\n", "a\nc\nd\n")[1][1], "Changed: 2 lines added, 1 removed")
  end,
  pin_definition_survives_json_and_rejects_the_rest = function()
    local pin = assert(Pin.definition("make test", "/work/app"))
    local again = assert(Pin.validate(Json.decode(Json.encode(pin))))
    Assert.equal(again.command, "make test"); Assert.equal(again.directory, "/work/app"); Assert.equal(again.automatic, true)
    pin.automatic = false
    Assert.equal(Pin.validate(Json.decode(Json.encode(pin))).automatic, false)
    Assert.truthy(Pin.definition("make &&\n\tmake test", "/work"))
    for _, bad in ipairs({ { command = "", directory = "/" }, { command = "  ", directory = "/" }, { command = "a\27[2J", directory = "/" },
      { command = "a", directory = "work" }, { command = ("a"):rep(1025), directory = "/" }, { command = "a", directory = "/", automatic = "yes" },
      { command = { "a" }, directory = "/" } }) do
      bad.version = 1
      Assert.equal(Pin.validate(bad), nil)
    end
    Assert.equal(Pin.validate({ version = 2, command = "a", directory = "/" }), nil)
    Assert.equal(Pin.validate(nil), nil)
  end,
  pin_asks_about_what_the_command_views_ask_about = function()
    for _, command in ipairs({ "rm -rf build", "make && rm x", "git reset --hard HEAD~1", "git -C app clean -fd", "sudo docker rm web", "docker rmi x",
      "kubectl delete pod web", "FOO=1 git stash drop", "sh -c 'rm x'", "find . | xargs rm", "git branch -D old", "git tag --delete v1",
      "/bin/rm x", "echo $(rm x)", "kill 12", "brew uninstall jq", "true\nrm x", "git push\n git stash pop" }) do
      Assert.truthy(Pin.risky(command), command)
    end
    for _, command in ipairs({ "make test", "git status", "git diff", "git branch --all", "git branch -v", "git tag", "git log --oneline", "docker ps -a",
      "cargo test", "npm test", "kubectl get pods", "go test ./...", "ls -la", "grep -rn alarm src" }) do
      Assert.equal(Pin.risky(command), false, command)
    end
  end,
  pin_ignores_git_build_output_and_editor_files = function()
    local function names(paths, ignored) return table.concat(Pin.relevant("/w", paths, ignored), " ") end
    Assert.equal(names({ "/w", "/w/.git/index", "/w/a/node_modules/x/y.js", "/w/src/.main.c.swp", "/w/src/main.c~", "/w/src/4913", "/w/.DS_Store", "/else/x" }), "")
    Assert.equal(names({ "/w/src/a.c", "/w/src/a.c", "/w/build/a.o", "/w/target/debug/x" }), "src/a.c")
    local asked
    local function git(paths) asked = table.concat(paths, " "); return { ["logs/run.txt"] = true } end
    Assert.equal(names({ "/w/src/a.c", "/w/build/rules.mk", "/w/logs/run.txt", "/w/.git/HEAD" }, git), "src/a.c build/rules.mk")
    Assert.equal(asked, "src/a.c build/rules.mk logs/run.txt")
    Assert.equal(table.concat(Pin.relevant("/", { "/etc/hosts" }), " "), "etc/hosts")
  end,
  pin_waits_for_quiet_and_runs_once = function()
    local schedule = Pin.Schedule.new({})
    Assert.equal(schedule:wait(0), nil)
    schedule:changed({ "a" }, 10)
    Assert.near(schedule:wait(10), 0.3, 1e-9)
    schedule:changed({ "b" }, 10.2)
    Assert.near(schedule:wait(10.3), 0.2, 1e-9)
    Assert.equal(schedule:begin(10.3), false)
    for step = 1, 20 do schedule:changed({ "b" }, 10.2 + step / 10) end -- never quiet, so it stops waiting
    Assert.equal(schedule:wait(12), 0)
    Assert.truthy(schedule:begin(12))
    schedule:changed({ "c" }, 12.5)
    Assert.equal(schedule:wait(13), nil) -- one run at a time
    schedule:finish(14)
    Assert.near(schedule:wait(14), 1, 1e-9)
    Assert.truthy(schedule:begin(15))
    schedule:finish(16)
    Assert.equal(schedule:wait(99), nil)
  end,
  pin_stops_a_command_that_starts_itself = function()
    local schedule, now, runs = Pin.Schedule.new({}), 0, 0
    schedule:changed({ "src/a" }, now)
    for _ = 1, 20 do
      now = now + 2
      if schedule:begin(now) then
        runs = runs + 1
        schedule:changed({ "out.txt", "log.txt" }, now + 0.5)
        now = now + 1
        schedule:finish(now)
        schedule:changed({ "out.txt" }, now + 0.4) -- reported late
      end
    end
    Assert.equal(runs, 4)
    Assert.equal(schedule.paused, "loop")
    Assert.equal(table.concat(schedule.loop, " "), "log.txt out.txt")
    Assert.truthy(schedule:disown())
    Assert.equal(schedule:changed({ "out.txt" }, now), false)
    schedule:changed({ "src/a" }, now + 5)
    Assert.truthy(schedule:begin(now + 6))
    -- Saves by a person between runs start the count again.
    local steady = Pin.Schedule.new({})
    now = 0
    for _ = 1, 12 do
      steady:changed({ "src/a" }, now)
      Assert.truthy(steady:begin(now + 1))
      steady:changed({ "out.txt" }, now + 1.5)
      steady:finish(now + 2)
      now = now + 10
    end
  end,
  pin_waits_while_paused_or_unsure = function()
    local schedule = Pin.Schedule.new({ automatic = false })
    schedule:changed({ "a" }, 0)
    Assert.equal(schedule:wait(9), nil)
    schedule:toggle()
    Assert.equal(schedule:wait(9), 0) -- what changed meanwhile counts
    schedule:toggle()
    Assert.equal(schedule:begin(9), false)
    local unsure = Pin.Schedule.new({ unsure = true })
    unsure:changed({ "a" }, 0)
    Assert.equal(unsure:begin(9), false)
    unsure:start(true) -- by hand is always allowed
    unsure:finish(10)
    unsure:changed({ "a" }, 20)
    Assert.equal(unsure:begin(30), false)
    unsure.unsure = nil
    Assert.truthy(unsure:begin(30))
  end,
}
