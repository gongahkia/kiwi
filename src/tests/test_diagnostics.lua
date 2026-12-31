local Assert = require("tests.assert")
local Actions = require("kiwi.terminal.actions")
local Base64 = require("kiwi.terminal.base64")
local Metrics = require("kiwi.diagnostics.metrics")
local Trace = require("kiwi.diagnostics.performance_trace")
local State = require("kiwi.terminal.state")
local Utf8 = require("kiwi.terminal.utf8")

local png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABAQMAAAAl21bKAAAAA1BMVEX/AAAZ4gk3AAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="

local function metrics_for(state, runtime)
  local context = {
    timestamp_query_supported = false,
    width = 320,
    height = 160,
    window = { content_scale = function() return 1, 1 end },
    adapter_info = { backend_name = "test", device = "test-device", vendor = "test-vendor" },
  }
  local font = { atlas = { glyph_count = function() return 2 end, width = 32, height = 32, occupancy = function() return 0.5 end } }
  local metrics = Metrics.new(context, font, state, runtime)
  metrics:record(0.001, 0.0005, { diagnostics = {
    dirty_cells = 2,
    dirty_ranges = 1,
    cells_uploaded = 2,
    bytes_uploaded = 80,
    full_update = false,
    draw_calls = 3,
    gpu_timing = { enabled = true, status = "supported", samples = { { name = "terminal/glyph", gpu_ticks = 12 } } },
    pass_budgets = { enabled = true, warnings = { { pass = "terminal/glyph", dimension = "cpu_ms" } }, passes = {} },
    visible_shaped_runs = 2,
    visible_shaped_glyphs = 3,
  } })
  return metrics
end

return {
  performance_trace_retains_the_latest_events_and_only_numeric_payloads = function()
    local now = 0
    local trace = Trace.new(function() return now end, "test", 2)
    now = 0.001
    trace:record("input-queued", 1, 0, 2)
    now = 0.003
    trace:record("pty-output", 1, 0.001, 40, 2, false, 1, 0, 40, 0, 0)
    trace:record("surface-present", 2, now, 1)
    Assert.equal(pcall(trace.record, trace, "input-queued", 1, now, "secret"), false)
    Assert.equal(pcall(trace.record, trace, "secret", 1, now), false)
    local report = trace:report()
    Assert.equal(report.dropped, 1)
    Assert.equal(#report.events, 2)
    Assert.equal(report.events[1].phase, "pty-output")
    Assert.equal(report.events[1].pending, false)
    Assert.equal(report.events[1].elapsed_ms, 2)
    Assert.equal(report.events[2].window, 2)
  end,
  performance_trace_omits_unbounded_waits_so_reports_stay_valid_json = function()
    local now = 0
    local trace = Trace.new(function() return now end, "test", 4)
    trace:record("event-wait", 0, 0, math.huge, 1)
    trace:record("event-wait", 0, 0, 0 / 0, 1)
    trace:record("event-wait", 0, 0, 16, 1)
    local report = trace:report()
    Assert.equal(report.events[1].requested_ms, nil)
    Assert.equal(report.events[2].requested_ms, nil)
    Assert.equal(report.events[3].requested_ms, 16)
    Assert.truthy(require("kiwi.json").encode(report))
  end,
  diagnostics_expose_terminal_runtime_without_logging_payloads = function()
    local state = State.new(4, 2)
    state:write_codepoint(Utf8.encode(0x4e2d), 0x4e2d)
    state:apply(Actions.csi({ 9998 }, "?", "", "h"))
    state:apply(Actions.osc(777, "unreported payload"))
    state:apply(Actions.apc("a=t,i=1,s=1,v=1,f=100,t=d,m=0;!!!!"))
    local metrics = metrics_for(state, {
      pty = { pid = 42, bytes_read = 128, bytes_written = 7 },
      parser = { stats = { bytes = 128, actions = 4, errors = 1, ignored = 2 } },
      clipboard = { snapshot = function() return { maximum_bytes = 1048576, counters = { paste_invalid_utf8 = 1 } } end },
    })
    local snapshot = metrics:snapshot()
    Assert.equal(snapshot.pty_bytes_read, 128)
    Assert.equal(snapshot.pty_bytes_written, 7)
    Assert.equal(snapshot.parser_actions, 4)
    Assert.equal(snapshot.terminal_mutations, state.stats.mutations)
    Assert.equal(snapshot.active_screen, "primary")
    Assert.equal(snapshot.grapheme_clusters, 1)
    Assert.equal(snapshot.wide_clusters, 1)
    Assert.equal(snapshot.visible_shaped_runs, 2)
    Assert.equal(snapshot.visible_shaped_glyphs, 3)
    Assert.equal(snapshot.extensions.enabled, true)
    Assert.equal(snapshot.text_backend.active, "atlas")
    Assert.equal(snapshot.text_backend.fallback, false)
    Assert.equal(#snapshot.extensions.diagnostics, 0)
    Assert.equal(snapshot.gpu_timing.status, "supported")
    Assert.equal(snapshot.pass_budgets.enabled, true)
    Assert.equal(#snapshot.pass_budgets.warnings, 1)
    Assert.equal(snapshot.unknown_csi, 1)
    Assert.equal(snapshot.unknown_osc, 1)
    Assert.equal(snapshot.unknown_samples[1].detail.private, "?")
    Assert.equal(snapshot.unknown_samples[1].detail.final, "h")
    Assert.equal(snapshot.unknown_samples[2].detail.command, 777)
    Assert.equal(snapshot.clipboard.maximum_bytes, 1048576)
    Assert.equal(snapshot.clipboard.counters.paste_invalid_utf8, 1)
    Assert.equal(snapshot.kitty_graphics.image_count, 0)
    Assert.equal(snapshot.kitty_graphics.rejected, 1)
    Assert.equal(snapshot.kitty_graphics.last_error, "invalid-base64")
  end,
  unknown_sequence_samples_are_bounded = function()
    local state = State.new(2, 1)
    for _ = 1, 64 do
      state:apply(Actions.csi({ 9998 }, "?", "", "h"))
    end
    Assert.equal(state.stats.unknown.csi, 64)
    Assert.equal(#state.stats.unknown_samples, 16)
  end,
  kitty_graphics_diagnostics_keep_resource_and_decoder_failures_stable = function()
    local limited = State.new(4, 1, { kitty_graphics = { max_encoded_bytes = 8 } })
    limited:apply(Actions.apc("a=t,i=1,s=1,v=1,f=100,t=d,m=0;" .. png))
    local limited_snapshot = metrics_for(limited):snapshot()
    Assert.equal(limited_snapshot.kitty_graphics.image_count, 0)
    Assert.equal(limited_snapshot.kitty_graphics.rejected, 1)
    Assert.equal(limited_snapshot.kitty_graphics.last_error, "encoded-limit")

    local corrupt = Base64.decode(png)
    corrupt = corrupt:sub(1, 56) .. string.char(0) .. corrupt:sub(58)
    local malformed = State.new(4, 1)
    malformed:apply(Actions.apc("a=t,i=2,s=1,v=1,f=100,t=d,m=0;" .. Base64.encode(corrupt)))
    local malformed_snapshot = metrics_for(malformed):snapshot()
    Assert.equal(malformed_snapshot.kitty_graphics.image_count, 0)
    Assert.equal(malformed_snapshot.kitty_graphics.rejected, 1)
    Assert.equal(malformed_snapshot.kitty_graphics.last_error, "png-decode")
  end,
}
