// HologramFlicker, GLSL ES 100 preview wrapper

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

const int lines = 77;

float hfHash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 transition(vec2 uv) {
  // Envelope: 0 at both ends, 1 mid seam. The ghost, the jitter, the comb and
  // the flicker all scale with it, so the endpoints stay exact samples.
  float env = 4.0 * progress * (1.0 - progress);

  // Reveal: one line at a time from the bottom up, each nudged sideways by its
  // own step inside the envelope. The nudge is 0.004 of the card width, not
  // 0.03: at 0.03 the per line shear reached +-6.3 px (12.6 px peak to peak) at
  // the mid seam, which staggers the title rows while they are still the old
  // card. Measured on the rendered strip at 0.03: sd 7.70 px, dx -12 to +11 on
  // 4 row bands of the old card; at 0.004 the same measurement is reported in
  // QUESTS-NOTES.md and stays inside 4 px.
  float line = floor(uv.y * float(lines));
  float jit = (hfHash(vec2(line, 5.0)) - 0.5) * 0.004 * env;
  vec2 u = uv + vec2(jit, 0.0);
  float row = 1.0 - (line + 0.5) / float(lines);
  float front = -0.02 + 1.04 * progress;
  float take = step(row, front);

  // Chromatic ghost: red leads, blue trails. Hard selection per line, so the
  // title still cuts over instead of fading.
  vec2 off = vec2(0.0025 * env, 0.0);
  vec4 cR = mix(getFromColor(u + off), getToColor(u + off), take);
  vec4 cG = mix(getFromColor(u), getToColor(u), take);
  vec4 cB = mix(getFromColor(u - off), getToColor(u - off), take);
  vec4 c = vec4(cR.r, cG.g, cB.b, cG.a);

  // Coherence: four hard steps of flicker, and a three line scan comb that ADDS
  // light on its lit lines. The card is already a dark field, so a comb that
  // multiplied the picture down (the first render did, 0.84 and 0.86 flicker)
  // crushed the type to black at mid seam. Additive is the hologram read and it
  // keeps the card legible throughout. Both are zero at the endpoints.
  float flick = 0.95 + 0.05 * step(0.5, fract(progress * 4.0));
  float lit = mod(line, 3.0) < 1.0 ? 1.0 : 0.0;
  c.rgb *= mix(1.0, flick, env);
  c.rgb += vec3(0.42, 0.62, 0.78) * lit * env * 0.12;

  return c;
}

void main() {
    gl_FragColor = transition(qt_TexCoord0) * qt_Opacity;
}
