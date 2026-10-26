// NoiseDissolve, GLSL ES 100 preview wrapper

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

const int cellsX = 105;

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

void main() {
    gl_FragColor = transition(qt_TexCoord0) * qt_Opacity;
}
