// A curved glass monitor: scanlines, a faint phosphor mask, soft edges. Static.
const float CURVE = 0.035;      // 0 is flat
const float SCANLINES = 0.16;   // how dark the gaps get
const float MASK = 0.07;        // strength of the red, green and blue stripes
const float SCALE = 3.0;        // pixels per scanline

vec2 bend(vec2 uv) {
  vec2 centred = uv * 2.0 - 1.0;
  centred *= 1.0 + CURVE * centred.yx * centred.yx;
  return centred * 0.5 + 0.5;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = bend(fragCoord / iResolution.xy);
  vec2 pixel = 1.0 / iResolution.xy;
  vec4 color = texture(iChannel0, uv);
  vec3 halo = texture(iChannel0, uv + vec2(1.5, 0.0) * pixel).rgb + texture(iChannel0, uv - vec2(1.5, 0.0) * pixel).rgb;
  color.rgb = mix(color.rgb, halo * 0.5, 0.25) * 1.12;

  color.rgb *= 1.0 - SCANLINES * (0.5 + 0.5 * cos(6.28318 * uv.y * iResolution.y / SCALE));
  float stripe = mod(floor(fragCoord.x), 3.0);
  color.rgb *= 1.0 - MASK + MASK * 2.0 * vec3(stripe == 0.0, stripe == 1.0, stripe == 2.0);

  // round the corners and darken towards them
  vec2 edge = min(uv, 1.0 - uv) * iResolution.xy;
  float corner = 18.0;
  vec2 inside = max(corner - edge, 0.0);
  float glass = 1.0 - smoothstep(corner - 1.5, corner, length(inside));
  color.rgb *= pow(clamp(16.0 * uv.x * uv.y * (1.0 - uv.x) * (1.0 - uv.y), 0.0, 1.0), 0.06);
  fragColor = color * glass;
}
