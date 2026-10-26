# QUESTS-NOTES.md - the rotating quest view (QUESTS-R4 lane B)

`QuestsWidget.qml` shows one tracked quest large in the r3 420 x 154 slot and
rotates the pool under it. The r3 option B sideswipe is kept, re-edged: the
seam is square pixels, not dots.

## Reads

- `pool` (property var): the r2 quest array. Only entries with
  `tracked !== false` rotate, in pool order. Shape and values:
  `verify/fixtures/quests-pool.json`.
- `reducedMotion` (property bool): instant swap, no pixel dissolve. Rotation
  still advances.
- `tick` (WidgetBase): the only clock, seconds at 24 Hz. Rotation index,
  transition progress and typed characters all derive from it.
- `seed` (property real, default 7): the pixel shuffle. One seed per run;
  frames are reproducible per value.

No file reads, no shell, no Timer, no Canvas. `ahead` is data only; nothing on
screen encodes it.

## Numbers

r3, kept: `QUEST_ROTATE_S = 45`, the 24 dot clock line (one dot = 1.875 s),
pool order, pip shapes per state, age token bands, host chip, two open icons,
tap advances one quest and resets the clock, a resting cursor pauses the line,
empty pool shows the hollow pin, one tracked quest shows HELD. Sideswipe
motion: old exits left 480 px over the eased progress, new enters right at the
50 px parallax lag (12 percent of 420).

Marcel's defaults (every one reversible):

| Number | Value |
|---|---|
| pixel cell | 8 px at 2560 wide; 52 x 19 cells on 420 x 154 |
| transition | 900 ms, cubic bezier [0.65, 0, 0.35, 1] = Motion.curveInOut |
| typing | 38 ms per character |
| cursor | block, blinks through typing and 400 ms past the last char, then solid |
| pixel order | seeded shuffled sweep left to right |
| reduced motion | instant swap, no pixel dissolve |

## Shader

`shaders/quests-pixels.frag`, one ShaderEffect over the two card textures.
Each cell is old or new, never a blend: it flips when the eased progress
passes `(col + hash(col, row, seed)) / 52`. The same function is exposed in
QML as `cellThreshold` / `cellIsNew`, so `tst_quests_rotate.qml` asserts what
the shader draws. At progress 0 or 1 the effect is hidden and the plain card
item is drawn, so idle shader cost is zero.

Coverage is a three-way decision per cell, no clamp anywhere: the picked
layer's texcoord when it stays inside [0, 1], else the other layer's, else
transparent. Old covers `uv.x <= 1 - 480 * p / 420`, new covers
`uv.x >= 530 * (1 - p) / 420`; the two never overlap, so the band between
them is covered by neither and the deck wall shows through — that is what
belongs there. (Repair 2's clamp made every cell resolve but smeared the
border texel column over the whole uncovered half — at eased 0.5, 57 percent
of the card read one texel column. Repair 1's kill made the same band a
hole. The band is honest, the smear was not.) Mirrored in QML as
`cellSource` / `cellSampleCell` / `cellCovered` / `cellTuv`; the same
sweep is `test_10_seam_coverage`.

Measured on the mirror (988 cells, cell centre): the wall band peaks at 247
cells (25.0 percent of the grid) around eased 0.25, is 0 at both ends, and at
eased 0.5 the fallback resolves 798 cells — 437 old under flipped cells plus
361 new under unflipped ones — while the mask resolves 0, the sideswipe
signature. Five-column split printed by the test:

    e=0.00 new=0   oldMask=988 oldFb=0   newFb=0   none=0
    e=0.25 new=0   oldMask=475 oldFb=247 newFb=38  none=228
    e=0.50 new=0   oldMask=0   oldFb=437 newFb=361 none=190
    e=0.75 new=418 oldMask=0   oldFb=152 newFb=247 none=171
    e=1.00 new=988 oldMask=0   oldFb=0   newFb=0   none=0

The seam's composited look is verified on Linux (GL); the Mac harness
verifies the cell math, the uniform wiring and the idle freeze, because the
software backend draws no ShaderEffect and grabToImage returns nothing under
rhi on this host.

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
