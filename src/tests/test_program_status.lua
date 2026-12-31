local Assert = require("tests.assert")
local Base64 = require("kiwi.terminal.base64")
local Status = require("kiwi.terminal.program_status")
local State = require("kiwi.terminal.state")
local Parser = require("kiwi.terminal.parser")

local function terminal()
  local effects = {}
  local state = State.new(20, 4, { effect_sink = function(kind, value) effects[#effects + 1] = { kind = kind, value = value } end })
  local parser = Parser.new(state)
  local function count(kind)
    local total = 0
    for _, effect in ipairs(effects) do if effect.kind == kind then total = total + 1 end end
    return total
  end
  return state, function(bytes) parser:feed(bytes) end, count
end

local function b64(text) return Base64.encode(text) end

local function apply(status, payload)
  local report, reason = Status.parse(payload)
  if not report then return nil, reason end
  return status:apply(report)
end

return {
  parses_reports_by_the_grammar = function()
    local report = assert(Status.parse("state=blocked:kind=permission:app=terraform:msg=" .. b64("Apply 3 to add?")))
    Assert.equal(report.state, "blocked")
    Assert.equal(report.kind, "permission")
    Assert.equal(report.app, "terraform")
    Assert.equal(report.message, "Apply 3 to add?")
    Assert.equal(report.id, "")
    -- Whitespace around pairs, keys and values is removed; the last repeat wins.
    report = assert(Status.parse(" state = idle : state=working : progress = 40 "))
    Assert.equal(report.state, "working")
    Assert.equal(report.progress, 40)
    -- Padding is optional, and base64 padding stays in the value.
    Assert.equal(assert(Status.parse("state=done:title=" .. b64("ab"):gsub("=", ""))).title, "ab")
    Assert.equal(assert(Status.parse("state=done:title=" .. b64("ab"))).title, "ab")
    Assert.equal(Status.parse("?").query, true)
  end,

  skips_malformed_pairs_and_ignores_unknown_values = function()
    -- A malformed pair is skipped; the rest of the report still applies.
    local report = assert(Status.parse("state=working:Bad=1:nokey:x=has space:progress=7"))
    Assert.equal(report.progress, 7)
    Assert.equal(report.x, nil)
    -- An unknown kind is absent; progress outside 0..100 or on other states is absent.
    Assert.equal(assert(Status.parse("state=blocked:kind=coffee")).kind, nil)
    Assert.equal(assert(Status.parse("state=working:progress=101")).progress, nil)
    Assert.equal(assert(Status.parse("state=done:progress=50")).progress, nil)
    Assert.equal(assert(Status.parse("state=working:kind=auth")).kind, nil)
    -- An app outside its character set is absent.
    Assert.equal(assert(Status.parse("state=idle:app=a,b")).app, nil)
    -- Missing or unknown states and bad ids make the report ignored.
    Assert.equal(select(2, Status.parse("kind=auth")), "ignored")
    Assert.equal(select(2, Status.parse("state=sleeping")), "ignored")
    Assert.equal(select(2, Status.parse("state=WORKING")), "ignored")
    Assert.equal(select(2, Status.parse("state=done:id=")), "ignored")
    Assert.equal(select(2, Status.parse("state=done:id=a//b")), "ignored")
    Assert.equal(select(2, Status.parse("state=done:id=a/b/c/d/e/f/g/h/i")), "ignored")
    Assert.equal(select(2, Status.parse("state=done:id=" .. string.rep("a", 33))), "ignored")
  end,

  discards_oversized_undecodable_and_control_text = function()
    Assert.equal(select(2, Status.parse("state=done:msg=" .. string.rep("A", 2736))), "discarded")
    Assert.equal(select(2, Status.parse("state=done:title=" .. string.rep("A", 260))), "discarded")
    Assert.equal(select(2, Status.parse("state=done:app=" .. string.rep("a", 33))), "discarded")
    Assert.equal(select(2, Status.parse("state=done:msg=" .. b64(string.rep("x", 2049)))), "discarded")
    Assert.equal(select(2, Status.parse("state=done:msg=A")), "discarded")
    Assert.equal(select(2, Status.parse("state=done:msg=a-_b")), "discarded")
    Assert.equal(select(2, Status.parse("state=done:msg=" .. b64("line\nbreak"))), "discarded")
    Assert.equal(select(2, Status.parse("state=done:msg=" .. b64("tab\there"))), "discarded")
    Assert.equal(select(2, Status.parse("state=done:msg=" .. b64("c1 \194\133"))), "discarded")
    Assert.equal(select(2, Status.parse("state=done:msg=" .. b64("\255bad"))), "discarded")
    -- Invisible formatting and direction overrides are removed, not shown.
    Assert.equal(assert(Status.parse("state=done:msg=" .. b64("a\226\128\174b\226\128\139c"))).message, "abc")
  end,

  records_replace_clear_and_inherit_apps = function()
    local status = Status.new()
    assert(apply(status, "state=working:app=deploy"))
    assert(apply(status, "state=working:id=us-east:progress=40"))
    assert(apply(status, "state=blocked:id=eu-west:kind=permission:msg=" .. b64("Deploy to eu-west?")))
    assert(apply(status, "state=working:id=eu-west/db"))
    Assert.equal(status.count, 4)
    local summary = status:summary()
    Assert.equal(summary.state, "blocked")
    Assert.equal(summary.id, "eu-west")
    Assert.equal(summary.app, "deploy")
    Assert.equal(summary.kind, "permission")
    -- Each report replaces its record completely.
    assert(apply(status, "state=done:id=us-east"))
    Assert.equal(status.records["us-east"].progress, nil)
    -- Clearing a record clears what is beneath it, not its parent.
    assert(apply(status, "state=clear:id=eu-west"))
    Assert.equal(status.records["eu-west/db"], nil)
    Assert.equal(status.count, 2)
    Assert.equal(status:summary().state, "working")
    Assert.equal(apply(status, "state=clear:id=missing"), false)
    -- A clear without an id clears everything.
    assert(apply(status, "state=clear"))
    Assert.equal(status.count, 0)
    Assert.equal(status:summary(), nil)
  end,

  prompts_and_exits_drop_running_and_blocked_work = function()
    local status = Status.new()
    assert(apply(status, "state=idle:app=agent"))
    assert(apply(status, "state=working:id=a"))
    assert(apply(status, "state=blocked:id=b:kind=question"))
    assert(apply(status, "state=done:id=c"))
    assert(apply(status, "state=error:id=d"))
    assert(apply(status, "state=done:id=a/child"))
    Assert.equal(status:drop_transient(), true)
    Assert.equal(status.records.a, nil)
    Assert.equal(status.records["a/child"], nil)
    Assert.equal(status.records.b, nil)
    Assert.equal(status.count, 3)
    Assert.equal(status:drop_transient(), false)
  end,

  evicts_the_least_recently_updated_record = function()
    local status = Status.new(3)
    assert(apply(status, "state=working:id=a"))
    assert(apply(status, "state=working:id=b"))
    assert(apply(status, "state=working:id=c"))
    assert(apply(status, "state=done:id=a"))
    assert(apply(status, "state=working:id=d"))
    Assert.equal(status.count, 3)
    Assert.equal(status.records.b, nil)
    assert(status.records.a and status.records.c and status.records.d)
  end,

  indicators_skip_idle_and_seen_results = function()
    local status = Status.new()
    assert(apply(status, "state=idle"))
    Assert.equal(status:summary(true), nil)
    Assert.equal(status:summary().state, "idle")
    assert(apply(status, "state=done:id=job"))
    Assert.equal(status:summary(true).state, "done")
    Assert.equal(status:mark_seen(), true)
    Assert.equal(status:summary(true), nil)
    Assert.equal(status:summary().seen, true)
    Assert.equal(status:mark_seen(), false)
    -- A new report is news again.
    assert(apply(status, "state=error:id=job"))
    Assert.equal(status:summary(true).state, "error")
    local listed = status:list()
    Assert.equal(#listed, 2)
    Assert.equal(listed[1].id, nil)
    Assert.equal(listed[2].id, "job")
  end,

  the_terminal_answers_queries_and_keeps_records_per_pane = function()
    local state, feed, count = terminal()
    feed("\27]7501;?\27\\")
    Assert.equal(table.concat(state:pop_responses()), "\27]7501;?\27\\")
    feed("\27]7501;state=working:app=brew\7")
    Assert.equal(state.program_status:summary().state, "working")
    Assert.equal(count("program_status_changed"), 1)
    feed("\27]7501;state=blocked:kind=auth:app=brew:msg=" .. b64("Password required") .. "\27\\")
    Assert.equal(state.program_status:summary().message, "Password required")
    -- Reports are never echoed back, and a bad one changes nothing.
    feed("\27]7501;state=done:msg=A\7")
    Assert.equal(#state:pop_responses(), 0)
    Assert.equal(state.program_status:summary().state, "blocked")
    feed("\27]7501;state=done:app=brew\7")
    -- A new prompt drops running work but keeps the result.
    feed("\27]7501;state=working:id=next\7")
    feed("\27]133;A\7")
    Assert.equal(state.program_status.records.next, nil)
    Assert.equal(state.program_status:summary().state, "done")
    -- The program exiting drops running work too; a full reset drops everything.
    feed("\27]7501;state=working:id=later\7")
    state:program_exited()
    Assert.equal(state.program_status.records.later, nil)
    feed("\27c")
    Assert.equal(state.program_status.count, 0)
  end,

  progress_reports_are_kept_per_pane_until_cleared = function()
    local state, feed, count = terminal()
    feed("\27]9;4;1;40\7")
    Assert.equal(state.progress_report.state, 1)
    Assert.equal(state.progress_report.progress, 40)
    -- A state without a value keeps the last value.
    feed("\27]9;4;4\7")
    Assert.equal(state.progress_report.state, 4)
    Assert.equal(state.progress_report.progress, 40)
    feed("\27]9;4;0\7")
    Assert.equal(state.progress_report, nil)
    feed("\27]9;4;3\7")
    Assert.equal(state.progress_report.state, 3)
    local before = count("progress_changed")
    state:program_exited()
    Assert.equal(state.progress_report, nil)
    Assert.equal(count("progress_changed"), before + 1)
  end,

  news_is_reported_once_per_change = function()
    local state, feed = terminal()
    local function news(...)
      for _, report in ipairs({ ... }) do feed("\27]7501;" .. report .. "\7") end
      local record = state.program_status:take_news()
      return record and record.state .. (record.id and ":" .. record.id or "") or "none"
    end
    Assert.equal(news("state=working"), "none")
    Assert.equal(news("state=blocked:kind=question"), "blocked")
    Assert.equal(news("state=blocked:kind=question:progress=5"), "none")
    Assert.equal(news("state=blocked:kind=auth"), "blocked")
    -- Finished subtasks stay quiet until nothing else runs; failures do not.
    Assert.equal(news("state=working", "state=done:id=one"), "none")
    Assert.equal(news("state=error:id=two"), "error:two")
    Assert.equal(news("state=done"), "done")
    Assert.equal(news("state=done"), "none")
    -- The same result again is news once the last one was seen.
    state.program_status:mark_seen()
    Assert.equal(news("state=done"), "done")
    -- What needs the user most wins within one read, and cleared work is not news.
    Assert.equal(news("state=blocked:id=a", "state=done:id=b"), "blocked:a")
    Assert.equal(news("state=error:id=c", "state=clear:id=c"), "none")
  end,
}
