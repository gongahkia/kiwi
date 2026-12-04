local ffi = require("ffi")
local Registry = require("kiwi.renderer.resources")
local Pipeline = require("kiwi.renderer.pipeline")
local Shader = require("kiwi.renderer.shader_loader")
local Color = require("kiwi.terminal.color")

local Rectangles = {}
Rectangles.__index = Rectangles
local capacity = 384
local stride = 8 * ffi.sizeof("float")
local source = [[
struct Vertex {
  @builtin(position) position: vec4f,
  @location(0) color: vec4f,
}
@vertex fn vs(@builtin(vertex_index) corner: u32, @location(0) edges: vec4f,
    @location(1) color: vec4f) -> Vertex {
  let corners = array<vec2f, 6>(vec2f(0, 0), vec2f(1, 0), vec2f(0, 1),
    vec2f(0, 1), vec2f(1, 0), vec2f(1, 1));
  return Vertex(vec4f(mix(edges.xy, edges.zw, corners[corner]), 0, 1), color);
}
@fragment fn fs(input: Vertex) -> @location(0) vec4f { return input.color; }
]]

function Rectangles.new(context)
  local native, registry = context.native, Registry.new(1)
  local self = setmetatable({ context = context, native = native, resource_registry = registry,
    data = ffi.new("float[?]", capacity * 8) }, Rectangles)
  local ok, problem = pcall(function()
    local api, c = native.lib, native.constants
    local shader = Shader.native(context, registry):load_source({ id = "pane-chrome", path = "built-in", pass = "pane-chrome" }, source)
    local attributes = ffi.new("WGPUVertexAttribute[2]", {
      { format = c.vertex_format_float32x4, shaderLocation = 0 },
      { format = c.vertex_format_float32x4, offset = stride / 2, shaderLocation = 1 },
    })
    self.vertex_buffers = ffi.new("WGPUVertexBufferLayout[1]", {
      { arrayStride = stride, stepMode = c.vertex_step_instance, attributeCount = 2, attributes = attributes },
    })
    self.pipeline = Pipeline.create(self, "pane-chrome", "vs", "fs", shader, "alpha")
    self.vertex_buffers = nil
    shader.release()
    local descriptor = ffi.new("WGPUBufferDescriptor", { size = capacity * stride, usage = c.buffer_usage_copy_dst + c.buffer_usage_vertex })
    self.buffer = registry:own_native("pane-rectangles", assert(api.wgpuDeviceCreateBuffer(context.device, descriptor)),
      api.wgpuBufferRelease, api.wgpuBufferDestroy)
  end)
  if not ok then registry:destroy(); error(problem, 0) end
  return self
end

local function channel(value, srgb)
  local normalized = value / 255
  if not srgb then return normalized end
  return normalized <= 0.04045 and normalized / 12.92 or ((normalized + 0.055) / 1.055) ^ 2.4
end

function Rectangles:draw(frame, items)
  if #items == 0 then return end
  assert(#items <= capacity, "pane chrome rectangle limit exceeded")
  local context, api, c = self.context, self.native.lib, self.native.constants
  local width, height = context.width, context.height
  for index, item in ipairs(items) do
    local offset = (index - 1) * 8
    local color = Color.unpack(item.color)
    self.data[offset] = item.x * 2 / width - 1
    self.data[offset + 1] = 1 - item.y * 2 / height
    self.data[offset + 2] = (item.x + item.width) * 2 / width - 1
    self.data[offset + 3] = 1 - (item.y + item.height) * 2 / height
    self.data[offset + 4] = channel(color.red, context.surface_is_srgb)
    self.data[offset + 5] = channel(color.green, context.surface_is_srgb)
    self.data[offset + 6] = channel(color.blue, context.surface_is_srgb)
    self.data[offset + 7] = item.opacity or 1
  end
  local bytes = #items * stride
  api.wgpuQueueWriteBuffer(context.queue, self.buffer, 0, self.data, bytes)
  local attachment = ffi.new("WGPURenderPassColorAttachment", {
    view = frame.view, depthSlice = 0xffffffff, loadOp = c.load_load, storeOp = c.store_store,
  })
  local descriptor = ffi.new("WGPURenderPassDescriptor", { colorAttachmentCount = 1, colorAttachments = attachment })
  local pass = assert(api.wgpuCommandEncoderBeginRenderPass(frame.encoder, descriptor))
  api.wgpuRenderPassEncoderSetPipeline(pass, self.pipeline)
  api.wgpuRenderPassEncoderSetVertexBuffer(pass, 0, self.buffer, 0, bytes)
  api.wgpuRenderPassEncoderDraw(pass, 6, #items, 0, 0)
  api.wgpuRenderPassEncoderEnd(pass)
  api.wgpuRenderPassEncoderRelease(pass)
end

function Rectangles:destroy() self.resource_registry:destroy() end

return Rectangles
