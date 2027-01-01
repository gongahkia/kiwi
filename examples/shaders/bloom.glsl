// Bright text glows softly into the dark around it. Static.
const float STRENGTH = 0.45;
const float RADIUS = 12.0;    // in pixels
const float THRESHOLD = 0.35; // darker colors don't glow
const int SAMPLES = 20;

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / iResolution.xy;
  vec4 color = texture(iChannel0, uv);
  vec3 glow = vec3(0.0);
  float total = 0.0;
  for (int i = 0; i < SAMPLES; i++) { // a sunflower spiral covers the circle evenly
    float distance = sqrt((float(i) + 0.5) / float(SAMPLES));
    float angle = float(i) * 2.39996;
    vec3 light = texture(iChannel0, uv + vec2(cos(angle), sin(angle)) * distance * RADIUS / iResolution.xy).rgb;
    float weight = exp(-2.5 * distance * distance);
    glow += light * smoothstep(THRESHOLD, 1.0, max(light.r, max(light.g, light.b))) * weight;
    total += weight;
  }
  glow *= STRENGTH / total;
  fragColor = vec4(color.rgb + glow * (1.0 - color.rgb), color.a);
}
