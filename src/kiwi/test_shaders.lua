-- Draws custom shaders on the real GPU without a window and compares pixels with known answers. `make test-shaders`.
require("kiwi.runtime")
local Runner, Effect = require("kiwi.renderer.shader_runner"), require("kiwi.renderer.postprocess")
local width, height = 16, 12
local made, context = pcall(Runner.Headless.new, width, height)
if not made then print("SKIP custom shaders: " .. tostring(context)); return end
local count = 0

local function glsl(body, before) return { path = "test.glsl", source = (before or "") .. "\nvoid mainImage(out vec4 c, in vec2 p) { vec2 uv = p / iResolution.xy; " .. body .. " }" } end
local function wgsl(body, before) return { path = "test.wgsl", source = (before or "") .. "fn kiwi_effect(color: vec4<f32>, uv: vec2<f32>, time: f32, resolution: vec2<f32>) -> vec4<f32> { " .. body .. " }" } end
local function gradient(x, y) return x / 15, y / 11, 0.25, 1 end
local function half(x) return 1, 0.5, 0, x / 15 end

-- points: { x, y, r, g, b, a } in stored sRGB bytes, within `slack`.
local function check(name, shaders, points, options)
  options = options or {}
  context.surface_alpha_mode = options.straight and 3 or 1
  local effect = Effect.new(context, shaders, { translucent = options.translucent })
  local source = context:fill(effect, options.pixel or gradient)
  if options.observe then options.observe(effect) end
  local pixels
  for frame = 0, (options.frames or 1) - 1 do pixels = assert(context:run(effect, source, 10 + frame * 0.5)) end
  for _, point in ipairs(points) do
    local at = (point[2] * width + point[1]) * 4
    local got = { pixels[at + 2], pixels[at + 1], pixels[at], pixels[at + 3] }
    for channel = 1, 4 do
      if point[channel + 2] and math.abs(got[channel] - point[channel + 2]) > (options.slack or 1) then
        error(("%s: pixel %d,%d is %s, expected %s"):format(name, point[1], point[2], table.concat(got, ","), table.concat(point, ",", 3)), 0)
      end
    end
  end
  effect:destroy()
  count = count + 1
end

local picture = { { 0, 0, 0, 0, 64, 255 }, { 15, 0, 255, 0, 64, 255 }, { 0, 11, 0, 255, 64, 255 }, { 15, 11, 255, 255, 64, 255 } }
local copy, wgsl_copy = glsl("c = texture(iChannel0, uv);"), wgsl("return color;")
check("GLSL copies the terminal", { copy }, picture)
check("fragCoord starts at the top left", { glsl("c = vec4(uv, 0.0, 1.0);") }, { { 0, 0, 8, 11, 0 }, { 15, 11, 247, 244, 0 } })
check("colors are sRGB numbers, as in Ghostty", { glsl("c = vec4(0.5, 0.25, 0.75, 1.0);") }, { { 3, 3, 128, 64, 191, 255 } })
check("WGSL colors stay linear", { wgsl("return vec4<f32>(0.5, 0.25, 0.75, 1.0);") }, { { 3, 3, 188, 137, 225, 255 } })
check("an opaque window ignores a shader's alpha", { glsl("c = vec4(0.5, 0.25, 0.75, 0.0);") }, { { 3, 3, 128, 64, 191, 255 } })
check("shaders run in order", { glsl("c = texture(iChannel0, uv) * 0.5;"), glsl("c = texture(iChannel0, uv).rrra;") }, { { 15, 0, 128, 128, 128 }, { 0, 11, 0, 0, 0 } })
check("WGSL then GLSL", { wgsl_copy, copy }, picture)
check("GLSL then WGSL", { copy, wgsl_copy, copy }, picture)
-- 1, 0.5, 0 over an increasingly transparent background, stored premultiplied in linear light
local clear = { { 0, 0, 0, 0, 0, 0 }, { 3, 0, 124, 58, 0, 51 }, { 15, 0, 255, 128, 0, 255 } }
check("WGSL keeps transparency", { wgsl_copy }, clear, { translucent = true, pixel = half })
check("GLSL keeps transparency", { copy }, clear, { translucent = true, pixel = half })
check("GLSL reads premultiplied sRGB", { glsl("c = vec4(texture(iChannel0, uv).rgb, 1.0);") }, { { 3, 0, 51, 26, 0 }, { 9, 0, 153, 77, 0 } }, { translucent = true, pixel = half })
check("surfaces that want straight alpha", { copy }, { { 9, 0, 255, 128, 0, 153 } }, { translucent = true, pixel = half, straight = true, slack = 2 })
check("the previous frame, GLSL", { glsl("c = vec4(texture(kiwiPreviousFrame, uv).r + 0.1, 0.0, 0.0, 1.0);") }, { { 5, 5, 102, 0, 0 } }, { frames = 4, slack = 3 })
check("the previous frame, then another shader", { glsl("c = vec4(texture(kiwiPreviousFrame, uv).r + 0.1);"), glsl("c = texture(iChannel0, uv).rrra;") }, { { 5, 5, 102, 102, 102 } }, { frames = 4, slack = 3 })
check("the previous frame, WGSL", { wgsl("return vec4<f32>(kiwi_previous(uv).r + 0.1, 0.0, 0.0, 1.0);") }, { { 5, 5, 170, 0, 0 } }, { frames = 4, slack = 3 })
check("time", { glsl("c = vec4(iTime / 2.0, iTimeDelta, float(iFrame) / 10.0, 1.0);") }, { { 5, 5, 128, 128, 51 } }, { frames = 3 })
check("size", { glsl("c = vec4(iResolution.xy / 32.0, iChannelResolution[0].y / 32.0, 1.0);") }, { { 5, 5, 128, 96, 96 } })

local Color, Palette = require("kiwi.terminal.color"), require("kiwi.terminal.attributes").Palette
local function observe(effect)
  local colors = Palette.new({ background = Color.pack(40, 50, 60, 255), foreground = Color.pack(70, 80, 90, 255) })
  colors:set_indexed(255, Color.pack(10, 20, 30, 255))
  local frame = { cursor_visible = 1, columns = 4, rows = 3, cursor_column = 1, cursor_row = 1, cursor_shape = 0, cursor_red = 1 / 255, cursor_green = 2 / 255,
    cursor_blue = 3 / 255, cursor_alpha = 1, selection_red = 4 / 255, selection_green = 5 / 255, selection_blue = 6 / 255 }
  local viewport = { x = 0, y = 0, width = 16, height = 12 }
  effect:observe(frame, viewport, colors, true)
  frame.cursor_column, frame.cursor_shape = 2, 2
  effect:observe(frame, viewport, colors, true)
end
for expression, want in pairs({ ["iCurrentCursor / 255.0"] = { 8, 8, 1 }, ["iPreviousCursor / 255.0"] = { 4, 8, 4 }, ["iCurrentCursorColor"] = { 1, 2, 3 },
  ["vec4(iPalette[255], 1.0)"] = { 10, 20, 30 }, ["vec4(iBackgroundColor, 1.0)"] = { 40, 50, 60 }, ["vec4(iForegroundColor, 1.0)"] = { 70, 80, 90 },
  ["vec4(iSelectionBackgroundColor, 1.0)"] = { 4, 5, 6 }, ["vec4(iCurrentCursorStyle, iPreviousCursorStyle, iCursorVisible, 255) / 255.0"] = { 2, 0, 1 },
  ["vec4(iFocus, 0, 0, 255) / 255.0"] = { 1, 0, 0 } }) do
  check(expression, { glsl("c = " .. expression .. ";") }, { { 5, 5, want[1], want[2], want[3] } }, { observe = observe })
end

-- What wgpu's reader rejects or gets wrong unless Kiwi rewrites it.
check("unsized arrays", { glsl("c = vec4(P[int(p.x) % 2], 1.0);", "const vec3 P[] = vec3[](vec3(1, 0, 0), vec3(0, 1, 0));") }, { { 0, 0, 255, 0, 0 }, { 1, 0, 0, 255, 0 } })
check("sampler parameters", { glsl("c = f(iChannel0, uv);", "vec4 g(in sampler2D z, vec2 u) { return texture2D(z, u); } vec4 f(sampler2D t, vec2 u) { return g(t, u); }") }, picture)
check("variables set from uniforms", { glsl("c = vec4(B / 64.0, 0.0, 0.0, 1.0);", "float A = iResolution.x; float B = A * 2.0;") }, { { 5, 5, 128, 0, 0 } })
check("code after return", { glsl("c = vec4(1.0, 0.0, 0.0, 1.0); return; c = vec4(1.0);") }, { { 5, 5, 255, 0, 0 } })
check("matrix elements, inverse and modf", { glsl("mat3 m = mat3(2, 1, 0, 0, 3, 1, 1, 0, 1); m[1].x = 1.0; float w; float f = modf(2.5, w); c = vec4((inverse(m) * m * vec3(0.2, 0.4, w * 0.3)) * (f * 2.0), 1.0);") }, { { 5, 5, 51, 102, 153 } })

local function fails(shader, want)
  local ok, message = pcall(Effect.new, context, { shader })
  assert(not ok and tostring(message):find(want, 1, true), ("expected an error with %q, got %s"):format(want, tostring(message)))
  count = count + 1
end
fails(glsl("\n c = nope;"), "test.glsl line 3: unknown name nope")
fails(glsl("\n\n c = vec4(1.0) "), "test.glsl line 4: unexpected right brace")
fails(wgsl("\n\n return nope;"), "test.wgsl line 3: no definition in scope")
fails(glsl("f(c.g);", "void f(inout float x) { x = 1.0; }"), "copy it to a variable first")

-- In their own process, files that crash or stall the compiler are only errors.
local deep = glsl("c = vec4(" .. ("("):rep(28000) .. "1.0" .. (")"):rep(28000) .. ");")
local ok, message = pcall(Runner.verify, { deep })
assert(not ok and message:find("crashes the shader compiler", 1, true), tostring(message))
local macros = { "#define A0 1.0" }
for index = 1, 30 do macros[#macros + 1] = ("#define A%d (A%d + A%d)"):format(index, index - 1, index - 1) end
Runner.timeout = 1
ok, message = pcall(Runner.verify, { glsl("c = vec4(A30);", table.concat(macros, "\n")) })
assert(not ok and message:find("takes too long", 1, true), tostring(message))
Runner.timeout = 20
assert(pcall(Runner.verify, { copy, wgsl_copy }, true))
count = count + 3

local listing = assert(io.popen("/bin/ls examples/shaders"))
for name in listing:lines() do
  local file = assert(io.open("examples/shaders/" .. name, "rb"))
  local shader = { path = name, source = file:read("*a") }
  file:close()
  for _, translucent in ipairs({ false, true }) do
    local effect = Effect.new(context, { shader }, { translucent = translucent })
    assert(context:run(effect, context:fill(effect, gradient), 1))
    effect:destroy()
  end
  count = count + 1
end
listing:close()
print(count .. " shader checks passed on the GPU, without a window.")
