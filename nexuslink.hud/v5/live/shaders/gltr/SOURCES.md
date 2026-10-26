# gltr sources

The QUESTS-R6 digital set: nine bodies, all baked by `tools/gltr-build.py`.
Six are written for this card (this repo, MIT); three are vendored from
gl-transitions, which is MIT, and each of those carries its own
`// License: MIT` header, checked per file rather than trusting the repository
LICENSE. One further upstream file is vendored for the license check and
deliberately NOT baked, listed at the bottom.

Upstream: https://github.com/gl-transitions/gl-transitions at commit
`0efa1651dfdbc0cdbd57f4cda55f12d8b3dbc0c5` (2026-10-26).

The originals are byte copies, headers intact. Never edit `src/`: it is the
provenance record. The generated siblings are what the widget loads:

    src/<Name>.glsl        the body
    <Name>.frag            generated Qt wrapper (one uniform: progress)
    <Name>.frag.qsb        baked pack, all Qt 6 targets
    <Name>.es.frag         same body in GLSL ES 100, for the preview strips

Regenerate all of it with `tools/gltr-build.py`; verify with
`tools/gltr-build.py --check`. Order in `NAMES` is the picker order: the
default, the two other recommendations, the rest of the digital set, then
`Slide` last.

| file | author | license | what it does |
|---|---|---|---|
| `ScanlineReveal` | Marcel Spatz (Nexus Link) | MIT | Hard scanlines switch over bottom up behind one bright leading line. **Default.** |
| `DataColumnWipe` | Marcel Spatz (Nexus Link) | MIT | 21 columns on their own clocks fill the card from alternating edges, hard vertical edges |
| `LuminanceKey` | Marcel Spatz (Nexus Link) | MIT | The new card takes over first where the old one is bright, so the title turns before the field |
| `RGBSplitTear` | Marcel Spatz (Nexus Link) | MIT | Chromatic channel split with a horizontal tear, the card cuts over in hard bands |
| `HologramFlicker` | Marcel Spatz (Nexus Link) | MIT | A hologram losing and regaining coherence: additive scan comb, chromatic ghost, line by line pass |
| `NoiseDissolve` | Marcel Spatz (Nexus Link) | MIT | Aligned 4 px cells of digital static, no jitter and no drift |
| `Hexagonalize` | Fernando Kuteken | MIT | Both images turn into hexagons, crossfade, then sharpen again |
| `GlitchDisplace` | Matt DesLauriers | MIT | Blocks of the image are displaced in a glitch that flashes into the incoming image |
| `Slide` | Max Plotnikov | MIT | A push with an eased movement, kept as the plain option (never the default) |

`Slide` is the gl-transitions `DirectionalEased` body, vendored byte identical
and renamed for the picker, with `direction` baked to `vec2(1.0, 0.0)` so it
moves the way the r4 seam moved. The six written-for-this-card bodies declare
their shape knobs the same way gl-transitions does (`uniform int lines; // = 77`)
so the generator bakes them into `const` values and there is no runtime
parameter plumbing beyond `progress`.

## Contract every body keeps

    vec4 transition(vec2 uv)          reads getFromColor, getToColor, progress
    progress 0 -> exactly the old card
    progress 1 -> exactly the new card

The endpoints are measured, not asserted in prose: `frames6.py` renders each
shipped body at p = 0 and p = 1 in a real GL context and requires its frame to
match the source layer (measured 0.000 on all nine; the gate allows 0.5), and
requires the middle frame to differ from both layers (a body that ignored
`progress` would pass the two
endpoints and still be broken). The six written-for-this-card bodies reach that
with an envelope of `4 * p * (1 - p)` on every displacement, offset, comb and
flicker term, and a threshold floor above 0 and ceiling below 1 on every hard
selection.

`ratio` is supplied by both wrappers as a `const float` of the card's aspect
(420 / 154), which is what upstream's own gl-transitions wrapper provides to
bodies that lay a grid out in screen space. `Hexagonalize` reads it.

## Licensed, checked, not shipped

| file | author | license | why it is not in the set |
|---|---|---|---|
| `GlitchMemories` | Gunnar Roth, based on work from natewave | MIT | A straight crossfade of the whole card with chromatic offsets. It fades the quest name, which is the one thing the rules forbid (the name types, it never fades), and it is the same glitch displacement read as `GlitchDisplace` with less bite. Kept in `src/` as the record of the check; `NAMES` does not list it, so the generator never bakes it. |
