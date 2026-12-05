-- Benchmark-only hooks on the live GLFW/WGPU controller.
local Metrics = require("kiwi.bench.process_metrics")
local Host = require("kiwi.app.glfw_host")
local Window = require("kiwi.platform.window")
local Compositor = require("kiwi.renderer.compositor")
local Json = require("kiwi.bench.json")
local ScrollView = require("kiwi.renderer.scroll_view")
local workload, config, bash, rcfile, clock, launch, refresh, trace_library, trace_output = unpack(arg)
assert(Metrics.clock_name() == clock)
local now = Metrics.monotonic_seconds
launch, refresh = assert(tonumber(launch)), assert(tonumber(refresh))
local frame_count = 180
local model, first_frame, ready, settled, start, close
local tick, requests = 0, 0
local pending, geometry, presented = nil, nil, {}
local first_geometry
local input_interrupted
local synthetic_scroll = false
local trace, trace_api, trace_pointer, trace_frames
if trace_library then
  local ffi = require("ffi")
  ffi.cdef[[
    struct kiwi_trace;
    struct kiwi_trace_frame { uint64_t nanoseconds, sequence; uint32_t refresh_ns, flags; };
    struct kiwi_trace *kiwi_trace_create(void *window, const char *output_name);
    void kiwi_trace_destroy(struct kiwi_trace *);
    int kiwi_trace_request(struct kiwi_trace *);
    size_t kiwi_trace_frames(struct kiwi_trace *, const struct kiwi_trace_frame **);
  ]]
  trace_api = ffi.load(trace_library)
  trace_pointer = ffi.new("const struct kiwi_trace_frame *[1]")
  trace_frames = {}
end

local new_window, destroy_window, set_input_handlers = Window.new, Window.destroy, Window.set_input_handlers
function Window.new(width, height, _, options)
  options.focused = false
  local window = new_window(width, height, "Kiwi desktop timing", options)
  if trace_api then
    trace = trace_api.kiwi_trace_create(window.handle, trace_output)
    if trace == nil then
      window:destroy()
      error("Wayland presentation feedback unavailable for " .. trace_output .. " on the monotonic clock")
    end
  end
  return window
end

function Window:destroy()
  if trace then
    local count = tonumber(trace_api.kiwi_trace_frames(trace, trace_pointer))
    local first_at = workload == "lifecycle" and launch or start
    if first_at and close then
      for index = 0, count - 1 do
        local frame = trace_pointer[0][index]
        local seconds = tonumber(frame.nanoseconds) / 1e9
        if seconds >= first_at and seconds < close then
          trace_frames[#trace_frames + 1] = { present_ms = (seconds - launch) * 1000,
            sequence = string.format("%.0f", tonumber(frame.sequence)),
            refresh_ns = tonumber(frame.refresh_ns), flags = tonumber(frame.flags) }
        end
      end
    end
    trace_api.kiwi_trace_destroy(trace)
    trace = nil
  end
  return destroy_window(self)
end

function Window:set_input_handlers(on_text, on_key, on_pointer, on_focus)
  return set_input_handlers(self, function() input_interrupted = true end,
    function()
      input_interrupted = true
      return { handled = true, suppress_text = true }
    end, function(event)
      if synthetic_scroll then return on_pointer(event) end
      if event.kind ~= "motion" and event.kind ~= "move" then input_interrupted = true end
    end, on_focus)
end

local function prompt_visible(state)
  if state.title ~= "kiwi-desktop-ready" then return false end
  local prompt = "kiwi-ready>"
  for row = 0, state.rows - 1 do
    local matched = true
    for index = 1, #prompt do
      if state:get(index - 1, row).glyph ~= prompt:sub(index, index) then
        matched = false
        break
      end
    end
    if matched then return true end
  end
  return false
end

local render = Compositor.render
function Compositor:render(entries, ...)
  if trace then assert(trace_api.kiwi_trace_request(trace) ~= 0, "failed to request Wayland presentation feedback") end
  local rendered, reason = render(self, entries, ...)
  if not rendered then return rendered, reason end
  local at = now()
  assert(#entries == 1, "desktop timing requires one pane")
  model = entries[1].model
  first_frame = first_frame or at
  if not ready and model.columns >= 11 and prompt_visible(model) then
    ready, settled = at, at + 0.5
  end
  local width, height = self.context.width, self.context.height
  if not start and geometry and (width ~= geometry[1] or height ~= geometry[2]) and ready then
    -- Reset the settle time for Wayland's initial configure.
    settled = at + 0.5
  end
  geometry = { width, height }
  if pending then
    local matched
    if workload == "scroll" then
      local view = entries[1].present_model
      if pending.shift then
        matched = view.scroll_row_shift == pending.shift and view.history_offset == pending.offset
      else
        matched = view == model and model.history_offset == pending.whole_row
      end
    else
      matched = width == pending.width and height == pending.height
    end
    if matched then
      presented[#presented + 1] = { tick = pending.tick, ms = (at - launch) * 1000,
        request_to_present_ms = (at - pending.at) * 1000 }
      pending = nil
    end
  end
  return rendered, reason
end

local await = Host.await_events
function Host.await_events(application, current, timeout)
  local at = now()
  assert(not input_interrupted and not current.minimized, "desktop timing interrupted")
  assert(at - launch < 20, "desktop timing exceeded its deadline")
  if not ready then return await(application, current, math.min(timeout, 0.1)) end
  if at < settled then return await(application, current, math.min(timeout, settled - at)) end
  if not start then
    start = at
    first_geometry = geometry
    if workload == "scroll" then assert(model.scrollback:size() >= 100, "insufficient scrollback") end
  end
  local next_tick = math.floor((at - start) * refresh) + 1
  if workload == "lifecycle" or next_tick > frame_count then
    close = now()
    current:request_close()
    return
  end
  if next_tick > tick then
    tick, requests = next_tick, requests + 1
    pending = { tick = tick, at = now() }
    if workload == "scroll" then
      local before = model.history_offset + (model.history_fraction or 0)
      synthetic_scroll = true
      local scale = (current:content_scale())
      current.on_pointer({ kind = "wheel", x = 40, y = 70, delta = 0,
        precise_points = 1 / scale, horizontal_delta = 0, modifiers = 0 })
      synthetic_scroll = false
      local after = model.history_offset + (model.history_fraction or 0)
      assert(math.abs((after - before) * model.cell_height - 1) < 1e-6, "wheel input did not move the viewport by one pixel")
      local shift = ScrollView.shift(model)
      pending.shift, pending.offset = shift, model.history_offset + 1
      if not shift then
        pending.offset = nil
        pending.whole_row = model.history_offset
      end
    else
      local width = 720 + ((tick - 1) % 20) * 8
      local height = 450 + ((tick - 1) % 20) * 3
      local xscale, yscale = current:content_scale()
      pending.width, pending.height = math.floor(width * xscale + 0.5), math.floor(height * yscale + 0.5)
      current:set_size(width, height)
    end
    return await(application, current, 0)
  end
  return await(application, current, math.min(timeout, math.max(0, start + tick / refresh - at)))
end

arg = { "--config", config, "--no-restore-layout", "--no-extensions", "--shell-integration", "none",
  "--", bash, "--noprofile", "--rcfile", rcfile, "-i" }
require("kiwi.app.main")
assert(close and first_frame and ready, "desktop timing closed before completion")
assert(workload == "lifecycle" or #presented > 0, "no workload frames presented")
print("KIWI_DESKTOP_TIMING " .. Json.encode({ first_frame_ms = (first_frame - launch) * 1000,
  shell_prompt_ms = (ready - launch) * 1000, close_requested_ms = (close - launch) * 1000,
  requested = requests, scheduled = workload == "lifecycle" and 0 or frame_count,
  observed = presented, initial_drawable = first_geometry, wayland_presentations = trace_frames }))
