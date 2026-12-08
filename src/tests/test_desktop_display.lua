local Assert = require("tests.assert")
local Display = require("kiwi.bench.desktop_display")

local function sample(id, rate)
  return { display = id, mode_hz = rate, maximum_hz = 125, scale = 2, pixel_width = 2880, pixel_height = 1800 }
end

return {
  cocoa_desktop_timing_checks_requested_mode_and_keeps_identifiers_private = function()
    local external = sample(2, 124.98)
    local report = assert(Display.qualify(125, external, external, external))
    Assert.equal(report.mode_hz, 124.98)
    Assert.equal(report.rate_source, "coregraphics-mode")
    Assert.equal(report.backing_scale, 2)
    Assert.equal(report.display, nil)
    local rejected, reason = Display.qualify(120, external, external, external)
    Assert.equal(rejected, nil)
    Assert.truthy(reason:find("124.980 Hz", 1, true))
  end,
  cocoa_desktop_timing_rejects_movement_and_unavailable_samples = function()
    local external = sample(1, 125)
    Assert.equal(Display.qualify(125, external, external, sample(2, 125)), nil)
    Assert.equal(Display.qualify(125, external, external, sample(1, 120)), nil)
    Assert.equal(Display.qualify(125, nil, external, external), nil)
  end,
  cocoa_desktop_timing_labels_unreported_nominal_rate = function()
    local display = sample(1, 0)
    local report = assert(Display.qualify(120, display, display, display))
    Assert.equal(report.rate_source, "requested-mode-unreported")
    Assert.equal(report.mode_hz, nil)
    Assert.equal(report.maximum_hz, 125)
  end,
}
