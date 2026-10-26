// ScanlineReveal, GLSL ES 100 preview wrapper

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

float srHash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 transition(vec2 uv) {
  // One line per 2 room px. Every line flips whole: hard edges, no blur, so
  // the card reads as a scan rather than a wipe.
  float line = floor(uv.y * float(lines));
  float row = 1.0 - (line + 0.5) / float(lines);   // 0 top, 1 bottom

  // The front runs bottom to top and overshoots both ends by a hair, so p = 0
  // leaves every line old and p = 1 leaves every line new with no rounding
  // hole at the first or last line.
  float front = -0.02 + 1.04 * progress;
  float take = step(row, front);

  vec4 c = mix(getFromColor(uv), getToColor(uv), take);

  // Envelope: 1 in the middle of the seam, 0 at both ends. Everything below is
  // multiplied by it, which is what keeps the endpoints a single untouched
  // sample of one card (the contract frames6.py asserts at p = 0 and p = 1).
  float env = 4.0 * progress * (1.0 - progress);

  // The leading line: one hair of ice at the front, gone on the endpoints.
  float frontY = 1.0 - front;
  float hair = 1.0 - smoothstep(0.0, 0.009, abs(uv.y - frontY));
  c.rgb = mix(c.rgb, vec3(0.86, 0.96, 1.0), hair * env * 0.9);

  // Fine comb while the seam runs: every second line down 10 per cent. No
  // round dots, no circles, no glow: the texture is the line pattern itself.
  float comb = mod(line, 2.0) < 1.0 ? 1.0 : 0.9;
  c.rgb *= mix(1.0, comb, env);

  return c;
}

void main() {
    gl_FragColor = transition(qt_TexCoord0) * qt_Opacity;
}
