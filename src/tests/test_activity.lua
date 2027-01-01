local Assert = require("tests.assert")
local Activity = require("kiwi.app.activity")
local State = require("kiwi.terminal.state")
local Parser = require("kiwi.terminal.parser")

local function pane(...)
  local state = State.new(20, 4)
  local parser = Parser.new(state)
  for _, sequence in ipairs({ ... }) do parser:feed(sequence) end
  return state
end

return {
  badges_put_what_needs_the_user_first = function()
    Assert.equal(Activity.badge({ pane() }), "")
    Assert.equal(Activity.badge({ pane("\27]7501;state=idle\7") }), "")
    Assert.equal(Activity.badge({ pane("\27]7501;state=working\7") }), "⋯ ")
    Assert.equal(Activity.badge({ pane("\27]7501;state=working:progress=42\7") }), "42% ")
    Assert.equal(Activity.badge({ pane("\27]7501;state=done\7") }), "✓ ")
    -- Across a tab's panes, blocked beats error beats running beats done.
    local tab = { pane("\27]7501;state=done\7"), pane("\27]7501;state=working\7"),
      pane("\27]7501;state=blocked:kind=permission:progress=10\7") }
    Assert.equal(Activity.badge(tab), "⚠ 10% ")
    Assert.equal(Activity.badge({ pane("\27]7501;state=working\7"), pane("\27]7501;state=error\7") }), "✕ ")
  end,

  a_tab_mark_says_who_is_working_and_replaces_the_title_symbol = function()
    local agent = pane("\27]7501;state=working:app=claude-code\7")
    local kind, progress, record = Activity.mark({ pane(), agent })
    Assert.equal(kind, "working"); Assert.equal(progress, nil)
    Assert.equal(Activity.mark_text(kind, progress, record, "09:12"), "Claude Code is working, since 09:12")
    Assert.equal(Activity.badge({ agent }, true), "")
    Assert.equal(Activity.badge({ pane("\27]9;4;1;30\7") }, false, true), "") -- the line along the top shows these
    Assert.equal(Activity.badge({ pane("\27]9;4;2\7") }, false, true), "")
    Assert.equal(Activity.badge({ pane("\27]7501;state=working\7") }, false, true), "")
    Assert.equal(Activity.badge({ pane("\27]7501;state=blocked\7") }, false, true), "⚠ ")
    Assert.equal(Activity.badge({ pane("\27]7501;state=done\7") }, false, true), "✓ ")
    kind, progress, record = Activity.mark({ agent, pane("\27]7501;state=blocked:kind=permission:app=claude-code\7") })
    Assert.equal(Activity.mark_text(kind, progress, record), "Claude Code needs your permission")
    Assert.equal(Activity.mark({ pane("\27]9;4;4;5\7") }), "paused")
    Assert.equal(Activity.mark_text(Activity.mark({ pane("\27]9;4;1;30\7") })), "A program is working, 30%")
    Assert.equal(Activity.mark({ pane() }), nil)
  end,
  badges_fall_back_to_osc_9_4_progress = function()
    Assert.equal(Activity.badge({ pane("\27]9;4;1;30\7") }), "30% ")
    Assert.equal(Activity.badge({ pane("\27]9;4;3\7") }), "⋯ ")
    Assert.equal(Activity.badge({ pane("\27]9;4;2;80\7") }), "✕ 80% ")
    Assert.equal(Activity.badge({ pane("\27]9;4;4;5\7") }), "‖ 5% ")
    -- An error anywhere in the tab is shown over plain progress.
    Assert.equal(Activity.badge({ pane("\27]9;4;1;30\7"), pane("\27]9;4;2\7") }), "✕ ")
    -- Program status wins over progress.
    Assert.equal(Activity.badge({ pane("\27]9;4;1;30\7", "\27]7501;state=done\7") }), "✓ ")
  end,

  status_events_keep_their_own_kind_when_a_program_reports_one = function()
    local Schema = require("kiwi.app.control_schema")
    local fields = Activity.event_fields(pane("\27]7501;state=blocked:kind=question:app=agent\7"))
    Assert.equal(fields.blocked_kind, "question")
    -- A field named like the event's envelope would replace it.
    for _, reserved in ipairs({ "kind", "sequence", "window_id", "pane_id" }) do Assert.equal(fields[reserved], nil) end
    for _, spec in ipairs(Schema.events) do
      for _, field in ipairs(spec.fields) do Assert.truthy(field.name ~= "kind" and field.name ~= "sequence", spec.name) end
    end
  end,

  seen_results_leave_the_badge = function()
    local state = pane("\27]7501;state=done\7")
    Assert.equal(Activity.badge({ state }), "✓ ")
    state.program_status:mark_seen()
    Assert.equal(Activity.badge({ state }), "")
    Assert.equal(Activity.status(state).state, "done")
    Assert.equal(Activity.progress(pane("\27]9;4;1;7\7")).state, "normal")
  end,

  attention_counts_panes_that_wait_for_the_user = function()
    local done = pane("\27]7501;state=done\7")
    local states = { pane(), pane("\27]7501;state=working\7"), pane("\27]7501;state=blocked\7"), done, pane("\27]9;4;2;5\7") }
    Assert.equal(Activity.attention(states), 2)
    done.program_status:mark_seen()
    Assert.equal(Activity.attention(states), 1)
  end,

  alert_text_is_one_bounded_line = function()
    Assert.equal(Activity.alert_text({ state = "done" }, 100), "A program finished")
    Assert.equal(Activity.alert_text({ state = "error", app = "brew", title = "Upgrade", message = "" }, 100), "brew failed: Upgrade")
    Assert.equal(Activity.alert_text({ state = "blocked", kind = "auth" }, 100), "A program needs you to sign in")
    local long = Activity.alert_text({ state = "done", app = "a", message = ("é"):rep(50) }, 30)
    Assert.truthy(#long <= 30)
    Assert.equal(long, "a finished: " .. ("é"):rep(7) .. "…")
  end,
}
