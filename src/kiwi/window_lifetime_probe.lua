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
assert(modes[mode], "usage: window_lifetime_probe.lua window|gpu|gpu-drained|tab|tab-drained [ITERATIONS]")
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

local function one_window()
  local window = Window.new(480, 320, "Kiwi lifetime probe")
  local context
  if mode ~= "window" then
    if mode:match("^tab") then assert(window:cocoa_present(anchor, true)) end
    context = Context.new(Host, window, {})
    present_frames(window, context, 4)
  else
    window:poll_events()
  end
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
