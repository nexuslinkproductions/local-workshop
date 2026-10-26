// Author: Marcel Spatz (Nexus Link), written for QUESTS-R6
// License: MIT
// Description: The incoming card takes over first where the outgoing one is bright, so the title turns over before the field
// Tags: digital, luminance, key

// @param Cells across the 420 room px card (105 gives 4 px cells)
uniform int cellsX; // = 105

float lkHash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 transition(vec2 uv) {
  vec3 old = getFromColor(uv).rgb;
  float lum = dot(old, vec3(0.299, 0.587, 0.114));

  // Ordering grain on the same aligned 4 px grid the static uses. Without it a
  // flat field would flip in one step and the seam would read as a hard cut.
  vec2 cell = floor(uv * vec2(float(cellsX), 38.5));
  float grain = lkHash(cell);

  // Bright first: a bright pixel gets a LOW threshold, so it flips as soon as
  // progress passes it and the title, the pip and the state token turn over
  // before the empty field does. (The first build had `+ 0.60 * lum` here,
  // which inverted the order and flipped the dark field first; measured on the
  // strips, luminance 219 pixels flipped at 750 ms and luminance 17 at 300 ms.)
  // The 0.10 floor and the 0.96 ceiling keep p = 0 pure old and p = 1 pure new
  // whatever the pixel and the hash say.
  float thr = 0.10 + 0.60 * (1.0 - lum) + 0.26 * grain;
  float take = step(thr, progress);

  return mix(getFromColor(uv), getToColor(uv), take);
}
