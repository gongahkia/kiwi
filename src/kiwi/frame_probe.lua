-- Draw many frames in one long-lived window and report how memory grows per frame.
--
-- usage: luajit src/kiwi/frame_probe.lua MODE [FRAMES]
--
-- Each mode adds one kind of per-frame GPU work to a presented frame:
--   present  acquire, clear-free submit and present only
--   pass     plus an empty render pass that clears the frame
--   write    plus a 64 KiB wgpuQueueWriteBuffer into a storage buffer
--   texture  plus a 64 KiB wgpuQueueWriteTexture into a texture
--   rect     Kiwi's pane-rectangle drawing: a small write, a pass and a draw
--   text     Kiwi's renderer and compositor drawing a terminal whose text
--            changes every frame
--   churn-texture  each frame creates a 1 MiB texture, writes it, then
--            destroys and releases it, as a closing tab does with its atlas
--   churn-buffer   the same with a 1 MiB storage buffer
-- Append "+drained" to drain an Objective-C autorelease pool each frame, and
-- "+poll" to wait for the GPU (wgpuDevicePoll) after each frame.
-- The probe samples physical footprint every 250 frames after a warm-up, fits
-- a line, and prints one JSON line with KiB per frame, the growth in vmmap's
-- "owned unmapped memory", and the WGPU objects alive at the end.
local ffi = require("ffi")
local Context = require("kiwi.gpu.context")
local Host = require("kiwi.app.glfw_host")
local Window = require("kiwi.platform.window")

assert(ffi.os == "OSX", "the frame probe uses Cocoa and vmmap")
local mode = arg[1] or ""
local base, flags = mode:match("^([a-z%-]+)(.*)$")
local kinds = { present = true, pass = true, write = true, texture = true, rect = true, text = true,
  ["churn-texture"] = true, ["churn-buffer"] = true }
assert(base and kinds[base], "usage: frame_probe.lua present|pass|write|texture|rect|text|churn-texture|churn-buffer[+drained][+poll] [FRAMES]")
local drained, polled = flags:find("+drained", 1, true) ~= nil, flags:find("+poll", 1, true) ~= nil
local frames = tonumber(arg[2] or "3000")
local warm_up, sample_every = 200, 250

pcall(ffi.cdef, "int getpid(void);")
pcall(ffi.cdef, "void *objc_autoreleasePoolPush(void); void objc_autoreleasePoolPop(void *pool);")
pcall(ffi.cdef, [[
typedef struct KiwiProbeRegistryReport { size_t allocated, kept, released, element_size; } KiwiProbeRegistryReport;
typedef struct KiwiProbeGlobalReport { KiwiProbeRegistryReport surfaces; KiwiProbeRegistryReport hub[17]; } KiwiProbeGlobalReport;
void wgpuGenerateReport(void *instance, KiwiProbeGlobalReport *report);
uint32_t wgpuDevicePoll(void *device, uint32_t wait, const uint64_t *submission_index);
]])
local hub_names = { "adapters", "devices", "queues", "pipeline_layouts", "shader_modules", "bind_group_layouts",
  "bind_groups", "command_buffers", "render_bundles", "render_pipelines", "compute_pipelines", "pipeline_caches",
  "query_sets", "buffers", "textures", "texture_views", "samplers" }

local function footprint()
  local pipe = assert(io.popen("footprint " .. ffi.C.getpid() .. " 2>/dev/null"))
  local text = pipe:read("*a")
  pipe:close()
  local value, unit = text:match("Footprint:%s+([%d.]+)%s+([KMG]B)")
  if not value then return 0 end
  return tonumber(value) * ({ KB = 1 / 1024, MB = 1, GB = 1024 })[unit]
end

local function unmapped()
  local pipe = assert(io.popen("vmmap --summary " .. ffi.C.getpid() .. " 2>/dev/null"))
  local text = pipe:read("*a")
  pipe:close()
  local value, unit = text:match("\nowned unmapped memory%s+%S+%s+%S+%s+([%d.]+)([KMG])")
  return value and tonumber(value) * ({ K = 1 / 1024, M = 1, G = 1024 })[unit] or 0
end

local window = Window.new(800, 600, "Kiwi frame probe")
local context = Context.new(Host, window, {})
local api, c = context.native.lib, context.native.constants

local upload_bytes = 64 * 1024
local upload = ffi.new("uint8_t[?]", upload_bytes)
local churn_bytes = 1024 * 1024
local churn_data = ffi.new("uint8_t[?]", churn_bytes)

local function texture_descriptor(side)
  local descriptor = ffi.new("WGPUTextureDescriptor")
  descriptor.usage = c.texture_usage_copy_dst + c.texture_usage_texture_binding
  descriptor.dimension = c.texture_dimension_2d
  descriptor.size.width, descriptor.size.height, descriptor.size.depthOrArrayLayers = side, side, 1
  descriptor.format = c.texture_format_rgba8_unorm
  descriptor.mipLevelCount, descriptor.sampleCount = 1, 1
  return descriptor
end

-- Create, fill, and free one resource, the way a closing tab frees its own.
local function churn(kind)
  if kind == "churn-texture" then
    local made = api.wgpuDeviceCreateTexture(context.device, texture_descriptor(512))
    local destination = ffi.new("WGPUTexelCopyTextureInfo")
    destination.texture, destination.aspect = made, c.texture_aspect_all
    local layout = ffi.new("WGPUTexelCopyBufferLayout", { bytesPerRow = 512 * 4, rowsPerImage = 512 })
    api.wgpuQueueWriteTexture(context.queue, destination, churn_data, churn_bytes, layout,
      ffi.new("WGPUExtent3D", { width = 512, height = 512, depthOrArrayLayers = 1 }))
    return function() api.wgpuTextureDestroy(made); api.wgpuTextureRelease(made) end
  end
  local made = api.wgpuDeviceCreateBuffer(context.device, ffi.new("WGPUBufferDescriptor",
    { size = churn_bytes, usage = c.buffer_usage_storage + c.buffer_usage_copy_dst }))
  api.wgpuQueueWriteBuffer(context.queue, made, 0, churn_data, churn_bytes)
  return function() api.wgpuBufferDestroy(made); api.wgpuBufferRelease(made) end
end
local storage, texture, rectangles, text
if base == "write" then
  storage = api.wgpuDeviceCreateBuffer(context.device, ffi.new("WGPUBufferDescriptor",
    { size = upload_bytes, usage = c.buffer_usage_storage + c.buffer_usage_copy_dst }))
elseif base == "texture" then
  local descriptor = ffi.new("WGPUTextureDescriptor")
  descriptor.usage = c.texture_usage_copy_dst + c.texture_usage_texture_binding
  descriptor.dimension = c.texture_dimension_2d
  descriptor.size.width, descriptor.size.height, descriptor.size.depthOrArrayLayers = 128, 128, 1
  descriptor.format = c.texture_format_rgba8_unorm
  descriptor.mipLevelCount, descriptor.sampleCount = 1, 1
  texture = api.wgpuDeviceCreateTexture(context.device, descriptor)
elseif base == "rect" then
  rectangles = require("kiwi.renderer.rectangles").new(context)
elseif base == "text" then
  local FontSystem = require("kiwi.font.system")
  local Renderer = require("kiwi.renderer.renderer")
  local Compositor = require("kiwi.renderer.compositor")
  local Terminal = require("kiwi.session.terminal")
  text = { font = FontSystem.new({ pixel_height = 28 }) }
  text.terminal = Terminal.new({ columns = 60, rows = 16, scrollback_limit = 2000 })
  text.state = Terminal.state(text.terminal)
  text.renderer = Renderer.new(context, text.font, text.state, { scrollbar_policy = "never" })
  text.compositor = Compositor.new(context)
end

local function clear_pass(frame)
  local attachment = ffi.new("WGPURenderPassColorAttachment", {
    view = frame.view, depthSlice = 0xffffffff, loadOp = c.load_clear, storeOp = c.store_store,
  })
  local pass = api.wgpuCommandEncoderBeginRenderPass(frame.encoder,
    ffi.new("WGPURenderPassDescriptor", { colorAttachmentCount = 1, colorAttachments = attachment }))
  api.wgpuRenderPassEncoderEnd(pass)
  api.wgpuRenderPassEncoderRelease(pass)
end

local function draw(index)
  window:poll_events()
  if base == "text" then
    text.terminal:write(string.format("\27[1;3%dmframe %d 界 é ✓ 🙂\27[0m\r\n", index % 7 + 1, index))
    text.compositor:render({ { renderer = text.renderer, model = text.state,
      viewport = { x = 0, y = 0, width = context.width, height = context.height } } }, window:time())
    return
  end
  local frame = context:begin_presentation_frame()
  if not frame then return end
  if base:match("^churn") then
    churn_data[0] = index % 256
    local free = churn(base)
    clear_pass(frame)
    context:present_presentation_frame(frame)
    free()
    return
  end
  upload[0] = index % 256
  if base == "write" then api.wgpuQueueWriteBuffer(context.queue, storage, 0, upload, upload_bytes) end
  if base == "texture" then
    local destination = ffi.new("WGPUTexelCopyTextureInfo")
    destination.texture, destination.aspect = texture, c.texture_aspect_all
    local layout = ffi.new("WGPUTexelCopyBufferLayout", { bytesPerRow = 128 * 4, rowsPerImage = 128 })
    local extent = ffi.new("WGPUExtent3D", { width = 128, height = 128, depthOrArrayLayers = 1 })
    api.wgpuQueueWriteTexture(context.queue, destination, upload, upload_bytes, layout, extent)
  end
  if base == "pass" or base == "write" or base == "texture" then clear_pass(frame) end
  if base == "rect" then
    rectangles:draw(frame, { { x = 10, y = 10, width = 200 + index % 50, height = 100, color = 0x3366cc } })
  end
  context:present_presentation_frame(frame)
end

local function step(index)
  local pool = drained and ffi.C.objc_autoreleasePoolPush() or nil
  draw(index)
  if polled then api.wgpuDevicePoll(context.device, 1, nil) end
  if pool then ffi.C.objc_autoreleasePoolPop(pool) end
end

for index = 1, warm_up do step(index) end
local unmapped_before = unmapped()
local samples = { { 0, footprint() } }
for index = 1, frames do
  step(warm_up + index)
  if index % sample_every == 0 then samples[#samples + 1] = { index, footprint() } end
end
local unmapped_after = unmapped()

local count, sum_x, sum_y, sum_xx, sum_xy = #samples, 0, 0, 0, 0
for _, sample in ipairs(samples) do
  sum_x, sum_y = sum_x + sample[1], sum_y + sample[2]
  sum_xx, sum_xy = sum_xx + sample[1] * sample[1], sum_xy + sample[1] * sample[2]
end
local slope = (count * sum_xy - sum_x * sum_y) / (count * sum_xx - sum_x * sum_x)
local intercept = (sum_y - slope * sum_x) / count
local mean, total, residual = sum_y / count, 0, 0
for _, sample in ipairs(samples) do
  total = total + (sample[2] - mean) ^ 2
  residual = residual + (sample[2] - (intercept + slope * sample[1])) ^ 2
end
local series = {}
for _, sample in ipairs(samples) do series[#series + 1] = string.format("%.0f", sample[2]) end

local report = ffi.new("KiwiProbeGlobalReport")
api.wgpuGenerateReport(context.instance, report)
local live = {}
for index, name in ipairs(hub_names) do
  local allocated = tonumber(report.hub[index - 1].allocated)
  if allocated > 0 then live[#live + 1] = string.format('"%s":%d', name, allocated) end
end

io.stdout:write(string.format(
  '{"mode":"%s","frames":%d,"kib_per_frame":%.2f,"line_fit_r2":%.2f,"footprint_series_mib":[%s],"footprint_added_mib":%.1f,"unmapped_added_mib":%.1f,"wgpu_live":{%s}}\n',
  mode, frames, slope * 1024, total > 0 and 1 - residual / total or 0, table.concat(series, ","),
  samples[#samples][2] - samples[1][2], unmapped_after - unmapped_before, table.concat(live, ",")))
io.stdout:flush()
os.exit(0)
