// Old phosphor: what disappears fades out in green instead of vanishing. Uses kiwiPreviousFrame, which is Kiwi's own,
// so this one doesn't run in Ghostty. Needs custom-shader-animation = true.
const float HALF_LIFE = 0.12;              // seconds
const vec3 PHOSPHOR = vec3(0.35, 1.0, 0.55);

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / iResolution.xy;
  vec4 color = texture(iChannel0, uv);
  vec3 before = texture(kiwiPreviousFrame, uv).rgb - iBackgroundColor;
  float light = max(before.r, max(before.g, before.b));
  // at least one step of 1/255 a frame, so nothing stays burnt in
  light = light * exp2(-iTimeDelta / HALF_LIFE) - 1.5 / 255.0;
  light *= 1.0 - smoothstep(0.02, 0.2, distance(color.rgb, iBackgroundColor * color.a)); // only where nothing is drawn now
  fragColor = vec4(max(color.rgb, (iBackgroundColor + PHOSPHOR * max(light, 0.0) * 0.9) * color.a), color.a);
}
