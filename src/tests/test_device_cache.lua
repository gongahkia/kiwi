local ffi = require("ffi")
local Assert = require("tests.assert")
local Cache = require("kiwi.gpu.device_cache")

local function handle(value) return ffi.cast("void *", value) end

return {
  device_cache_is_absent_without_a_shared_device = function()
    Assert.equal(Cache.of({}), nil)
    Assert.equal(Cache.of(nil), nil)
  end,

  device_cache_creates_each_object_once_per_device = function()
    local entry = {}
    local context = { shared_entry = entry }
    local cache = Cache.of(context)
    Assert.equal(Cache.of({ shared_entry = entry }), cache)
    local created = 0
    local function create() created = created + 1; return handle(0x1000 + created) end
    local first = cache:get("shader:terminal:abc", create, function() end)
    local second = cache:get("shader:terminal:abc", create, function() end)
    Assert.equal(created, 1)
    Assert.truthy(first == second)
    -- A different cdata object for the same pointer is still recognised.
    Assert.truthy(cache:holds(handle(0x1001)))
    Assert.truthy(not cache:holds(handle(0x2000)))
    Assert.truthy(not cache:holds(nil))
  end,

  device_cache_reports_creation_failure_without_storing = function()
    local cache = Cache.of({ shared_entry = {} })
    local value, message = cache:get("pipeline:x", function() return nil, "boom" end, function() end)
    Assert.equal(value, nil)
    Assert.equal(message, "boom")
    Assert.equal(cache:find("pipeline:x"), nil)
  end,

  device_cache_names_layouts_by_address = function()
    local cache = Cache.of({ shared_entry = {} })
    cache:name_layout(handle(0x3000), "terminal-pipeline-layout")
    Assert.equal(cache:layout_key(handle(0x3000)), "terminal-pipeline-layout")
    Assert.equal(cache:layout_key(handle(0x3001)), nil)
    Assert.equal(cache:layout_key(nil), nil)
  end,

  device_cache_releases_pipelines_before_what_they_reference = function()
    local cache = Cache.of({ shared_entry = {} })
    local released = {}
    local function release(kind) return function() released[#released + 1] = kind end end
    cache:store("shader:terminal:abc", handle(0x10), release("shader"))
    cache:store("sampler:glyph-atlas-sampler", handle(0x11), release("sampler"))
    cache:store("bind-group-layout:terminal-bindings", handle(0x12), release("bind-group-layout"))
    cache:store("pipeline:glyphs:vs:fs", handle(0x13), release("pipeline"))
    cache:store("pipeline-layout:terminal-pipeline-layout", handle(0x14), release("pipeline-layout"))
    cache:release_all()
    Assert.equal(table.concat(released, ","), "pipeline,pipeline-layout,bind-group-layout,shader,sampler")
    Assert.equal(cache.count, 0)
    Assert.truthy(not cache:holds(handle(0x13)))
  end,

  device_cache_keeps_a_bounded_number_of_spare_resources = function()
    local cache = Cache.of({ shared_entry = {} })
    local released = {}
    local function release(spare) released[#released + 1] = tonumber(require("ffi").cast("uintptr_t", spare)) end
    Assert.equal(cache:take_spare("buffer:64:136"), nil)
    for index = 1, Cache.spare_limit + 2 do cache:return_spare("buffer:64:136", handle(0x100 + index), release) end
    -- Beyond the limit, returned resources are released at once.
    Assert.equal(#released, 2)
    Assert.equal(cache:spare_count(), Cache.spare_limit)
    Assert.truthy(cache:take_spare("buffer:64:136") ~= nil)
    Assert.equal(cache:take_spare("atlas:1024x1024"), nil)
    Assert.equal(cache:spare_count(), Cache.spare_limit - 1)
    cache:release_all()
    Assert.equal(#released, 2 + Cache.spare_limit - 1)
    Assert.equal(cache:spare_count(), 0)
  end,
}
