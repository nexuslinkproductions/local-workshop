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


# r5: pickable transitions, thin caret (2026-10-26)

Marcel on r4: "the typing blue bar is too thick" and "the animation/pixelation
part i dont like that yet, looks wonky ... make it customisable with a little
settings button on what transitions i want".

## The caret

`caretPx` 2, `caretHeightPx` 24, both properties on the widget and set per
`QuestFace`. The r4 block (15 x 26 drawn, 14 x 32 in the mockup) is gone;
`tst_quests_transition` asserts the caret's real width and height and that no
15 x 26 item is left in the tree. 1 and 3 px are in
`hud-candidates/quests-r5/q5-caret.jpg`.

## The seam

`QuestsWidget` no longer owns a shader. It hands two card items and one float
to `QuestsTransition.qml`, which owns both `ShaderEffectSource`s, the single
`ShaderEffect`, and the rule that the whole stack is visible only while the seam
runs. That rule is load bearing: a `ShaderEffectSource` draws its own texture, so
a source left visible at rest paints a stale copy of the card over the live one.
The still `verify/quests-r5-still.qml` showed it as doubled text (the previous
quest bleeding through) and `seam.drawing` is now asserted false at rest.

Progress 0 shows only the old card and 1 only the new. That half of the proof
lives outside QML, in `hud-candidates/quests-r5/src/frames5.py`: it renders each
shipped body at p = 0 and p = 1 in a real GL context and asserts the frame equals
the source layer exactly (measured 0.000 mean abs difference on all eight). This
host still cannot grab a ShaderEffect, so the QML suite proves the endpoints of
the clock (`progress` exactly 0 on the first frame, 1 on the last) and the
texture wiring, and the Python harness proves the pixels.

## The shaders, and how to add a ninth

    nexuslink.hud/v5/live/shaders/gltr/src/<Name>.glsl   vendored, MIT, headers kept
    nexuslink.hud/v5/live/shaders/gltr/<Name>.frag        generated: Qt wrapper + body
    nexuslink.hud/v5/live/shaders/gltr/<Name>.frag.qsb    baked pack
    nexuslink.hud/v5/live/shaders/gltr/<Name>.es.frag     same body, GLSL ES, for previews

`tools/gltr-build.py` is the lever. It reads the vendored source, turns each
documented `uniform x y; // = value` into a `const` (the table `BAKED` overrides
one where the card needs it, e.g. the push direction), wraps the body with the
two samplers and the one `progress` float, and bakes the pack through the
existing `tools/qsb.sh`. `--check` regenerates in memory and fails on any drift;
`--list` prints the picker order.

Adding a transition: drop the .glsl in `src/`, add the name to `NAMES`, run
`tools/gltr-build.py`, add the same name to `QuestsConfig.names`. The test then
asserts its pack exists.

Licenses, as of r6: the three vendored files (`Hexagonalize`, `GlitchDisplace`,
`Slide`) carry `// License: MIT` in their own header, checked per file and not
just against the repo LICENSE; the six written for this card are MIT too. One
further upstream file, `GlitchMemories`, is vendored for the check and is not
baked (see SOURCES.md). Upstream:
https://github.com/gl-transitions/gl-transitions at 0efa1651.

## The picker

Nine names in two columns (the eight digital candidates and Slide, in picker
order), header chips for speed (slow 900 ms / normal 700 ms),
cycle and shuffle. One tap picks and closes, two taps add or drop the name from
the cycle set (acid dot), the chosen one carries the ice rail. Hovering a name
runs one second of that transition on the card, off the deck tick (no Timer), and
the panel drops to 0.10 opacity while it runs so the motion is visible.

`QuestsConfig.qml` holds the model and the validation and imports no Quickshell,
so the test harness drives it. `feeds/QuestsConfigShell.qml` is the disk half: one
`FileView` watch on `~/.config/nexuslink/quests.json` and one `Process` that
writes it atomically (mkdir, temp file, rename; JSON travels as an argv, never
through a shell string). Nothing is created until the first setting is changed.

Validation is at the trust boundary: the file is external input, so an unknown
transition name falls back to ScanlineReveal, an unknown speed to slow, and a
pick set of only unknown names keeps the default three.

## Numbers on this Mac

    tst_quests_transition            11 passed, 0 failed, 45 ms
    tst_quests_rotate                13 passed, 0 failed, 524 ms
    tst_crew_expanded                13 passed, 0 failed, 388 ms
    tst_corner_controls               8 passed, 0 failed, 5078 ms (rhi)
    tst_easing_curves                 5 passed, 1 failed (identical on the base)
    qmllint QuestsWidget / QuestsTransition / QuestsPicker / QuestsConfig   0
    qmllint feeds/QuestsConfigShell  16, all the Quickshell-not-on-macOS class
    tools/gltr-build.py --check      8 shaders clean
    frames5.py endpoints             0.000 mean abs diff on all eight

## Registration

Unchanged from r4, plus the config:

    QuestsWidget { pool: questsFeed.pool; tick: root.tick
                   reducedMotion: root.reducedMotion; config: questsCfg }

The config object is optional: with `config: null` the widget builds its own
`QuestsConfig`, so the picker still lists nine names and still picks; without the
shell there is simply nothing to persist to. Wire it with

    QuestsConfig {
        id: questsCfg
        saver: QuestsConfigShell { onLoaded: (text) => questsCfg.loadText(text) }
    }

in the same integrator-owned file that places the widget.

## What the first independent round caught (REPAIR, then fixed)

The verifier drove a real pointer at the card and the picker never responded: the
settings button did nothing and a tap on a row closed the panel without changing
the pick. Root cause was one line of the shared shell, `live/WidgetBase.qml`: its
full bounds `MouseArea` was declared after the content holder, so it sat ABOVE
every child and swallowed every press meant for a control. `NowPlayingWidget.qml`
had already written that limitation down ("glyph clicks are not wired: WidgetBase's
full-bounds MouseArea sits above the content").

Fix: that area now carries `z: -1`. It is the widget's tap target, not a shield.
A press over plain card content still falls through to it, so the deck click is
unchanged; a press over a real control now reaches the control. `tst_input_clicks`
(9 cases), `tst_corner_controls` and the launcher suites stay green with it, and
the new `test_10_mouse_opens_previews_and_picks` in this round's suite drives
window level presses at the settings button, at a picker row and at the card body.

Two more from the same round:

- `QuestsConfigShell.write` used to return false while a write was in flight, so
  two fast setting taps lost the first. One queued slot now holds the later
  document, and it is written when the running process exits.
- `config: null` used to mean "no picker rows", which contradicted the note that a
  tree without a config file still behaves. The widget now carries a private
  `QuestsConfig` fallback; only persistence is missing without the shell.

Two more from looking at the still at 2x:

- The picker panel was 0.97 opaque and the card's own text ghosted through it,
  which reads as a rendering fault. It is opaque now.
- The settings button sat under the SHUFFLE chip while the picker was open (its
  acid "open" colour showed up as a stray green mark in the chip). It hides while
  the picker is open; a tap anywhere the panel does not use closes the panel
  through the deck's click catcher.
- The picker loads through a `Loader` on open, so a closed card creates no picker
  items at all.

## Known flakes and pre-existing failures, measured

- `tst_easing_curves::test_hover_ramp_matches_bezier`: fails identically on the
  base commit cef6bf6 (5 pass 1 fail there and here).
- `tst_corner_controls::test_press_dip`: flaky on both. Base 1 failure in 6 runs,
  this branch 2 in 7. The assertion is a spring press-dip sampled at 110 ms under
  load; the failing values were 0.9904, 0.9972 and 0.9989 against a 0.99 gate.
- `tst_explorer::test_08_middle_click_copies_path` and `test_fileops_sh`: fail
  intermittently and on the base too (clipboard and shell environment), not
  touched by this card.

## Repair 2, after the second independent round (REPAIR)

- The hover preview used to die on a row to row move: every row emitted an empty
  name on leave, and Qt delivers that leave after the next row's enter, so the
  empty string won. The rows now emit enter only, and the widget times the run out
  after one second (`previewElapsed < 1.0`). One second, then it ends by itself,
  so the panel cannot be left dimmed and re-hovering the same row starts a fresh
  run. `tst_quests_transition` covers the move, the auto stop and the restart.
- The gear is an in-card control, so the deck's own hover cannot see the pointer
  over it: the card resumed its clock and the button dimmed under the pointer.
  `gearHovered` feeds `pointerInside`, which now drives both `effPaused` and the
  button's opacity. Measured on a second widget parked outside the window, where a
  hover can only have come from the gear.
- `tools/gltr-build.py --check` was baking in place and then comparing, so a check
  wrote into the tree it was checking. It bakes to a temp file now and removes it.
- The cycle set had a cap in `setTransition` and none in `togglePick`. There is no
  cap now, one rule in one place.
- `NowPlayingWidget.qml`'s "glyph clicks are not wired because the shell area sits
  above the content" is no longer true; the comment says what happened and that
  wiring the glyphs is a separate card.

## QUESTS-R6: digital transitions, and Satoshi in every rendered page

Marcel 2026-10-26 on r5, two corrections, both binding. This section is what
changed and why; the r4 and r5 sections above still describe the card itself.

### 1. The font, root cause first

r5 rendered its strip labels in the browser default face (Times). The cause was
not a font-family stack in the pages: `glyphs.py` already asked for `Satoshi`
everywhere. The cause was that `fonts.css` loads its woff2 files from a
*relative* url (`url('fonts/satoshi-400.woff2')`) while the render writes its
pages into `hud-candidates/quests-r5/frames/`, where no `fonts/` directory
exists. The face never loaded, the CSS was satisfied, and Chrome fell back.

r6 loads the fonts the other way round and proves it:

- `frames6.satoshi_css()` emits one `@font-face` per weight with an ABSOLUTE
  `file://` url into `hud-candidates/quests-r6/src/fonts/`, injected into every
  page the renderers touch (frame pages, the strip sheet, the caret sheet), and
  the four faces are force-loaded with `document.fonts.load()` before anything
  is shot.
- `frames6.assert_satoshi()` is the gate and it is four checks, not one:
  `document.fonts.check('16px Satoshi')` (the card asks for it, but on its own
  Chrome returns true on a page with no faces at all, r5 proved that), the
  computed family of every element that holds text, a Satoshi `FontFace` that
  is present AND `loaded` in `document.fonts`, and an advance width that
  differs from a family name that does not exist. Any failure exits 1.
- The width probe string is `abcdefghijklmnopqrstuvwxyz0123456789`, not a row of
  H. Satoshi's `H` advance is 722/1000 em, exactly Times' and exactly the macOS
  default sans, so `HHHHHHHHHH` measures 722 whether the font loaded or not. At
  100 px the mixed string measures 1886 in Satoshi and 1694 in a fallback.
- Mutation checked on 2026-10-26: a page that says `font-family: Satoshi` with
  no `@font-face` fails with three separate messages (no face, zero forced
  loads, equal width); the same page with the real woff2 passes.
- The still is QML, so it carries its own gate line: three `FontLoader`s must
  report `Ready` and a `TextMetrics` advance in Satoshi must differ from an
  absent family by more than 10 px. The line prints the numbers in acid, or a
  failure in red, and `sheet6.py` reads that band back out of the PNG.
- The one PIL text on the sheets is `ImageFont.truetype(Satoshi-Medium.ttf, 17)`
  from `v5/fonts`, the same file the live HUD loads. No `load_default`, no
  system face.

### 2. The transition set

The r5 shortlist (push, wipe, slices, horizontal open, warps) is gone: Marcel
called it a page flip. `NAMES` in `tools/gltr-build.py` is now the digital set,
in picker order:

    1 ScanlineReveal     DEFAULT, rec  lines switch bottom up behind one bright
                                    leading line; a line of type stays whole
    2 DataColumnWipe     recommend   21 columns, own clocks, alternating edges
    3 LuminanceKey                   bright first: the title turns before the field
    4 RGBSplitTear                   channel split plus a hard band tear
    5 HologramFlicker    recommend   additive scan comb, chromatic ghost
    6 NoiseDissolve                  aligned 4 px static, no jitter
    7 Hexagonalize                   vendored, gl-transitions
    8 GlitchDisplace                 vendored, gl-transitions
    9 Slide                          the plain push, last, never the default

Six are written for this card (MIT, in `src/` with the same `vec4
transition(vec2 uv)` contract as gl-transitions); three are vendored byte
identical from gl-transitions at 0efa1651 with their own MIT headers. One more
upstream file, `GlitchMemories`, is vendored for the license check and NOT
baked: it is a straight whole-card crossfade, so it fades the name, which is
the rule. See `shaders/gltr/SOURCES.md`.

The r4 square dissolve (`Pixels`) is no longer selectable. Its packed shader and
the r3/r4 cell mirror in `QuestsWidget.qml` are still in the tree and still
covered by `tst_quests_rotate` (the seam stack still feeds those uniforms), so
removing them is a separate cleanup, not a silent deletion in a font card.

### 3. What the rules cost, stated instead of hidden

Two of the eight candidates are true crossfades by construction
(`Hexagonalize` and `GlitchDisplace` mix the two cards). The contact sheet
prints, on every row, the measured shares of the mid frame: pixels that are one
card, pixels that are a blend of the two, pixels that are one card modulated by
the effect. `GlitchDisplace` reads 34 / 5.2 / 61. It is listed because Marcel
named it and it is not recommended. The six written bodies are hard selections:
three of them read exactly 100 / 0 / 0 (`DataColumnWipe`, `LuminanceKey`,
`NoiseDissolve`), the rest tint (a scan comb, a channel split) without ever
blending the two cards.

Row-ordered reveals (`ScanlineReveal`, `HologramFlicker`) keep a line of type
whole, which is why they are one and five. Cell-based reveals (`NoiseDissolve`,
`LuminanceKey`, `Hexagonalize`, `GlitchDisplace`) cut the title into cells at
mid seam. That is the nature of a cell reveal and it is not a fade for the six
written bodies (their opacity never drops), but it is the reason none of them is
the default. The two vendored glitch bodies do crossfade by construction, which
is why neither is recommended and why every row prints its measured blend share.

### 4. Numbers on this Mac, r6

    tst_quests_transition            13 passed, 0 failed, 43 ms
    tst_quests_rotate                13 passed, 0 failed, 394 ms
    full default suite               all green except test_fileops_sh, which
                                     fails identically on the base 316cf11
    qmllint QuestsWidget / QuestsTransition / QuestsPicker / QuestsConfig   0
    qmllint verify/quests-r6-still.qml                                     0
    qmllint feeds/QuestsConfigShell  21, the Quickshell-not-on-macOS class
    tools/gltr-build.py --check      9 shaders clean, tree unchanged
    frames6.py endpoints             0.000 mean abs diff at p = 0 and p = 1, all 9
    frames6.py mid gate              every body's middle frame differs from
                                     both layers (min 4.2), so no body ignores
                                     progress
    font gate                        5 browser pages + the QML still, all pass

### 5. What the first independent round of this card caught (REPAIR, then fixed)

- The font gate could be bypassed: `document.fonts.check` is true on a page
  with no faces, the computed family was a literal string match, and the width
  probe compared against monospace, which a Times fallback also differs from.
  Fixed by the four-check gate above plus the absent-family probe string. The
  `HHHHHHHHHH` trap was found while fixing that: the first absent-family probe
  still passed, because Satoshi and Times share the H advance.
- `LuminanceKey` was inverted: `thr = 0.10 + 0.60 * lum` makes bright pixels
  flip LAST, the opposite of its own description. Measured on the strips:
  luminance 219 flipped at frame 7.5 and luminance 17 at 3.3. Now
  `0.10 + 0.60 * (1 - lum) + 0.26 * grain`, and the same measurement gives
  frame 5.4 for bright and 9.0 for the dark field.
- The default `picks` still named `HorizontalOpen` and `WindowSlices`, two
  packs this round deletes: with CYCLE or SHUFFLE on a fresh config the widget
  would have resolved a missing `.frag.qsb`. Fixed, and `tst_quests_transition`
  now asserts that every default pick is in `names`, so that class of defect
  cannot come back silently.
- The still had no font assertion at all (only a distinct-colour check). It has
  its own in-frame gate now, read back by `sheet6.py`.
- The sheet claimed "every candidate is a hard selection", which is false for
  the two vendored glitch bodies. Replaced with the three measured shares.
- `DataColumnWipe` finished by the halfway point (its mid frame was already the
  new card, 0.6 mean abs diff against it). Each column now starts at its own
  time and closes at its own time inside the seam; mid frame 4.2.
- `HologramFlicker` multiplied the picture down (comb 0.84, flicker 0.86),
  which crushed a dark card to unreadable at mid seam. The comb ADDS light now.

### 6. What the second independent round of this card caught (REPAIR, then fixed)

- `HologramFlicker` sheared the title. The round 1 fix stopped the card being
  crushed to black (the comb adds light now), but the per line sideways nudge
  was `0.03 * env`: +-0.015 of uv, i.e. +-6.3 px of shift per line on the 420 x
  154 card, 12.6 px peak to peak. Measured on that strip by fitting each 4 row
  band of the old card against layer A: sd 7.70 px, dx -12 to +11. So the sheet's
  "a line of type stays whole" was false for a recommended candidate, which is
  worse than a bad transition: a wrong claim printed next to a picture.
  The nudge is `0.004` now (+-0.84 px per line, 1.68 px peak to peak on the card)
  and the measurement is a controlled A/B: the same body rendered with the nudge
  forced to `0.0`, then each 4 row band of the mid seam fitted against it. Max
  2 px, sd 1.03 over 47 bands, and 0 to +-1 px on the other frames. The sheet
  reason states the 4 px bound, which the measurement now meets with margin.
- Numbers in comments and in `font-proof.json` that were wrong or invented: the
  probe string's advance (1066/955 written, 1886/1694 measured in Chrome,
  1826.86/1805.19 in Qt), and two face counters for the still that nothing
  counted. Both fixed; the still's proof entry now records only what its band can
  see (acid and red pixel counts) and says so in an `evidence` field.

Third round verdict and the numbers for it are in
`hud-candidates/quests-r6/VERIFIER-INDEPENDENT.txt`.
