local Agents = require("kiwi.app.agents")
local Tuning = require("kiwi.tuning")
local Assert = require("tests.assert")
local Terminal = require("kiwi.session.terminal")

-- One window for each entry of `layout`, holding that many panes.
local function world(layout)
  local w = { now = 1000, panes = {}, log = {}, prompts = {}, looked = {} }
  w.manager = { controllers = {} }
  for window, count in ipairs(layout) do
    local panes = {}
    for index = 1, count do
      local id = #w.panes + 1
      local pty = { bytes_read = 0, sent = {}, foreground = false }
      function pty:is_foreground() return self.foreground end
      function pty:enqueue(bytes) self.sent[#self.sent + 1] = bytes; return not self.full end
      w.panes[id] = { session = { terminal = Terminal.new({ columns = 80, rows = 12 }), pty = pty } }
      panes[index] = w.panes[id]
    end
    w.manager.controllers[window] = { adapter = {
      workspace = function() return { panes = panes } end, looked_at = function() return w.looked[window] end,
      focus_pane = function(id) w.log[#w.log + 1] = window .. ":" .. id; return true end,
      bring_forward = function() w.log[#w.log + 1] = "forward " .. window end } }
  end
  w.agents = Agents.new(w.manager, { clock = function() return w.now end, wall = function() return w.now + 1e9 end,
    awake = function(on) w.awake = on; w.log[#w.log + 1] = "awake " .. tostring(on) end,
    prompted = function(track) w.prompts[#w.prompts + 1] = track.id end })
  function w.report(id, text, app)
    w.panes[id].session.terminal:write("\27]7501;state=" .. text .. ":app=" .. (app or "claude-code") .. "\27\\")
    w.panes[id].session.pty.bytes_read = w.panes[id].session.pty.bytes_read + 40
  end
  function w.step(seconds) w.now = w.now + (seconds or 0); w.agents:update() end
  function w.track(id) return w.agents.by_session[w.panes[id].session] end
  function w.token(id) return w.agents:token(w.panes[id].session) end
  function w.take() local log = table.concat(w.log, ", "); w.log = {}; return log end
  return w
end
local menu = "\27[H\27[2JProceed?\r\n ❯ 1. Yes\r\n   2. No"

return {
  agents_time_what_each_pane_did = function()
    local w = world({ 2 })
    w.step()
    Assert.equal(#w.agents.tracks, 0) -- ordinary shells are not tracked
    w.report(1, "working"); w.step()
    w.report(1, "blocked:kind=permission"); w.step(60)
    w.report(1, "working"); w.step(30)
    w.report(1, "done"); w.step(10)
    w.step(100)
    local track = w.track(1)
    Assert.equal(track.app, "claude-code"); Assert.equal(track.phase, "done")
    Assert.equal(track.totals.working, 70); Assert.equal(track.totals.blocked, 30); Assert.equal(track.totals.done, 0) -- still going
    Assert.equal(#track.spans, 4); Assert.equal(track.spans[2].finish - track.spans[2].start, 30)
    Terminal.state(w.panes[1].session.terminal).program_status:mark_seen()
    w.step()
    Assert.equal(track.phase, "idle"); Assert.equal(track.totals.done, 100) -- until it was looked at
  end,

  agents_report_each_new_prompt_once = function()
    local w = world({ 1 })
    w.report(1, "idle"); w.step()
    w.report(1, "working"); w.step(1)
    w.report(1, "working:progress=40"); w.step(1)
    w.report(1, "blocked:kind=question"); w.step(1)
    w.report(1, "working"); w.step(1) -- the same task goes on after an answer
    Assert.equal(#w.prompts, 1)
    w.report(1, "done"); w.step(1)
    w.report(1, "working"); w.step(1)
    Assert.equal(#w.prompts, 2)
  end,

  agents_show_the_pane_that_waited_longest = function()
    local w = world({ 2, 2 })
    Assert.equal(w.agents:show_waiting(), nil)
    w.report(4, "done"); w.step(1)
    w.report(2, "error"); w.step(1)
    w.report(3, "blocked:kind=question"); w.step(1)
    w.report(1, "blocked:kind=permission"); w.step(1)
    w.agents:show_waiting(); Assert.equal(w.take(), "2:1, forward 2") -- pane 3: blocked, and before pane 1
    w.looked[2] = w.panes[3].session
    w.agents:show_waiting(); Assert.equal(w.take(), "1:1, forward 1") -- pressing again goes on
    w.report(3, "working"); w.report(1, "working"); w.step(1)
    w.agents:show_waiting(); Assert.equal(w.take(), "1:2, forward 1") -- then failures, then results
    w.report(2, "working"); w.step(1)
    w.agents:show_waiting(); Assert.equal(w.take(), "2:2, forward 2")
    w.report(4, "working"); w.step(1)
    local shown, reason = w.agents:show_waiting()
    Assert.equal(shown, nil); Assert.equal(reason, "no pane is waiting for you"); Assert.equal(w.take(), "")
  end,

  agents_give_an_answer_only_to_the_question_it_was_written_for = function()
    local w = world({ 1 })
    local pty = w.panes[1].session.pty
    w.panes[1].session.terminal:write(menu); w.report(1, "blocked:kind=permission"); w.step()
    local first = w.token(1)
    Assert.truthy(w.agents:answer(first, "yes")); Assert.equal(table.concat(pty.sent), "1")
    w.report(1, "working")
    local sent, reason = w.agents:answer(first, "yes") -- a second click, before the next turn
    Assert.equal(sent, nil); Assert.equal(reason, "that question is no longer open"); Assert.equal(#pty.sent, 1)
    w.report(1, "blocked:kind=permission") -- the next question, which looks the same
    Assert.equal(w.agents:answer(first, "yes"), nil); Assert.equal(#pty.sent, 1)
    Assert.truthy(w.token(1) ~= first)
    w.report(1, "working"); w.report(1, "blocked:kind=permission") -- within one turn
    local second = w.token(1)
    Assert.equal(w.agents:answer(second, "yes"), nil); Assert.equal(#pty.sent, 1)
    Assert.truthy(w.agents:answer(w.token(1), "no")); Assert.equal(pty.sent[2], "2")
  end,

  agents_never_answer_a_shell_or_an_ended_program = function()
    local w = world({ 1 })
    local pty = w.panes[1].session.pty
    w.report(1, "blocked:kind=question"); w.step()
    pty.foreground = true
    local sent, reason = w.agents:answer(w.token(1), "rm -rf x")
    Assert.equal(sent, nil); Assert.equal(reason, "a shell would run the answer as a command")
    Assert.equal(w.take(), "1:1, forward 1") -- the user sees why nothing happened
    pty.foreground, pty.eof = false, true
    Assert.equal(w.agents:answer(w.token(1), "x"), nil)
    pty.eof, pty.full = false, true
    Assert.equal(select(2, w.agents:answer(w.token(1), "x")), "the program is not reading input")
    Assert.equal(w.agents:answer(nil, "x"), nil)
    Assert.equal(#pty.sent, 1) -- only the refused one
    Terminal.state(w.panes[1].session.terminal):program_exited()
    w.step()
    Assert.equal(w.token(1), nil)
  end,

  agents_keep_the_mac_awake_only_while_one_works = function()
    local w = world({ 2 })
    w.report(1, "working"); w.step()
    Assert.equal(w.awake, nil) -- off
    w.agents.keep_awake = true
    w.step(); Assert.equal(w.awake, true); Assert.equal(w.agents:timeout(math.huge), Tuning.keep_awake_quiet_minutes * 60)
    w.report(2, "working"); w.report(1, "blocked:kind=question"); w.step(5); Assert.equal(w.awake, true)
    w.report(2, "done"); w.step(5); Assert.equal(w.awake, false)
    Assert.equal(w.agents:timeout(math.huge), math.huge)
    w.report(1, "working"); w.step(1); Assert.equal(w.awake, true)
    w.step(Tuning.keep_awake_quiet_minutes * 60 - 1); Assert.equal(w.awake, true)
    w.step(1); Assert.equal(w.awake, false) -- it has printed nothing for ten minutes
    w.panes[1].session.pty.bytes_read = 1e6; w.step(1); Assert.equal(w.awake, true)
    w.agents.keep_awake = false; w.step(); Assert.equal(w.awake, false)
    w.agents.keep_awake = true; w.step(); Assert.equal(w.awake, true)
    w.manager.controllers = {}; w.step(); Assert.equal(w.awake, false)
    Assert.equal(w.take(), "awake true, awake false, awake true, awake false, awake true, awake false, awake true, awake false")
  end,

  agents_keep_closed_panes_in_the_timeline_within_bounds = function()
    local w = world({ 1 })
    w.report(1, "working"); w.step(); w.step(20)
    local track, controllers = w.track(1), w.manager.controllers
    w.manager.controllers = {}; w.step(5)
    Assert.truthy(track.closed); Assert.equal(track.totals.working, 25); Assert.equal(track.phase, nil)
    w.manager.controllers = controllers; w.step(5) -- Undo Close
    Assert.equal(track.closed, nil); Assert.equal(track.phase, "working"); Assert.equal(track.totals.working, 25)
    for _ = 1, Agents.maximum_spans do w.report(1, "idle"); w.step(1); w.report(1, "working"); w.step(1) end
    Assert.equal(#track.spans, Agents.maximum_spans)
    Assert.equal(track.totals.idle, Agents.maximum_spans); Assert.equal(track.totals.working, 26 + Agents.maximum_spans - 1)
    w = world({ Agents.maximum_tracks + 3 })
    for id = 1, Agents.maximum_tracks + 3 do w.report(id, "working") end
    w.step(); Assert.equal(#w.agents.tracks, Agents.maximum_tracks)
  end,
}
