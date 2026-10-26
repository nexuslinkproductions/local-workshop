# QUESTS-NOTES.md - the rotating quest view (QUESTS-R4 lane B)

`QuestsWidget.qml` shows one tracked quest large in the r3 420 x 154 slot and
rotates the pool under it. The r3 option B sideswipe is kept, re-edged: the
seam is square pixels, not dots, and the geometry is now the dissolve - the
two card layers overlap for the whole sweep so the cell mask picks each
cell's layer instead of coverage picking it.

## Reads

- `pool` (property var): the r2 quest array. Only entries with
  `tracked !== false` rotate, in pool order. Shape and values:
  `verify/fixtures/quests-pool.json`.
- `reducedMotion` (property bool): instant swap, no pixel dissolve. Rotation
  still advances.
- `tick` (WidgetBase): the only clock, seconds at 24 Hz. Rotation index,
  transition progress and typed characters all derive from it.
- `seed` (property real, default 7): the pixel scatter. One seed per run;
  frames are reproducible per value.

No file reads, no shell, no Timer, no Canvas. `ahead` is data only; nothing on
screen encodes it.

## Numbers

r3, kept: `QUEST_ROTATE_S = 45`, the 24 dot clock line (one dot = 1.875 s),
pool order, pip shapes per state, age token bands, host chip, two open icons,
tap advances one quest and resets the clock, a resting cursor pauses the line,
empty pool shows the hollow pin, one tracked quest shows HELD.

Dissolve motion, r3's timing: the old card drifts left
`0.17 * 420 = 71.4` px on r3's `quest.sideswipe` curve `[0.22, 0.61, 0.36, 1]`
over the r3 edge window (0.72 of the transition; r3's edge index runs
-30 -> 450 on it), so the drift moves at edge speed and parks at p = 0.72.
The new card's `+80` px entry offset closes to 0 on r3's `quest.parallax`
curve `[0.28, 0.5, 0.3, 1]` over the full 900 ms, keeping the 12 percent
parallax lag feel. Both bezier constants live in `QuestsWidget.qml` as
`curveSideswipe` / `curveParallax` - `Motion.qml` is kit owned. The source is
`hud-candidates/quests-r3/src/glyphs.py` (`BEZ`, `bez_y`), evaluated by the
same bisection solve in `bezierYOn`.

Marcel's defaults (every one reversible):

| Number | Value |
|---|---|
| pixel grid | 52 x 19 equal cells on 420 x 154; each cell 8.077 x 8.105 px, square to within 0.35 percent; indexed `floor(uv * vec2(cols, rows))`, no partial or stretched edge cells |
| transition | 900 ms, cubic bezier [0.65, 0, 0.35, 1] = Motion.curveInOut |
| typing | 38 ms per character |
| cursor | block, 1 Hz blink (`cursorBlinkS` 0.5 s half period), blinks through typing and 400 ms past the last char, then solid; the mockup is re-rendered at the same rate |
| pixel order | seeded scattered sweep, `cellScatter` 0.75 |
| reduced motion | instant swap, no pixel dissolve |

## Shader

`shaders/quests-pixels.frag`, one ShaderEffect over the two card textures.
Each cell is old or new, never a blend: it flips when the eased progress
passes the scattered threshold field

    th = (1 - 0.75) * (cx / 52) + 0.75 * hash01(cx, cy, seed)
    hash01 = fract((cx * 7 + cy * 13 + seed * 31) * 0.618034)

a quarter column order, three quarters seeded hash spread over the full
range - the front reads as a pixel edge, not a straight column. The same
function is exposed in QML as `cellThreshold` / `cellIsNew`, so
`tst_quests_rotate.qml` asserts what the shader draws. At progress 0 or 1
the effect is hidden and the plain card item is drawn, so idle shader cost
is zero.

One cell is one whole square: the shader evaluates the mask hash, the
coverage test and the texture lookup all at the cell centre
`c = (floor(uv * vec2(cols, rows)) + 0.5) / vec2(cols, rows)`, so every
fragment of a cell resolves to the same layer and texel and the QML mirror
matches exactly. (Before repair 5 the shader decided per fragment while the
mirror decided per cell centre - 38 of 988 cells resolved to two sources at
eased 0.25, 0.50, 0.75.)

Coverage is a three-way decision per cell, no clamp anywhere: the picked
layer's texcoord when it stays inside [0, 1], else the other layer's, else
`vec4(0.0)`. With the dissolve geometry both layers stay inside the card for
the whole sweep - old covers `uv.x <= 1 - 71.4 * edgeEased / 420` on r3's
sideswipe curve, new covers `uv.x >= 80 * (1 - lagEased) / 420` on r3's
parallax curve - so the two overlap wide everywhere and the last branch is
unreachable, kept only as the fallback order's tail. Mirrored in QML as
`cellSource` / `cellSourceMask` / `cellSampleCell` / `cellCovered` /
`cellTuv`; the same sweep is `test_10_seam_coverage` and `test_12_mask_decides`.

Measured on the mirror (988 cells, cell centre) in `tst_quests_rotate`:

- none cells: 0 at every eased step of the 21-step sweep (the wall band is
  gone; before repair 5 it peaked at 247 cells, 25 percent of the grid).
- mask-inverted delta: the count of cells whose resolved source changes when
  the mask is inverted - 779 / 798 / 798 / 798 / 817 of 988 at eased
  0.05 / 0.25 / 0.50 / 0.75 / 0.95 (79 to 83 percent). The ~19 to 21 percent
  that do not change are the fringe where only one layer still covers the
  cell, so the same sample resolves either way. Before repair 5 this number
  was 0 of 64680 pixels at all five eased values - the mask was decorative.
- worst per-column flips per 24 Hz tick: 5 of 19 (the scattered field; the
  old column-ordered field gave 19 of 19 in 13 ticks).
- fallback cells per step: `0 38 57 96 119 121 143 165 154 140 125 98 72 54
  22 11 5 1 0 0 0`, peak 165 - the thin fringe where the picked layer has
  left and the other layer still covers.

Five-step mask table printed by `test_12_mask_decides`:

    e=0.05 new=8   old=980 none=0 invDelta=779/988
    e=0.25 new=168 old=820 none=0 invDelta=798/988
    e=0.50 new=502 old=486 none=0 invDelta=798/988
    e=0.75 new=826 old=162 none=0 invDelta=798/988
    e=0.95 new=983 old=5   none=0 invDelta=817/988

The seam's composited look is verified on Linux (GL); the Mac harness
verifies the cell math, the uniform wiring and the idle freeze, because the
software backend draws no ShaderEffect and grabToImage returns nothing under
rhi on this host. The shader-only regression gate on Mac is
`test_13_shader_matches_mirror`, a source assertion: the file must index
cells as `floor(uv * vec2(cols, rows))`, decide at the cell centre, sample
picked then other then `vec4(0.0)`, hold no `clamp(` on the texcoord, and
carry the same threshold field term for term as `cellThreshold`.

Rebuild after editing the source:

    tools/qsb.sh nexuslink.hud/v5/live/shaders/quests-pixels.frag \
        nexuslink.hud/v5/live/shaders/quests-pixels.frag.qsb

## Registration (one line to ask the integrator)

The integrator owns `kit/qmldir`, `DeckView.qml`, `DeckV5.qml`. Ask for:

    QuestsWidget { pool: questsFeed.pool; reducedMotion: root.reducedMotion }

placed at the r3 rotating slot, `tick` bound to the deck tick.

## Reduced motion path

`reducedMotion == true`: `transitionOn` stays false, the seam never shows and
`transitionEased` reads 1. The index still steps on the 45 s boundary, so the
swap is instant at the change frame and rotation keeps its rhythm.
