#version 440

// KNOT-M1-LIVE fragment stage: one round dot, straight source-over.
// Coverage is the prototype's own 1 px edge (knot-r4/src/page.tmpl.html):
// cov = 1 - smoothstep(r - 0.45, r + 0.55, |q|), alpha = luma * cov,
// colour = mix(falloff, core, coreMix). Brightness multiplies the colour, it is
// never added, so nothing clips to white and no pixel leaves hue 190..235.

layout(location = 0) in vec2 v_q;
layout(location = 1) in float v_radius;
layout(location = 2) in vec2 v_lc;
layout(location = 3) in float v_pid;

layout(location = 0) out vec4 fragColor;

// Same block as the vertex stage: Qt shares one uniform buffer between the
// two stages, so the member order and types must match exactly.
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float uN;
    float uOffset;
    float uWidth;
    float uRows;
    float t;
    float knotPx;
    float uW;
    float uH;
};

layout(binding = 1) uniform sampler2D src;

// the two ends of the dust colour ramp (knot-m1.meta.json core / falloff)
const vec3 CORE = vec3(207.0, 228.0, 255.0) / 255.0;
const vec3 FALL = vec3(143.0, 216.0, 232.0) / 255.0;

void main() {
    // bridges between neighbouring dots carry two different ids
    if (abs(v_pid - floor(v_pid + 0.5)) > 0.01) discard;

    float d = length(v_q);
    float cov = 1.0 - smoothstep(v_radius - 0.45, v_radius + 0.55, d);
    if (cov <= 0.001) discard;

    vec3 col = mix(FALL, CORE, clamp(v_lc.y, 0.0, 1.0));
    float a = clamp(v_lc.x, 0.0, 1.0) * cov * qt_Opacity;
    // premultiplied source-over, the blend the live knot uses
    fragColor = vec4(col * a, a);
    // keep the point-data sampler bound in the fragment stage as well, so the
    // binding is visible to both stages (never true at run time)
    if (v_pid < -1.0) fragColor.r = texture(src, vec2(0.5)).r;
}
