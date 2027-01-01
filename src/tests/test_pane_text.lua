local Assert = require("tests.assert")
local State = require("kiwi.terminal.state")
local Utf8 = require("kiwi.terminal.utf8")
local PaneText = require("kiwi.app.pane_text")
local Control = require("kiwi.app.workspace_control")
local Workspace = require("kiwi.session.workspace")

local function write_row(state, row, text)
  state:set_cursor(0, row)
  for index = 1, #text do
    local byte = text:byte(index)
    state:write_codepoint(Utf8.encode(byte), byte)
  end
end

-- Three lines scroll into history above a two-line screen.
local function terminal()
  local state = State.new(8, 2, { scrollback_limit = 10 })
  write_row(state, 0, "one")
  for _, line in ipairs({ "two", "three", "four", "five" }) do
    if line ~= "two" then state:scroll_up(1) end
    write_row(state, 1, line)
  end
  return state
end

local function control_with(adapter_extra)
  local workspace = Workspace.new()
  local pane = assert(workspace:new_tab({ pid = 1 }))
  local adapter = {
    workspace = function() return workspace end,
    describe_pane = function() return {} end,
  }
  for key, value in pairs(adapter_extra) do adapter[key] = value end
  local control = Control.new({ controllers = { { id = 1, adapter = { control = adapter } } },
    controller = function() end })
  local id = control:pane_id(workspace.panes[workspace:active_pane().id].session)
  return control, id, pane
end

return {
  pane_text_reads_the_screen_and_scrollback_by_line = function()
    local state = terminal()
    local screen = assert(PaneText.read(state, nil, nil, 4096))
    Assert.equal(screen.text, "four\nfive")
    Assert.equal(screen.screen, "primary")
    Assert.equal(screen.start_line, 0)
    Assert.equal(screen.end_line, 1)
    local history = assert(PaneText.read(state, -2, 0, 4096))
    Assert.equal(history.text, "two\nthree\nfour")
    Assert.equal(history.start_line, -2)
    -- Requests past either end are clamped to what is retained.
    local all = assert(PaneText.read(state, -100, 100, 4096))
    Assert.equal(all.text, "one\ntwo\nthree\nfour\nfive")
    Assert.equal(all.start_line, -3)
    Assert.equal(all.end_line, 1)
    Assert.equal(assert(PaneText.read(state, 5, 9, 4096)).text, "")
    local _, reason = PaneText.read(state, -3, 1, 6)
    Assert.truthy(reason:find("request fewer lines", 1, true))
  end,

  pane_text_input_is_bracketed_only_when_the_program_asked = function()
    local state = State.new(4, 1)
    Assert.equal(PaneText.input(state, "ls\r", true), "ls\r")
    state.modes.bracketed_paste = true
    Assert.equal(PaneText.input(state, "a\27[201~b", true), "\27[200~ab\27[201~")
    Assert.equal(PaneText.input(state, "ls\r", false), "ls\r")
  end,

  control_send_and_get_text_validate_requests = function()
    local sent
    local control, id = control_with({
      send_text = function(pane, text, paste) sent = { pane, text, paste }; return #text end,
      get_text = function(_, first, last) return { text = "x", start_line = first, end_line = last } end,
    })
    local result = assert(control:handle({ version = 1, action = "send-text", pane_id = id, text = "make\r" }))
    Assert.equal(result.bytes, 5)
    Assert.equal(sent[2], "make\r")
    Assert.equal(sent[3], true)
    control:handle({ version = 1, action = "send-text", pane_id = id, text = "x", paste = false })
    Assert.equal(sent[3], false)
    Assert.equal(select(2, control:handle({ version = 1, action = "send-text", pane_id = id, text = "" })), "text must be 1 to 24576 bytes; for Return or Ctrl-C alone use send-keys")
    Assert.equal(select(2, control:handle({ version = 1, action = "send-text", pane_id = id, text = ("x"):rep(24577) })), "text must be 1 to 24576 bytes; for Return or Ctrl-C alone use send-keys")
    Assert.equal(select(2, control:handle({ version = 1, action = "send-text", pane_id = id, text = "x", paste = 1 })), "paste must be a boolean")
    Assert.equal(select(2, control:handle({ version = 1, action = "send-text", pane_id = 999, text = "x" })), "unknown pane")
    local text = assert(control:handle({ version = 1, action = "get-text", pane_id = id, start_line = -5 }))
    Assert.equal(text.text, "x")
    Assert.equal(text.start_line, -5)
    Assert.equal(text.pane_id, id)
    Assert.truthy(select(2, control:handle({ version = 1, action = "get-text", pane_id = id, start_line = 0.5 })):find("integers", 1, true))
  end,

  control_text_actions_need_a_capable_window = function()
    local control, id = control_with({})
    Assert.equal(select(2, control:handle({ version = 1, action = "send-text", pane_id = id, text = "x" })), "this window cannot receive text")
    Assert.equal(select(2, control:handle({ version = 1, action = "get-text", pane_id = id })), "this window cannot report text")
  end,
}
