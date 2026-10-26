// Author: Marcel Spatz (Nexus Link), written for QUESTS-R6
// License: MIT
// Description: Columns on their own clocks fill the card in from alternating edges, hard vertical edges
// Tags: digital, columns, data

// @param Columns across the 420 room px card (21 gives 20 px columns)
uniform int columns; // = 21

float dcHash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 transition(vec2 uv) {
  // Hard column edges only: no diagonal passes anywhere on the card, so the
  // seam reads as data arriving in lanes, not as a wipe.
  float col = floor(uv.x * float(columns));
  float h1 = dcHash(vec2(col, 11.0));
  float h2 = dcHash(vec2(col, 29.0));

  // Each column starts at its own time and finishes at its own time, and both
  // are inside the seam: the first column opens at 0.30 and the slowest closes
  // exactly at p = 1, so the card fills across the whole 900 ms instead of
  // being done by the halfway point (the first version ran at a fixed rate and
  // the mid frame was already the new card).
  float delay = 0.30 * h1;
  float finish = 0.60 + 0.40 * h2;
  float local = (progress - delay) / max(finish - delay, 0.25);

  // Alternating fill direction: even columns fill from the bottom, odd ones
  // from the top, so the card closes from both sides instead of sweeping.
  float along = mod(col, 2.0) < 1.0 ? 1.0 - uv.y : uv.y;
  float take = step(along, local);

  return mix(getFromColor(uv), getToColor(uv), take);
}
