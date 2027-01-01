// Slow northern lights behind the text, drawn only where the background shows. Needs custom-shader-animation = true.
const float STRENGTH = 0.30;
const float SPEED = 0.06;

float hash(vec2 p) { return fract(sin(dot(p, vec2(41.3, 289.1))) * 45758.5); }

float noise(vec2 p) {
  vec2 cell = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(cell), hash(cell + vec2(1, 0)), f.x), mix(hash(cell + vec2(0, 1)), hash(cell + vec2(1, 1)), f.x), f.y);
}

float layers(vec2 p) {
  float sum = 0.0, size = 0.5;
  for (int i = 0; i < 4; i++) { sum += noise(p) * size; p = p * 2.03 + 17.1; size *= 0.5; }
  return sum;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / iResolution.xy;
  vec4 color = texture(iChannel0, uv);
  // how much of this pixel is plain background
  float back = 1.0 - smoothstep(0.02, 0.22, distance(color.rgb, iBackgroundColor * color.a));

  float time = iTime * SPEED;
  vec2 p = vec2(uv.x * iResolution.x / iResolution.y * 1.4, uv.y);
  float bend = layers(vec2(p.x * 1.2 + time, time * 0.7));
  float curtain = layers(vec2(p.x * 3.0 + bend * 2.5 - time * 1.5, p.y * 0.6 + time));
  float band = exp(-pow((uv.y - 0.15 - bend * 0.55) * 2.6, 2.0));
  float light = band * smoothstep(0.25, 0.8, curtain);
  vec3 tint = mix(vec3(0.10, 0.85, 0.55), vec3(0.45, 0.30, 0.95), smoothstep(0.0, 0.7, uv.y + bend * 0.3));
  color.rgb += tint * light * STRENGTH * back * color.a;
  fragColor = color;
}
