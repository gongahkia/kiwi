local Assert = require("tests.assert")
local PreparedImages = require("kiwi.renderer.prepared_images")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local Utf8 = require("kiwi.terminal.utf8")

local function frame(payload) return "\27_G" .. payload .. "\27\\" end

local function placeholder(...)
  local pieces = { Utf8.encode(0x10eeee) }
  for _, codepoint in ipairs({ ... }) do pieces[#pieces + 1] = Utf8.encode(codepoint) end
  return table.concat(pieces)
end

return {
  prepared_images_clips_relative_children_and_tracks_a_virtual_parent = function()
    local state = State.new(8, 4, { cell_width = 1, cell_height = 1 })
    local parser = Parser.new(state)
    parser:feed(frame("a=T,U=1,q=2,i=42,p=1,f=24,s=1,v=1,c=1,r=1;/wAA"))
    parser:feed(frame("a=t,i=43,f=24,s=2,v=1;/wAA/wAA"))
    parser:feed(frame("a=p,i=43,p=1,P=42,Q=1,H=-1,V=1,c=2,r=1"))
    Assert.equal(#PreparedImages.prepare(state).over, 0)
    parser:feed("\27[38;5;42;58;5;1m" .. placeholder(0x0305, 0x0305))
    local plan = PreparedImages.prepare(state)
    Assert.equal(#plan.over, 2)
    Assert.equal(plan.over[2].image_id, 43)
    Assert.equal(plan.over[2].quad.x, 0)
    Assert.equal(plan.over[2].quad.y, 1)
    Assert.equal(plan.over[2].quad.u0, 0.5)
    Assert.equal(plan.over[2].quad.u1, 1)
    parser:feed("\27[1;1H\27[3@")
    plan = PreparedImages.prepare(state)
    Assert.equal(plan.over[2].quad.x, 2)
    Assert.equal(plan.over[2].quad.u0, 0)
    parser:feed(frame("a=d,d=i,i=42,p=1"))
    Assert.equal(#PreparedImages.prepare(state).over, 0)
    Assert.equal(state.kitty_graphics.images[43], nil)
    Assert.truthy(state.kitty_graphics.images[42])
  end,
  prepared_images_groups_placeholder_tiles_and_tracks_cell_movement = function()
    local state = State.new(8, 3, { cell_width = 1, cell_height = 1, ambiguous_width = 2 })
    local parser = Parser.new(state)
    parser:feed(frame("a=T,U=1,q=2,i=33554474,p=9,f=24,s=4,v=2,c=4,r=2;" .. ("/wAA"):rep(8)))
    Assert.equal(#PreparedImages.prepare(state).over, 0)
    parser:feed("\27[38;5;42;58;5;9m" .. placeholder(0x030d, 0x030d, 0x030e) .. placeholder())
    Assert.equal(state.cursor.column, 2)
    local plan = PreparedImages.prepare(state)
    Assert.equal(#plan.over, 1)
    Assert.equal(plan.over[1].quad.u0, 0.25)
    Assert.equal(plan.over[1].quad.u1, 0.75)
    Assert.equal(plan.over[1].quad.v0, 0.5)
    Assert.equal(plan.over[1].quad.v1, 1)
    parser:feed("\27[1;1H\27[2@")
    Assert.equal(PreparedImages.prepare(state).over[1].quad.x, 2)
    parser:feed(frame("a=d,d=A"))
    Assert.equal(#PreparedImages.prepare(state).over, 1)
    parser:feed("\27[2J")
    Assert.equal(#PreparedImages.prepare(state).over, 0)
    Assert.equal(state.kitty_placements.virtual_count, 1)
  end,
  prepared_images_selects_named_virtual_placements_and_cleans_up_on_delete = function()
    local state = State.new(8, 3, { cell_width = 1, cell_height = 1 })
    local parser = Parser.new(state)
    parser:feed(frame("a=t,i=42,f=24,s=2,v=1;/wAA/wAA")
      .. frame("a=p,i=42,p=4,U=1,c=2,r=1,q=2") .. frame("a=p,i=42,p=5,U=1,c=1,r=1,q=2"))
    parser:feed("\27[38;2;0;0;42;58;2;0;0;4m" .. placeholder(0x0305, 0x030d)
      .. "\27[58;5;5m" .. placeholder(0x0305, 0x0305))
    Assert.equal(#PreparedImages.prepare(state).over, 2)
    parser:feed(frame("a=d,d=I,i=42,p=4"))
    local plan = PreparedImages.prepare(state)
    Assert.equal(#plan.over, 1)
    Assert.equal(plan.over[1].placement_id, 5)
    parser:feed(frame("a=d,d=I,i=42,p=5"))
    Assert.equal(#PreparedImages.prepare(state).over, 0)
    Assert.equal(state.kitty_graphics:image_count(), 0)
  end,
  prepared_images_clips_fixed_pixel_geometry_without_rescaling_source = function()
    local _, over = PreparedImages.plan({ placements = { {
      image_id = 4294967296, placement_id = 0, column = 7, columns = 1, row_count = 2, visible = true,
      draw = { x = 0, y = 0.5, width = 2, height = 1 },
      source = { u0 = 0.25, v0 = 0.25, u1 = 1, v1 = 0.75 },
      rows = { { row = 2, source_row = 0 }, { row = 3, source_row = 1 } },
    } } })
    Assert.equal(#over, 2)
    Assert.equal(over[1].quad.y, 2.5)
    Assert.equal(over[1].quad.u0, 0.25)
    Assert.equal(over[1].quad.u1, 0.625)
    Assert.equal(over[1].quad.v1, 0.5)
    Assert.equal(over[2].quad.v0, 0.5)
    Assert.equal(over[2].quad.height, 0.5)
  end,
  prepared_images_exposes_decoded_data_and_visible_rows_without_backend_handles = function()
    local active
    local graphics = {
      set_active_images = function(_, ids) active = ids end,
      take_gpu_releases = function() return { { generation = 2, id = 7, reason = "deleted" } } end,
      upload_descriptor = function(_, id)
        return { bytes = 16, generation = id + 10, id = id, pixels = "pixels", height = 2, width = 2 }
      end,
    }
    local plan = PreparedImages.prepare({
      kitty_graphics = graphics,
      kitty_placements_view = function()
        return {
          placements = {
            {
              image_id = 4,
              placement_id = 8,
              column = 2,
              columns = 3,
              row_count = 2,
              rows = { { row = 1, source_row = 0 }, { row = 2, source_row = 1 } },
              visible = true,
              z = -1,
            },
          },
        }
      end,
    })
    Assert.truthy(plan ~= nil)
    Assert.equal(#plan.under, 2)
    Assert.equal(#plan.over, 0)
    Assert.truthy(active[4])
    Assert.equal(plan.descriptors[4].generation, 14)
    Assert.equal(plan.under[2].source_row, 1)
    Assert.equal(plan.releases[1].id, 7)
    Assert.equal(plan.native, nil)
    Assert.equal(plan.graphics, nil)
  end,
}
