-- Benchmark-only hooks on the live WGPU controller.
local Metrics = require("kiwi.bench.process_metrics")
local gtk = os.getenv("KIWI_HOST") == "gtk"
local Host = require(gtk and "kiwi.app.gtk_host" or "kiwi.app.glfw_host")
local Window = require(gtk and "kiwi.platform.gtk_window" or "kiwi.platform.window")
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
local resize_frames, requested_sizes, acknowledged_tick = {}, {}, 0
local first_geometry
local first_display, settled_display, display_report
local input_interrupted
local synthetic_scroll = false
local resize_driver, resize_pid
local resize_driver_path = os.getenv("KIWI_BENCH_RESIZE_DRIVER")
if resize_driver_path then
  local ffi = require("ffi")
  ffi.cdef[[int getpid(void);]]
  resize_pid = tonumber(ffi.C.getpid())
  resize_driver = assert(io.popen("exec '" .. resize_driver_path:gsub("'", "'\\''") .. "'", "w"))
end
local resize_profile
if os.getenv("KIWI_BENCH_PROFILE_RESIZE") == "1" then
  resize_profile = {}
  local function time_method(object, name, phase)
    local method = object[name]
    local samples = {}
    resize_profile[phase] = samples
    local function record(before, ...)
      samples[#samples + 1] = (now() - before) * 1000
      return ...
    end
    object[name] = function(self, ...)
      if not start or close then return method(self, ...) end
      return record(now(), method(self, ...))
    end
  end
  local context = require("kiwi.gpu.context")
  local state = require("kiwi.terminal.state")
  time_method(context, "configure_surface", "configure")
  time_method(context, "begin_presentation_frame", "acquire")
  time_method(context, "present_presentation_frame", "submit_present")
  time_method(state, "resize", "terminal_resize")
  time_method(state, "reflow_primary", "primary_reflow")
  time_method(Compositor, "update_models", "update_models")
  time_method(Compositor, "render", "render")
end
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
  options = options or {}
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

local function present_request(request, at)
  presented[#presented + 1] = { tick = request.tick, ms = (at - launch) * 1000,
    request_to_present_ms = (at - request.at) * 1000 }
end

local render = Compositor.render
function Compositor:render(entries, ...)
  if trace then assert(trace_api.kiwi_trace_request(trace) ~= 0, "failed to request Wayland presentation feedback") end
  local rendered, reason = render(self, entries, ...)
  if not rendered then return rendered, reason end
  local at = now()
  assert(#entries == 1, "desktop timing requires one pane")
  model = entries[1].model
  if not first_frame and self.context.window.cocoa_display_timing then
    first_display = self.context.window:cocoa_display_timing()
  end
  first_frame = first_frame or at
  if not ready and model.columns >= 11 and prompt_visible(model) then
    ready, settled = at, at + 0.5
  end
  local width, height = self.context.width, self.context.height
  local size_changed = geometry and (width ~= geometry[1] or height ~= geometry[2])
  if not start and size_changed and ready then
    -- Reset the settle time for Wayland's initial configure.
    settled = at + 0.5
  end
  geometry = { width, height }
  if start and not close and workload == "resize" and size_changed then
    resize_frames[#resize_frames + 1] = { ms = (at - launch) * 1000, width = width, height = height }
    if resize_driver then
      local request = requested_sizes[width .. "x" .. height]
      if request and request.tick > acknowledged_tick then
        present_request(request, at)
        acknowledged_tick = request.tick
      end
    end
  end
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
      present_request(pending, at)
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
    first_geometry = geometry
    if current.cocoa_display_timing then settled_display = current:cocoa_display_timing() end
    if workload == "scroll" then assert(model.scrollback:size() >= 100, "insufficient scrollback") end
    at = now()
    start = at
  end
  local next_tick = math.floor((at - start) * refresh) + 1
  if workload == "lifecycle" or next_tick > frame_count then
    if current.cocoa_display_timing then
      display_report = assert(require("kiwi.bench.desktop_display").qualify(refresh, first_display, settled_display,
        current:cocoa_display_timing()))
    end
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
      if resize_driver then
        requested_sizes[pending.width .. "x" .. pending.height] = pending
        pending = nil
        assert(resize_driver:write(string.format("%d %d %d\n", resize_pid, width, height)))
        assert(resize_driver:flush())
      else
        current:set_size(width, height)
      end
    end
    return await(application, current, 0)
  end
  return await(application, current, math.min(timeout, math.max(0, start + tick / refresh - at)))
end

arg = { "--config", config, "--no-restore-layout", "--no-extensions", "--shell-integration", "none",
  "--", bash, "--noprofile", "--rcfile", rcfile, "-i" }
require("kiwi.app.main")
if resize_driver then assert(resize_driver:close(), "resize driver failed") end
assert(close and first_frame and ready, "desktop timing closed before completion")
assert(workload == "lifecycle" or #presented > 0, "no workload frames presented")
print("KIWI_DESKTOP_TIMING " .. Json.encode({ first_frame_ms = (first_frame - launch) * 1000,
  shell_prompt_ms = (ready - launch) * 1000, close_requested_ms = (close - launch) * 1000,
  requested = requests, scheduled = workload == "lifecycle" and 0 or frame_count,
  observed = presented, resize_frames = workload == "resize" and resize_frames or nil,
  initial_drawable = first_geometry, wayland_presentations = trace_frames,
  cocoa_display = display_report, resize_profile_ms = resize_profile }))
