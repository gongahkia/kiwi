local Assert = require("tests.assert")
local Reply = require("kiwi.app.agent_reply")
local Terminal = require("kiwi.session.terminal")

-- As Claude Code 2.1.353 draws it (recorded 2027-01-01).
local claude = table.concat({
  "   touch /tmp/made-by-agent", " ╌╌╌╌╌╌╌╌╌╌╌", "  Do you want to proceed?", "  ❯ 1. Yes",
  "    2. Yes, and always allow access to", "       /private/tmp/agent from this project",
  "    3. Yes, and switch to auto mode · auto mode handles these prompts for you", "    4. No", "", "  tab to amend · esc to cancel" }, "\n")
local boxed = "│ Allow command?            │\n│ › 1. Yes, proceed (y)     │\n│   2. No, and tell it why  │"

local function screen(text, columns)
  local terminal = Terminal.new({ columns = columns or 100, rows = 20 })
  terminal:write((text:gsub("\n", "\r\n")))
  return terminal
end
local function bytes(text, record, answer) return Reply.bytes(Terminal.state(screen(text)), record, answer) end
local permission, question, done = { state = "blocked", kind = "permission" }, { state = "blocked", kind = "question" }, { state = "done" }

return {
  agent_reply_reads_the_choices_on_the_screen = function()
    local options = Reply.options(claude)
    Assert.equal(#options, 4); Assert.equal(options[1], "Yes"); Assert.equal(options[4], "No")
    Assert.truthy(options[2]:find("always allow", 1, true))
    options = Reply.options(boxed)
    Assert.equal(#options, 2); Assert.equal(options[2]:match("^No, and tell it why"), "No, and tell it why")
    Assert.equal(#Reply.options("  1) one\n> 2) two\n  3) three"), 3) -- the pointer may be on any line
  end,

  agent_reply_ignores_lists_that_are_not_a_menu = function()
    Assert.equal(Reply.options("Steps:\n 1. build\n 2. test\n"), nil) -- no pointer
    Assert.equal(Reply.options("> 1. only one"), nil)
    Assert.equal(Reply.options("> 2. starts late\n  3. so unsure"), nil)
    Assert.equal(Reply.options("❯ 1. [ ] lint\n  2. [x] test"), nil) -- a number would only tick a box
    Assert.equal(Reply.options("❯ 1. ☐ lint\n  2. ☑ test"), nil)
    Assert.equal(Reply.options(""), nil)
    local old_and_new = "❯ 1. Old\n  2. Older\n\n\n\n\n\n" .. claude
    Assert.equal(Reply.options(old_and_new)[1], "Yes") -- the lowest menu is the live one
  end,

  agent_reply_matches_an_answer_to_one_choice = function()
    local options = Reply.options(claude)
    for answer, number in pairs({ ["1"] = 1, ["4"] = 4, yes = 1, Yes = 1, no = 4, No = 4, ["yes, and switch to auto mode"] = 3 }) do
      Assert.equal(Reply.choose(options, answer), number, answer)
    end
    for _, answer in ipairs({ "5", "9", "0", "maybe", "y", "n", "Yes, and", "nope", "12" }) do Assert.equal(Reply.choose(options, answer), nil, answer) end
    Assert.equal(Reply.choose(Reply.options(boxed), "no"), 2)
    Assert.equal(Reply.choose(Reply.options(boxed), "yes"), 1)
    Assert.equal(Reply.choose({ "North", "Not now" }, "no"), nil) -- only whole words
  end,

  agent_reply_sends_one_key_for_a_choice_and_nothing_when_unsure = function()
    Assert.equal(bytes(claude, permission, "yes"), "1")
    Assert.equal(bytes(claude, permission, " 4 \n"), "4")
    local sent, reason = bytes(claude, permission, "do it, but delete 1 file")
    Assert.equal(sent, nil); Assert.equal(reason, "the answer is not one of the choices")
    sent, reason = bytes("working on it", permission, "yes")
    Assert.equal(sent, nil); Assert.equal(reason, "the choices are not on the screen")
    sent, reason = bytes("Password:", { state = "blocked", kind = "auth" }, "hunter2")
    Assert.equal(sent, nil); Assert.equal(reason, "signing in needs the pane itself")
    Assert.equal(bytes(claude, permission, "   "), nil)
    Assert.equal(bytes("Which one?", question, ("x"):rep(Reply.maximum_bytes + 1)), nil)
  end,

  agent_reply_types_free_text_as_one_paste = function()
    Assert.equal(bytes("Which port?", question, "8080"), "8080\r")
    Assert.equal(bytes("All done. Shall I go on?\27[?2004h", done, "go on"), "\27[200~go on\27[201~\r")
    -- Nothing in an answer can press a key, end the paste or start another line.
    Assert.equal(bytes("Which port?\27[?2004h", question, "a\27[201~\rrm\3 b\194\155c"), "\27[200~a [201~ rm  b c\27[201~\r")
  end,
}
