// Darkens the corners a little, so the middle of the window stands out. Static.
fn kiwi_effect(color: vec4<f32>, uv: vec2<f32>, time: f32, resolution: vec2<f32>) -> vec4<f32> {
  let centred = (uv - vec2<f32>(0.5)) * vec2<f32>(1.0, min(1.0, resolution.y / resolution.x * 1.4));
  let shade = smoothstep(0.34, 0.75, length(centred));
  return vec4<f32>(color.rgb * (1.0 - 0.45 * shade), color.a);
}
