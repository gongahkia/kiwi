-- Runs custom shaders without a window: first in a separate process, so that a file that crashes or hangs the shader
-- compiler or the GPU can't take Kiwi's sessions with it, and for `kiwi shader-check`, which also draws pictures.
local ffi = require("ffi")
local Runner = { timeout = 10 }

local Headless = {}
Headless.__index = Headless

-- The parts of gpu/context.lua that renderers use, drawing into a texture.
function Headless.new(width, height, options)
  options = options or {}
  local native = require("kiwi.ffi.wgpu")
  local api, c = native.lib, native.constants
  local self = setmetatable({ native = native, width = width, height = height, surface_format = c.texture_format_bgra8_unorm_srgb,
    surface_is_srgb = true, transparency_supported = true, surface_alpha_mode = options.alpha_mode or 1, generation = 0, clock = 0 }, Headless)
  self.window = { time = function() return self.clock end }
  self.instance = api.wgpuCreateInstance(ffi.new("WGPUInstanceDescriptor"))
  self.adapter = native.surface.kiwi_request_adapter_sync(self.instance, nil)
  self.device = self.adapter ~= nil and native.surface.kiwi_request_device_sync(self.instance, self.adapter) or nil
  assert(self.device ~= nil, "no GPU: " .. ffi.string(native.surface.kiwi_surface_last_error()))
  self.queue = api.wgpuDeviceGetQueue(self.device)
  self.surface_texture = self:texture(c.texture_usage_render_attachment + c.texture_usage_copy_src)
  self.surface_view = api.wgpuTextureCreateView(self.surface_texture, nil)
  return self
end

function Headless:texture(usage)
  local descriptor, c = ffi.new("WGPUTextureDescriptor"), self.native.constants
  descriptor.usage, descriptor.dimension, descriptor.format = usage, c.texture_dimension_2d, self.surface_format
  descriptor.size.width, descriptor.size.height, descriptor.size.depthOrArrayLayers = self.width, self.height, 1
  descriptor.mipLevelCount, descriptor.sampleCount = 1, 1
  return assert(self.native.lib.wgpuDeviceCreateTexture(self.device, descriptor))
end

function Headless:next_renderer_generation() self.generation = self.generation + 1; return self.generation end

function Headless:begin_presentation_frame()
  local frame = { backend = "wgpu", context = self, effect = self.effect, surface_view = self.surface_view, texture = self.surface_texture }
  if frame.effect then frame.effect:resize(self.width, self.height) end
  frame.view = frame.effect and frame.effect.view or frame.surface_view
  frame.encoder = self.native.lib.wgpuDeviceCreateCommandEncoder(self.device, nil)
  return frame
end

function Headless:finish_presentation_effects(frame)
  if frame.effect then frame.effect:encode(frame.encoder, frame.surface_view, self.clock) end
end

function Headless:present_presentation_frame(frame)
  local api = self.native.lib
  local commands = api.wgpuCommandEncoderFinish(frame.encoder, nil)
  api.wgpuQueueSubmit(self.queue, 1, ffi.new("WGPUCommandBuffer[1]", commands))
  api.wgpuCommandBufferRelease(commands)
  api.wgpuCommandEncoderRelease(frame.encoder)
  return true
end

function Headless:abort_presentation_frame(frame) self.native.lib.wgpuCommandEncoderRelease(frame.encoder) end

-- Waits for the GPU and returns the picture as B, G, R, A bytes.
function Headless:read(timeout)
  local pixels, surface = ffi.new("uint8_t[?]", self.width * self.height * 4), self.native.surface
  surface.kiwi_surface_clear_error()
  local result = surface.kiwi_texture_read(self.instance, self.device, self.queue, self.surface_texture, self.width, self.height, pixels, timeout or 5)
  local message = ffi.string(surface.kiwi_surface_last_error())
  surface.kiwi_surface_clear_error()
  if result ~= 0 then return nil, message ~= "" and message or "the GPU did not finish in time" end
  if message ~= "" then return nil, message end
  return pixels
end
Runner.Headless = Headless

-- Fills the picture a shader reads with one straight sRGB colour per pixel, from pixel(x, y) -> r, g, b, a in 0..1.
function Headless:fill(effect, pixel)
  local c, api = self.native.constants, self.native.lib
  local source = self:texture(c.texture_usage_texture_binding + c.texture_usage_copy_dst)
  local bytes = ffi.new("uint8_t[?]", self.width * self.height * 4)
  local function decode(v) return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
  local function encode(v) return v <= 0.0031308 and v * 12.92 or 1.055 * v ^ (1 / 2.4) - 0.055 end
  for y = 0, self.height - 1 do
    for x = 0, self.width - 1 do
      local r, g, b, a = pixel(x, y)
      local at = (y * self.width + x) * 4
      for index, value in ipairs({ b, g, r }) do
        if a < 1 then value = encode(decode(value) * a) end -- what Kiwi's renderer leaves in the texture
        bytes[at + index - 1] = math.floor(value * 255 + 0.5)
      end
      bytes[at + 3] = math.floor(a * 255 + 0.5)
    end
  end
  local info = ffi.new("WGPUTexelCopyTextureInfo", { texture = source, aspect = c.texture_aspect_all })
  api.wgpuQueueWriteTexture(self.queue, info, bytes, self.width * self.height * 4,
    ffi.new("WGPUTexelCopyBufferLayout", { bytesPerRow = self.width * 4, rowsPerImage = self.height }),
    ffi.new("WGPUExtent3D", { self.width, self.height, 1 }))
  self.input = api.wgpuTextureCreateView(source, nil)
  self.copier = self.copier or require("kiwi.renderer.postprocess").new(self)
  return source
end

-- One frame of an effect over a source texture from fill(), read back.
function Headless:run(effect, source, time, timeout)
  local api = self.native.lib
  effect:resize(self.width, self.height)
  local encoder = api.wgpuDeviceCreateCommandEncoder(self.device, nil)
  self:copy(encoder, source, effect.view)
  effect:encode(encoder, self.surface_view, time)
  self:present_presentation_frame({ encoder = encoder })
  return self:read(timeout)
end

function Headless:copy(encoder, source, target)
  -- An identity effect whose input is the source texture.
  local api, copier = self.native.lib, self.copier
  local stage, entries = copier.stages[1], ffi.new("WGPUBindGroupEntry[3]")
  entries[0].binding, entries[0].textureView = 0, self.input
  entries[1].binding, entries[1].sampler = 1, stage.sampler
  entries[2].binding, entries[2].buffer, entries[2].size = 2, stage.uniform, stage.uniform_size
  local group = api.wgpuDeviceCreateBindGroup(self.device, ffi.new("WGPUBindGroupDescriptor", { layout = stage.layout.bindings, entryCount = 3, entries = entries }))
  copier.plan[1].groups = { group, group }
  local mode = self.surface_alpha_mode
  self.surface_alpha_mode = 1 -- what an effect reads is always premultiplied
  copier:encode(encoder, target, 0)
  self.surface_alpha_mode = mode
end

local function checked_in_child(shader, translucent)
  local surface = require("kiwi.ffi.wgpu").surface
  local words = { arg and arg[-1] or "luajit", assert(package.searchpath("kiwi.app.main", package.path)), "shader-check", "--stdin",
    shader.path or "custom shader", translucent and "translucent" or "opaque" }
  if not words[1]:match("luajit[^/]*$") then table.remove(words, 2) end -- Kiwi.app starts main.lua itself
  -- Half the usual stack, so what passes here has room to spare in Kiwi, whoever started it: `make` hands down 64 MiB.
  for index, word in ipairs({ "/bin/sh", "-c", 'ulimit -s 4096; exec "$@"', "sh" }) do table.insert(words, index, word) end
  local arguments, output = ffi.new("const char*[?]", #words + 1), ffi.new("char[4096]")
  for index, word in ipairs(words) do arguments[index - 1] = word end
  local status = surface.kiwi_run_bounded(arguments, shader.source, #shader.source, output, 4096, Runner.timeout)
  return status, ffi.string(output)
end

-- Raises an error for a shader that fails, crashes or hangs. A source that passed once in this process is not run again.
local passed = {}
function Runner.verify(shaders, translucent)
  for _, shader in ipairs(shaders) do
    local key = (translucent and "1" or "0") .. tostring(shader.path) .. "\0" .. shader.source
    if not passed[key] then
      local status, output = checked_in_child(shader, translucent)
      local name = "custom shader " .. (shader.path and shader.path:match("[^/]+$") .. " " or "")
      if status == 3 then error(output, 0)
      elseif status == -2 then error(name .. "takes too long to compile or draw", 0)
      elseif status >= 256 then error(name .. "crashes the shader compiler", 0)
      elseif status ~= 0 then error(name .. "could not be checked" .. (output ~= "" and ": " .. output or " (status " .. status .. ")"), 0) end
      passed[key] = true
    end
  end
end

local function child(path, mode)
  local source = io.read("*a")
  local context = Headless.new(64, 64)
  local ok, effect = pcall(require("kiwi.renderer.postprocess").new, context, { { source = source, path = path } }, { translucent = mode == "translucent" })
  if not ok then io.write(tostring(effect)); return 3 end
  local texture = context:fill(effect, function(x, y) return x / 64, y / 64, 0.5, 1 end)
  for frame = 0, 1 do
    local pixels, reason = context:run(effect, texture, frame / 30, Runner.timeout)
    if not pixels then io.write("custom shader " .. path:match("[^/]*$") .. " failed on the GPU: " .. reason); return 3 end
  end
  return 0
end

function Runner.main(arguments)
  if arguments[2] == "--stdin" then return child(arguments[3] or "custom shader", arguments[4]) end
  return require("kiwi.renderer.shader_cli").main(arguments)
end

return Runner
