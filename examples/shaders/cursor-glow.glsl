// A soft pool of light around the cursor that swells when it moves and rests while the window is in the background.
// Works without animation; custom-shader-animation = true makes it swell and breathe.
const float RADIUS = 5.0;    // in cursor heights
const float STRENGTH = 0.16;

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = texture(iChannel0, fragCoord / iResolution.xy);
  if (iFocus == 0 || iCursorVisible == 0) { return; }
  vec2 middle = iCurrentCursor.xy + vec2(iCurrentCursor.z, -iCurrentCursor.w) * 0.5;
  float away = distance(fragCoord, middle) / (iCurrentCursor.w * RADIUS);
  float pulse = 1.0 + 0.8 * exp(-(iTime - iTimeCursorChange) * 5.0) + 0.12 * sin(iTime * 1.6);
  float light = STRENGTH * pulse * exp(-away * away * 4.0);
  fragColor.rgb += iCurrentCursorColor.rgb * light * (1.0 - fragColor.rgb) * fragColor.a;
}
