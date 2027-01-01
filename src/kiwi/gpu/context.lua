local ffi = require("ffi")
local wgpu = require("kiwi.ffi.wgpu")

local Context = {}
Context.__index = Context

-- One WGPU instance, adapter, device and queue serve every window and tab in
-- the process; each window owns only its surface. A device per window leaked
-- driver memory each time one was torn down
-- (docs/evidence/2026-12-10-daily-use-soak.md). Entries are keyed by whether
-- timestamp queries were requested and counted by reference.
local shared_devices = {}

function Context.device_sharing_enabled()
  return os.getenv("KIWI_GPU_SHARED_DEVICE") ~= "0"
end

-- Closed windows' Metal layers and their surfaces kept for new windows on a
-- shared device, when the host can move a layer between windows.
-- KIWI_GPU_LAYER_POOL=0 turns this off.
Context.spare_surface_limit = 4

function Context.layer_pooling_enabled()
  return os.getenv("KIWI_GPU_LAYER_POOL") ~= "0"
end

local function release_spare_surfaces(api, entry)
  for _, spare in ipairs(entry.spare_surfaces or {}) do
    api.wgpuSurfaceRelease(spare.surface)
    spare.release_layer(spare.layer)
  end
  entry.spare_surfaces = nil
end

function Context.shared_device_count()
  local count = 0
  for _ in pairs(shared_devices) do count = count + 1 end
  return count
end

local function release_device_objects(api, holder)
  release_spare_surfaces(api, holder)
  if holder.cache then holder.cache:release_all(); holder.cache = nil end
  if holder.queue ~= nil then api.wgpuQueueRelease(holder.queue); holder.queue = nil end
  if holder.device ~= nil then
    api.wgpuDeviceDestroy(holder.device)
    api.wgpuDeviceRelease(holder.device)
    holder.device = nil
  end
  if holder.adapter ~= nil then api.wgpuAdapterRelease(holder.adapter); holder.adapter = nil end
  if holder.instance ~= nil then api.wgpuInstanceRelease(holder.instance); holder.instance = nil end
end

local function message_text(view)
  if view.data == nil then
    return "no message supplied"
  end
  return ffi.string(view.data, tonumber(view.length))
end

local function assert_handle(handle, label)
  if handle == nil then
    error(label .. " returned a null handle")
  end
  return handle
end

function Context.parse_framebuffer_expected_rgb(value)
  if value == nil or value == "" then return nil end
  assert(type(value) == "string", "expected framebuffer RGB must be a string")
  local red, green, blue = value:match("^(%d+),(%d+),(%d+)$")
  red, green, blue = tonumber(red), tonumber(green), tonumber(blue)
  for _, channel in ipairs({ red or -1, green or -1, blue or -1 }) do
    assert(channel ~= nil and channel >= 0 and channel <= 255 and channel % 1 == 0,
      "expected framebuffer RGB must be R,G,B with byte channels")
  end
  return { red = red, green = green, blue = blue }
end

function Context.select_surface_format(formats, count, constants)
  assert(formats ~= nil and type(count) == "number" and count >= 1, "surface needs at least one format")
  constants = constants or wgpu.constants
  for _, preferred in ipairs({ constants.texture_format_bgra8_unorm_srgb, constants.texture_format_rgba8_unorm_srgb }) do
    for index = 0, count - 1 do
      if tonumber(formats[index]) == preferred then return preferred, true end
    end
  end
  return tonumber(formats[0]), false
end

function Context.select_present_mode(modes, count, preference)
  local constants = wgpu.constants
  if preference == "mailbox" then
    for index = 0, count - 1 do
      if tonumber(modes[index]) == constants.present_mailbox then return constants.present_mailbox end
    end
  end
  return constants.present_fifo
end

function Context.new(host, window, options)
  options = options or {}
  assert(type(host) == "table" and type(host.create_surface) == "function" and type(host.set_drawable_size) == "function", "GPU context needs a host surface provider")
  assert(options.gpu_timestamps == nil or type(options.gpu_timestamps) == "boolean", "GPU timestamp option must be a boolean")
  assert(options.framebuffer_capture == nil or type(options.framebuffer_capture) == "boolean", "framebuffer capture option must be a boolean")
  assert(options.framebuffer_expected_rgb == nil or type(options.framebuffer_expected_rgb) == "string", "expected framebuffer RGB must be a string")
  local present_mode = os.getenv("KIWI_WGPU_PRESENT_MODE")
  assert(present_mode == nil or present_mode == "fifo" or present_mode == "mailbox",
    "KIWI_WGPU_PRESENT_MODE must be fifo or mailbox")
  local self = setmetatable({
    host = host,
    window = window,
    native = wgpu,
    performance_trace = options.performance_trace,
    trace_window = options.trace_window,
    preferred_present_mode = present_mode,
    framebuffer_capture_requested = options.framebuffer_capture == true,
    framebuffer_expected_rgb = Context.parse_framebuffer_expected_rgb(options.framebuffer_expected_rgb),
    framebuffer_samples = {},
  }, Context)
  local shared = options.share
  assert(shared == nil or (getmetatable(shared) == Context and shared.device ~= nil), "a shared GPU context must be live")
  local pool_key
  if shared == nil and options.share_device ~= false and Context.device_sharing_enabled() then
    pool_key = options.gpu_timestamps == true and "timestamps" or "plain"
    local entry = shared_devices[pool_key]
    if entry then
      shared = entry
      entry.references = entry.references + 1
      self.shared_entry = entry
    end
  end
  local ok, result = xpcall(function()
    local api = wgpu.lib
    if shared then
      -- Draw this window with the shared (or another context's) instance,
      -- adapter, device and queue; only the surface is this window's own.
      -- destroy() leaves the borrowed objects to their owner.
      self.borrowed = true
      self.instance, self.adapter, self.device, self.queue = shared.instance, shared.adapter, shared.device, shared.queue
      self.adapter_info = shared.adapter_info
      self.timestamp_query_supported = shared.timestamp_query_supported
      self.timestamp_query_requested = shared.timestamp_query_requested
      self.timestamp_query_enabled = shared.timestamp_query_enabled
      self.timestamp_query_reason = shared.timestamp_query_reason
      local spares = self.shared_entry and self.shared_entry.spare_surfaces
      local spare = spares and Context.layer_pooling_enabled() and host.adopt_layer and table.remove(spares)
      if spare and host.adopt_layer(window, spare.layer) then
        self.surface = spare.surface
        self.reused_surface = true
      else
        if spare then
          api.wgpuSurfaceRelease(spare.surface)
          spare.release_layer(spare.layer)
        end
        local surface = host.create_surface(self.instance, window)
        local surface_error = host.surface_error and host.surface_error() or ffi.string(wgpu.surface.kiwi_surface_last_error())
        self.surface = assert_handle(surface, "host surface creation: " .. surface_error)
      end
      self:configure_surface()
      self.effect = self:prepare_effects(options)
      return
    end
    local instance_descriptor = ffi.new("WGPUInstanceDescriptor")
    self.instance = assert_handle(api.wgpuCreateInstance(instance_descriptor), "wgpuCreateInstance")
    local surface = host.create_surface(self.instance, window)
    local surface_error = host.surface_error and host.surface_error() or ffi.string(wgpu.surface.kiwi_surface_last_error())
    self.surface = assert_handle(surface, "host surface creation: " .. surface_error)

    self.adapter = wgpu.surface.kiwi_request_adapter_sync(self.instance, self.surface)
    if self.adapter == nil then
      error("Unable to request a " .. ffi.string(wgpu.surface.kiwi_native_backend_name()) .. " adapter: " .. ffi.string(wgpu.surface.kiwi_surface_last_error()))
    end

    local adapter_info = ffi.new("WGPUAdapterInfo")
    if api.wgpuAdapterGetInfo(self.adapter, adapter_info) ~= 1 then
      error("wgpuAdapterGetInfo failed")
    end
    self.adapter_info = {
      vendor = message_text(adapter_info.vendor),
      device = message_text(adapter_info.device),
      description = message_text(adapter_info.description),
      backend = adapter_info.backendType,
      backend_name = adapter_info.backendType == wgpu.surface.kiwi_native_backend_type()
        and ffi.string(wgpu.surface.kiwi_native_backend_name()) or ("backend-" .. adapter_info.backendType),
    }
    api.wgpuAdapterInfoFreeMembers(adapter_info)
    self.timestamp_query_supported = api.wgpuAdapterHasFeature(self.adapter, 9) ~= 0
    self.timestamp_query_requested = options.gpu_timestamps == true
    if self.timestamp_query_requested and self.timestamp_query_supported then
      self.device = wgpu.surface.kiwi_request_timestamp_device_sync(self.instance, self.adapter)
      if self.device ~= nil then
        self.timestamp_query_enabled = true
        self.timestamp_query_reason = "enabled"
      else
        self.timestamp_query_reason = ffi.string(wgpu.surface.kiwi_surface_last_error())
      end
    elseif not self.timestamp_query_supported then
      self.timestamp_query_reason = "adapter does not expose timestamp-query"
    else
      self.timestamp_query_reason = "disabled by configuration"
    end
    if self.device == nil then
      self.device = wgpu.surface.kiwi_request_device_sync(self.instance, self.adapter)
    end
    if self.device == nil then
      error("Unable to create a wgpu device: " .. ffi.string(wgpu.surface.kiwi_surface_last_error()))
    end
    self.queue = assert_handle(api.wgpuDeviceGetQueue(self.device), "wgpuDeviceGetQueue")
    if pool_key then
      local entry = {
        key = pool_key, references = 1,
        instance = self.instance, adapter = self.adapter, device = self.device, queue = self.queue,
        adapter_info = self.adapter_info,
        timestamp_query_supported = self.timestamp_query_supported,
        timestamp_query_requested = self.timestamp_query_requested,
        timestamp_query_enabled = self.timestamp_query_enabled,
        timestamp_query_reason = self.timestamp_query_reason,
      }
      shared_devices[pool_key] = entry
      self.shared_entry, self.borrowed = entry, true
    end
    self:configure_surface()
    self.effect = self:prepare_effects(options)
  end, debug.traceback)
  if not ok then
    self:destroy()
    error(result, 0)
  end
  return self
end

function Context:timestamp_status()
  return {
    requested = self.timestamp_query_requested == true,
    supported = self.timestamp_query_supported == true,
    enabled = self.timestamp_query_enabled == true,
    reason = self.timestamp_query_reason,
  }
end

function Context:configure_surface()
  local trace = self.performance_trace
  local started = trace and trace.clock()
  local width, height = self.window:drawable_size()
  if width <= 0 or height <= 0 then
    return false
  end
  if not self.host.set_drawable_size(self.window, width, height) then
    local surface_error = self.host.surface_error and self.host.surface_error() or ffi.string(self.native.surface.kiwi_surface_last_error())
    error("Unable to update native surface drawable size: " .. surface_error)
  end
  local capabilities = ffi.new("WGPUSurfaceCapabilities")
  if self.native.lib.wgpuSurfaceGetCapabilities(self.surface, self.adapter, capabilities) ~= 1 or capabilities.formatCount == 0 or capabilities.alphaModeCount == 0 then
    error("Unable to query surface capabilities")
  end
  local supports_copy_src = math.floor(tonumber(capabilities.usages) / self.native.constants.texture_usage_copy_src) % 2 == 1
  if self.framebuffer_capture_requested and not supports_copy_src then
    self.native.lib.wgpuSurfaceCapabilitiesFreeMembers(capabilities)
    error("surface does not expose copy-src usage required for framebuffer capture")
  end
  self.surface_format, self.surface_is_srgb = Context.select_surface_format(capabilities.formats, tonumber(capabilities.formatCount), self.native.constants)
  local config = ffi.new("WGPUSurfaceConfiguration")
  config.device = self.device
  config.format = self.surface_format
  config.usage = self.native.constants.texture_usage_render_attachment
  if self.framebuffer_capture_requested then config.usage = config.usage + self.native.constants.texture_usage_copy_src end
  config.width = width
  config.height = height
  local transparent = self.host.has_transparent_framebuffer and self.host.has_transparent_framebuffer(self.window) == true
  local needs_alpha = self.host.needs_alpha_surface and self.host.needs_alpha_surface(self.window) == true
  local alpha_mode, alpha_supported = require("kiwi.gpu.surface_alpha").select(
    capabilities.alphaModes, tonumber(capabilities.alphaModeCount), transparent or needs_alpha)
  config.alphaMode = alpha_mode
  self.transparency_supported = transparent == true and alpha_supported
  self.surface_alpha_mode = tonumber(config.alphaMode)
  config.presentMode = Context.select_present_mode(capabilities.presentModes,
    tonumber(capabilities.presentModeCount), self.preferred_present_mode)
  self.surface_present_mode = config.presentMode
  self.native.lib.wgpuSurfaceConfigure(self.surface, config)
  self.native.lib.wgpuSurfaceCapabilitiesFreeMembers(capabilities)
  if self.framebuffer_capture ~= nil then
    self.native.surface.kiwi_framebuffer_capture_destroy(self.framebuffer_capture)
    self.framebuffer_capture = nil
  end
  if self.framebuffer_capture_requested then
    self.native.surface.kiwi_surface_clear_error()
    self.framebuffer_capture = self.native.surface.kiwi_framebuffer_capture_new(self.instance, self.device, width, height, self.surface_format)
    if self.framebuffer_capture == nil then
      error("Unable to create framebuffer capture: " .. ffi.string(self.native.surface.kiwi_surface_last_error()))
    end
    if self.framebuffer_expected_rgb then
      local expected = self.framebuffer_expected_rgb
      assert(self.native.surface.kiwi_framebuffer_capture_set_expected_rgb(self.framebuffer_capture,
        expected.red, expected.green, expected.blue, 4) ~= 0, "could not configure framebuffer RGB expectation")
    end
    self.framebuffer_samples = {}
  end
  self.width = width
  self.height = height
  self.window.resized = false
  if trace then trace:record("surface-configure", self.trace_window, started, width, height, tonumber(config.presentMode)) end
  return true
end

local function presentation_frame_assertion(context, frame)
  assert(type(frame) == "table" and frame.context == context, "presentation frame belongs to another context")
  assert(frame.state == "acquired", "presentation frame is no longer acquired")
end

local function release_presentation_frame(context, frame)
  local api = context.native.lib
  if frame.encoder ~= nil then
    api.wgpuCommandEncoderRelease(frame.encoder)
    frame.encoder = nil
  end
  if frame.surface_view ~= nil then
    api.wgpuTextureViewRelease(frame.surface_view)
    frame.surface_view, frame.view = nil, nil
  end
  if frame.texture ~= nil then
    api.wgpuTextureRelease(frame.texture)
    frame.texture = nil
  end
end

-- A presentation frame is intentionally opaque to the compositor. The current
-- implementation carries WGPU handles, but a host-owned renderer can provide
-- another frame type without teaching window/session code about its graphics
-- API.
function Context:begin_presentation_frame()
  local width, height = self.window:drawable_size()
  if self.window.minimized or width <= 0 or height <= 0 then return nil, "zero-sized drawable" end
  if self.window.resized or width ~= self.width or height ~= self.height then
    self.window.resized = true
    if not self:configure_surface() then return nil, "zero-sized drawable" end
  end
  local api = self.native.lib
  local constants = self.native.constants
  local surface_texture = ffi.new("WGPUSurfaceTexture")
  local trace = self.performance_trace
  local started = trace and trace.clock()
  api.wgpuSurfaceGetCurrentTexture(self.surface, surface_texture)
  if trace then trace:record("surface-acquire", self.trace_window, started, tonumber(surface_texture.status)) end
  if surface_texture.status == constants.surface_occluded then
    if surface_texture.texture ~= nil then api.wgpuTextureRelease(surface_texture.texture) end
    return nil, "surface occluded"
  end
  if surface_texture.status ~= constants.surface_success_optimal and surface_texture.status ~= constants.surface_success_suboptimal then
    if surface_texture.texture ~= nil then api.wgpuTextureRelease(surface_texture.texture) end
    if surface_texture.status == constants.surface_acquire_timeout then return nil, "surface acquire timeout" end
    return nil, "surface acquire status " .. tonumber(surface_texture.status)
  end
  local frame = {
    backend = "wgpu",
    context = self,
    state = "acquired",
    surface_status = tonumber(surface_texture.status),
    texture = surface_texture.texture,
  }
  local ok, result = xpcall(function()
    frame.surface_view = assert_handle(api.wgpuTextureCreateView(frame.texture, nil), "surface texture view creation")
    frame.effect = self.effect
    if frame.effect then frame.effect:resize(self.width, self.height) end
    frame.view = frame.effect and frame.effect.view or frame.surface_view
    frame.encoder = assert_handle(api.wgpuDeviceCreateCommandEncoder(self.device, nil), "command encoder creation")
  end, debug.traceback)
  if ok then return frame end
  release_presentation_frame(self, frame)
  frame.state = "aborted"
  error(result, 0)
end

function Context:abort_presentation_frame(frame)
  presentation_frame_assertion(self, frame)
  release_presentation_frame(self, frame)
  frame.state = "aborted"
  return true
end

function Context:prepare_effects(options)
  local shaders = options.custom_shaders or options.custom_shader_source
  local translucent = not options.solid and (options.background_opacity or 1) < 1
  if shaders or (translucent and self.surface_alpha_mode == 3) then
    if type(shaders) == "table" then require("kiwi.renderer.shader_runner").verify(shaders, translucent) end
    local effect = require("kiwi.renderer.postprocess").new(self, shaders, { translucent = translucent })
    effect.animated = shaders ~= nil and options.custom_shader_animation == true
    return effect
  end
end

function Context:set_effects(effect)
  local previous = self.effect
  self.effect = effect
  if previous then previous:destroy() end
end

function Context:finish_presentation_effects(frame)
  presentation_frame_assertion(self, frame)
  if frame.effect and not frame.effects_encoded then
    frame.effect:encode(frame.encoder, frame.surface_view, self.window:time())
    frame.effects_encoded = true
  end
end

function Context:present_presentation_frame(frame)
  presentation_frame_assertion(self, frame)
  local api = self.native.lib
  local completed = false
  local trace = self.performance_trace
  local ok, presented, present_reason = xpcall(function()
    self:finish_presentation_effects(frame)
    local commands = assert_handle(api.wgpuCommandEncoderFinish(frame.encoder, nil), "command-buffer creation")
    local command_list = ffi.new("WGPUCommandBuffer[1]")
    command_list[0] = commands
    local started = trace and trace.clock()
    api.wgpuQueueSubmit(self.queue, 1, command_list)
    if trace then trace:record("queue-submit", self.trace_window, started) end
    api.wgpuCommandBufferRelease(commands)
    api.wgpuCommandEncoderRelease(frame.encoder)
    frame.encoder = nil
    api.wgpuTextureViewRelease(frame.surface_view)
    frame.surface_view, frame.view = nil, nil
    started = trace and trace.clock()
    local present_status = api.wgpuSurfacePresent(self.surface)
    if trace then trace:record("surface-present", self.trace_window, started, tonumber(present_status)) end
    api.wgpuTextureRelease(frame.texture)
    frame.texture = nil
    frame.state = "presented"
    completed = true
    if frame.surface_status == self.native.constants.surface_success_suboptimal then self.window.resized = true end
    if present_status ~= 1 then return nil, "surface present status " .. tonumber(present_status) end
    local native_error = ffi.string(self.native.surface.kiwi_surface_last_error())
    if #native_error > 0 then return nil, "native GPU error: " .. native_error end
    return true
  end, debug.traceback)
  if not ok then
    if not completed then
      release_presentation_frame(self, frame)
      frame.state = "aborted"
    end
    error(presented, 0)
  end
  return presented, present_reason
end

function Context:begin_framebuffer_capture(frame)
  if self.framebuffer_capture == nil then return false end
  assert(type(frame) == "number" and frame >= 0 and frame % 1 == 0, "framebuffer capture frame must be a non-negative integer")
  return self.native.surface.kiwi_framebuffer_capture_begin(self.framebuffer_capture, frame) ~= 0
end

function Context:abort_framebuffer_capture()
  if self.framebuffer_capture ~= nil then self.native.surface.kiwi_framebuffer_capture_abort(self.framebuffer_capture) end
end

function Context:encode_framebuffer_capture(encoder, texture)
  if self.framebuffer_capture ~= nil then
    self.native.surface.kiwi_framebuffer_capture_encode(self.framebuffer_capture, encoder, texture)
  end
end

function Context:submit_framebuffer_capture()
  if self.framebuffer_capture ~= nil then self.native.surface.kiwi_framebuffer_capture_submit(self.framebuffer_capture) end
end

function Context:poll_framebuffer_capture()
  if self.framebuffer_capture == nil then return {} end
  local sample = ffi.new("KiwiFramebufferSample[1]")
  local captured = {}
  while true do
    local status = self.native.surface.kiwi_framebuffer_capture_poll(self.framebuffer_capture, sample)
    if status == 0 then break end
    if status < 0 then error("Framebuffer capture failed: " .. ffi.string(self.native.surface.kiwi_surface_last_error())) end
    local item = {
      blue_dominant_pixels = tonumber(sample[0].blue_dominant_pixels),
      checksum = tostring(sample[0].checksum),
      frame = tonumber(sample[0].frame),
      expected_rgb_pixels = tonumber(sample[0].expected_rgb_pixels),
      modal_rgb = tonumber(sample[0].modal_rgb),
      modal_rgb_pixels = tonumber(sample[0].modal_rgb_pixels),
      opaque_pixels = tonumber(sample[0].opaque_pixels),
      fully_opaque_pixels = tonumber(sample[0].fully_opaque_pixels),
      transparent_pixels = tonumber(sample[0].transparent_pixels),
      red_dominant_pixels = tonumber(sample[0].red_dominant_pixels),
    }
    captured[#captured + 1] = item
    self.framebuffer_samples[#self.framebuffer_samples + 1] = item
    if #self.framebuffer_samples > 32 then table.remove(self.framebuffer_samples, 1) end
  end
  return captured
end

function Context:framebuffer_capture_snapshot()
  local samples = {}
  for index, sample in ipairs(self.framebuffer_samples) do
    samples[index] = {
      blue_dominant_pixels = sample.blue_dominant_pixels,
      checksum = sample.checksum,
      frame = sample.frame,
      expected_rgb_pixels = sample.expected_rgb_pixels,
      modal_rgb = sample.modal_rgb,
      modal_rgb_pixels = sample.modal_rgb_pixels,
      opaque_pixels = sample.opaque_pixels,
      fully_opaque_pixels = sample.fully_opaque_pixels,
      transparent_pixels = sample.transparent_pixels,
      red_dominant_pixels = sample.red_dominant_pixels,
    }
  end
  return {
    dropped = self.framebuffer_capture and tonumber(self.native.surface.kiwi_framebuffer_capture_dropped(self.framebuffer_capture)) or 0,
    expected_rgb = self.framebuffer_expected_rgb and {
      blue = self.framebuffer_expected_rgb.blue,
      green = self.framebuffer_expected_rgb.green,
      red = self.framebuffer_expected_rgb.red,
      tolerance = 4,
    } or nil,
    pending = self.framebuffer_capture and tonumber(self.native.surface.kiwi_framebuffer_capture_pending(self.framebuffer_capture)) or 0,
    samples = samples,
  }
end

function Context:next_renderer_generation()
  self.renderer_generation = (self.renderer_generation or 0) + 1
  return self.renderer_generation
end

function Context:probe_timestamp_queries()
  if not self.timestamp_query_supported then
    return false, "adapter does not expose timestamp-query"
  end
  self.native.surface.kiwi_surface_clear_error()
  local ok = self.native.surface.kiwi_timestamp_query_probe(self.instance, self.adapter) ~= 0
  return ok, ffi.string(self.native.surface.kiwi_surface_last_error())
end

-- A closed window's Metal layer otherwise keeps the last image it showed,
-- about one window-sized buffer per closed tab, until Kiwi quits
-- (docs/evidence/2026-12-10-daily-use-soak.md). Closing replaces it with a 1x1
-- frame. KIWI_GPU_CLOSE_FLUSH=0 keeps it, for comparison; contents clears the
-- layer instead, after which the pooled layer never shows another frame and
-- the next tab stays blank (docs/evidence/2026-12-30-macos-status-marks.md).
function Context.close_flush_mode()
  local mode = os.getenv("KIWI_GPU_CLOSE_FLUSH")
  if mode == "0" then return nil end
  if mode == "contents" then return mode end
  return "tiny"
end

function Context:present_tiny_frame()
  local api = self.native.lib
  if not self.surface_format or not self.host.set_drawable_size(self.window, 1, 1) then return false end
  local config = ffi.new("WGPUSurfaceConfiguration")
  config.device = self.device
  config.format = self.surface_format
  config.usage = self.native.constants.texture_usage_render_attachment
  config.width, config.height = 1, 1
  config.alphaMode = self.surface_alpha_mode or 0
  config.presentMode = self.surface_present_mode or 0
  api.wgpuSurfaceConfigure(self.surface, config)
  local surface_texture = ffi.new("WGPUSurfaceTexture")
  api.wgpuSurfaceGetCurrentTexture(self.surface, surface_texture)
  local constants = self.native.constants
  local ok = surface_texture.status == constants.surface_success_optimal
    or surface_texture.status == constants.surface_success_suboptimal
  if ok then api.wgpuSurfacePresent(self.surface) end
  if surface_texture.texture ~= nil then api.wgpuTextureRelease(surface_texture.texture) end
  return ok
end

function Context:destroy()
  local api = self.native.lib
  local flush = self.surface ~= nil and Context.close_flush_mode()
  if flush then
    if flush == "tiny" then pcall(self.present_tiny_frame, self) end
    if self.host.flush_layer then self.host.flush_layer(self.window, flush == "contents") end
  end
  if self.effect then self.effect:destroy(); self.effect = nil end
  if self.framebuffer_capture ~= nil then
    self.native.surface.kiwi_framebuffer_capture_destroy(self.framebuffer_capture)
    self.framebuffer_capture = nil
  end
  local entry = self.shared_entry
  if self.surface ~= nil then
    api.wgpuSurfaceUnconfigure(self.surface)
    local host = self.host
    local spares = entry and (entry.spare_surfaces or {})
    local layer = spares and #spares < Context.spare_surface_limit and Context.layer_pooling_enabled()
      and host.take_layer and host.adopt_layer and host.release_layer and host.take_layer(self.window)
    if layer then
      entry.spare_surfaces = spares
      spares[#spares + 1] = { surface = self.surface, layer = layer, release_layer = host.release_layer }
    else
      api.wgpuSurfaceRelease(self.surface)
    end
    self.surface = nil
  end
  self.shared_entry = nil
  if entry then
    entry.references = entry.references - 1
    if entry.references <= 0 then
      if shared_devices[entry.key] == entry then shared_devices[entry.key] = nil end
      release_device_objects(api, entry)
    end
  end
  if self.borrowed then
    self.queue, self.device, self.adapter, self.instance = nil, nil, nil, nil
    return
  end
  release_device_objects(api, self)
end

-- Stop handing this context's shared device to new windows, for example after
-- the device was lost. Windows already using it keep it until they recreate
-- their own context; it is released when the last one is destroyed.
function Context:retire_shared_device()
  local entry = self.shared_entry
  if entry and shared_devices[entry.key] == entry then shared_devices[entry.key] = nil end
end

return Context
