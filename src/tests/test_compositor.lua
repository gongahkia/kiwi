local Assert = require("tests.assert")
local Compositor = require("kiwi.renderer.compositor")

return {
  compositor_retries_a_timed_out_frame_without_discarding_its_work = function()
    local attempts, finished = 0, 0
    local context = {
      window = { time = function() return 2 end }, width = 100, height = 80,
      begin_presentation_frame = function()
        attempts = attempts + 1
        if attempts == 1 then return nil, "surface acquire timeout" end
        return {}
      end,
      abort_presentation_frame = function() error("unexpected abort") end,
      present_presentation_frame = function() return true end,
    }
    local compositor = Compositor.new(context)
    local entries = { { model = {}, viewport = { x = 0, y = 0, width = 100, height = 80 },
      renderer = {
        encode_into = function() end,
        finish_frame = function() finished = finished + 1 end,
        needs_render = function() return finished == 0 end,
        next_render_deadline = function() return 1 end,
      },
    } }
    local rendered, reason = compositor:render(entries, 1)
    Assert.equal(rendered, false)
    Assert.equal(reason, "surface acquire timeout")
    Assert.equal(finished, 0)
    Assert.equal(compositor:needs_render(entries, 2), false)
    local retry = compositor:next_render_deadline(entries)
    Assert.equal(retry, 2 + 1 / 60)
    Assert.truthy(compositor:needs_render(entries, retry))
    Assert.truthy(compositor:render(entries, retry))
    Assert.equal(finished, 1)
    Assert.equal(context.window.resized, nil)
  end,

  compositor_aborts_and_retries_when_acquisition_changes_the_surface_size = function()
    for _, dimensions in ipairs({ { 60, 40 }, { 140, 120 } }) do
      local frame, aborted, encoded, finished = {}, 0, 0, 0
      local context = {
        window = {}, width = 100, height = 80,
        begin_presentation_frame = function(self)
          self.width, self.height = dimensions[1], dimensions[2]
          return frame
        end,
        abort_presentation_frame = function(_, value)
          Assert.equal(value, frame)
          aborted = aborted + 1
        end,
        present_presentation_frame = function() return true end,
      }
      local compositor = Compositor.new(context)
      local entry = { model = {}, viewport = { x = 0, y = 0, width = 100, height = 80 }, renderer = {
        encode_into = function() encoded = encoded + 1 end,
        finish_frame = function() finished = finished + 1 end,
      } }
      local rendered, reason = compositor:render({ entry }, 1)
      Assert.equal(rendered, false)
      Assert.equal(reason, "surface resized")
      Assert.equal(aborted, 1)
      Assert.equal(encoded, 0)
      Assert.equal(finished, 0)
      Assert.equal(compositor.frame, 0)
      entry.viewport.width, entry.viewport.height = context.width, context.height
      Assert.truthy(compositor:render({ entry }, 2))
      Assert.equal(encoded, 1)
      Assert.equal(finished, 1)
    end
  end,

  custom_shader_animation_is_opt_in_and_respects_presentation_gates = function()
    local context = { window = {}, begin_presentation_frame = function() end,
      present_presentation_frame = function() end, abort_presentation_frame = function() end,
      effect = { animated = false, next_frame = 2 } }
    local compositor = Compositor.new(context)
    local entries = { { model = { modes = {} }, renderer = {
      needs_render = function() return false end, next_render_deadline = function() return nil end,
    } } }
    Assert.equal(compositor:needs_render(entries, 3), false)
    Assert.equal(compositor:next_render_deadline(entries), nil)
    context.effect.animated = true
    Assert.equal(compositor:needs_render(entries, 1), false)
    Assert.equal(compositor:needs_render(entries, 2), true)
    Assert.equal(compositor:next_render_deadline(entries), 2)
    context.window.minimized = true
    Assert.equal(compositor:next_render_deadline(entries), nil)
    Assert.equal(compositor:can_present(entries), false)
    context.window.minimized = false
    entries[1].model.modes.synchronized_output = true
    Assert.equal(compositor:next_render_deadline(entries), nil)
    Assert.equal(compositor:can_present(entries), false)
    entries[1].model.modes.synchronized_output = false
    compositor.retry_at = 4
    Assert.equal(compositor:needs_render(entries, 3), false)
    Assert.equal(compositor:next_render_deadline(entries), 4)
    Assert.equal(compositor:needs_render(entries, 4), true)
  end,
  compositor_converts_cell_layouts_to_exact_physical_viewports = function()
    local viewport = Compositor.viewport({ x = 3, y = 5, width = 40, height = 20 }, 9, 18)
    Assert.equal(viewport.x, 27)
    Assert.equal(viewport.y, 90)
    Assert.equal(viewport.width, 360)
    Assert.equal(viewport.height, 360)
  end,
  compositor_requires_each_pane_viewport_to_fit_the_shared_surface = function()
    local compositor = Compositor.new({
      abort_presentation_frame = function() end,
      begin_presentation_frame = function() return {} end,
      present_presentation_frame = function() return true end,
      window = {},
      width = 100,
      height = 80,
    })
    local renderer = {
      encode_into = function() end,
      finish_frame = function() end,
    }
    compositor:validate({ { renderer = renderer, model = {}, viewport = { x = 0, y = 0, width = 100, height = 80 } } })
    local ok = pcall(function()
      compositor:validate({ { renderer = renderer, model = {}, viewport = { x = 60, y = 0, width = 41, height = 80 } } })
    end)
    Assert.truthy(not ok)
  end,
  compositor_tracks_the_earliest_pane_animation_and_synchronized_output = function()
    local frame = {}
    local compositor = Compositor.new({
      abort_presentation_frame = function() end,
      begin_presentation_frame = function() return frame end,
      present_presentation_frame = function() return true end,
      window = { minimized = false },
      width = 100,
      height = 80,
    })
    local entries = {
      { model = { modes = {} }, renderer = { needs_render = function(_, now) return now >= 3 end, next_render_deadline = function() return 3 end } },
      { model = { modes = {} }, renderer = { needs_render = function(_, now) return now >= 2 end, next_render_deadline = function() return 2 end } },
    }
    Assert.equal(compositor:next_render_deadline(entries), 2)
    Assert.truthy(not compositor:needs_render(entries, 1))
    Assert.truthy(compositor:needs_render(entries, 2))
    Assert.truthy(compositor:can_present(entries))
    entries[2].model.modes.synchronized_output = true
    Assert.truthy(not compositor:can_present(entries))
    entries[2].model.modes.synchronized_output = false
    -- A surface too small for one cell skips frames instead of failing.
    entries[1].viewport = { x = 0, y = 0, width = 96, height = 18 }
    Assert.truthy(compositor:can_present(entries))
    entries[1].viewport.height = 81
    Assert.truthy(not compositor:can_present(entries))
  end,
  compositor_uses_an_opaque_presentation_frame_lifecycle = function()
    local events = {}
    local frame = { kind = "test-presentation" }
    local compositor = Compositor.new({
      abort_presentation_frame = function(_, value)
        Assert.equal(value, frame)
        events[#events + 1] = "abort"
      end,
      begin_presentation_frame = function()
        events[#events + 1] = "begin"
        return frame
      end,
      present_presentation_frame = function(_, value)
        Assert.equal(value, frame)
        events[#events + 1] = "present"
        return true
      end,
      window = { minimized = false },
      width = 100,
      height = 80,
    })
    local renderer = {
      encode_into = function(_, value, model, time, dirty, boundaries, options)
        Assert.equal(value, frame)
        Assert.equal(model.id, "pane")
        Assert.equal(time, 4)
        Assert.truthy(dirty)
        Assert.truthy(boundaries)
        Assert.truthy(options.clear)
        events[#events + 1] = "encode"
      end,
      finish_frame = function(_, model, time)
        Assert.equal(model.id, "pane")
        Assert.equal(time, 4)
        events[#events + 1] = "finish"
      end,
    }
    Assert.truthy(compositor:render({ { model = { id = "pane" }, renderer = renderer, viewport = { x = 0, y = 0, width = 100, height = 80 } } }, 4, true, true))
    Assert.equal(table.concat(events, ","), "begin,encode,present,finish")
  end,
  compositor_maps_framebuffer_capture_only_after_submission = function()
    local events = {}
    local frame = { encoder = {}, texture = {} }
    local compositor = Compositor.new({
      abort_presentation_frame = function() events[#events + 1] = "abort" end,
      begin_framebuffer_capture = function(_, number)
        Assert.equal(number, 1)
        events[#events + 1] = "capture-begin"
        return true
      end,
      begin_presentation_frame = function()
        events[#events + 1] = "begin"
        return frame
      end,
      encode_framebuffer_capture = function(_, encoder, texture)
        Assert.equal(encoder, frame.encoder)
        Assert.equal(texture, frame.texture)
        events[#events + 1] = "capture-encode"
      end,
      poll_framebuffer_capture = function() events[#events + 1] = "capture-poll" end,
      present_presentation_frame = function()
        events[#events + 1] = "present"
        return true
      end,
      submit_framebuffer_capture = function() events[#events + 1] = "capture-submit" end,
      window = { minimized = false },
      width = 100,
      height = 80,
    })
    local renderer = {
      encode_into = function() events[#events + 1] = "encode" end,
      finish_frame = function() events[#events + 1] = "finish" end,
    }
    Assert.truthy(compositor:render({ { model = {}, renderer = renderer, viewport = { x = 0, y = 0, width = 100, height = 80 } } }, 1))
    Assert.equal(table.concat(events, ","), "begin,encode,capture-begin,capture-encode,present,capture-submit,finish,capture-poll")
  end,
  compositor_aborts_an_acquired_presentation_frame_when_encoding_fails = function()
    local frame = {}
    local aborted = 0
    local compositor = Compositor.new({
      abort_presentation_frame = function(_, value)
        Assert.equal(value, frame)
        aborted = aborted + 1
      end,
      begin_presentation_frame = function() return frame end,
      present_presentation_frame = function() error("unexpected presentation") end,
      window = { minimized = false },
      width = 100,
      height = 80,
    })
    local ok = pcall(function()
      compositor:render({ { model = {}, renderer = {
        encode_into = function() error("expected encoder failure") end,
        finish_frame = function() error("unexpected finish") end,
      }, viewport = { x = 0, y = 0, width = 100, height = 80 } } }, 1)
    end)
    Assert.truthy(not ok)
    Assert.equal(aborted, 1)
  end,
  compositor_aborts_an_unsubmitted_framebuffer_capture_when_capture_encoding_fails = function()
    local frame = { encoder = {}, texture = {} }
    local capture_aborted = 0
    local presentation_aborted = 0
    local compositor = Compositor.new({
      abort_framebuffer_capture = function() capture_aborted = capture_aborted + 1 end,
      abort_presentation_frame = function() presentation_aborted = presentation_aborted + 1 end,
      begin_framebuffer_capture = function() return true end,
      begin_presentation_frame = function() return frame end,
      encode_framebuffer_capture = function() error("expected capture encoding failure") end,
      present_presentation_frame = function() error("unexpected presentation") end,
      window = { minimized = false },
      width = 100,
      height = 80,
    })
    local ok = pcall(function()
      compositor:render({ { model = {}, renderer = {
        encode_into = function() end,
        finish_frame = function() error("unexpected finish") end,
      }, viewport = { x = 0, y = 0, width = 100, height = 80 } } }, 1)
    end)
    Assert.truthy(not ok)
    Assert.equal(capture_aborted, 1)
    Assert.equal(presentation_aborted, 1)
  end,
}
