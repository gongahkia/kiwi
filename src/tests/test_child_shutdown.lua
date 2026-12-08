local Assert = require("tests.assert")
local Shutdown = require("kiwi.process.child_shutdown")

local function new_child()
  return { pid = 1, signals = {}, open = true,
    signal_shutdown = function(self, signal) self.signals[#self.signals + 1] = signal end,
    poll_exit = function(self) return self.status end,
    hangup = function(self) self.hung_up = #self.signals end,
    close_descriptors = function(self) self.open = false end }
end

return {
  child_shutdown_escalates_each_child_without_waiting_during_enqueue = function()
    local now = 0
    local queue = Shutdown.new(function() return now end)
    local first, next_child = new_child(), new_child()
    queue:add(first)
    queue:add(first)
    Assert.equal(table.concat(first.signals, ","), "1")
    Assert.equal(first.hung_up, 1)
    now = 0.125
    queue:add(next_child)
    now = 0.25
    Assert.near(queue:poll(), 0.01, 1e-9)
    Assert.equal(table.concat(first.signals, ","), "1,15")
    Assert.equal(table.concat(next_child.signals, ","), "1")
    next_child.status = { kind = "exit", code = 0 }
    now = 0.50
    queue:poll()
    Assert.equal(table.concat(first.signals, ","), "1,15,9")
    Assert.equal(next_child.open, false)
    Assert.equal(first.open, true)
  end,

  child_shutdown_stops_waiting_at_exit_and_retains_slow_children_for_reaping = function()
    local now = 0
    local queue = Shutdown.new(function() return now end, function(delay) now = now + delay end)
    local child = new_child()
    child.exit_fd = 12
    queue:add(child)
    queue:finish()
    Assert.near(now, 0.75, 1e-9)
    Assert.equal(child.open, false)
    Assert.equal(queue:poll(), 0.25)
    child.status = { kind = "signal", signal = 9 }
    Assert.equal(queue:poll(), math.huge)
    Assert.equal(next(queue.pending), nil)
  end,

  child_shutdown_releases_an_already_reaped_child_without_signalling = function()
    local queue = Shutdown.new(function() error("unnecessary clock sample") end)
    local child = new_child()
    child.status = { kind = "exit", code = 0 }
    queue:add(child)
    Assert.equal(child.open, false)
    Assert.equal(#child.signals, 0)
    Assert.equal(queue:poll(), math.huge)
  end,
}
