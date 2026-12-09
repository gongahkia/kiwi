local Assert = require("tests.assert")
local FramePacer = require("kiwi.app.frame_pacer")

return {
  frame_pacer_renders_immediately_after_an_idle_gap = function()
    local pacer = FramePacer.new(1 / 60)
    Assert.truthy(pacer:ready(10))
    pacer:presented(10)
    Assert.truthy(pacer:ready(10.5))
    Assert.equal(pacer:earliest(10.5), 10.5)
  end,
  frame_pacer_holds_back_to_back_frames_until_most_of_an_interval_passes = function()
    local pacer = FramePacer.new(0.016)
    pacer:presented(1)
    Assert.truthy(not pacer:ready(1.001))
    Assert.near(pacer:earliest(1.001), 1 + 0.016 * FramePacer.lead, 1e-9)
    Assert.truthy(pacer:ready(1 + 0.016 * FramePacer.lead))
  end,
  frame_pacer_reset_releases_the_next_frame = function()
    local pacer = FramePacer.new(0.016)
    pacer:presented(1)
    pacer:reset()
    Assert.truthy(pacer:ready(1.001))
  end,
  frame_pacer_uses_plausible_refresh_rates_only = function()
    Assert.near(FramePacer.from_refresh(120).interval, 1 / 120, 1e-12)
    Assert.near(FramePacer.from_refresh(0).interval, FramePacer.default_interval, 1e-12)
    Assert.near(FramePacer.from_refresh(nil).interval, FramePacer.default_interval, 1e-12)
    Assert.near(FramePacer.from_refresh(10000).interval, FramePacer.default_interval, 1e-12)
    Assert.truthy(not pcall(FramePacer.new, 0))
  end,
}
