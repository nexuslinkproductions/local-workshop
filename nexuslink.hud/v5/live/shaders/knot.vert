#version 440

// KNOT-M1-LIVE: the mark as sampled dust, ported from hud-candidates/knot-r4
// (M1 "mark-sampled dust", LEVELLED). One sprite quad per dot, expanded here;
// every dot position comes from the baked asset (shaders/knot-m1.png). No dot
// can drift off the artwork: the breath scales all of them about the mark
// centroid by at most 0.4 percent (about 2 canvas px at the rim) and no other
// term touches a position, so there is no morph, no noise, no spring.
//
// Motion is two terms and nothing else:
//   one 5.5 s breath: a 0.4 percent scale about the mark centroid
//   one 30 s luminance sweep keyed on each dot's polar angle
// No morph, no lobe clock, no peristaltic front, no curl, no event ring, no
// acid disc. The silhouette is the asset's silhouette at every t.
//
// Mesh: GridMesh{resolution: (2N, 1)} per slice (see KnotSwarm.qml), so grid
// column c belongs to dot pid = uOffset + floor(c/2) and side c%2. Cells between
// two columns of the same dot are the quad; cells between different dots are
// bridges, killed in the fragment stage by comparing a flat copy of the dot id
// with an interpolated one.
//
// Point texture, 4 texels per dot, RGB8, keep in sync with KnotSwarm.qml and
// tools/knot-m1/build_points_m1.py:
//   t0 = (x16 high, x16 low, y16 high)
//   t1 = (y16 low, radius / 2, alpha)
//   t2 = (luma, core mix, phase 16 high)
//   t3 = (phase 16 low, 0, 0)
// x, y are canvas px in a 1200 canvas with the mark 1000 px tall. phase is the
// dot's polar angle about the mark centroid as a 0..1 loop.

layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec4 qt_MultiTexCoord0;

layout(location = 0) out vec2 v_q;
layout(location = 1) out float v_radius;
layout(location = 2) out vec2 v_lc;
layout(location = 3) out float v_pid;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float uN;        // dots in this slice
    float uOffset;   // first dot of this slice
    float uWidth;    // asset width, texels
    float uRows;     // asset rows, texels
    float t;         // seconds, the deck clock
    float knotPx;    // mark height on screen, px
    float uW;        // item width, px
    float uH;        // item height, px
};

layout(binding = 1) uniform sampler2D src;

const float TAU = 6.283185307179586;
const float CANVAS = 1200.0;       // baked canvas, px
const float MARK_H = 1000.0;       // baked mark height, canvas px
const float TEXEL_STRIDE = 4.0;    // texels per dot
const float BREATH_S = 5.5;        // one breath, s
const float BREATH_AMP = 0.004;    // 0.4 percent, so 0.8 percent peak to peak
const float SWEEP_S = 30.0;        // one luminance sweep, s
const float SWEEP_AMP = 0.06;      // dot luma 0.94 to 1.06

vec4 texAt(float i) {
    float px = mod(i, uWidth);
    float row = floor(i / uWidth);
    return textureLod(src, vec2((px + 0.5) / uWidth, (row + 0.5) / uRows), 0.0);
}

float b255(float v) { return floor(v * 255.0 + 0.5); }

void main() {
    float c = floor(qt_MultiTexCoord0.x * (2.0 * uN) + 0.5);
    float pidLocal = floor(c * 0.5);
    float pid = uOffset + pidLocal;
    float side = mod(c, 2.0);
    vec2 corner = vec2(side * 2.0 - 1.0, qt_MultiTexCoord0.y * 2.0 - 1.0);

    v_q = vec2(0.0);
    v_radius = 1.0;
    v_lc = vec2(0.0);
    v_pid = pid;

    if (pidLocal < 0.0 || pidLocal >= uN) {
        v_pid = pid + 1.0;
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }

    float base = TEXEL_STRIDE * pid;
    vec4 t0 = texAt(base + 0.0);
    vec4 t1 = texAt(base + 1.0);
    vec4 t2 = texAt(base + 2.0);
    vec4 t3 = texAt(base + 3.0);

    vec2 p = vec2(b255(t0.r) * 256.0 + b255(t0.g),
                  b255(t0.b) * 256.0 + b255(t1.r)) / 65535.0 * CANVAS;
    float radius = t1.g * 2.0;
    float luma = t2.r;
    float core = t2.g;
    float phase = (b255(t2.b) * 256.0 + b255(t3.r)) / 65535.0;

    // one breath about the mark centroid, which is the canvas centre by build
    float b = 1.0 + BREATH_AMP * sin(TAU * t / BREATH_S);
    vec2 c0 = vec2(CANVAS * 0.5);
    vec2 pb = c0 + (p - c0) * b;

    // one luminance sweep, keyed on the dot's polar angle
    float m = 1.0 + SWEEP_AMP * cos(TAU * (phase - t / SWEEP_S));

    // quad half size: the dot plus one canvas px of slop for the soft edge
    float r = radius + 0.75;
    v_q = corner * r;
    v_radius = radius;
    v_lc = vec2(luma * m, core);

    float sc = knotPx / MARK_H;
    vec2 spos = vec2(uW, uH) * 0.5 + (pb - c0 + v_q) * sc;
    gl_Position = qt_Matrix * vec4(spos, 0.0, 1.0);
}
