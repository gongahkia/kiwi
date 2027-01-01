local bit = require("bit")
local ffi = require("ffi")
local Resources = require("kiwi.renderer.resources")
local Loader = require("kiwi.renderer.shader_loader")
local Pipeline = require("kiwi.renderer.pipeline")
local Glsl = require("kiwi.renderer.glsl")
local Paths = require("kiwi.paths")

-- Same order and std140 offsets as the block in glsl.lua. The palette is last, so only shaders that read it upload it.
ffi.cdef[[
typedef struct {
  float resolution[3]; float time;
  float time_delta; float frame_rate; int32_t frame; float sample_rate;
  float mouse[4]; float date[4];
  float cursor[4]; float previous_cursor[4]; float cursor_color[4]; float previous_cursor_color[4];
  int32_t cursor_style; int32_t previous_cursor_style; int32_t cursor_visible; float time_cursor_change;
  float time_focus; int32_t focus; int32_t output; int32_t padding;
  float channel_resolution[4][4];
  float background[4]; float foreground[4]; float cursor_default[4]; float cursor_text[4]; float selection_foreground[4]; float selection_background[4];
  float palette[256][4];
} KiwiShaderGlobals;
]]
local globals_bytes, palette_offset = ffi.sizeof("KiwiShaderGlobals"), ffi.offsetof("KiwiShaderGlobals", "palette")

local Effect = {}
Effect.__index = Effect
Effect.maximum_shaders = 8
Effect.maximum_bytes = 64 * 1024
Effect.identity = "fn kiwi_effect(color: vec4<f32>, uv: vec2<f32>, time: f32, resolution: vec2<f32>) -> vec4<f32> { return color; }"
-- Kiwi blends in linear colour. GLSL shaders expect gamma-encoded, premultiplied colour, and a transparent window's
-- texture can't be read that way directly: this stores it so that it can.
local gamma_premultiplied = [[
fn kiwi_encode(v: vec3<f32>) -> vec3<f32> { return select(1.055 * pow(max(v, vec3<f32>(0.0)), vec3<f32>(1.0 / 2.4)) - 0.055, v * 12.92, v <= vec3<f32>(0.0031308)); }
fn kiwi_decode(v: vec3<f32>) -> vec3<f32> { return select(pow((v + 0.055) / 1.055, vec3<f32>(2.4)), v / 12.92, v <= vec3<f32>(0.04045)); }
fn kiwi_effect(color: vec4<f32>, uv: vec2<f32>, time: f32, resolution: vec2<f32>) -> vec4<f32> {
  if (color.a <= 0.0) { return vec4<f32>(0.0); }
  return vec4<f32>(kiwi_decode(kiwi_encode(color.rgb) * color.a) / color.a, color.a);
}]]
local wgsl_feedback = [[
@group(0) @binding(3) var kiwi_history: texture_2d<f32>;
fn kiwi_previous(uv: vec2<f32>) -> vec4<f32> {
  let color = textureSampleLevel(kiwi_history, kiwi_sampler, uv, 0.0);
  if (color.a <= 0.0) { return vec4<f32>(0.0); }
  return vec4<f32>(color.rgb / color.a, color.a);
}
]]
local function view(value) return ffi.new("WGPUStringView", { data = value, length = #value }) end
local function newlines(text) return select(2, text:gsub("\n", "")) end

-- One source as a string, or a list of { source, path }.
local function shader_list(shaders)
  if type(shaders) == "string" then shaders = { { source = shaders } } end
  shaders = shaders or {}
  assert(#shaders <= Effect.maximum_shaders, "at most " .. Effect.maximum_shaders .. " custom shaders can run in a row")
  for _, shader in ipairs(shaders) do
    local source = shader.source
    assert(type(source) == "string" and #source > 0 and #source <= Effect.maximum_bytes and not source:find("%z"),
      "custom shader source must be bounded NUL-free WGSL or GLSL")
  end
  return shaders
end

-- options.translucent: the window's background lets the desktop through.
function Effect.new(context, shaders, options)
  shaders = shader_list(shaders)
  local self = setmetatable({ context = context, native = context.native, translucent = options ~= nil and options.translucent == true,
    frame = 0, stages = {}, resource_registry = Resources.new(context:next_renderer_generation()) }, Effect)
  local ok, message = pcall(function()
    local srgb = context.surface_is_srgb ~= false
    for _, shader in ipairs(shaders) do
      local glsl = Glsl.is_glsl(shader.source, shader.path)
      if glsl and self.translucent and srgb then self:add_stage({ source = gamma_premultiplied }) end
      local stage = self:add_stage(shader, glsl)
      if stage.feedback then self:add_stage({ source = Effect.identity }) end -- its picture is kept for the next frame, so show a copy
      self.glsl = self.glsl or glsl
    end
    if #shaders == 0 then self:add_stage({ source = Effect.identity }) end
    self:resize(context.width, context.height)
  end)
  if not ok then self:destroy(); error(message, 0) end
  return self
end

function Effect:own(label, handle, release, destroy)
  assert(handle ~= nil, label .. " creation failed")
  return self.resource_registry:own_native(label, handle, release, destroy)
end

function Effect:layout(feedback, uniform_size)
  self.layouts = self.layouts or {}
  local count = feedback and 4 or 3
  local key = count .. ":" .. uniform_size
  if self.layouts[key] then return self.layouts[key] end
  local api, c = self.native.lib, self.native.constants
  local entries = ffi.new("WGPUBindGroupLayoutEntry[4]")
  for index = 0, 3 do entries[index].binding = index; entries[index].visibility = c.shader_stage_fragment end
  for _, index in ipairs({ 0, 3 }) do
    entries[index].texture.sampleType = c.texture_sample_type_float
    entries[index].texture.viewDimension = c.texture_view_dimension_2d
  end
  entries[1].sampler.type = c.sampler_binding_filtering
  entries[2].buffer.type = c.buffer_binding_uniform
  entries[2].buffer.minBindingSize = uniform_size
  local descriptor = ffi.new("WGPUBindGroupLayoutDescriptor", { label = view("surface-effect-bindings"), entryCount = count, entries = entries })
  local bindings = self:own("effect-bindings", api.wgpuDeviceCreateBindGroupLayout(self.context.device, descriptor), api.wgpuBindGroupLayoutRelease)
  local layouts = ffi.new("WGPUBindGroupLayout[1]", bindings)
  local pipeline = self:own("effect-layout", api.wgpuDeviceCreatePipelineLayout(self.context.device,
    ffi.new("WGPUPipelineLayoutDescriptor", { bindGroupLayoutCount = 1, bindGroupLayouts = layouts })), api.wgpuPipelineLayoutRelease)
  self.layouts[key] = { bindings = bindings, pipeline = pipeline }
  return self.layouts[key]
end

function Effect:sampler(filter)
  self.samplers = self.samplers or {}
  if self.samplers[filter] then return self.samplers[filter] end
  local api, c = self.native.lib, self.native.constants
  local sampler = ffi.new("WGPUSamplerDescriptor")
  sampler.addressModeU, sampler.addressModeV, sampler.addressModeW = c.sampler_address_clamp_to_edge, c.sampler_address_clamp_to_edge, c.sampler_address_clamp_to_edge
  sampler.magFilter, sampler.minFilter, sampler.mipmapFilter = filter, filter, c.mipmap_filter_nearest
  sampler.lodMaxClamp, sampler.maxAnisotropy = 1, 1
  self.samplers[filter] = self:own("effect-sampler", api.wgpuDeviceCreateSampler(self.context.device, sampler), api.wgpuSamplerRelease)
  return self.samplers[filter]
end

function Effect:add_stage(shader, glsl)
  local api, c = self.native.lib, self.native.constants
  local loader = Loader.native(self.context, self.resource_registry)
  local definition = { id = "surface-effect", pass = "surface-effect", path = Paths.lua_root() .. "/kiwi/renderer/postprocess.wgsl" }
  local common = loader:read(definition) .. "\n"
  local name = shader.path and shader.path:match("[^/]+$")
  local function fail(detail) error("custom shader " .. (name and name .. " " or "") .. detail, 0) end
  local stage = { glsl = glsl, uses = {} }
  local module
  if glsl then
    local translated, unit = pcall(Glsl.translate, shader.source)
    if not translated then fail(unit) end
    stage.uses, stage.feedback = unit.uses, unit.uses.feedback
    local compiled, result = pcall(loader.load_source, loader, { id = "surface-effect-glsl", pass = "surface-effect", path = shader.path or "custom shader", language = "glsl" }, unit.code)
    if not compiled then fail(Glsl.explain(tostring(result):gsub("^.-compilation failed: ", ""), unit)) end
    module = result
    module.vertex = loader:load_source(definition, common .. Effect.identity).handle
  else
    local before = common
    stage.feedback = shader.source:find("kiwi_previous%f[^%w_]") ~= nil
    if stage.feedback then before = before .. wgsl_feedback end
    local compiled, result = pcall(loader.load_source, loader, definition, before .. shader.source)
    if not compiled then
      result = Glsl.shift_wgsl_lines(tostring(result), newlines(before))
      if name then fail(Glsl.explain_wgsl((result:gsub("^.-compilation failed: ", "")))) end
      error(result, 0)
    end
    module = result
  end
  stage.uniform_size = glsl and globals_bytes or 16
  stage.layout = self:layout(stage.feedback, stage.uniform_size)
  local made, pipeline = pcall(Pipeline.create, self, "surface-effect", "kiwi_vs", glsl and "main" or "kiwi_fs", module, nil, stage.layout.pipeline)
  if not made then
    if not shader.path then error(pipeline, 0) end
    fail(Glsl.explain((tostring(pipeline):gsub("^.- failed: ", ""):gsub("^wgpu error.-\n%s+In [^\n]*\n%s*", "")), { body = "", prefix = 0 }))
  end
  stage.pipeline = pipeline
  stage.sampler = self:sampler(glsl and c.filter_linear or c.filter_nearest)
  local buffer = ffi.new("WGPUBufferDescriptor", { size = stage.uniform_size, usage = c.buffer_usage_uniform + c.buffer_usage_copy_dst })
  stage.uniform = self:own("effect-uniform", api.wgpuDeviceCreateBuffer(self.context.device, buffer), api.wgpuBufferRelease, api.wgpuBufferDestroy)
  if glsl then self.globals = self.globals or ffi.new("KiwiShaderGlobals") else self.parameters = self.parameters or ffi.new("float[4]") end
  for use in pairs(stage.uses) do if stage.uses[use] and use ~= "feedback" then self["uses_" .. use] = true end end
  self.stages[#self.stages + 1] = stage
  return stage
end

-- The same bytes without the sRGB conversion, as GLSL shaders read them.
function Effect:raw_format()
  local c = self.native.constants
  return ({ [c.texture_format_bgra8_unorm_srgb] = c.texture_format_bgra8_unorm, [c.texture_format_rgba8_unorm_srgb] = c.texture_format_rgba8_unorm })[self.context.surface_format]
end

function Effect:resize(width, height)
  if self.width == width and self.height == height then return end
  local api, c = self.native.lib, self.native.constants
  -- Keep the previous target intact until all replacements exist.
  local registry = Resources.new(self.context:next_renderer_generation())
  local plan = {}
  local ok, message = pcall(function()
    local raw = self.glsl and self:raw_format()
    local function target()
      local descriptor = ffi.new("WGPUTextureDescriptor")
      descriptor.usage = c.texture_usage_render_attachment + c.texture_usage_texture_binding
      descriptor.dimension, descriptor.format = c.texture_dimension_2d, self.context.surface_format
      descriptor.size.width, descriptor.size.height, descriptor.size.depthOrArrayLayers = width, height, 1
      descriptor.mipLevelCount, descriptor.sampleCount = 1, 1
      local formats = raw and ffi.new("uint32_t[1]", raw)
      if raw then descriptor.viewFormatCount, descriptor.viewFormats = 1, formats end
      local texture = api.wgpuDeviceCreateTexture(self.context.device, descriptor)
      assert(texture ~= nil, "effect texture creation failed")
      registry:own_native("effect-texture", texture, api.wgpuTextureRelease, api.wgpuTextureDestroy)
      local function texture_view(format)
        local options = format and ffi.new("WGPUTextureViewDescriptor", { format = format, dimension = c.texture_view_dimension_2d,
          mipLevelCount = 1, arrayLayerCount = 1, aspect = c.texture_aspect_all, usage = c.texture_usage_texture_binding })
        local handle = api.wgpuTextureCreateView(texture, options)
        assert(handle ~= nil, "effect texture view creation failed")
        return registry:own_native("effect-view", handle, api.wgpuTextureViewRelease)
      end
      local result = { view = texture_view() }
      result.raw = raw and texture_view(raw) or result.view
      return result
    end
    local function bind(stage, input, history)
      local entries = ffi.new("WGPUBindGroupEntry[4]")
      entries[0].binding, entries[0].textureView = 0, stage.glsl and input.raw or input.view
      entries[1].binding, entries[1].sampler = 1, stage.sampler
      entries[2].binding, entries[2].buffer, entries[2].size = 2, stage.uniform, stage.uniform_size
      if history then entries[3].binding, entries[3].textureView = 3, stage.glsl and history.raw or history.view end
      local group = api.wgpuDeviceCreateBindGroup(self.context.device,
        ffi.new("WGPUBindGroupDescriptor", { layout = stage.layout.bindings, entryCount = history and 4 or 3, entries = entries }))
      assert(group ~= nil, "effect bind group creation failed")
      return registry:own_native("effect-bind-group", group, api.wgpuBindGroupRelease)
    end
    -- [1] and [2] are what even and odd frames use; they differ only around a shader that reads its previous frame.
    local first = target()
    local spare
    local input = { first, first }
    plan.view = first.view
    for index, stage in ipairs(self.stages) do
      local step = { groups = {} }
      if stage.feedback then
        local pair = { target(), target() }
        for turn = 1, 2 do step.groups[turn] = bind(stage, input[turn], pair[3 - turn]) end
        step.targets, input = { pair[1].view, pair[2].view }, pair
      else
        step.groups[1] = bind(stage, input[1])
        step.groups[2] = input[1] == input[2] and step.groups[1] or bind(stage, input[2])
        if index < #self.stages then
          local output = first
          if input[1] == first then spare = spare or target(); output = spare end
          step.targets, input = { output.view, output.view }, { output, output }
        end
      end
      plan[index] = step
    end
  end)
  if not ok then registry:destroy(); error(message, 0) end
  if self.target_registry then self.target_registry:destroy() end
  self.view, self.plan = plan.view, plan
  self.target_registry, self.width, self.height = registry, width, height
end

local function channels(target, color)
  target[0], target[1], target[2], target[3] = bit.band(bit.rshift(color, 16), 255) / 255, bit.band(bit.rshift(color, 8), 255) / 255, bit.band(color, 255) / 255, 1
end

local function differs(target, a, b, c, d) return target[0] ~= a or target[1] ~= b or target[2] ~= c or target[3] ~= d end

-- What Ghostty's uniforms say about the focused pane. `frame` is the KiwiFrameUniform the pane was just drawn
-- with and `viewport` where it was drawn, so a shader's cursor is always the one on screen.
function Effect:observe(frame, viewport, colors, focused)
  local globals = self.globals
  if not globals then return end
  if frame.cursor_visible > 0 then
    local cell_width, cell_height = viewport.width / frame.columns, viewport.height / frame.rows
    local x, y = viewport.x + frame.cursor_column * cell_width, viewport.y + (frame.cursor_row + 1) * cell_height -- the lower edge
    local width, height, style = cell_width, cell_height, 0
    if frame.cursor_shape == 1 then height, style = math.max(1, cell_height * 0.18), 3
    elseif frame.cursor_shape == 2 then width, style = math.max(1, cell_width * 0.18), 2 end
    x, y, width, height = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(width + 0.5), math.floor(height + 0.5)
    local red, green, blue, alpha = frame.cursor_red, frame.cursor_green, frame.cursor_blue, frame.cursor_alpha
    if differs(globals.cursor, x, y, width, height) or differs(globals.cursor_color, red, green, blue, alpha) then
      ffi.copy(globals.previous_cursor, globals.cursor, 16)
      ffi.copy(globals.previous_cursor_color, globals.cursor_color, 16)
      globals.cursor[0], globals.cursor[1], globals.cursor[2], globals.cursor[3] = x, y, width, height
      globals.cursor_color[0], globals.cursor_color[1], globals.cursor_color[2], globals.cursor_color[3] = red, green, blue, alpha
      self.cursor_changed = true
    end
    if style ~= globals.cursor_style then globals.previous_cursor_style, globals.cursor_style = globals.cursor_style, style end
  end
  globals.cursor_visible = frame.cursor_visible > 0 and 1 or 0
  if focused and globals.focus == 0 then self.focus_changed = true end
  globals.focus = focused and 1 or 0
  globals.cursor_default[0], globals.cursor_default[1], globals.cursor_default[2] = frame.cursor_red, frame.cursor_green, frame.cursor_blue
  globals.selection_background[0], globals.selection_background[1], globals.selection_background[2] = frame.selection_red, frame.selection_green, frame.selection_blue
  channels(globals.background, colors.background)
  channels(globals.foreground, colors.foreground)
  ffi.copy(globals.cursor_text, globals.background, 16)
  ffi.copy(globals.selection_foreground, globals.foreground, 16)
  if self.uses_palette then
    for index = 0, 255 do channels(globals.palette[index], colors:indexed(index)) end
  end
end

function Effect:advance(time)
  local globals = self.globals
  self.started = self.started or time
  local elapsed = time - self.started
  local delta = self.last_time and math.max(0, time - self.last_time) or 0
  self.last_time = time
  globals.resolution[0], globals.resolution[1], globals.resolution[2] = self.width, self.height, 1
  globals.channel_resolution[0][0], globals.channel_resolution[0][1], globals.channel_resolution[0][2] = self.width, self.height, 1
  globals.time, globals.time_delta, globals.frame_rate = elapsed, delta, delta > 0 and 1 / delta or 0
  globals.frame, globals.sample_rate = self.frame, 44100
  if self.cursor_changed then globals.time_cursor_change, self.cursor_changed = elapsed, nil end
  if self.focus_changed then globals.time_focus, self.focus_changed = elapsed, nil end
  if self.uses_date then
    local now = os.date("*t")
    globals.date[0], globals.date[1], globals.date[2] = now.year, now.month - 1, now.day -- months count from 0, as on Shadertoy
    globals.date[3] = now.hour * 3600 + now.min * 60 + now.sec + time % 1
  end
end

function Effect:encode(encoder, target, time)
  local api, c = self.native.lib, self.native.constants
  local queue, turn = self.context.queue, self.frame % 2 + 1
  local straight = self.context.surface_alpha_mode == 3
  if self.globals then self:advance(time) end
  for index, stage in ipairs(self.stages) do
    local step, last = self.plan[index], index == #self.stages
    if stage.glsl then
      self.globals.output = (not self.translucent and 0 or last and straight and 2 or 1) + (self.context.surface_is_srgb == false and 4 or 0)
      api.wgpuQueueWriteBuffer(queue, stage.uniform, 0, self.globals, stage.uses.palette and globals_bytes or palette_offset)
    else
      self.parameters[0], self.parameters[1], self.parameters[2] = self.width, self.height, time
      self.parameters[3] = last and straight and 0 or 1
      api.wgpuQueueWriteBuffer(queue, stage.uniform, 0, self.parameters, 16)
    end
    local attachment = ffi.new("WGPURenderPassColorAttachment")
    attachment.view, attachment.depthSlice = step.targets and step.targets[turn] or target, 0xffffffff
    attachment.loadOp, attachment.storeOp = c.load_clear, c.store_store
    local descriptor = ffi.new("WGPURenderPassDescriptor", { colorAttachmentCount = 1, colorAttachments = attachment })
    local pass = api.wgpuCommandEncoderBeginRenderPass(encoder, descriptor)
    assert(pass ~= nil, "effect render pass creation failed")
    api.wgpuRenderPassEncoderSetPipeline(pass, stage.pipeline)
    api.wgpuRenderPassEncoderSetBindGroup(pass, 0, step.groups[turn], 0, nil)
    api.wgpuRenderPassEncoderDraw(pass, 3, 1, 0, 0)
    api.wgpuRenderPassEncoderEnd(pass)
    api.wgpuRenderPassEncoderRelease(pass)
  end
  self.frame = self.frame + 1
  self.next_frame = time + 1 / 30
end

function Effect:destroy()
  if self.target_registry then self.target_registry:destroy(); self.target_registry = nil end
  self.resource_registry:destroy()
end
return Effect
