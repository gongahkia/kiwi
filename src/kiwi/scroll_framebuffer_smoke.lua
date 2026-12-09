local Context = require("kiwi.gpu.context")
local Host = require("kiwi.app.glfw_host")
local Window = require("kiwi.platform.window")
local Font = require("kiwi.font.system")
local State = require("kiwi.terminal.state")
local Parser = require("kiwi.terminal.parser")
local Renderer = require("kiwi.renderer.renderer")
local Compositor = require("kiwi.renderer.compositor")

local window, context, font, renderer, compositor
local ok, message = xpcall(function()
  window = Window.new(400, 240, "Kiwi pixel scrolling verification")
  -- Keep clear of the screen centre, where a hosted runner's system dialog
  -- can cover a small new window completely.
  window:set_position(40, 80)
  context = Context.new(Host, window, { framebuffer_capture = true })
  font = Font.new({ pixel_height = 16 })
  local state = State.new(8, 6, { cell_width = 10, cell_height = 20, scrollback_limit = 32 })
  Parser.new(state):feed("\27[?25l\27[48;2;255;0;0m\27[2K\27[0m")
  state:scroll_up(1)
  assert(state.scrollback:size() == 1)
  renderer = Renderer.new(context, font, state, { resize_headroom = true, scrollbar_policy = "never" })
  compositor = Compositor.new(context)
  local viewport = { x = 17, y = 13, width = 80, height = 120 }
  local entries = { { model = state, renderer = renderer, viewport = viewport } }

  local function expect_red_pixels(expected)
    local first_frame = compositor.frame
    -- Hosted Intel runners have a slow virtual GPU; the first readback there
    -- can take several seconds.
    local deadline = window:time() + 20
    local attempts, last_result = 0, nil
    repeat
      window:poll_events()
      compositor:update_models(entries)
      -- A bare test window is not activated like Kiwi's own; on hosted Intel
      -- runners Metal reports it occluded until it is ordered to the front.
      if attempts % 50 == 0 and window.request_focus then window:request_focus() end
      local rendered, reason = compositor:render(entries, window:time())
      attempts, last_result = attempts + 1, rendered and "presented" or tostring(reason)
      window:wait_events(0.01)
      context.native.lib.wgpuInstanceProcessEvents(context.instance)
      context:poll_framebuffer_capture()
      local sample = context.framebuffer_samples[#context.framebuffer_samples]
      if sample and sample.frame > first_frame then
        assert(sample.red_dominant_pixels == expected,
          string.format("scroll readback expected %d red pixels, saw %d", expected, sample.red_dominant_pixels))
        return
      end
    until window:time() >= deadline
    if jit.os == "OSX" then
      -- Uploaded with the Intel compatibility evidence, to show what covered the window.
      os.execute("mkdir -p .build/application-evidence && screencapture -x .build/application-evidence/scroll-smoke-timeout.png")
    end
    error(string.format("scroll framebuffer readback timed out after %d renders (last: %s, frame %d, %d samples)",
      attempts, tostring(last_result), compositor.frame, #context.framebuffer_samples))
  end

  expect_red_pixels(0)
  assert(state:scroll_history_precisely(0.25))
  expect_red_pixels(viewport.width * 5)
  assert(state:scroll_history_precisely(0.5))
  expect_red_pixels(viewport.width * 15)
  assert(state:scroll_history_precisely(0.75))
  expect_red_pixels(viewport.width * 20)
  assert(state:scroll_history_precisely(-1))
  expect_red_pixels(0)
  assert(state.rows == 6 and state.history_offset == 0 and state.history_fraction == nil)
  print("Scroll framebuffer smoke passed: clipped 5- and 15-pixel history strips, whole row and return to live output.")
end, debug.traceback)
if renderer then renderer:destroy() end
if compositor then compositor:destroy() end
if font then font:destroy() end
if context then context:destroy() end
if window then window:destroy() end
assert(ok, message)
