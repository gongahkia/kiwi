-- The preview's native half, native/browser. It is a library of its own: loading it loads WebKit, so only the first preview does.
local ffi = require("ffi")
local bit = require("bit")

ffi.cdef[[
void kiwi_browser_place(void* window, int number, double inset, double width);
void kiwi_browser_move(void* window, int number, int apart);
void kiwi_browser_end(int number);
int kiwi_browser_clear(void);
int kiwi_browser_open(void* window, const char* json);
int kiwi_browser_style(const char* json);
void kiwi_browser_focus(void* window, int wanted);
int kiwi_browser_has_focus(void* window);
void kiwi_browser_reload(void* window);
void kiwi_browser_handover(void* window, const char* json);
void kiwi_browser_perform(void* window, const char* name);
void kiwi_browser_offer(void* window, const char* url);
void kiwi_browser_say(void* window, const char* words);
const char* kiwi_browser_facts(void* window);
int kiwi_browser_ask(void* window, int id, const char* verb, const char* argument);
const char* kiwi_browser_take(void);
int kiwi_browser_edit_action(void* window, const char* name);
int kiwi_browser_test_stay_behind(void);
void* kiwi_browser_test_window(double width, double height, int dark);
const char* kiwi_browser_test(void* window, const char* request);
void kiwi_cocoa_set_browser_edit(void* edit);
size_t confstr(int name, char* buffer, size_t size);
]]

local Native = {}
local library

local function text(value) if value ~= nil then return ffi.string(value) end end

function Native.library()
  if not library then
    local surface = os.getenv("KIWI_SURFACE_LIB") or (os.getenv("KIWI_ROOT") or ".") .. "/.build/native/libkiwi_surface.dylib"
    library = ffi.load(surface:match("^(.*/)[^/]*$") .. "libkiwi_browser.dylib")
  end
  return library
end

-- `cocoa(window)` gives a Kiwi window's NSWindow.
function Native.new(cocoa, connect)
  local native, api = Native.library(), {}
  if connect then connect(ffi.cast("void*", native.kiwi_browser_edit_action)) end
  function api.place(window, number, inset, width) native.kiwi_browser_place(cocoa(window), number, inset, width) end
  function api.move(window, number, apart) native.kiwi_browser_move(cocoa(window), number, apart and 1 or 0) end
  api.end_window = native.kiwi_browser_end
  function api.clear() return native.kiwi_browser_clear() ~= 0 end
  function api.open(window, target) return native.kiwi_browser_open(cocoa(window), target) ~= 0 end
  function api.style(style) assert(native.kiwi_browser_style(style) ~= 0, "the preview rejected its style") end
  function api.focus(window, wanted) native.kiwi_browser_focus(cocoa(window), wanted and 1 or 0) end
  function api.has_focus(window) return native.kiwi_browser_has_focus(cocoa(window)) ~= 0 end
  function api.reload(window) native.kiwi_browser_reload(cocoa(window)) end
  function api.say(window, words) native.kiwi_browser_say(cocoa(window), words) end
  function api.offer(window, url) native.kiwi_browser_offer(cocoa(window), url) end
  function api.handover(window, text) native.kiwi_browser_handover(cocoa(window), text) end
  function api.perform(window, name) native.kiwi_browser_perform(cocoa(window), name) end
  function api.facts(window) return text(native.kiwi_browser_facts(cocoa(window))) end
  function api.ask(window, id, verb, argument) return native.kiwi_browser_ask(cocoa(window), id, verb, argument or "") ~= 0 end
  function api.take() return text(native.kiwi_browser_take()) end
  function api.test(window, request) return text(native.kiwi_browser_test(cocoa(window), request)) end
  return api
end

-- For Kiwi's own windows.
function Native.live()
  local glfw = require("kiwi.ffi.glfw")
  local surface = require("kiwi.ffi.wgpu").surface
  return Native.new(function(window) return glfw.lib.glfwGetCocoaWindow(window.handle) end, surface.kiwi_cocoa_set_browser_edit)
end

-- Where `kiwi browse` leaves its request: a folder that only this user can write to, the same whatever TMPDIR says.
function Native.requests()
  local buffer = ffi.new("char[1024]")
  local size = tonumber(ffi.C.confstr(65537, buffer, 1024)) -- _CS_DARWIN_USER_TEMP_DIR
  if size == 0 or size > 1024 then return nil end
  return (ffi.string(buffer):gsub("/+$", "")) .. "/kiwi-browse" -- short, as a socket's path has room for 103 bytes
end

return Native
