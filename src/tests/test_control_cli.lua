local Assert = require("tests.assert")
local Client = require("kiwi.control")

-- Run the CLI against a fake client and return the request it made.
local function run(arguments)
  local calls = {}
  local original_connect, original_write = Client.connect, io.stdout.write
  local fake = setmetatable({}, { __index = function(_, method)
    return function(_, ...)
      calls[#calls + 1] = { method = method, ... }
      return { ok = true }
    end
  end })
  Client.connect = function() return fake end
  package.loaded["kiwi.app.control_cli"] = nil
  local Cli = require("kiwi.app.control_cli")
  local stdout = io.stdout
  local ok, result, reason = pcall(function()
    io.stdout = { write = function() end, flush = function() end }
    return Cli.run(arguments)
  end)
  io.stdout = stdout
  Client.connect = original_connect
  assert(ok, result)
  return calls[1], result, reason
end

local function args(...) return { "ctl", "name", ... } end

return {
  tab_and_window_shortcuts_send_numeric_ids = function()
    local call = run(args("close-window", "2"))
    Assert.equal(call.method, "close_window")
    Assert.equal(call[1], 2)
    call = run(args("focus-tab", "1", "3"))
    Assert.equal(call.method, "focus_tab")
    Assert.equal(call[1], 1)
    Assert.equal(call[2], 3)
    call = run(args("close-tab", "1", "3"))
    Assert.equal(call.method, "close_tab")
    Assert.equal(call[2], 3)
  end,

  move_tab_accepts_an_anchor_and_before = function()
    local call = run(args("move-tab", "1", "3", "2"))
    Assert.equal(call.method, "move_tab")
    Assert.equal(call[3], 2)
    Assert.equal(call[4].tab_id, nil)
    call = run(args("move-tab", "1", "3", "2", "5", "--before"))
    Assert.equal(call[4].tab_id, 5)
    Assert.equal(call[4].before, true)
  end,

  shortcuts_refuse_bad_arguments = function()
    local call, result, reason = run(args("close-tab", "1", "x"))
    Assert.equal(call, nil)
    Assert.equal(result, nil)
    Assert.equal(reason, "expected decimal IDs")
    call, result, reason = run(args("move-tab", "1", "3", "2", "--before"))
    Assert.equal(call, nil)
    Assert.equal(reason, "--before needs an anchor tab")
    call, result, reason = run(args("close-window"))
    Assert.equal(call, nil)
    Assert.equal(reason, "invalid action or arguments; see kiwi --help")
  end,
}
