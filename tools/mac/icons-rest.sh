#!/usr/bin/env bash
# icons-rest.sh - the RENDERED half of the ICONS-COLOUR gate.
#
#   tools/mac/icons-rest.sh
#
# Renders nexuslink.hud/v5/verify/icons-rest.qml (all 11 launcher glyphs in their
# REST state at 64 px) through tools/qml-shot.sh, then measures every tile: at
# least 40 pixels of each 64 x 64 tile must carry that app's own accent hue at
# 0.15 saturation or more. Ink (#eaf4f8, chroma 0.06) cannot satisfy that, so a
# regression back to the old plain white glyph fails here.
#
# Why a script and not a tst_ suite: under the offscreen QPA plugin
# grabToImage never returns a result (measured on this Mac, software and rhi
# alike), so qmltestrunner has no pixel access. tst_icon_accents.qml owns the
# model and the asset load; this owns the pixels.
#
# Environment: HUD_QT_PREFIX, python3 with PIL on PATH (or HUD_PY).
# Exit: 0 pass, 1 a tile failed or nothing rendered, 2 toolchain problem.
set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
shot=$root/tools/qml-shot.sh
qml=$root/nexuslink.hud/v5/verify/icons-rest.qml
apps=$root/nexuslink.hud/v5/live/assets/apps.json
py=${HUD_PY:-python3}

for f in "$shot" "$qml" "$apps"; do
    [ -e "$f" ] || { echo "error: missing $f" >&2; exit 2; }
done
"$py" -c 'import PIL' 2>/dev/null || { echo "error: $py has no PIL" >&2; exit 2; }

out=${TMPDIR:-/tmp}/icons-rest-$$.png
trap 'rm -f -- "$out"' EXIT

# QML_XHR_ALLOW_FILE_READ: the page reads the real apps.json, never a copy.
line=$(QML_XHR_ALLOW_FILE_READ=1 "$shot" "$qml" "$out" 848 88 2>/dev/null | tail -1)
case "$line" in
    *"image=848x88"*) ;;
    *) echo "error: render failed: $line" >&2; exit 2 ;;
esac

"$py" - "$apps" "$out" <<'PY'
import json
import sys
from PIL import Image

apps_path, png_path = sys.argv[1], sys.argv[2]
apps = json.load(open(apps_path, encoding="utf-8"))["apps"]
im = Image.open(png_path).convert("RGB")
px = im.load()

MIN_ACCENT = 40      # of 4096 tile pixels
MIN_SAT = 0.15
HUE_TOL = 30 / 360


def hue_sat(r, g, b):
    mx, mn = max(r, g, b), min(r, g, b)
    if mx == mn:
        return 0.0, 0.0
    d = mx - mn
    light = (mx + mn) / 2
    s = d / (2 - mx - mn) if light > 0.5 else d / (mx + mn)
    if mx == r:
        h = ((g - b) / d + (6 if g < b else 0)) / 6
    elif mx == g:
        h = ((b - r) / d + 2) / 6
    else:
        h = ((r - g) / d + 4) / 6
    return h, s


def hexhue(h):
    h = h.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))
    return hue_sat(r, g, b)[0]


bad = []
rows = []
for i, app in enumerate(apps):
    x0, y0 = 8 + 72 * i, 12
    want = hexhue(app["accent"])
    hits = lit = 0
    for y in range(y0, y0 + 64):
        for x in range(x0, x0 + 64):
            r, g, b = px[x, y]
            if max(r, g, b) < 26:
                continue
            lit += 1
            h, s = hue_sat(r / 255, g / 255, b / 255)
            if s < MIN_SAT:
                continue
            d = abs(h - want)
            if d > 0.5:
                d = 1 - d
            if d <= HUE_TOL:
                hits += 1
    rows.append((app["id"], app["accent"], lit, hits))
    if hits < MIN_ACCENT:
        bad.append("%s: %d accent px of %d lit (need %d)"
                   % (app["id"], hits, lit, MIN_ACCENT))

for name, accent, lit, hits in rows:
    print("ICONS_REST %-12s %s lit=%4d accent=%4d" % (name, accent, lit, hits))
if bad:
    print("ICONS_REST FAILED")
    for b in bad:
        print("  " + b)
    sys.exit(1)
print("ICONS_REST ok: %d tiles, every tile carries its own accent at rest" % len(rows))
PY
