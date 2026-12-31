local ffi = require("ffi")
ffi.cdef[[
typedef struct KiwiTreeWatch KiwiTreeWatch;
KiwiTreeWatch *kiwi_tree_watch_create(const char *directory, double latency);
int kiwi_tree_watch_fd(const KiwiTreeWatch *watch);
size_t kiwi_tree_watch_take(KiwiTreeWatch *watch, char *buffer, size_t capacity, int *missed);
void kiwi_tree_watch_destroy(KiwiTreeWatch *watch);
]]

-- What changed anywhere below one folder. `fd` can be polled.
local Watch = { capacity = 65536 }
Watch.__index = Watch

function Watch.new(native, directory, latency)
  local handle = native.kiwi_tree_watch_create(directory, latency or 0.1)
  if handle == nil then return nil, "could not watch " .. directory end
  return setmetatable({ native = native, handle = handle, fd = tonumber(native.kiwi_tree_watch_fd(handle)),
    buffer = ffi.new("char[?]", Watch.capacity), missed = ffi.new("int[1]") }, Watch)
end

-- Absolute paths, and whether some changes could not be named.
function Watch:take()
  local bytes = tonumber(self.native.kiwi_tree_watch_take(self.handle, self.buffer, Watch.capacity, self.missed))
  local paths = {}
  for path in ffi.string(self.buffer, bytes):gmatch("([^%z]+)%z") do paths[#paths + 1] = path end
  return paths, self.missed[0] ~= 0
end

function Watch:destroy()
  if self.handle == nil then return end
  self.native.kiwi_tree_watch_destroy(self.handle)
  self.handle, self.fd = nil, nil
end

return Watch
