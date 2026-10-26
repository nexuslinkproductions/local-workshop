// Author: Marcel Spatz (Nexus Link), written for QUESTS-R6
// License: MIT
// Description: Aligned square cells of digital static cut the card over, no jitter and no drift
// Tags: digital, noise, dissolve

// @param Cells across the 420 room px card (105 gives 4 px cells)
uniform int cellsX; // = 105

float ndHash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 transition(vec2 uv) {
  // 4 room px cells, aligned to the card's own grid and never offset: the
  // alignment is what keeps it clean at 1:1. A cell field that drifts or
  // scatters is exactly the wonky read Marcel rejected in r4.
  vec2 cell = floor(uv * vec2(float(cellsX), 38.5));
  float h = ndHash(cell);

  // The hash is the order, progress walks it. Floor 0.04 and ceiling 0.96 keep
  // p = 0 and p = 1 as a single sample of one card.
  float thr = 0.04 + 0.92 * h;
  float take = step(thr, progress);

  return mix(getFromColor(uv), getToColor(uv), take);
}
