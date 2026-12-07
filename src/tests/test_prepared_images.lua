local Assert = require("tests.assert")
local PreparedImages = require("kiwi.renderer.prepared_images")

return {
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
