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

  seen_results_leave_the_badge = function()
    local state = pane("\27]7501;state=done\7")
    Assert.equal(Activity.badge({ state }), "✓ ")
    state.program_status:mark_seen()
    Assert.equal(Activity.badge({ state }), "")
    Assert.equal(Activity.status(state).state, "done")
    Assert.equal(Activity.progress(pane("\27]9;4;1;7\7")).state, "normal")
  end,
}
