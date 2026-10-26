#version 440

// quests-pixels.frag - the r4 quest seam. SQUARE PIXELS only: hard edged 8 px
// cells, no round dots, no soft mask, no blur. Every cell is old or new, never
// a blend of both.
//
// The r3 option B sideswipe kept under the cells: old content exits left at
// edge speed (slide.x, negative), new content enters right at the 12 percent
// parallax lag (slide.y, positive). The pixel edge is a seeded shuffled sweep
// left to right: a cell flips when the eased progress p passes
// (col + hash(col, row, seed)) / cols, the same function the QML side exposes
// as cellThreshold/cellIsNew so the test sees what the shader draws.
//
// A cell resolves its sample in three tries: the layer the flip picked, then
// the other layer, then transparency. Old covers uv.x <= 1 - 480 * p / W and
// new covers uv.x >= 530 * (1 - p) / W; the two never overlap, so the band
// between them is covered by neither and the deck wall shows through — that
// is the honest read, not a hole. Repair 2's clamp made every cell resolve
// but smeared the border texel column over the whole uncovered half (at
// eased 0.5, 57 percent of the card read one texel column); repair 1's kill
// made the same band a hole. The band is honest, the smear was not. The QML
// side exposes the same decision as cellSource/cellSampleCell/cellCovered.
//
// Only run while 0 < p < 1 (QuestsWidget hides the effect at rest, so the idle
// cost of this file is zero). Baked by tools/qsb.sh into quests-pixels.frag.qsb.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float p;        // eased progress 0..1 (QML bezierY of transitionLinear)
    float seed;     // one per run; the shuffle is reproducible per value
    float cellPx;   // 8 at the 420 x 154 rest size
    float cols;     // 52
    float rows;     // 19
    vec2 size;      // item size in px
    vec2 slide;     // old dx px (negative, exits left), new dx px (positive)
};

layout(binding = 1) uniform sampler2D srcOld;
layout(binding = 2) uniform sampler2D srcNew;

bool in01(vec2 t) {
    return t.x >= 0.0 && t.x <= 1.0 && t.y >= 0.0 && t.y <= 1.0;
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 px = uv * size;
    // last cell column/row eat the sub-cell rest (420/8, 154/8 are not whole)
    vec2 cell = min(floor(px / cellPx), vec2(cols - 1.0, rows - 1.0));
    float h = fract((cell.x * 7.0 + cell.y * 13.0 + seed * 31.0) * 0.618034);
    float th = (cell.x + h) / cols;
    bool isNew = p >= th;

    vec2 tNew = vec2(uv.x - slide.y / size.x, uv.y);
    vec2 tOld = vec2(uv.x - slide.x / size.x, uv.y);
    vec4 col = vec4(0.0);
    if (isNew) {
        if (in01(tNew))
            col = texture(srcNew, tNew);
        else if (in01(tOld))
            col = texture(srcOld, tOld);
    } else {
        if (in01(tOld))
            col = texture(srcOld, tOld);
        else if (in01(tNew))
            col = texture(srcNew, tNew);
    }
    fragColor = col * qt_Opacity;
}
