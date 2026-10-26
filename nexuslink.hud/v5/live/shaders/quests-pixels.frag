#version 440

// quests-pixels.frag - the r4 quest seam. SQUARE PIXELS only: hard edged
// cells, no round dots, no soft mask, no blur. Every cell is old or new,
// never a blend of both.
//
// The dissolve geometry: the two layers overlap and both stay inside the
// card for the whole sweep. The old card drifts 0.17 * 420 = 71.4 px left
// on r3's quest.sideswipe curve over the edge window (slide.x, negative);
// the new card closes a +80 px entry offset on r3's quest.parallax lag
// curve (slide.y, positive). Because the layers overlap, the mask is what
// picks each cell's layer - coverage only arbitrates the thin fringe where
// one side has already left, and no cell ever resolves to transparency.
//
// One cell is one whole square. The cell index is floor(uv * vec2(cols,
// rows)) - 52 x 19 equal cells over 420 x 154 px, each 8.077 x 8.105 px,
// square to within 0.35 percent, no stretched edge column or row. The
// mask, the coverage test and the texture lookup all evaluate at the cell
// centre c = (floor(uv * vec2(cols, rows)) + 0.5) / vec2(cols, rows), so
// every fragment of a cell resolves to the same layer and texel and the
// QML mirror (cellThreshold/cellIsNew/cellTuv/cellSource) matches exactly.
//
// The threshold field is the mockup's scattered one: a quarter column
// order, three quarters seeded hash over the full range. A cell flips when
// the eased progress p passes th; the front reads as a pixel edge, not a
// straight column. A cell resolves its sample in three tries: the layer
// the flip picked, then the other layer, then vec4(0.0) - unreachable with
// overlapping layers, kept as the fallback order's last branch.
//
// Only run while 0 < p < 1 (QuestsWidget hides the effect at rest, so the
// idle cost of this file is zero). Baked by tools/qsb.sh into
// quests-pixels.frag.qsb.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float p;        // eased progress 0..1 (QML bezierY of transitionLinear)
    float seed;     // one per run; the scatter is reproducible per value
    float cellPx;   // 8 at the 420 x 154 rest size (layout compat; the grid
                    // indexes on uv * vec2(cols, rows), not on cellPx)
    float cols;     // 52
    float rows;     // 19
    vec2 size;      // item size in px
    vec2 slide;     // old dx px (negative, drifts left), new dx px (positive)
};

layout(binding = 1) uniform sampler2D srcOld;
layout(binding = 2) uniform sampler2D srcNew;

bool in01(vec2 t) {
    return t.x >= 0.0 && t.x <= 1.0 && t.y >= 0.0 && t.y <= 1.0;
}

void main() {
    vec2 uv = qt_TexCoord0;
    // one cell is one whole square: index by uv, decide at the cell centre
    vec2 cell = floor(uv * vec2(cols, rows));
    vec2 c = (floor(uv * vec2(cols, rows)) + 0.5) / vec2(cols, rows);
    float h = fract((cell.x * 7.0 + cell.y * 13.0 + seed * 31.0) * 0.618034);
    float th = (1.0 - 0.75) * (cell.x / cols) + 0.75 * h;
    bool isNew = p >= th;

    vec2 tNew = vec2(c.x - slide.y / size.x, c.y);
    vec2 tOld = vec2(c.x - slide.x / size.x, c.y);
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
