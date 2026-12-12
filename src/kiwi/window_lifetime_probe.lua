-- Open and close many native windows in one way and report what is left.
--
-- usage: luajit src/kiwi/window_lifetime_probe.lua MODE [ITERATIONS]
--
-- Modes, each adding one layer of what a Kiwi tab owns:
--   window        a GLFW window only
--   gpu           a window with a WGPU context that presents a few frames
--   gpu-drained   as gpu, inside an Objective-C autorelease pool drained each time
--   tab           as gpu, presented as a native tab of a long-lived window
--   tab-drained   as tab, inside a drained autorelease pool
-- A tab mode can add the other pieces a Kiwi tab owns, joined with "+":
--   tab+input  tab+accessibility  tab+menu  tab+timing  tab+render
--   tab+resize  tab+split  tab+font  tab+renderer  tab+compositor  tab+all
-- input is the Cocoa text-input view, accessibility the accessibility element,
-- menu the product-action menu and toolbar bridge, timing the display-timing
-- query, render a font, renderer and compositor drawing Unicode and colour text,
-- resize a window resize that reconfigures the surface, split a second renderer.
-- To narrow text drawing down: font creates and destroys a font only, renderer
-- also a renderer that never draws, compositor a compositor that never draws.
-- poll waits for the GPU device to finish (wgpuDevicePoll) before destroying it,
-- so WGPU can free objects whose release it deferred.
-- shared draws each window with the process's shared WGPU device, as Kiwi
-- does; without it each window gets its own instance, adapter and device.
-- nopool frees each renderer's buffers and atlas when it closes instead of
-- keeping them for the next one (KIWI_GPU_RESOURCE_POOL=0); poolbuffers and
-- poolatlas keep only that kind.
-- nolayer frees each closed window's Metal layer and surface instead of
-- keeping them for the next window (KIWI_GPU_LAYER_POOL=0).
-- clear writes each presented frame with a clear render pass, so the window's
-- drawables get memory, without a text renderer.
-- drained wraps each window, and each drawn frame, in an Objective-C
-- autorelease pool. frames draws 40 frames of text instead of 4, to tell a
-- cost per frame from a cost per window.
-- The JSON also reports growth in vmmap's "owned unmapped memory", where
-- GPU-private Metal memory charged to the process appears.
-- With a wgpu-native built by script/build-wgpu-counters, the JSON also gives
-- wgpu-hal's live Metal objects per closed window ("hal_left_per_window").
-- It always gives the growth of Metal's own currentAllocatedSize for the
-- system device ("metal_allocated_added_mib").
-- Every mode with a GPU context also reports, for the last window, how many WGPU
-- objects of each kind were still allocated just before the context was destroyed.
-- A long-lived anchor window stays open throughout, as Kiwi's first window does.
-- The process counts its own IOSurface and Core Animation regions with
-- `vmmap --summary` after a warm-up and again at the end, samples its physical
-- footprint every 20 windows, fits a growth rate, and prints one JSON line.
local ffi = require("ffi")
local Context = require("kiwi.gpu.context")
local Host = require("kiwi.app.glfw_host")
local Window = require("kiwi.platform.window")

assert(ffi.os == "OSX", "the window lifetime probe uses Cocoa and vmmap")
local mode = arg[1]
local modes = { window = true, gpu = true, ["gpu-drained"] = true, tab = true, ["tab-drained"] = true }
local pieces = {}
local piece_names = { input = true, accessibility = true, menu = true, timing = true, render = true,
  resize = true, split = true, font = true, renderer = true, compositor = true, poll = true, shared = true,
  drained = true, frames = true, clear = true, nopool = true, poolbuffers = true, poolatlas = true, nolayer = true }
if mode and mode:match("^tab%+") then
  for piece in mode:sub(5):gmatch("[^+]+") do
    if piece == "all" then
      for name in pairs(piece_names) do
        if not ({ font = true, renderer = true, compositor = true, poll = true, shared = true, drained = true,
          frames = true, clear = true, nopool = true, poolbuffers = true, poolatlas = true, nolayer = true })[name] then pieces[name] = true end
      end
    else
      assert(piece_names[piece], "unknown tab piece: " .. piece)
      pieces[piece] = true
    end
  end
  modes[mode] = true
end
if pieces.nolayer then
  pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite);")
  ffi.C.setenv("KIWI_GPU_LAYER_POOL", "0", 1)
end
if pieces.nopool or pieces.poolbuffers or pieces.poolatlas then
  pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite);")
  ffi.C.setenv("KIWI_GPU_RESOURCE_POOL", pieces.nopool and "0" or pieces.poolbuffers and "buffers" or "atlas", 1)
end
assert(modes[mode], "usage: window_lifetime_probe.lua window|gpu|gpu-drained|tab|tab-drained|tab+PIECE[+PIECE] [ITERATIONS]")
local iterations = tonumber(arg[2] or "200")
local warm_up = 10
-- Footprint is sampled every `sample_every` windows and a least-squares line is
-- fitted, so one-off jumps (allocator high-water marks) do not read as a leak.
local sample_every = 20

pcall(ffi.cdef, [[
typedef struct KiwiProbeRegistryReport { size_t allocated, kept, released, element_size; } KiwiProbeRegistryReport;
typedef struct KiwiProbeGlobalReport { KiwiProbeRegistryReport surfaces; KiwiProbeRegistryReport hub[17]; } KiwiProbeGlobalReport;
void wgpuGenerateReport(void *instance, KiwiProbeGlobalReport *report);
uint32_t wgpuDevicePoll(void *device, uint32_t wait, const uint64_t *submission_index);
]])
local hub_names = { "adapters", "devices", "queues", "pipeline_layouts", "shader_modules", "bind_group_layouts",
  "bind_groups", "command_buffers", "render_bundles", "render_pipelines", "compute_pipelines", "pipeline_caches",
  "query_sets", "buffers", "textures", "texture_views", "samplers" }
local last_report

-- wgpu-hal's live object counts, when the counters build is installed.
local hal_names = { "buffers", "textures", "texture_views", "bind_groups", "bind_group_layouts", "render_pipelines",
  "compute_pipelines", "pipeline_layouts", "samplers", "command_encoders", "shader_modules", "query_sets", "fences" }
pcall(ffi.cdef, "void kiwiDeviceHalCounters(void *device, intptr_t *out);")
local function hal_counters(context)
  local out = ffi.new("intptr_t[13]")
  if not pcall(function() return context.native.lib.kiwiDeviceHalCounters end) then return nil end
  context.native.lib.kiwiDeviceHalCounters(context.device, out)
  local counts = {}
  for index, name in ipairs(hal_names) do counts[name] = tonumber(out[index - 1]) end
  return counts
end

-- Metal's currentAllocatedSize for the system default device, which is the
-- device WGPU uses on a single-GPU Mac, in MiB.
pcall(ffi.cdef, [[
void *MTLCreateSystemDefaultDevice(void);
void *sel_registerName(const char *name);
uint64_t objc_msgSend(void *self, void *selector);
]])
local metal_allocated = (function()
  local ok, metal = pcall(ffi.load, "/System/Library/Frameworks/Metal.framework/Metal")
  if not ok then return function() return 0 end end
  local device = metal.MTLCreateSystemDefaultDevice()
  local selector = ffi.C.sel_registerName("currentAllocatedSize")
  return function()
    if device == nil then return 0 end
    return tonumber(ffi.C.objc_msgSend(device, selector)) / 1048576
  end
end)()

local function wgpu_report(context)
  local report = ffi.new("KiwiProbeGlobalReport")
  context.native.lib.wgpuGenerateReport(context.instance, report)
  local live = { surfaces = tonumber(report.surfaces.allocated) }
  for index, name in ipairs(hub_names) do
    local count = tonumber(report.hub[index - 1].allocated)
    if count > 0 then live[name] = count end
  end
  return live
end

ffi.cdef[[
void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *pool);
int getpid(void);
]]

local function regions()
  local pipe = assert(io.popen("vmmap --summary " .. ffi.C.getpid() .. " 2>/dev/null"))
  local text = pipe:read("*a")
  pipe:close()
  local counts = {}
  for _, name in ipairs({ "IOSurface", "CoreAnimation", "CG image", "shared memory" }) do
    local pattern = "\n" .. name:gsub("%p", "%%%0") .. "%s+[^\n]-(%d+)%s*\n"
    counts[name] = tonumber(text:match(pattern)) or 0
  end
  -- The dirty size column of the "owned unmapped memory" line, in MiB.
  local value, unit = text:match("\nowned unmapped memory%s+%S+%s+%S+%s+([%d.]+)([KMG])")
  counts.unmapped_mib = value and tonumber(value) * ({ K = 1 / 1024, M = 1, G = 1024 })[unit] or 0
  return counts
end

-- Physical footprint in MiB: what Activity Monitor shows as Memory, including
-- GPU and IOSurface backing charged to this process but not mapped into it.
local function footprint()
  local pipe = assert(io.popen("footprint " .. ffi.C.getpid() .. " 2>/dev/null"))
  local text = pipe:read("*a")
  pipe:close()
  local value, unit = text:match("Footprint:%s+([%d.]+)%s+([KMG]B)")
  if not value then return 0 end
  return tonumber(value) * ({ KB = 1 / 1024, MB = 1, GB = 1024 })[unit]
end

local function present_frames(window, context, count, clear)
  local c = context.native.constants
  for _ = 1, count do
    window:poll_events()
    local frame = context:begin_presentation_frame()
    if frame and clear then
      local attachment = ffi.new("WGPURenderPassColorAttachment", {
        view = frame.view, depthSlice = 0xffffffff, loadOp = c.load_clear, storeOp = c.store_store,
      })
      attachment.clearValue.r, attachment.clearValue.a = 0.2, 1
      local pass = context.native.lib.wgpuCommandEncoderBeginRenderPass(frame.encoder,
        ffi.new("WGPURenderPassDescriptor", { colorAttachmentCount = 1, colorAttachments = attachment }))
      context.native.lib.wgpuRenderPassEncoderEnd(pass)
      context.native.lib.wgpuRenderPassEncoderRelease(pass)
    end
    if frame then context:present_presentation_frame(frame) end
  end
end

local anchor = Window.new(480, 320, "Kiwi lifetime anchor")
local anchor_context = Context.new(Host, anchor, {})
present_frames(anchor, anchor_context, 3)
if mode:match("^tab") then assert(anchor:cocoa_present(nil, true)) end

local function render_frames(window, context)
  local FontSystem = require("kiwi.font.system")
  local Renderer = require("kiwi.renderer.renderer")
  local Compositor = require("kiwi.renderer.compositor")
  local Terminal = require("kiwi.session.terminal")
  local font = FontSystem.new({ pixel_height = 28 })
  local terminal = Terminal.new({ columns = 40, rows = 10, scrollback_limit = 2000 })
  for line = 1, 200 do
    terminal:write(string.format("\27[1;3%dmline %d 界 é ✓ 🙂\27[0m\r\n", line % 7 + 1, line))
  end
  local state = Terminal.state(terminal)
  local renderer = Renderer.new(context, font, state, { scrollbar_policy = "never" })
  local second = pieces.split and Renderer.new(context, font, state, { scrollbar_policy = "never" }) or nil
  local compositor = Compositor.new(context)
  for _ = 1, pieces.frames and 40 or 4 do
    local frame_pool = pieces.drained and ffi.C.objc_autoreleasePoolPush() or nil
    window:poll_events()
    local entries = { { renderer = renderer, model = state,
      viewport = { x = 0, y = 0, width = second and math.floor(context.width / 2) or context.width, height = context.height } } }
    if second then
      entries[2] = { renderer = second, model = state, viewport = { x = math.floor(context.width / 2), y = 0,
        width = context.width - math.floor(context.width / 2), height = context.height } }
    end
    compositor:render(entries, window:time())
    if frame_pool then ffi.C.objc_autoreleasePoolPop(frame_pool) end
  end
  if second then second:destroy() end
  renderer:destroy()
  font:destroy()
  compositor:destroy()
  terminal:close()
end

-- Create and destroy text-drawing objects without drawing anything.
local function idle_text_objects(context)
  local FontSystem = require("kiwi.font.system")
  local font = FontSystem.new({ pixel_height = 28 })
  if pieces.renderer then
    local Renderer = require("kiwi.renderer.renderer")
    local Terminal = require("kiwi.session.terminal")
    local terminal = Terminal.new({ columns = 40, rows = 10 })
    terminal:write("idle 界 é ✓ 🙂")
    local renderer = Renderer.new(context, font, Terminal.state(terminal), { scrollbar_policy = "never" })
    renderer:destroy()
    terminal:close()
  end
  font:destroy()
end

-- Live textures on the anchor's instance, which shared-device windows also use.
-- Each stage of a window's life adds its count over the count before the
-- window opened, so the report can say which step leaves textures behind.
local stages = { drawn = 0, context_destroyed = 0, window_destroyed = 0, anchor_presented = 0 }
local stage_windows = 0
local function live_textures()
  return wgpu_report(anchor_context).textures or 0
end

local textures_before
local function one_window()
  textures_before = live_textures()
  local window = Window.new(480, 320, "Kiwi lifetime probe")
  local context, accessibility
  if mode ~= "window" then
    if mode:match("^tab") then assert(window:cocoa_present(anchor, true)) end
    context = Context.new(Host, window, { share_device = pieces.shared == true })
    if pieces.input then assert(window:enable_cocoa_text_input(function() end, function() end)) end
    if pieces.accessibility then accessibility = assert(Host.accessibility_new(window)) end
    if pieces.menu then assert(Host.set_product_action_handler(window, function() return true end)) end
    if pieces.timing then window:cocoa_display_timing() end
    if pieces.render or pieces.split then render_frames(window, context)
    else present_frames(window, context, pieces.frames and 40 or 4, pieces.clear) end
    if pieces.font or pieces.renderer then idle_text_objects(context) end
    if pieces.compositor then require("kiwi.renderer.compositor").new(context):destroy() end
    if pieces.resize then
      window:set_size(560, 380)
      present_frames(window, context, 4)
    end
  else
    window:poll_events()
  end
  if accessibility then accessibility:destroy() end
  if context and pieces.poll then context.native.lib.wgpuDevicePoll(context.device, 1, nil) end
  if context then last_report = wgpu_report(context) end
  stages.drawn = stages.drawn + live_textures() - textures_before
  if context then context:destroy() end
  stages.context_destroyed = stages.context_destroyed + live_textures() - textures_before
  window:destroy()
  anchor:poll_events()
  stages.window_destroyed = stages.window_destroyed + live_textures() - textures_before
end

local drained = mode:match("%-drained$") ~= nil or pieces.drained == true
local function cycle()
  local pool = drained and ffi.C.objc_autoreleasePoolPush() or nil
  one_window()
  if pool then ffi.C.objc_autoreleasePoolPop(pool) end
  present_frames(anchor, anchor_context, 2)
  stages.anchor_presented = stages.anchor_presented + live_textures() - textures_before
  stage_windows = stage_windows + 1
end

for _ = 1, warm_up do cycle() end
local hal_before = hal_counters(anchor_context)
local metal_before = metal_allocated()
local before = regions()
local samples = { { 0, footprint() } }
for index = 1, iterations do
  cycle()
  if index % sample_every == 0 then samples[#samples + 1] = { index, footprint() } end
end
local after = regions()
local hal_after = hal_counters(anchor_context)
local metal_after = metal_allocated()
local footprint_before, footprint_after = samples[1][2], samples[#samples][2]
local hal_left = {}
if hal_before and hal_after then
  for _, name in ipairs(hal_names) do
    local added = hal_after[name] - hal_before[name]
    if added ~= 0 then hal_left[#hal_left + 1] = string.format('"%s":%.2f', name, added / iterations) end
  end
end
-- Memory that is only held for a while comes back once windows stop closing:
-- keep the anchor drawing for 15 seconds, waiting for the GPU, and measure again.
local settle_until = os.time() + 15
while os.time() < settle_until do
  present_frames(anchor, anchor_context, 1)
  anchor_context.native.lib.wgpuDevicePoll(anchor_context.device, 1, nil)
end
local footprint_settled = footprint()

-- Least-squares slope (MiB per window) and how well a straight line fits (R²).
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
local fit = total > 0 and 1 - residual / total or 0
local series = {}
for _, sample in ipairs(samples) do series[#series + 1] = string.format("%.0f", sample[2]) end

local growth = {}
for name, count in pairs(after) do growth[name] = count - before[name] end
anchor_context:destroy()
anchor:destroy()
local live = {}
for name, count in pairs(last_report or {}) do live[#live + 1] = string.format('"%s":%d', name, count) end
table.sort(live)
io.stdout:write(string.format(
  '{"mode":"%s","iterations":%d,"slope_mib_per_window":%.3f,"line_fit_r2":%.2f,"footprint_series_mib":[%s],"footprint_added_mib":%.1f,"iosurface_added":%d,"coreanimation_added":%d,"cg_image_added":%d,"shared_memory_added":%d,"unmapped_added_mib":%.1f,"footprint_settled_added_mib":%.1f,"textures_left_per_window":{"drawn":%.2f,"context_destroyed":%.2f,"window_destroyed":%.2f,"anchor_presented":%.2f},"hal_counters":%s,"hal_left_per_window":{%s},"metal_allocated_added_mib":%.1f,"wgpu_live_before_destroy":{%s}}\n',
  mode, iterations, slope, fit, table.concat(series, ","), footprint_after - footprint_before,
  growth.IOSurface, growth.CoreAnimation, growth["CG image"], growth["shared memory"], growth.unmapped_mib, footprint_settled - footprint_before,
  stages.drawn / stage_windows, stages.context_destroyed / stage_windows, stages.window_destroyed / stage_windows,
  stages.anchor_presented / stage_windows, hal_before and "true" or "false", table.concat(hal_left, ","),
  metal_after - metal_before, table.concat(live, ",")))
