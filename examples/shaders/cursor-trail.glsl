// The cursor stretches from where it was to where it is, in its own color. Needs custom-shader-animation = true.
const float DURATION = 0.22; // seconds
const float OPACITY = 0.55;

// distance from p to the segment a-b, and how far along it the nearest point is
vec2 segment(vec2 p, vec2 a, vec2 b) {
  vec2 along = b - a;
  float t = clamp(dot(p - a, along) / max(dot(along, along), 1e-4), 0.0, 1.0);
  return vec2(length(p - a - along * t), t);
}

// iCurrentCursor is x, y, width, height; y is the cursor's lower edge, and y grows downwards
vec2 middle(vec4 cursor) { return cursor.xy + vec2(cursor.z, -cursor.w) * 0.5; }

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = texture(iChannel0, fragCoord / iResolution.xy);
  float progress = (iTime - iTimeCursorChange) / DURATION;
  if (progress >= 1.0 || iCursorVisible == 0 || iPreviousCursor.z <= 0.0) { return; }

  vec2 head = middle(iCurrentCursor), tail = mix(middle(iPreviousCursor), head, 1.0 - pow(1.0 - progress, 3.0));
  if (distance(head, tail) < iCurrentCursor.w * 0.5) { return; }
  vec2 near = segment(fragCoord, tail, head);
  float width = mix(0.12, 0.5, near.y) * min(iCurrentCursor.w, max(iCurrentCursor.z, iCurrentCursor.w * 0.5));
  float body = 1.0 - smoothstep(width - 1.5, width + 1.5, near.x);
  float glow = exp(-max(near.x - width, 0.0) / 7.0) * 0.35;
  float alpha = max(body, glow) * near.y * OPACITY;

  vec2 from_cursor = abs(fragCoord - head) - iCurrentCursor.zw * 0.5;
  if (max(from_cursor.x, from_cursor.y) < 0.0) { return; } // leave the cursor and its letter alone
  fragColor.rgb = mix(fragColor.rgb, iCurrentCursorColor.rgb, alpha);
  fragColor.a = max(fragColor.a, alpha);
}
