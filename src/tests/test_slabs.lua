local ffi = require("ffi")
local Assert = require("tests.assert")
local Slabs = require("kiwi.terminal.slabs")

local slab = 256 * 1024

return {
  blocks_keep_their_bytes_and_stand_at_multiples_of_16 = function()
    local slabs, held = Slabs.new(), {}
    for index = 1, 400 do
      local size = index * 97 % 5000
      local block = Slabs.take(slabs, size)
      Assert.equal(tonumber(ffi.cast("uintptr_t", block) % 16), 0)
      ffi.fill(block, size, index % 251)
      held[index] = { block = block, size = size }
      if index % 3 == 0 then Slabs.give(held[index - 2].block); held[index - 2] = nil end
    end
    for index, item in pairs(held) do
      for at = 0, item.size - 1 do if item.block[at] ~= index % 251 then error("block " .. index .. " was written over") end end
      Slabs.give(item.block)
    end
  end,

  memory_goes_back_when_its_blocks_do = function()
    if not Slabs.available then return end
    local slabs, held = Slabs.new(), {}
    for index = 1, 64 do held[index] = Slabs.take(slabs, 60000) end
    Assert.truthy(Slabs.bytes(slabs) >= 64 * 60000)
    for index = 1, 64 do Slabs.give(held[index]) end
    Assert.truthy(Slabs.bytes(slabs) <= 2 * slab, "one is open and one is spare")
    local large = Slabs.take(slabs, 3 * 1024 * 1024)
    Assert.truthy(Slabs.bytes(slabs) >= 3 * 1024 * 1024)
    Slabs.give(large)
    Assert.truthy(Slabs.bytes(slabs) <= 2 * slab, "a large block has a slab of its own")
  end,

  blocks_outlive_the_pane_that_took_them = function()
    local slabs = Slabs.new()
    local block = Slabs.take(slabs, 100)
    ffi.fill(block, 100, 7)
    slabs = nil
    collectgarbage(); collectgarbage()
    for at = 0, 99 do Assert.equal(block[at], 7) end
    Slabs.give(block)
  end,
}
