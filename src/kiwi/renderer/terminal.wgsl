struct GpuCell {
  position: vec2<f32>,
  uv_min: vec2<f32>,
  uv_max: vec2<f32>,
  fg: u32,
  bg: u32,
  flags: u32,
  glyph: u32,
}

struct GpuTextGlyph {
  position: vec2<f32>,
  size: vec2<f32>,
  uv_min: vec2<f32>,
  uv_max: vec2<f32>,
  fg: u32,
  flags: u32,
  glyph: u32,
  cluster: u32,
}

struct FrameData {
  columns: f32,
  rows: f32,
  cursor_column: f32,
  cursor_row: f32,
  time: f32,
  show_dirty: f32,
  show_boundaries: f32,
  cursor_visible: f32,
  cursor_shape: f32,
  cursor_blink: f32,
  cursor_red: f32,
  cursor_green: f32,
  cursor_blue: f32,
  cursor_alpha: f32,
  selection_start_column: f32,
  selection_start_row: f32,
  selection_finish_column: f32,
  selection_finish_row: f32,
  selection_red: f32,
  selection_green: f32,
  selection_blue: f32,
  selection_alpha: f32,
  search_start_column: f32,
  search_start_row: f32,
  search_finish_column: f32,
  search_finish_row: f32,
  search_red: f32,
  search_green: f32,
  search_blue: f32,
  search_alpha: f32,
  hyperlink_red: f32,
  hyperlink_green: f32,
  hyperlink_blue: f32,
  hyperlink_alpha: f32,
  command_region_count: f32,
  command_region_red: f32,
  command_region_green: f32,
  command_region_blue: f32,
  command_region_alpha: f32,
  command_region_padding0: f32,
  command_region_padding1: vec2<f32>,
  command_region_boundaries: array<vec4<f32>, 32>,
  scrollbar_visible: f32,
  scrollbar_left: f32,
  scrollbar_right: f32,
  scrollbar_top: f32,
  scrollbar_bottom: f32,
  scrollbar_red: f32,
  scrollbar_green: f32,
  scrollbar_blue: f32,
  scrollbar_alpha: f32,
  scroll_viewport_rows: f32,
  scroll_row_shift: f32,
  selection_shine: f32,
}

struct RasterOut {
  @builtin(position) position: vec4<f32>,
  @location(0) uv: vec2<f32>,
  @location(1) local_position: vec2<f32>,
  @location(2) fg: vec4<f32>,
  @location(3) bg: vec4<f32>,
  @interpolate(flat) @location(4) flags: u32,
  @interpolate(flat) @location(5) glyph: u32,
  @interpolate(flat) @location(6) cell_position: vec2<f32>,
}

@group(0) @binding(0) var<storage, read> cells: array<GpuCell>;
@group(0) @binding(1) var<storage, read> glyphs: array<GpuTextGlyph>;
@group(0) @binding(2) var glyph_atlas: texture_2d<f32>;
@group(0) @binding(3) var glyph_sampler: sampler;
@group(0) @binding(4) var<uniform> frame: FrameData;

fn srgb_channel_to_linear(channel: f32) -> f32 {
  if (channel <= 0.04045) { return channel / 12.92; }
  return pow((channel + 0.055) / 1.055, 2.4);
}

fn srgb_to_surface(color: vec4<f32>) -> vec4<f32> {
  if (frame.command_region_padding0 < 0.5) { return color; }
  return vec4<f32>(
    srgb_channel_to_linear(color.r),
    srgb_channel_to_linear(color.g),
    srgb_channel_to_linear(color.b),
    color.a
  );
}

fn unpack_rgba(value: u32) -> vec4<f32> {
  let r = f32((value >> 16u) & 255u) / 255.0;
  let g = f32((value >> 8u) & 255u) / 255.0;
  let b = f32(value & 255u) / 255.0;
  let a = f32((value >> 24u) & 255u) / 255.0;
  return srgb_to_surface(vec4<f32>(r, g, b, a));
}

fn quad_corner(vertex_index: u32) -> vec2<f32> {
  let corners = array<vec2<f32>, 6>(
    vec2<f32>(0.0, 0.0), vec2<f32>(1.0, 0.0), vec2<f32>(0.0, 1.0),
    vec2<f32>(0.0, 1.0), vec2<f32>(1.0, 0.0), vec2<f32>(1.0, 1.0),
  );
  return corners[vertex_index];
}

fn raster_out(position: vec2<f32>, size: vec2<f32>, uv_min: vec2<f32>, uv_max: vec2<f32>, fg: u32, bg: u32, flags: u32, glyph: u32, vertex_index: u32) -> RasterOut {
  let local_position = quad_corner(vertex_index);
  let viewport_rows = select(frame.scroll_viewport_rows, frame.rows, frame.scroll_viewport_rows == 0.0);
  let upper_left = vec2<f32>(position.x / frame.columns, (position.y - frame.scroll_row_shift) / viewport_rows);
  let lower_right = vec2<f32>((position.x + size.x) / frame.columns, (position.y + size.y - frame.scroll_row_shift) / viewport_rows);
  let normalized_position = upper_left + local_position * (lower_right - upper_left);
  var result: RasterOut;
  result.position = vec4<f32>(normalized_position.x * 2.0 - 1.0, 1.0 - normalized_position.y * 2.0, 0.0, 1.0);
  result.uv = uv_min + local_position * (uv_max - uv_min);
  result.local_position = local_position;
  result.fg = unpack_rgba(fg);
  result.bg = unpack_rgba(bg);
  result.flags = flags;
  result.glyph = glyph;
  result.cell_position = position;
  return result;
}

@vertex
fn background_vs(@builtin(vertex_index) vertex_index: u32, @builtin(instance_index) instance_index: u32) -> RasterOut {
  let cell = cells[instance_index];
  return raster_out(cell.position, vec2<f32>(1.0, 1.0), cell.uv_min, cell.uv_max, cell.fg, cell.bg, cell.flags, cell.glyph, vertex_index);
}

@fragment
fn background_fs(input: RasterOut) -> @location(0) vec4<f32> {
  var color = input.bg;
  if ((input.flags & 2u) != 0u) {
    color = vec4<f32>(mix(color.rgb, srgb_to_surface(vec4<f32>(0.45, 0.72, 0.86, 1.0)).rgb, 0.24), color.a);
  }
  if (frame.show_dirty > 0.5 && (input.flags & 4u) != 0u) {
    color = vec4<f32>(mix(color.rgb, srgb_to_surface(vec4<f32>(1.0, 0.75, 0.20, 1.0)).rgb, 0.42), color.a);
  }
  if (frame.show_boundaries > 0.5 && (input.local_position.x < 0.025 || input.local_position.y < 0.035)) {
    color = vec4<f32>(srgb_to_surface(vec4<f32>(0.18, 0.52, 0.61, 1.0)).rgb, color.a);
  }
  let opacity = frame.command_region_padding1.x;
  return vec4<f32>(color.rgb * opacity, color.a * opacity);
}

@vertex
fn glyph_vs(@builtin(vertex_index) vertex_index: u32, @builtin(instance_index) instance_index: u32) -> RasterOut {
  let glyph = glyphs[instance_index];
  return raster_out(glyph.position, glyph.size, glyph.uv_min, glyph.uv_max, glyph.fg, 0u, glyph.flags, glyph.glyph, vertex_index);
}

@fragment
fn glyph_fs(input: RasterOut) -> @location(0) vec4<f32> {
  if ((input.flags & 0x04000000u) != 0u) {
    let point = (input.local_position - vec2<f32>(0.15, 0.15)) / vec2<f32>(0.70, 0.70);
    var ink = false;
    if (all(point >= vec2<f32>(0.0)) && all(point < vec2<f32>(1.0))) {
      let index = u32(floor(point.y * 7.0)) * 5u + u32(floor(point.x * 5.0));
      let mask = select(input.glyph, input.flags & 32767u, index >= 20u);
      ink = ((mask >> (index % 20u)) & 1u) != 0u;
    }
    var background = vec4<f32>(235.0/255.0, 203.0/255.0, 139.0/255.0, 1.0);
    if ((input.flags & 0x08000000u) != 0u) { background = vec4<f32>(136.0/255.0, 192.0/255.0, 208.0/255.0, 1.0); }
    if ((input.flags & 0x10000000u) != 0u) { background = vec4<f32>(153.0/255.0, 145.0/255.0, 129.0/255.0, 1.0); }
    return select(srgb_to_surface(background), input.fg, ink);
  }
  if (input.glyph == 0u || (input.flags & 128u) != 0u) { discard; }
  let texel = textureSample(glyph_atlas, glyph_sampler, input.uv);
  var coverage = texel.r;
  var color = input.fg;
  if ((input.flags & 0x20000000u) != 0u) {
    coverage = texel.a;
    // FreeType supplies premultiplied sRGB. Unpremultiply before decoding
    // sRGB; the glyph pipeline applies straight-alpha blending once.
    color = srgb_to_surface(vec4<f32>(texel.rgb / max(texel.a, 1.0 / 255.0), 1.0));
  }
  if ((input.flags & 2048u) != 0u) {
    if (frame.hyperlink_alpha <= 0.0) { discard; }
    color = srgb_to_surface(vec4<f32>(frame.hyperlink_red, frame.hyperlink_green, frame.hyperlink_blue, frame.hyperlink_alpha));
  }
  if ((input.flags & 8u) != 0u) { color = vec4<f32>(color.rgb * 0.65, color.a); }
  if (coverage <= 0.0) { discard; }
  return vec4<f32>(color.rgb, color.a * coverage);
}

fn selection_contains(column: f32, row: f32, flags: u32) -> bool {
  if (frame.command_region_padding1.y > 0.5) {
    let anchor = column - select(0.0, 1.0, (flags & 0x02000000u) != 0u);
    let width = select(1.0, 2.0, (flags & 0x03000000u) != 0u);
    return row >= frame.selection_start_row && row <= frame.selection_finish_row
      && anchor < frame.selection_finish_column && anchor + width > frame.selection_start_column;
  }
  let after_start = row > frame.selection_start_row
    || (row == frame.selection_start_row && column >= frame.selection_start_column);
  let before_finish = row < frame.selection_finish_row
    || (row == frame.selection_finish_row && column < frame.selection_finish_column);
  return after_start && before_finish;
}

fn search_contains(column: f32, row: f32) -> bool {
  let after_start = row > frame.search_start_row
    || (row == frame.search_start_row && column >= frame.search_start_column);
  let before_finish = row < frame.search_finish_row
    || (row == frame.search_finish_row && column < frame.search_finish_column);
  return after_start && before_finish;
}

fn command_region_separator_row(row: f32) -> bool {
  for (var index = 0u; index < 32u; index = index + 1u) {
    if (f32(index) >= frame.command_region_count) { break; }
    let boundary = frame.command_region_boundaries[index];
    if (boundary.y == row && (boundary.z == 2.0 || boundary.z == 3.0)) { return true; }
  }
  return false;
}

@vertex
fn selection_vs(@builtin(vertex_index) vertex_index: u32, @builtin(instance_index) instance_index: u32) -> RasterOut {
  let row = floor(f32(instance_index) / frame.columns);
  let column = f32(instance_index) - row * frame.columns;
  return raster_out(vec2<f32>(column, row), vec2<f32>(1.0, 1.0), vec2<f32>(0.0), vec2<f32>(0.0), 0u, 0u, cells[instance_index].flags, 0u, vertex_index);
}

@fragment
fn selection_fs(input: RasterOut) -> @location(0) vec4<f32> {
  if (!selection_contains(input.cell_position.x, input.cell_position.y, input.flags)) { discard; }
  var color = vec4<f32>(frame.selection_red, frame.selection_green, frame.selection_blue, frame.selection_alpha);
  if (frame.selection_shine > 0.0) {
    // A slanted band of light crosses the visible selection once. Rows are about two columns tall.
    let one_row = frame.selection_start_row == frame.selection_finish_row;
    let bounded = one_row || frame.command_region_padding1.y > 0.5;
    let left = select(0.0, frame.selection_start_column, bounded);
    let right = select(frame.columns, frame.selection_finish_column, bounded);
    let top = max(frame.selection_start_row, 0.0);
    let bottom = min(frame.selection_finish_row + 1.0, frame.rows);
    let slant = 0.6;
    let span = right - left + (bottom - top) * slant;
    let band = max(span * 0.22, 1.5);
    let place = input.cell_position + input.local_position;
    let along = place.x - left + (bottom - place.y) * slant;
    let centre = mix(-band, span + band, frame.selection_shine);
    let glow = 1.0 - smoothstep(0.0, band, abs(along - centre));
    // White would not show on a light selection; use the cursor's color there.
    let light = dot(color.rgb, vec3<f32>(0.299, 0.587, 0.114)) > 0.7;
    let shine = select(vec3<f32>(1.0), vec3<f32>(frame.cursor_red, frame.cursor_green, frame.cursor_blue), light);
    color = vec4<f32>(mix(color.rgb, shine, glow * 0.6), min(1.0, color.a + glow * 0.1));
  }
  return srgb_to_surface(color);
}

@vertex
fn search_vs(@builtin(vertex_index) vertex_index: u32, @builtin(instance_index) instance_index: u32) -> RasterOut {
  let row = floor(f32(instance_index) / frame.columns);
  let column = f32(instance_index) - row * frame.columns;
  return raster_out(vec2<f32>(column, row), vec2<f32>(1.0, 1.0), vec2<f32>(0.0), vec2<f32>(0.0), 0u, 0u, 0u, 0u, vertex_index);
}

@fragment
fn search_fs(input: RasterOut) -> @location(0) vec4<f32> {
  if (!search_contains(input.cell_position.x, input.cell_position.y)) { discard; }
  return srgb_to_surface(vec4<f32>(frame.search_red, frame.search_green, frame.search_blue, frame.search_alpha));
}

@vertex
fn command_regions_vs(@builtin(vertex_index) vertex_index: u32, @builtin(instance_index) instance_index: u32) -> RasterOut {
  let row = floor(f32(instance_index) / frame.columns);
  let column = f32(instance_index) - row * frame.columns;
  return raster_out(vec2<f32>(column, row), vec2<f32>(1.0, 1.0), vec2<f32>(0.0), vec2<f32>(0.0), 0u, 0u, 0u, 0u, vertex_index);
}

@fragment
fn command_regions_fs(input: RasterOut) -> @location(0) vec4<f32> {
  if (frame.command_region_alpha <= 0.0 || input.local_position.y > 0.04 || !command_region_separator_row(input.cell_position.y)) { discard; }
  return srgb_to_surface(vec4<f32>(frame.command_region_red, frame.command_region_green, frame.command_region_blue, frame.command_region_alpha));
}

@vertex
fn cursor_vs(@builtin(vertex_index) vertex_index: u32) -> RasterOut {
  let local_position = quad_corner(vertex_index);
  let upper_left = vec2<f32>(frame.cursor_column / frame.columns, frame.cursor_row / frame.rows);
  let lower_right = vec2<f32>((frame.cursor_column + 1.0) / frame.columns, (frame.cursor_row + 1.0) / frame.rows);
  let normalized_position = upper_left + local_position * (lower_right - upper_left);
  var result: RasterOut;
  result.position = vec4<f32>(normalized_position.x * 2.0 - 1.0, 1.0 - normalized_position.y * 2.0, 0.0, 1.0);
  result.local_position = local_position;
  result.uv = vec2<f32>(0.0);
  result.fg = srgb_to_surface(vec4<f32>(frame.cursor_red, frame.cursor_green, frame.cursor_blue, frame.cursor_alpha));
  result.bg = result.fg;
  result.flags = 0u;
  result.glyph = 0u;
  result.cell_position = vec2<f32>(frame.cursor_column, frame.cursor_row);
  return result;
}

@fragment
fn cursor_fs(input: RasterOut) -> @location(0) vec4<f32> {
  let pixel = fwidth(input.local_position);
  if (frame.cursor_visible < 0.5 || (frame.cursor_blink > 0.5 && abs(sin(frame.time * 3.0)) < 0.15)) { discard; }
  if (frame.cursor_shape > 0.5 && frame.cursor_shape < 1.5 && input.local_position.y < 0.82) { discard; }
  if (frame.cursor_shape > 1.5 && frame.cursor_shape < 2.5 && input.local_position.x > 0.18) { discard; }
  if (frame.cursor_shape > 2.5) { // an outline, one point wide
    let edge = min(input.local_position, vec2<f32>(1.0) - input.local_position) / pixel;
    if (min(edge.x, edge.y) > max(1.0, round(1.0 / pixel.y / 20.0))) { discard; }
  }
  return input.fg;
}

@vertex
fn scrollbar_vs(@builtin(vertex_index) vertex_index: u32) -> RasterOut {
  let viewport_rows = select(frame.scroll_viewport_rows, frame.rows, frame.scroll_viewport_rows == 0.0);
  return raster_out(
    vec2<f32>(frame.scrollbar_left, frame.scrollbar_top * viewport_rows + frame.scroll_row_shift),
    vec2<f32>(frame.scrollbar_right - frame.scrollbar_left, (frame.scrollbar_bottom - frame.scrollbar_top) * viewport_rows),
    vec2<f32>(0.0), vec2<f32>(0.0), 0u, 0u, 0u, 0u, vertex_index
  );
}

@fragment
fn scrollbar_fs(input: RasterOut) -> @location(0) vec4<f32> {
  if (frame.scrollbar_visible < 0.5) { discard; }
  return srgb_to_surface(vec4<f32>(frame.scrollbar_red, frame.scrollbar_green, frame.scrollbar_blue, frame.scrollbar_alpha));
}
