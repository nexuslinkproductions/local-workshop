// DataColumnWipe, GLSL ES 100 preview wrapper

#ifdef GL_ES
precision highp float;
#endif
varying vec2 qt_TexCoord0;
uniform sampler2D srcOld;
uniform sampler2D srcNew;
uniform float progress;
uniform float qt_Opacity;

vec4 getFromColor(vec2 uv) { return texture2D(srcOld, uv); }
vec4 getToColor(vec2 uv) { return texture2D(srcNew, uv); }

// Same aspect as the Qt wrapper: the preview canvas is the same 420 x 154 at
// 2x, so a body that reads `ratio` lays out identically in both.
const float ratio = 2.7272727;

const int columns = 21;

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

void main() {
    gl_FragColor = transition(qt_TexCoord0) * qt_Opacity;
}
