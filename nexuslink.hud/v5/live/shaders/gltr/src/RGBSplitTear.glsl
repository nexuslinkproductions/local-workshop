// Author: Marcel Spatz (Nexus Link), written for QUESTS-R6
// License: MIT
// Description: Chromatic channel split with a horizontal tear, and the card cuts over in hard bands
// Tags: digital, glitch, chromatic

// @param Tear bands up the 154 room px card (24 gives 6 px bands)
uniform int bands; // = 24

float rtHash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 transition(vec2 uv) {
  // Envelope: 1 in the middle of the seam, 0 at both ends. The tear and the
  // channel offset are both multiplied by it, which is what keeps p = 0 and
  // p = 1 a single unmodified sample of one card.
  float env = 4.0 * progress * (1.0 - progress);

  // Each band tears sideways by its own quantised step, so the edge reads as a
  // digital fault line and not as a warp.
  float band = floor(uv.y * float(bands));
  float tear = (rtHash(vec2(band, 7.0)) - 0.5) * 0.05 * env;
  vec2 u = uv + vec2(tear, 0.0);

  // Channel split, x only.
  vec2 off = vec2(0.018 * env, 0.0);

  // Each band flips at its own threshold: a hard selection, never a crossfade,
  // so the quest name is never at half opacity.
  float thr = 0.12 + 0.76 * rtHash(vec2(band, 3.0));
  float take = step(thr, progress);

  vec4 oR = getFromColor(u + off);
  vec4 oG = getFromColor(u);
  vec4 oB = getFromColor(u - off);
  vec4 nR = getToColor(u + off);
  vec4 nG = getToColor(u);
  vec4 nB = getToColor(u - off);

  return vec4(mix(oR.r, nR.r, take), mix(oG.g, nG.g, take),
              mix(oB.b, nB.b, take), mix(oG.a, nG.a, take));
}
