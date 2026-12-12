-- Rasterizes COLRv1 colour glyphs. FreeType 2.13+ parses the paint graph
-- (layers, solid fills, linear, radial and sweep gradients, transforms and
-- composites) but only draws COLRv0 layers and bitmap emoji itself, so newer
-- colour fonts such as Noto Color Emoji's COLRv1 build fall back to a
-- monochrome outline. This draws the graph into a premultiplied BGRA bitmap,
-- the same form FreeType gives for bitmap emoji.
--
-- Coordinates: paints are in font units, y up. `matrix` maps font units to
-- pixels, y up; the canvas covers the glyph's clip box in those pixels.
local ffi = require("ffi")
local native = require("kiwi.ffi.freetype")

pcall(ffi.cdef, [[
typedef unsigned char FT_Bool;
typedef signed short FT_F2Dot14;
typedef unsigned short FT_UInt16;
typedef struct { FT_Byte blue; FT_Byte green; FT_Byte red; FT_Byte alpha; } FT_Color;
typedef struct FT_LayerIterator_ { FT_UInt num_layers; FT_UInt layer; FT_Byte* p; } FT_LayerIterator;
typedef enum FT_PaintFormat_ { FT_COLR_PAINTFORMAT_UNSUPPORTED_ = 255 } FT_PaintFormat;
typedef struct FT_ColorStopIterator_ { FT_UInt num_color_stops; FT_UInt current_color_stop; FT_Byte* p; FT_Bool read_variable; } FT_ColorStopIterator;
typedef struct FT_ColorIndex_ { FT_UInt16 palette_index; FT_F2Dot14 alpha; } FT_ColorIndex;
typedef struct FT_ColorStop_ { FT_Fixed stop_offset; FT_ColorIndex color; } FT_ColorStop;
typedef enum FT_PaintExtend_ { FT_COLR_PAINT_EXTEND_PAD_ = 0 } FT_PaintExtend;
typedef struct FT_ColorLine_ { FT_PaintExtend extend; FT_ColorStopIterator color_stop_iterator; } FT_ColorLine;
typedef struct FT_Affine_23_ { FT_Fixed xx, xy, dx; FT_Fixed yx, yy, dy; } FT_Affine23;
typedef enum FT_Composite_Mode_ { FT_COLR_COMPOSITE_CLEAR_ = 0 } FT_Composite_Mode;
typedef struct FT_Opaque_Paint_ { FT_Byte* p; FT_Bool insert_root_transform; } FT_OpaquePaint;
typedef struct { FT_LayerIterator layer_iterator; } FT_PaintColrLayers;
typedef struct { FT_ColorIndex color; } FT_PaintSolid;
typedef struct { FT_ColorLine colorline; FT_Vector p0; FT_Vector p1; FT_Vector p2; } FT_PaintLinearGradient;
typedef struct { FT_ColorLine colorline; FT_Vector c0; FT_Pos r0; FT_Vector c1; FT_Pos r1; } FT_PaintRadialGradient;
typedef struct { FT_ColorLine colorline; FT_Vector center; FT_Fixed start_angle; FT_Fixed end_angle; } FT_PaintSweepGradient;
typedef struct { FT_OpaquePaint paint; FT_UInt glyphID; } FT_PaintGlyph;
typedef struct { FT_UInt glyphID; } FT_PaintColrGlyph;
typedef struct { FT_OpaquePaint paint; FT_Affine23 affine; } FT_PaintTransform;
typedef struct { FT_OpaquePaint paint; FT_Fixed dx; FT_Fixed dy; } FT_PaintTranslate;
typedef struct { FT_OpaquePaint paint; FT_Fixed scale_x; FT_Fixed scale_y; FT_Fixed center_x; FT_Fixed center_y; } FT_PaintScale;
typedef struct { FT_OpaquePaint paint; FT_Fixed angle; FT_Fixed center_x; FT_Fixed center_y; } FT_PaintRotate;
typedef struct { FT_OpaquePaint paint; FT_Fixed x_skew_angle; FT_Fixed y_skew_angle; FT_Fixed center_x; FT_Fixed center_y; } FT_PaintSkew;
typedef struct { FT_OpaquePaint source_paint; FT_Composite_Mode composite_mode; FT_OpaquePaint backdrop_paint; } FT_PaintComposite;
typedef struct FT_COLR_Paint_ {
  FT_PaintFormat format;
  union {
    FT_PaintColrLayers colr_layers; FT_PaintGlyph glyph; FT_PaintSolid solid;
    FT_PaintLinearGradient linear_gradient; FT_PaintRadialGradient radial_gradient;
    FT_PaintSweepGradient sweep_gradient; FT_PaintTransform transform; FT_PaintTranslate translate;
    FT_PaintScale scale; FT_PaintRotate rotate; FT_PaintSkew skew; FT_PaintComposite composite;
    FT_PaintColrGlyph colr_glyph;
  } u;
} FT_COLR_Paint;
typedef struct { FT_Vector bottom_left; FT_Vector top_left; FT_Vector top_right; FT_Vector bottom_right; } FT_ClipBox;
FT_Bool FT_Get_Color_Glyph_Paint(FT_Face face, FT_UInt base_glyph, int root_transform, FT_OpaquePaint* paint);
FT_Bool FT_Get_Color_Glyph_ClipBox(FT_Face face, FT_UInt base_glyph, FT_ClipBox* clip_box);
FT_Bool FT_Get_Paint_Layers(FT_Face face, FT_LayerIterator* iterator, FT_OpaquePaint* paint);
FT_Bool FT_Get_Colorline_Stops(FT_Face face, FT_ColorStop* color_stop, FT_ColorStopIterator* iterator);
FT_Bool FT_Get_Paint(FT_Face face, FT_OpaquePaint opaque_paint, FT_COLR_Paint* paint);
typedef struct { FT_UShort num_palettes; const FT_UShort* palette_name_ids; const FT_UShort* palette_flags; FT_UShort num_palette_entries; const FT_UShort* palette_entry_name_ids; } FT_Palette_Data;
FT_Error FT_Palette_Data_Get(FT_Face face, FT_Palette_Data* apalette);
FT_Error FT_Palette_Select(FT_Face face, FT_UShort palette_index, FT_Color** apalette);
FT_Error FT_Outline_Get_Bitmap(FT_Library library, FT_Outline* outline, const FT_Bitmap* abitmap);
]])

local lib = native.lib
local Colr = {}

local NO_ROOT_TRANSFORM = 1
local LOAD_NO_SCALE, LOAD_NO_BITMAP = 0x1, 0x8
local max_size, max_depth, max_nodes = 512, 64, 4096
local fixed = 1 / 65536

-- Affine matrices { a, b, c, d, e, f }: x' = a x + c y + e, y' = b x + d y + f.
local function multiply(m, n)
  return {
    m[1] * n[1] + m[3] * n[2], m[2] * n[1] + m[4] * n[2],
    m[1] * n[3] + m[3] * n[4], m[2] * n[3] + m[4] * n[4],
    m[1] * n[5] + m[3] * n[6] + m[5], m[2] * n[5] + m[4] * n[6] + m[6],
  }
end

local function invert(m)
  local determinant = m[1] * m[4] - m[2] * m[3]
  if math.abs(determinant) < 1e-12 then return nil end
  local a, b, c, d = m[4] / determinant, -m[2] / determinant, -m[3] / determinant, m[1] / determinant
  return { a, b, c, d, -(a * m[5] + c * m[6]), -(b * m[5] + d * m[6]) }
end

local function around(m, transform, cx, cy)
  return multiply(m, multiply({ 1, 0, 0, 1, cx, cy }, multiply(transform, { 1, 0, 0, 1, -cx, -cy })))
end
Colr.multiply, Colr.invert = multiply, invert

local function new_canvas(width, height)
  return { width = width, height = height, pixels = ffi.new("float[?]", width * height * 4) }
end

-- Source-over a premultiplied colour onto one pixel.
local function blend(pixels, offset, r, g, b, a)
  if a <= 0 then return end
  local keep = 1 - a
  pixels[offset] = r + pixels[offset] * keep
  pixels[offset + 1] = g + pixels[offset + 1] * keep
  pixels[offset + 2] = b + pixels[offset + 2] * keep
  pixels[offset + 3] = a + pixels[offset + 3] * keep
end

-- Separable blend functions on unpremultiplied backdrop (b) and source (s).
local function hard_light(b, s) if s <= 0.5 then return b * 2 * s end local t = 2 * s - 1; return b + t - b * t end
local blends = {
  [13] = function(b, s) return b + s - b * s end,
  [14] = function(b, s) return hard_light(s, b) end,
  [15] = math.min,
  [16] = math.max,
  [17] = function(b, s) if b <= 0 then return 0 end if s >= 1 then return 1 end return math.min(1, b / (1 - s)) end,
  [18] = function(b, s) if b >= 1 then return 1 end if s <= 0 then return 0 end return 1 - math.min(1, (1 - b) / s) end,
  [19] = hard_light,
  [20] = function(b, s)
    if s <= 0.5 then return b - (1 - 2 * s) * b * (1 - b) end
    local d = b <= 0.25 and ((16 * b - 12) * b + 4) * b or math.sqrt(b)
    return b + (2 * s - 1) * (d - b)
  end,
  [21] = function(b, s) return math.abs(b - s) end,
  [22] = function(b, s) return b + s - 2 * b * s end,
  [23] = function(b, s) return b * s end,
}

-- Combine premultiplied source s and backdrop d (four floats each) for a
-- COLRv1 composite mode. HSL modes fall back to source-over.
local function composite(mode, sr, sg, sb, sa, dr, dg, db, da)
  if mode == 0 then return 0, 0, 0, 0 end
  if mode == 1 then return sr, sg, sb, sa end
  if mode == 2 then return dr, dg, db, da end
  if mode == 4 then local k = 1 - da; return dr + sr * k, dg + sg * k, db + sb * k, da + sa * k end
  if mode == 5 then return sr * da, sg * da, sb * da, sa * da end
  if mode == 6 then return dr * sa, dg * sa, db * sa, da * sa end
  if mode == 7 then local k = 1 - da; return sr * k, sg * k, sb * k, sa * k end
  if mode == 8 then local k = 1 - sa; return dr * k, dg * k, db * k, da * k end
  if mode == 9 then local k = 1 - sa; return sr * da + dr * k, sg * da + dg * k, sb * da + db * k, da end
  if mode == 10 then local k = 1 - da; return dr * sa + sr * k, dg * sa + sg * k, db * sa + sb * k, sa end
  if mode == 11 then
    local ks, kd = 1 - da, 1 - sa
    return sr * ks + dr * kd, sg * ks + dg * kd, sb * ks + db * kd, sa * ks + da * kd
  end
  if mode == 12 then return math.min(1, sr + dr), math.min(1, sg + dg), math.min(1, sb + db), math.min(1, sa + da) end
  local f = blends[mode]
  if f and sa > 0 and da > 0 then
    local function channel(s, d)
      return s * (1 - da) + d * (1 - sa) + sa * da * f(d / da, s / sa)
    end
    return channel(sr, dr), channel(sg, dg), channel(sb, db), sa + da - sa * da
  end
  local k = 1 - sa
  return sr + dr * k, sg + dg * k, sb + db * k, sa + da * k
end
Colr.composite = composite

local Painter = {}
Painter.__index = Painter

function Painter:color(index, alpha)
  alpha = alpha * fixed * 4 -- F2Dot14
  local r, g, b, a = 1, 1, 1, 1 -- 0xFFFF is the text colour; Kiwi draws colour glyphs on their own.
  if index ~= 0xFFFF and self.palette ~= nil and index < self.palette_size then
    local color = self.palette[index]
    r, g, b, a = color.red / 255, color.green / 255, color.blue / 255, color.alpha / 255
  end
  a = math.max(0, math.min(1, a * alpha))
  return r * a, g * a, b * a, a
end

function Painter:stops(colorline)
  local iterator = ffi.new("FT_ColorStopIterator", colorline.color_stop_iterator)
  local stop = ffi.new("FT_ColorStop")
  local list = {}
  while #list < 256 and lib.FT_Get_Colorline_Stops(self.face, stop, iterator) ~= 0 do
    local r, g, b, a = self:color(tonumber(stop.color.palette_index), tonumber(stop.color.alpha))
    list[#list + 1] = { offset = tonumber(stop.stop_offset) * fixed, r, g, b, a }
  end
  table.sort(list, function(left, right) return left.offset < right.offset end)
  return list, tonumber(colorline.extend)
end

local function extend_t(t, mode, first, last)
  local span = last - first
  if span <= 0 then return t < first and first or last end
  local u = (t - first) / span
  if mode == 1 then u = u - math.floor(u)
  elseif mode == 2 then u = math.abs(((u % 2) + 2) % 2); if u > 1 then u = 2 - u end
  else u = math.max(0, math.min(1, u)) end
  return first + u * span
end

local function sample(stops, extend, t)
  local count = #stops
  if count == 0 then return 0, 0, 0, 0 end
  if count == 1 then local s = stops[1]; return s[1], s[2], s[3], s[4] end
  t = extend_t(t, extend, stops[1].offset, stops[count].offset)
  if t <= stops[1].offset then local s = stops[1]; return s[1], s[2], s[3], s[4] end
  for index = 2, count do
    local right = stops[index]
    if t <= right.offset then
      local left = stops[index - 1]
      local span = right.offset - left.offset
      local k = span > 0 and (t - left.offset) / span or 1
      return left[1] + (right[1] - left[1]) * k, left[2] + (right[2] - left[2]) * k,
        left[3] + (right[3] - left[3]) * k, left[4] + (right[4] - left[4]) * k
    end
  end
  local s = stops[count]
  return s[1], s[2], s[3], s[4]
end

-- Calls fill(font_x, font_y) for every canvas pixel centre, mapped back into
-- the paint's font-unit space, and source-overs the colour it returns.
function Painter:fill(canvas, matrix, fill)
  local inverse = invert(matrix)
  if inverse == nil then return end
  local pixels, width = canvas.pixels, canvas.width
  for row = 0, canvas.height - 1 do
    local y = self.top - row - 0.5
    for column = 0, width - 1 do
      local x = self.left + column + 0.5
      local fx = inverse[1] * x + inverse[3] * y + inverse[5]
      local fy = inverse[2] * x + inverse[4] * y + inverse[6]
      local r, g, b, a = fill(fx, fy)
      if r then blend(pixels, (row * width + column) * 4, r, g, b, a) end
    end
  end
end

function Painter:linear(canvas, matrix, paint)
  local stops, extend = self:stops(paint.colorline)
  local x0, y0 = tonumber(paint.p0.x) * fixed, tonumber(paint.p0.y) * fixed
  local x1, y1 = tonumber(paint.p1.x) * fixed, tonumber(paint.p1.y) * fixed
  local x2, y2 = tonumber(paint.p2.x) * fixed, tonumber(paint.p2.y) * fixed
  -- Project p1 onto the line through p0 perpendicular to p0->p2.
  local nx, ny = y2 - y0, -(x2 - x0)
  local length = nx * nx + ny * ny
  local dx, dy = x1 - x0, y1 - y0
  if length > 0 then
    local k = (dx * nx + dy * ny) / length
    dx, dy = nx * k, ny * k
  end
  local denominator = dx * dx + dy * dy
  if denominator <= 0 then return end
  self:fill(canvas, matrix, function(fx, fy)
    return sample(stops, extend, ((fx - x0) * dx + (fy - y0) * dy) / denominator)
  end)
end

function Painter:radial(canvas, matrix, paint)
  local stops, extend = self:stops(paint.colorline)
  local cx0, cy0, r0 = tonumber(paint.c0.x) * fixed, tonumber(paint.c0.y) * fixed, tonumber(paint.r0) * fixed
  local cx1, cy1, r1 = tonumber(paint.c1.x) * fixed, tonumber(paint.c1.y) * fixed, tonumber(paint.r1) * fixed
  local cdx, cdy, dr = cx1 - cx0, cy1 - cy0, r1 - r0
  local a = cdx * cdx + cdy * cdy - dr * dr
  self:fill(canvas, matrix, function(fx, fy)
    local px, py = fx - cx0, fy - cy0
    local b = px * cdx + py * cdy + r0 * dr
    local c = px * px + py * py - r0 * r0
    local t
    if math.abs(a) < 1e-9 then
      if math.abs(b) < 1e-9 then return nil end
      t = c / (2 * b)
    else
      local discriminant = b * b - a * c
      if discriminant < 0 then return nil end
      local root = math.sqrt(discriminant)
      t = (b + root) / a
      if r0 + t * dr < 0 then t = (b - root) / a end
    end
    if r0 + t * dr < 0 then return nil end
    return sample(stops, extend, t)
  end)
end

function Painter:sweep(canvas, matrix, paint)
  local stops, extend = self:stops(paint.colorline)
  local cx, cy = tonumber(paint.center.x) * fixed, tonumber(paint.center.y) * fixed
  local start = tonumber(paint.start_angle) * fixed * 180
  local finish = tonumber(paint.end_angle) * fixed * 180
  local span = finish - start
  self:fill(canvas, matrix, function(fx, fy)
    local angle = math.deg(math.atan2(fy - cy, fx - cx))
    if angle < 0 then angle = angle + 360 end
    if span == 0 then return sample(stops, extend, angle < start and -1 or 2) end
    return sample(stops, extend, (angle - start) / span)
  end)
end

-- Coverage of a glyph outline under matrix, as a byte per canvas pixel.
function Painter:mask(glyph_id, matrix)
  if lib.FT_Load_Glyph(self.face, glyph_id, LOAD_NO_SCALE + LOAD_NO_BITMAP) ~= 0 then return nil end
  local source = self.face.glyph.outline
  local count = tonumber(source.n_points)
  local width, height = self.width, self.height
  local buffer = ffi.new("unsigned char[?]", width * height)
  if count == 0 then return buffer end
  local points = ffi.new("FT_Vector[?]", count)
  for index = 0, count - 1 do
    local x, y = tonumber(source.points[index].x), tonumber(source.points[index].y)
    points[index].x = math.floor(((matrix[1] * x + matrix[3] * y + matrix[5]) - self.left) * 64 + 0.5)
    points[index].y = math.floor(((matrix[2] * x + matrix[4] * y + matrix[6]) - self.bottom) * 64 + 0.5)
  end
  local outline = ffi.new("FT_Outline", { source.n_contours, source.n_points, points, source.tags, source.contours, source.flags })
  local bitmap = ffi.new("FT_Bitmap", { height, width, width, buffer, 256, native.pixel_mode_gray, 0, nil })
  if lib.FT_Outline_Get_Bitmap(self.library, outline, bitmap) ~= 0 then return nil end
  return buffer
end

function Painter:paint(opaque, matrix, canvas, depth)
  self.nodes = self.nodes + 1
  if depth > max_depth or self.nodes > max_nodes then error("COLRv1 paint graph is too deep or too large") end
  local paint = ffi.new("FT_COLR_Paint")
  if lib.FT_Get_Paint(self.face, opaque, paint) == 0 then return end
  local format, u = tonumber(paint.format), paint.u
  if format == 1 then
    local iterator = ffi.new("FT_LayerIterator", u.colr_layers.layer_iterator)
    local layer = ffi.new("FT_OpaquePaint")
    while lib.FT_Get_Paint_Layers(self.face, iterator, layer) ~= 0 do
      self:paint(ffi.new("FT_OpaquePaint", layer), matrix, canvas, depth + 1)
    end
  elseif format == 2 then
    local r, g, b, a = self:color(tonumber(u.solid.color.palette_index), tonumber(u.solid.color.alpha))
    local pixels = canvas.pixels
    for offset = 0, canvas.width * canvas.height * 4 - 1, 4 do blend(pixels, offset, r, g, b, a) end
  elseif format == 4 then
    self:linear(canvas, matrix, u.linear_gradient)
  elseif format == 6 then
    self:radial(canvas, matrix, u.radial_gradient)
  elseif format == 8 then
    self:sweep(canvas, matrix, u.sweep_gradient)
  elseif format == 10 then
    local child = ffi.new("FT_OpaquePaint", u.glyph.paint)
    local mask = self:mask(tonumber(u.glyph.glyphID), matrix)
    if mask == nil then return end
    local layer = new_canvas(canvas.width, canvas.height)
    self:paint(child, matrix, layer, depth + 1)
    local source, target = layer.pixels, canvas.pixels
    for index = 0, canvas.width * canvas.height - 1 do
      local coverage = mask[index]
      if coverage > 0 then
        local k, offset = coverage / 255, index * 4
        blend(target, offset, source[offset] * k, source[offset + 1] * k, source[offset + 2] * k, source[offset + 3] * k)
      end
    end
  elseif format == 11 then
    local child = ffi.new("FT_OpaquePaint")
    if lib.FT_Get_Color_Glyph_Paint(self.face, u.colr_glyph.glyphID, NO_ROOT_TRANSFORM, child) ~= 0 then
      self:paint(child, matrix, canvas, depth + 1)
    end
  elseif format == 12 then
    local affine = u.transform.affine
    local transform = { tonumber(affine.xx) * fixed, tonumber(affine.yx) * fixed, tonumber(affine.xy) * fixed,
      tonumber(affine.yy) * fixed, tonumber(affine.dx) * fixed, tonumber(affine.dy) * fixed }
    self:paint(ffi.new("FT_OpaquePaint", u.transform.paint), multiply(matrix, transform), canvas, depth + 1)
  elseif format == 14 then
    local transform = { 1, 0, 0, 1, tonumber(u.translate.dx) * fixed, tonumber(u.translate.dy) * fixed }
    self:paint(ffi.new("FT_OpaquePaint", u.translate.paint), multiply(matrix, transform), canvas, depth + 1)
  elseif format == 16 then
    local s = u.scale
    local transform = { tonumber(s.scale_x) * fixed, 0, 0, tonumber(s.scale_y) * fixed, 0, 0 }
    self:paint(ffi.new("FT_OpaquePaint", s.paint),
      around(matrix, transform, tonumber(s.center_x) * fixed, tonumber(s.center_y) * fixed), canvas, depth + 1)
  elseif format == 24 then
    local r = u.rotate
    local angle = math.rad(tonumber(r.angle) * fixed * 180)
    local cos, sin = math.cos(angle), math.sin(angle)
    self:paint(ffi.new("FT_OpaquePaint", r.paint),
      around(matrix, { cos, sin, -sin, cos, 0, 0 }, tonumber(r.center_x) * fixed, tonumber(r.center_y) * fixed), canvas, depth + 1)
  elseif format == 28 then
    local s = u.skew
    local x_skew = math.rad(tonumber(s.x_skew_angle) * fixed * 180)
    local y_skew = math.rad(tonumber(s.y_skew_angle) * fixed * 180)
    local transform = { 1, math.tan(y_skew), -math.tan(x_skew), 1, 0, 0 }
    self:paint(ffi.new("FT_OpaquePaint", s.paint),
      around(matrix, transform, tonumber(s.center_x) * fixed, tonumber(s.center_y) * fixed), canvas, depth + 1)
  elseif format == 32 then
    local c = u.composite
    local mode = tonumber(c.composite_mode)
    local source_paint = ffi.new("FT_OpaquePaint", c.source_paint)
    local backdrop = new_canvas(canvas.width, canvas.height)
    self:paint(ffi.new("FT_OpaquePaint", c.backdrop_paint), matrix, backdrop, depth + 1)
    local source = new_canvas(canvas.width, canvas.height)
    self:paint(source_paint, matrix, source, depth + 1)
    local s, d, target = source.pixels, backdrop.pixels, canvas.pixels
    for offset = 0, canvas.width * canvas.height * 4 - 1, 4 do
      local r, g, b, a = composite(mode, s[offset], s[offset + 1], s[offset + 2], s[offset + 3],
        d[offset], d[offset + 1], d[offset + 2], d[offset + 3])
      blend(target, offset, r, g, b, a)
    end
  end
end

-- Returns true when the face has a COLRv1 paint graph for this glyph.
function Colr.has_paint(face, glyph_id)
  local opaque = ffi.new("FT_OpaquePaint")
  return lib.FT_Get_Color_Glyph_Paint(face, glyph_id, NO_ROOT_TRANSFORM, opaque) ~= 0
end

-- Draws a COLRv1 glyph at the face's current size. Returns nil when the glyph
-- has no COLRv1 paint, otherwise a bitmap table with a premultiplied BGRA
-- buffer (kept alive by `storage`) and its left and top bearings.
function Colr.render(library, face, glyph_id)
  local root = ffi.new("FT_OpaquePaint")
  if lib.FT_Get_Color_Glyph_Paint(face, glyph_id, NO_ROOT_TRANSFORM, root) == 0 then return nil end
  local metrics = face.size.metrics
  local sx = tonumber(metrics.x_scale) * fixed / 64
  local sy = tonumber(metrics.y_scale) * fixed / 64
  local x0, y0, x1, y1
  local clip = ffi.new("FT_ClipBox")
  if lib.FT_Get_Color_Glyph_ClipBox(face, glyph_id, clip) ~= 0 then
    x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for _, corner in ipairs({ clip.bottom_left, clip.top_left, clip.top_right, clip.bottom_right }) do
      local x, y = tonumber(corner.x) / 64, tonumber(corner.y) / 64
      x0, y0, x1, y1 = math.min(x0, x), math.min(y0, y), math.max(x1, x), math.max(y1, y)
    end
  else
    x0, x1 = 0, tonumber(metrics.max_advance) / 64
    y0, y1 = tonumber(metrics.descender) / 64, tonumber(metrics.ascender) / 64
  end
  local left, bottom = math.floor(x0), math.floor(y0)
  local width = math.min(max_size, math.max(1, math.ceil(x1) - left))
  local height = math.min(max_size, math.max(1, math.ceil(y1) - bottom))
  local palette = ffi.new("FT_Color*[1]")
  local palette_data = ffi.new("FT_Palette_Data")
  local palette_ok = lib.FT_Palette_Data_Get(face, palette_data) == 0 and palette_data.num_palettes > 0
    and lib.FT_Palette_Select(face, 0, palette) == 0
  local painter = setmetatable({
    face = face, library = library, nodes = 0,
    palette = palette_ok and palette[0] or nil, palette_size = palette_ok and tonumber(palette_data.num_palette_entries) or 0,
    left = left, bottom = bottom, top = bottom + height, width = width, height = height,
  }, Painter)
  local canvas = new_canvas(width, height)
  painter:paint(root, { sx, 0, 0, sy, 0, 0 }, canvas, 0)
  local storage = ffi.new("uint8_t[?]", width * height * 4)
  local pixels = canvas.pixels
  for offset = 0, width * height * 4 - 1, 4 do
    local a = math.max(0, math.min(1, pixels[offset + 3]))
    storage[offset] = math.floor(math.max(0, math.min(a, pixels[offset + 2])) * 255 + 0.5)
    storage[offset + 1] = math.floor(math.max(0, math.min(a, pixels[offset + 1])) * 255 + 0.5)
    storage[offset + 2] = math.floor(math.max(0, math.min(a, pixels[offset])) * 255 + 0.5)
    storage[offset + 3] = math.floor(a * 255 + 0.5)
  end
  return {
    width = width, height = height, pitch = width * 4, buffer = storage, storage = storage,
    pixel_mode = native.pixel_mode_bgra, left = left, top = bottom + height,
  }
end

return Colr
