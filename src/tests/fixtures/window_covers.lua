-- The names of other apps with a window above one of ours at a point of the screen, "" for none.
-- Number 0 looks at every window.
local ffi = require("ffi")
pcall(ffi.cdef, [[
  void* objc_getClass(const char* name);
  void* sel_registerName(const char* name);
  void* objc_msgSend(void);
  const void* CGWindowListCopyWindowInfo(uint32_t options, uint32_t window);
  int getpid(void);
]])
local send = ffi.cast("void* (*)(void*, void*, const void*)", ffi.C.objc_msgSend)
local at = ffi.cast("void* (*)(void*, void*, unsigned long)", ffi.C.objc_msgSend)
local number = ffi.cast("double (*)(void*, void*)", ffi.C.objc_msgSend)
local selector = ffi.C.sel_registerName
local function text(value) return send(ffi.C.objc_getClass("NSString"), selector("stringWithUTF8String:"), ffi.cast("const char*", value)) end
local function value(from, name)
  local found = from ~= nil and send(from, selector("objectForKey:"), text(name)) or nil
  return found ~= nil and number(found, selector("doubleValue")) or 0
end

local function covers(window, x, y)
  -- 1 on the screen, 2 above the given window; 16 leaves out the desktop
  local list = ffi.cast("void*", ffi.C.CGWindowListCopyWindowInfo((window == 0 and 1 or 2) + 16, window))
  if list == nil then return "" end
  local found = {}
  for index = 0, tonumber(ffi.cast("uintptr_t", send(list, selector("count"), nil))) - 1 do
    local entry = at(list, selector("objectAtIndex:"), index)
    local bounds = send(entry, selector("objectForKey:"), text("kCGWindowBounds"))
    local left, top = value(bounds, "X"), value(bounds, "Y")
    if value(entry, "kCGWindowOwnerPID") ~= ffi.C.getpid() and value(entry, "kCGWindowAlpha") > 0
      and x >= left and x < left + value(bounds, "Width") and y >= top and y < top + value(bounds, "Height") then
      local owner = send(entry, selector("objectForKey:"), text("kCGWindowOwnerName"))
      local name = owner ~= nil and ffi.string(ffi.cast("const char*", send(owner, selector("UTF8String"), nil))) or "an app without a name"
      if name ~= "Dock" then found[#found + 1] = name end -- its window can span the screen and let clicks through
    end
  end
  send(list, selector("release"), nil)
  return table.concat(found, ", ")
end
jit.off(covers, true)
return covers
