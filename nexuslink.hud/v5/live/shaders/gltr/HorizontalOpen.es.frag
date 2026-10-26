// HorizontalOpen, GLSL ES 100 preview wrapper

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

vec4 transition (vec2 uv) {
  
  float regress = 1.0 - progress;

  float s = 2.0 - abs((uv.y - 0.5) / (regress - 1.0)) - 2.0 * regress;
  
  return mix(
    getFromColor(uv),
    getToColor(uv),
    smoothstep(0.0, 0.5, s)
  );
}

void main() {
    gl_FragColor = transition(qt_TexCoord0) * qt_Opacity;
}
