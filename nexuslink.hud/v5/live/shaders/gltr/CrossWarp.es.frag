// CrossWarp, GLSL ES 100 preview wrapper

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

vec4 transition(vec2 p) {
  float x = progress;
  x=smoothstep(.0,1.0,(x*2.0+p.x-1.0));
  return mix(getFromColor((p-.5)*(1.-x)+.5), getToColor((p-.5)*x+.5), x);
}

void main() {
    gl_FragColor = transition(qt_TexCoord0) * qt_Opacity;
}
