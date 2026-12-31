local Assert = require("tests.assert")
local Parser = require("kiwi.terminal.parser")
local PromptClick = require("kiwi.input.prompt_click")
local SelectionPointer = require("kiwi.input.selection_pointer")
local State = require("kiwi.terminal.state")

-- `typed` arrives after the first key, which marks where the input starts.
local function prompt(typed, columns, marker)
  local state = State.new(columns or 20, 4)
  local parser = Parser.new(state)
  parser:feed("\27]133;" .. (marker or "A") .. "\7$ ")
  PromptClick.note_input(state)
  parser:feed(typed)
  return state, parser
end

local function sent(state, row, column)
  local bytes, times = PromptClick.bytes(state, row, column)
  return bytes and bytes:rep(times or 1)
end

return {
  prompt_click_sends_one_arrow_per_character = function()
    local state, parser = prompt("echo hi")
    Assert.equal(sent(state, 0, 7), ("\27[D"):rep(2))
    Assert.equal(sent(state, 0, 0), ("\27[D"):rep(7)) -- the prompt itself is not input
    Assert.equal(sent(state, 0, 9), nil)
    Assert.equal(sent(state, 0, 15), nil) -- nothing typed there
    Assert.equal(sent(state, 1, 3), nil)
    parser:feed("\27[?1h\27[5D")
    Assert.equal(sent(state, 0, 6), ("\27OC"):rep(2))
    Assert.equal(sent(state, 0, 19), ("\27OC"):rep(5))
  end,
  prompt_click_counts_wide_characters_once_and_follows_wrapped_lines = function()
    local state, parser = prompt("a日本b")
    Assert.equal(sent(state, 0, 4), ("\27[D"):rep(3)) -- the right half of 日
    state = prompt("abcdefghijkl", 6)
    Assert.equal(state.primary.rows[0].wrapped, true)
    Assert.equal(sent(state, 0, 3), ("\27[D"):rep(11))
    parser = Parser.new(state)
    parser:feed("\27[1;4H")
    Assert.equal(sent(state, 1, 2), ("\27[C"):rep(5))
  end,
  prompt_click_does_not_accept_a_suggestion = function()
    for _, style in ipairs({ "\27[90m", "\27[2m" }) do
      local state = prompt("git " .. style .. "status\27[0m\27[6D")
      Assert.equal(sent(state, 0, 10), nil)
      Assert.equal(sent(state, 0, 3), ("\27[D"):rep(3))
    end
  end,
  prompt_click_passes_the_click_to_a_shell_that_asked = function()
    Assert.equal(sent(prompt("echo", 20, "A;click_events=1"), 0, 3), "\27[<0;4;1M")
  end,
  prompt_click_needs_an_open_prompt_on_screen = function()
    local state, parser = prompt("sleep 5")
    parser:feed("\27]133;C\7")
    Assert.equal(sent(state, 0, 3), nil)
    state, parser = prompt("vi")
    parser:feed("\27[?1049h")
    Assert.equal(sent(state, 0, 2), nil)
    state = State.new(20, 4)
    Parser.new(state):feed("$ no markers")
    PromptClick.note_input(state)
    Assert.equal(sent(state, 0, 4), nil)
  end,
  prompt_click_follows_a_resize = function()
    local state = prompt("abcdefghijkl", 6)
    state:resize(20, 4)
    Assert.equal(sent(state, 0, 0), ("\27[D"):rep(12))
  end,
  prompt_click_ignores_drags_words_and_rectangles = function()
    local state, pointer = prompt("echo hi"), SelectionPointer.new()
    local function mouse(action, column, time, modifiers)
      pointer.clicked = nil
      pointer:handle({ action = action, button = 0, kind = "button", modifiers = modifiers, selection_column = column, selection_row = 0, time = time, x = column * 8, y = 0 }, state, {})
      return pointer.clicked
    end
    mouse("press", 4, 1); Assert.equal(mouse("release", 4, 1.1), true)
    mouse("press", 4, 1.2); Assert.equal(mouse("release", 4, 1.3), false) -- a double click selects the word
    mouse("press", 4, 5); Assert.equal(mouse("release", 6, 5.1), false)
    mouse("press", 4, 9, 4); Assert.equal(mouse("release", 4, 9.1, 4), false)
  end,
}
