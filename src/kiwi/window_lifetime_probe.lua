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
--   tab+input  tab+accessibility  tab+menu  tab+timing  tab+render  tab+all
-- input is the Cocoa text-input view, accessibility the accessibility element,
-- menu the product-action menu and toolbar bridge, timing the display-timing
-- query, render a font, renderer and compositor drawing Unicode and colour text.
-- A long-lived anchor window stays open throughout, as Kiwi's first window does.
-- The process counts its own IOSurface and Core Animation regions with
-- `vmmap --summary` after a warm-up and again at the end, and prints one JSON line.
local ffi = require("ffi")
local Context = require("kiwi.gpu.context")
local Host = require("kiwi.app.glfw_host")
local Window = require("kiwi.platform.window")

assert(ffi.os == "OSX", "the window lifetime probe uses Cocoa and vmmap")
local mode = arg[1]
local modes = { window = true, gpu = true, ["gpu-drained"] = true, tab = true, ["tab-drained"] = true }
local pieces = {}
local piece_names = { input = true, accessibility = true, menu = true, timing = true, render = true }
if mode and mode:match("^tab%+") then
  for piece in mode:sub(5):gmatch("[^+]+") do
    if piece == "all" then
      for name in pairs(piece_names) do pieces[name] = true end
    else
      assert(piece_names[piece], "unknown tab piece: " .. piece)
      pieces[piece] = true
    end
  end
  modes[mode] = true
end
assert(modes[mode], "usage: window_lifetime_probe.lua window|gpu|gpu-drained|tab|tab-drained|tab+PIECE[+PIECE] [ITERATIONS]")
local iterations = tonumber(arg[2] or "40")
local warm_up = 5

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
  return counts
end

local function present_frames(window, context, count)
  for _ = 1, count do
    window:poll_events()
    local frame = context:begin_presentation_frame()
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
  local compositor = Compositor.new(context)
  for _ = 1, 4 do
    window:poll_events()
    compositor:render({ { renderer = renderer, model = state,
      viewport = { x = 0, y = 0, width = context.width, height = context.height } } }, window:time())
  end
  renderer:destroy()
  font:destroy()
  compositor:destroy()
  terminal:close()
end

local function one_window()
  local window = Window.new(480, 320, "Kiwi lifetime probe")
  local context, accessibility
  if mode ~= "window" then
    if mode:match("^tab") then assert(window:cocoa_present(anchor, true)) end
    context = Context.new(Host, window, {})
    if pieces.input then assert(window:enable_cocoa_text_input(function() end, function() end)) end
    if pieces.accessibility then accessibility = assert(Host.accessibility_new(window)) end
    if pieces.menu then assert(Host.set_product_action_handler(window, function() return true end)) end
    if pieces.timing then window:cocoa_display_timing() end
    if pieces.render then render_frames(window, context) else present_frames(window, context, 4) end
  else
    window:poll_events()
  end
  if accessibility then accessibility:destroy() end
  if context then context:destroy() end
  window:destroy()
  anchor:poll_events()
end

local drained = mode:match("%-drained$") ~= nil
local function cycle()
  local pool = drained and ffi.C.objc_autoreleasePoolPush() or nil
  one_window()
  if pool then ffi.C.objc_autoreleasePoolPop(pool) end
  present_frames(anchor, anchor_context, 2)
end

for _ = 1, warm_up do cycle() end
local before = regions()
for _ = 1, iterations do cycle() end
local after = regions()

local growth = {}
for name, count in pairs(after) do growth[name] = count - before[name] end
anchor_context:destroy()
anchor:destroy()
io.stdout:write(string.format(
  '{"mode":"%s","iterations":%d,"iosurface_added":%d,"coreanimation_added":%d,"cg_image_added":%d,"shared_memory_added":%d}\n',
  mode, iterations, growth.IOSurface, growth.CoreAnimation, growth["CG image"], growth["shared memory"]))
