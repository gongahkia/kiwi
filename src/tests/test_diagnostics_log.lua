local Assert = require("tests.assert")
local Json = require("kiwi.json")
local Log = require("kiwi.diagnostics.log")
local Service = require("kiwi.process.output_service")
local Trace = require("kiwi.diagnostics.performance_trace")

return {
  diagnostics_log_writes_one_object_a_line_and_refuses_text = function()
    local path = os.tmpname()
    os.remove(path)
    local now = 5
    Log.event("pty", "ignored") -- off until started
    Log.start(path, function() return now end)
    now = 5.25
    local ok, problem = pcall(function()
      Log.event("pty", "reader-started", { pane = 3, visible = true, reason = "stream" })
      Assert.truthy(not pcall(Log.event, "pty", "typed", { text = "rm -rf /" }))
      Assert.truthy(not pcall(Log.event, "pty", "typed", { path = "/Users/someone" }))
      Assert.truthy(not pcall(Log.event, "elsewhere", "x"))
    end)
    Log.stop()
    local file = assert(io.open(path)); local text = file:read("*a"); file:close(); os.remove(path)
    assert(ok, problem)
    local entry = Json.decode(text)
    Assert.equal(entry.at_ms, 250); Assert.equal(entry.area, "pty"); Assert.equal(entry.event, "reader-started")
    Assert.equal(entry.pane, 3); Assert.equal(entry.visible, true); Assert.equal(entry.reason, "stream")
    Assert.equal(Log.enabled, false)
  end,
  performance_trace_says_where_an_output_turn_went = function()
    local now = 0
    local pty = { read_available = function(self) if self.done then return "" end; self.done = true; return ("x"):rep(100) end }
    local service = Service.new({ clock = function() return now end })
    service:drain({ { pty = pty } }, function() now = now + 0.002 end)
    Assert.near(service.stats.processing, 0.002, 1e-9)
    local trace = Trace.new(function() return now end, "test")
    trace:record("pty-output", 1, 0, 100, 1, false, 2, 0, 0, 0, 0)
    Assert.equal(trace:report().events[1].processing_ms, 2)
  end,
}
