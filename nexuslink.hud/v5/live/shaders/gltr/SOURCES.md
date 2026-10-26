# gltr sources

Eight transitions vendored from gl-transitions so the generator never needs the
network. Upstream: https://github.com/gl-transitions/gl-transitions at commit
`0efa1651dfdbc0cdbd57f4cda55f12d8b3dbc0c5` (2026-10-26). The repository LICENSE is MIT; every file below carries its
own `// License:` header and every one of them says MIT, checked per file.

The originals are byte copies, headers intact. Never edit `src/`: it is the
provenance record. The generated siblings are what the widget loads:

    src/<Name>.glsl        vendored original
    <Name>.frag            generated Qt wrapper (one uniform: progress)
    <Name>.frag.qsb        baked pack, all Qt 6 targets
    <Name>.es.frag         same body in GLSL ES 100, for the preview strips

Regenerate all of it with `tools/gltr-build.py`; verify with
`tools/gltr-build.py --check`.

| file | author | license | what it does |
|---|---|---|---|
| `DirectionalEased` | Max Plotnikov | MIT | Like Directional, with an eased movement |
| `Directional` | Gaëtan Renaudeau | MIT | The incoming image pushes the outgoing one out in a given direction |
| `WipeLeft` | Jake Nelson | MIT | A hard-edged wipe from right to left |
| `WindowSlices` | gre | MIT | The incoming image appears through vertical slices that widen |
| `HorizontalOpen` | martiniti | MIT | The incoming image opens from a line in the middle toward the top and bottom edges |
| `CrossWarp` | Eke Péter <peterekepeter@gmail.com> | MIT | The outgoing image zooms in while the incoming one zooms out into place, sweeping from right to left |
| `DirectionalWarp` | pschroen | MIT | A diagonal wipe with a warped, smeared edge |
| `SquaresWipe` | gre | MIT | Squares grow along a diagonal sweep to reveal the incoming image |
