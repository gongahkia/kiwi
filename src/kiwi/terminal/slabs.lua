-- Blocks outside the Lua heap that go back to the system when a pane is done with them. See native/slabs.c.
local ffi = require("ffi")
ffi.cdef[[
typedef struct KiwiSlabs KiwiSlabs;
KiwiSlabs *kiwi_slabs_new(void);
void kiwi_slabs_free(KiwiSlabs *);
size_t kiwi_slabs_bytes(const KiwiSlabs *);
void *kiwi_slabs_take(KiwiSlabs *, size_t);
void kiwi_slabs_give(void *);
]]
local Slabs = {}
local root = os.getenv("KIWI_ROOT") or "."
local loaded, native = pcall(ffi.load, os.getenv("KIWI_SURFACE_LIB") or root .. "/.build/native/libkiwi_surface.dylib")
Slabs.available = loaded and pcall(function() return native.kiwi_slabs_new end)
local bytes_pointer = ffi.typeof("uint8_t *")
local shared

function Slabs.new()
  local slabs = Slabs.available and native.kiwi_slabs_new() or nil
  return slabs ~= nil and ffi.gc(slabs, native.kiwi_slabs_free) or nil
end

-- A block from these slabs, or from ones everybody shares.
function Slabs.take(slabs, size)
  if not Slabs.available then
    local block = ffi.C.malloc(math.max(1, size))
    assert(block ~= nil, "out of memory")
    return ffi.gc(ffi.cast(bytes_pointer, block), ffi.C.free)
  end
  if not slabs then shared = shared or Slabs.new(); slabs = shared end
  local block = native.kiwi_slabs_take(slabs, size)
  assert(block ~= nil, "out of memory")
  return ffi.gc(ffi.cast(bytes_pointer, block), native.kiwi_slabs_give)
end

function Slabs.give(block)
  ffi.gc(block, nil)
  if Slabs.available then native.kiwi_slabs_give(block) else ffi.C.free(block) end
end

function Slabs.bytes(slabs) return slabs and tonumber(native.kiwi_slabs_bytes(slabs)) or 0 end

return Slabs
