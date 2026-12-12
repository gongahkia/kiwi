local ffi = require("ffi")
local Assert = require("tests.assert")
local native = require("kiwi.ffi.freetype")
local Colr = require("kiwi.font.colr")
local Face = require("kiwi.font.face")

local font_path = (os.getenv("KIWI_ROOT") or ".") .. "/src/tests/fixtures/fonts/colrv1-test-glyphs.ttf"

-- FreeType older than 2.13 has no COLRv1 API; Kiwi then keeps FreeType's output.
local function colr_available()
  return pcall(function() return native.lib.FT_Get_Color_Glyph_Paint end)
end

local function with_face(size, callback)
  local library = ffi.new("FT_Library[1]")
  assert(native.lib.FT_Init_FreeType(library) == 0)
  local face = ffi.new("FT_Face[1]")
  assert(native.lib.FT_New_Face(library[0], font_path, 0, face) == 0)
  assert(native.lib.FT_Set_Pixel_Sizes(face[0], 0, size) == 0)
  local ok, message = pcall(callback, library[0], face[0])
  native.lib.FT_Done_Face(face[0])
  native.lib.FT_Done_FreeType(library[0])
  if not ok then error(message, 0) end
end

local function painted(bitmap)
  local opaque, coloured = 0, 0
  for offset = 0, bitmap.width * bitmap.height * 4 - 1, 4 do
    local b, g, r, a = bitmap.buffer[offset], bitmap.buffer[offset + 1], bitmap.buffer[offset + 2], bitmap.buffer[offset + 3]
    Assert.truthy(b <= a and g <= a and r <= a, "COLRv1 output must be premultiplied")
    if a > 0 then opaque = opaque + 1 end
    if a > 0 and (r ~= g or g ~= b) then coloured = coloured + 1 end
  end
  return opaque, coloured
end

return {
  colr_matrices_compose_and_invert = function()
    local m = Colr.multiply({ 2, 0, 0, 3, 5, 7 }, { 1, 0, 0, 1, 1, 1 })
    Assert.equal(table.concat(m, ","), "2,0,0,3,7,10")
    local inverse = Colr.invert(m)
    local x, y = 7, 10
    Assert.near(inverse[1] * x + inverse[3] * y + inverse[5], 0, 1e-9)
    Assert.near(inverse[2] * x + inverse[4] * y + inverse[6], 0, 1e-9)
    Assert.equal(Colr.invert({ 0, 0, 0, 0, 0, 0 }), nil)
  end,

  colr_composites_premultiplied_colours = function()
    -- Source-over of half-transparent red on opaque blue.
    local r, g, b, a = Colr.composite(3, 0.5, 0, 0, 0.5, 0, 0, 1, 1)
    Assert.near(r, 0.5, 1e-9); Assert.near(g, 0, 1e-9); Assert.near(b, 0.5, 1e-9); Assert.near(a, 1, 1e-9)
    -- Destination-in keeps the backdrop where the source is.
    r, g, b, a = Colr.composite(6, 1, 1, 1, 0.25, 0, 0, 1, 1)
    Assert.near(b, 0.25, 1e-9); Assert.near(a, 0.25, 1e-9)
    -- Multiply of opaque colours.
    r, g, b, a = Colr.composite(23, 0.5, 1, 1, 1, 0.5, 0.5, 1, 1)
    Assert.near(r, 0.25, 1e-9); Assert.near(g, 0.5, 1e-9); Assert.near(a, 1, 1e-9)
    Assert.equal(select(4, Colr.composite(0, 1, 1, 1, 1, 1, 1, 1, 1)), 0)
  end,

  colr_draws_every_paint_type_in_the_test_font = function()
    if not colr_available() then return end
    with_face(32, function(library, face)
      local drawn, failed = 0, 0
      for glyph = 0, tonumber(face.num_glyphs) - 1 do
        local ok, bitmap = pcall(Colr.render, library, face, glyph)
        if not ok then
          failed = failed + 1
          Assert.truthy(tostring(bitmap):find("too deep or too large", 1, true), tostring(bitmap))
        elseif bitmap then
          drawn = drawn + 1
          Assert.equal(bitmap.pixel_mode, native.pixel_mode_bgra)
          Assert.truthy(bitmap.width >= 1 and bitmap.width <= 512 and bitmap.height >= 1 and bitmap.height <= 512)
          painted(bitmap)
        end
      end
      Assert.truthy(drawn >= 150, "expected most test glyphs to draw, got " .. drawn)
      -- The font's two paint cycles are refused rather than recursing forever.
      Assert.equal(failed, 2)
    end)
  end,

  colr_glyphs_reach_kiwi_as_colour_bitmaps = function()
    if not colr_available() then return end
    local library = ffi.new("FT_Library[1]")
    assert(native.lib.FT_Init_FreeType(library) == 0)
    local face = Face.new(library[0], font_path, 0, 32, 1)
    local ok, message = pcall(function()
      Assert.truthy(face.color)
      local coloured_glyphs = 0
      for glyph = 1, 40 do
        local bitmap = face:rasterize(glyph)
        if bitmap.pixel_mode == native.pixel_mode_bgra then
          local _, coloured = painted(bitmap)
          if coloured > 0 then coloured_glyphs = coloured_glyphs + 1 end
          Assert.truthy(bitmap.advance > 0)
        end
      end
      Assert.truthy(coloured_glyphs > 20, "expected coloured COLRv1 glyphs, got " .. coloured_glyphs)
    end)
    face:destroy()
    native.lib.FT_Done_FreeType(library[0])
    if not ok then error(message, 0) end
  end,
}
