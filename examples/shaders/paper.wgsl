// Ink on warm paper: for light themes, with fibres in the sheet and slightly soft ink. Static.
fn paper_hash(p: vec2<f32>) -> f32 {
  return fract(sin(dot(p, vec2<f32>(127.1, 311.7))) * 43758.5453);
}

fn paper_noise(p: vec2<f32>) -> f32 {
  let cell = floor(p);
  let f = smoothstep(vec2<f32>(0.0), vec2<f32>(1.0), fract(p));
  let top = mix(paper_hash(cell), paper_hash(cell + vec2<f32>(1.0, 0.0)), f.x);
  let bottom = mix(paper_hash(cell + vec2<f32>(0.0, 1.0)), paper_hash(cell + vec2<f32>(1.0, 1.0)), f.x);
  return mix(top, bottom, f.y);
}

fn kiwi_effect(color: vec4<f32>, uv: vec2<f32>, time: f32, resolution: vec2<f32>) -> vec4<f32> {
  let pixel = uv * resolution;
  let soft = (kiwi_sample(uv + vec2<f32>(0.7, 0.4) / resolution).rgb + kiwi_sample(uv - vec2<f32>(0.4, 0.7) / resolution).rgb) * 0.5;
  let ink = mix(color.rgb, soft, 0.3);
  let fibre = paper_noise(pixel * vec2<f32>(0.05, 0.6)) * 0.5 + paper_noise(pixel * 0.9) * 0.35 + paper_noise(pixel * 0.02) * 0.4;
  let sheet = vec3<f32>(1.0, 0.94, 0.83) * (0.90 + 0.09 * fibre);
  return vec4<f32>(ink * sheet, color.a);
}
