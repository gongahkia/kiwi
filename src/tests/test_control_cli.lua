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
    call = run(args("undo-close", "2"))
    Assert.equal(call.method, "undo_close")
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

  pane_layout_shortcuts_parse_states_directions_and_cells = function()
    local call = run(args("zoom-pane", "4"))
    Assert.equal(call.method, "zoom_pane")
    Assert.equal(call[1], 4)
    Assert.equal(call[2], nil)
    Assert.equal(run(args("zoom-pane", "4", "off"))[2], false)
    Assert.equal(run(args("zoom-pane", "4", "on"))[2], true)
    call = run(args("focus-direction", "4", "left"))
    Assert.equal(call.method, "focus_direction")
    Assert.equal(call[2], "left")
    call = run(args("swap-pane", "4", "up"))
    Assert.equal(call.method, "swap_pane")
    Assert.equal(call[1], 4)
    Assert.equal(call[2], "up")
    call = run(args("resize-pane", "4", "down", "6"))
    Assert.equal(call.method, "resize_pane")
    Assert.equal(call[3], 6)
    Assert.equal(run(args("resize-pane", "4", "down"))[3], nil)
    local _, result, reason = run(args("zoom-pane", "4", "maybe"))
    Assert.equal(result, nil)
    Assert.equal(reason, "zoom state must be on or off")
    _, result, reason = run(args("resize-pane", "4", "down", "x"))
    Assert.equal(reason, "cells must be a whole number")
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
