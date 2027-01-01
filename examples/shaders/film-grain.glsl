// Fine moving grain with a slight vignette. Needs custom-shader-animation = true to move.
const float GRAIN = 0.055;
const float VIGNETTE = 0.22;

float hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / iResolution.xy;
  vec4 color = texture(iChannel0, uv);
  float frame = floor(iTime * 24.0); // grain changes 24 times a second, as on film
  float noise = hash(fragCoord + mod(frame, 64.0) * 19.7) + hash(fragCoord * 1.37 + mod(frame, 61.0) * 7.3) - 1.0;
  float light = dot(color.rgb, vec3(0.299, 0.587, 0.114));
  color.rgb += noise * GRAIN * (1.0 - 0.6 * light) * color.a;
  vec2 centred = (uv - 0.5) * vec2(1.0, 0.9);
  color.rgb *= 1.0 - VIGNETTE * smoothstep(0.35, 0.75, length(centred));
  fragColor = color;
}
