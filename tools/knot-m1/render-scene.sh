#!/usr/bin/env bash
# render-scene.sh - the knot as the deck draws it, 2560 x 1440, plus the JPEG
# composite for the deliverable folder.
#
#   tools/knot-m1/render-scene.sh [outdir]
#
# Renders verify/corners-grab.qml (the real DeckView at rest, tick 12.3 s, no
# autoTick) on the GPU and writes
#   <outdir>/in-scene-2560x1440.png     the raw frame, 2560 x 1440 px
#   <outdir>/in-scene-2560x1440.jpg     the same frame as JPEG, under 1 MB
# and prints the knot's measured box so the position and size can be checked
# against Tokens.knotCentreX/Y 1280/550 and knotDiameter 540.
#
# cocoa + rhi/Metal for the same reason as render-stills.sh: the software scene
# backend draws no ShaderEffect, so the knot would be missing from the frame.
# QT_SCALE_FACTOR=0.5 is required: this display is 1728 x 1117 logical, so cocoa
# silently clamps a 2560 x 1440 window to about 1510 x 1051 (measured). At scale
# 0.5 the window is 1280 x 720 points = 2560 x 1440 device px at dpr 2, which is
# the frame the deck is specified in - and the one a 2560 x 1440 monitor shows.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
verify=$root/nexuslink.hud/v5/verify
scene=$verify/corners-grab.qml
outdir=${1:-${HUD_CAND:-/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD/hud-candidates}/knot-m1-live}
outdir=$(mkdir -p "$outdir" && cd "$outdir" && pwd -P) || exit 2
raw=$outdir/in-scene-2560x1440.png
log=${HUD_LOG_DIR:-${TMPDIR:-/tmp}}/knot-m1-scene.log

[ -x "$qt/bin/qml" ] || { echo "error: no qml at $qt/bin/qml (brew install qt)" >&2; exit 2; }
[ -f "$scene" ] || { echo "error: no scene at $scene" >&2; exit 2; }
rm -f -- "$raw" "$outdir/in-scene-2560x1440.jpg"

# corners-grab writes the last .png argument; the qml binary also tries to load
# that argument as a component and logs a load error, which is harmless and
# expected. Success is decided by the PNG, never by the exit code.
( cd "$verify" && perl -e 'alarm 300; exec @ARGV' -- \
    nice -n "${HUD_NICE:-19}" env \
    QT_QPA_PLATFORM=cocoa QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=metal \
    QT_SCALE_FACTOR=0.5 QML_XHR_ALLOW_FILE_READ=1 \
    PATH="$qt/bin:$PATH" \
    "$qt/bin/qml" "$scene" "$raw" ) > "$log" 2>&1

grep -E 'CORNERS|error' "$log" | head -4
[ -s "$raw" ] || { echo "error: no $raw (log $log)" >&2; exit 1; }

/usr/bin/python3 - "$raw" "$outdir/in-scene-2560x1440.jpg" <<'PY'
import sys
import numpy as np
from PIL import Image

raw, jpg = sys.argv[1], sys.argv[2]
im = Image.open(raw).convert("RGB")
big = im.size
frame = im.resize((2560, 1440), Image.LANCZOS)
q = 88
while q > 45:
    frame.save(jpg, quality=q, optimize=True)
    if 0 < len(open(jpg, "rb").read()) < 1024 * 1024:
        break
    q -= 4
print("scene raw %dx%d, jpeg 2560x1440 q%d %d bytes" % (big[0], big[1], q, len(open(jpg, "rb").read())))

# the knot box: the deck centres it at 1280, 550 with knotPx 540, so a 700 px
# window around that centre holds the whole mark and no widget
a = np.asarray(frame).astype(np.float32)
lum = a.max(2)
x0, y0 = 1280 - 350, 550 - 350
crop = lum[y0:y0 + 700, x0:x0 + 700]
sil = crop > 0.30 * float(crop.max())
ys, xs = np.nonzero(sil)
print("knot box x %d..%d y %d..%d, centroid %.2f,%.2f, h %d w %d, lit %d px"
      % (x0 + xs.min(), x0 + xs.max(), y0 + ys.min(), y0 + ys.max(),
         x0 + xs.mean(), y0 + ys.mean(), ys.max() - ys.min() + 1,
         xs.max() - xs.min() + 1, int(sil.sum())))
PY
