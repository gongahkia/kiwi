// Colors separate slightly towards the edges, as through a cheap lens. Text in the middle stays sharp. Static.
const float SHIFT = 2.2; // pixels at the corners

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / iResolution.xy;
  vec2 centred = uv - 0.5;
  vec2 offset = centred * dot(centred, centred) * 4.0 * SHIFT / iResolution.xy;
  vec4 color = texture(iChannel0, uv);
  fragColor = vec4(texture(iChannel0, uv + offset).r, color.g, texture(iChannel0, uv - offset).b, color.a);
}
