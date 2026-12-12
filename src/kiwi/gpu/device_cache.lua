local ffi = require("ffi")

-- Native WGPU objects that every renderer on one shared device can reuse:
-- shader modules, bind-group and pipeline layouts, pipelines and samplers.
-- Creating them once per device instead of once per tab avoids recompiling
-- Kiwi's shaders for every new tab, which also left driver memory behind each
-- closed tab (docs/evidence/2026-12-10-daily-use-soak.md). The cache lives on
-- the context's shared device entry and is released with that device.
local Cache = {}
Cache.__index = Cache

local function address(handle)
  return tonumber(ffi.cast("uintptr_t", handle))
end

-- Returns nil when the context has its own device (KIWI_GPU_SHARED_DEVICE=0 or
-- an explicitly borrowed device), so callers fall back to per-renderer objects.
function Cache.of(context)
  local entry = context and context.shared_entry
  if not entry then return nil end
  if not entry.cache then
    entry.cache = setmetatable({ items = {}, held = {}, layout_keys = {}, count = 0, spare = {} }, Cache)
  end
  return entry.cache
end

function Cache:find(key)
  local item = self.items[key]
  return item and item.handle or nil
end

function Cache:store(key, handle, release)
  assert(self.items[key] == nil, "device cache already holds " .. key)
  self.items[key] = { handle = handle, release = release }
  self.held[address(handle)] = key
  self.count = self.count + 1
  return handle
end

-- Find or create; create() returns the handle, or nil and an error message.
function Cache:get(key, create, release)
  local handle = self:find(key)
  if handle ~= nil then return handle end
  local created, message = create()
  if created == nil then return nil, message end
  return self:store(key, created, release)
end

function Cache:holds(handle)
  return handle ~= nil and self.held[address(handle)] ~= nil
end

-- Pipeline layouts are passed around by handle; their cache key lets
-- pipelines built on them be cached too.
function Cache:name_layout(handle, key)
  self.layout_keys[address(handle)] = key
end

function Cache:layout_key(handle)
  return handle ~= nil and self.layout_keys[address(handle)] or nil
end

-- Spare per-renderer buffers and textures. A closing tab hands its resources
-- back here and the next tab with the same sizes takes them, instead of
-- freeing GPU memory and allocating it again. KIWI_GPU_RESOURCE_POOL=0 turns
-- this off; "buffers" or "atlas" limits it to one kind.
Cache.spare_limit = 4

function Cache.pools(kind)
  local setting = os.getenv("KIWI_GPU_RESOURCE_POOL") or "all"
  return setting == "all" or setting == kind
end

function Cache:take_spare(key)
  local list = self.spare[key]
  if not list or #list == 0 then return nil end
  return table.remove(list).handle
end

-- Keeps the handle for reuse, or releases it with release() when enough
-- spares of that key are already kept.
function Cache:return_spare(key, handle, release)
  local list = self.spare[key] or {}
  self.spare[key] = list
  if #list >= Cache.spare_limit then return release(handle) end
  list[#list + 1] = { handle = handle, release = release }
end

function Cache:spare_count()
  local count = 0
  for _, list in pairs(self.spare) do count = count + #list end
  return count
end

function Cache:release_all()
  for _, list in pairs(self.spare) do
    for _, item in ipairs(list) do item.release(item.handle) end
  end
  self.spare = {}
  -- Pipelines first, then layouts and modules they reference.
  local order = { pipeline = 1, ["pipeline-layout"] = 2, ["bind-group-layout"] = 3, shader = 4, sampler = 5 }
  local keys = {}
  for key in pairs(self.items) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b)
    local ka, kb = order[a:match("^[^:]+")] or 9, order[b:match("^[^:]+")] or 9
    if ka ~= kb then return ka < kb end
    return a < b
  end)
  for _, key in ipairs(keys) do
    local item = self.items[key]
    item.release(item.handle)
  end
  self.items, self.held, self.layout_keys, self.count = {}, {}, {}, 0
end

return Cache
