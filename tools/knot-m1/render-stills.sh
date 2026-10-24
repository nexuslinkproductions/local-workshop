#!/usr/bin/env bash
# render-stills.sh - render the M1 knot still and series on macOS.
#
#   tools/knot-m1/render-stills.sh
#
# Writes <temp>/knot-m1-stills/knot-m1-t<s.ssss>.png for t on a 1/24 s grid over
# 0 .. 13.958 s, 336 frames (the 1200 canvas, mark 1000 px tall, exactly the
# prototype's geometry and frame rate) and prints the frame count and sizes.
#
# Platform: cocoa with rhi/Metal. The offscreen platform cannot create a Metal
# device on this stack (offscreen + rhi hangs before the first frame) and the
# software scene backend draws no ShaderEffect at all, so a cocoa window is
# mapped for the length of the run. Nothing outside the temp dir is written.
#
# Exit 0 only when every expected frame landed.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
verify=$root/nexuslink.hud/v5/verify
scene=$verify/knot-m1-still.qml
want=336

[ -x "$qt/bin/qml" ] || { echo "error: no qml at $qt/bin/qml (brew install qt)" >&2; exit 2; }
[ -f "$scene" ] || { echo "error: no scene at $scene" >&2; exit 2; }

# the scene computes its output dir from StandardPaths temp, so create exactly
# that directory here (grabToImage does not create parent directories)
outdir=$(cd "${TMPDIR:-/tmp}" && pwd -P)/knot-m1-stills
rm -rf -- "$outdir"
mkdir -p "$outdir" || exit 2

log=${HUD_LOG_DIR:-${TMPDIR:-/tmp}}/knot-m1-stills.log
( cd "$verify" && perl -e 'alarm 420; exec @ARGV' -- \
    nice -n "${HUD_NICE:-19}" env \
    QT_QPA_PLATFORM=cocoa QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=metal \
    QML_XHR_ALLOW_FILE_READ=1 \
    PATH="$qt/bin:$PATH" \
    "$qt/bin/qml" "$scene" ) > "$log" 2>&1

grep -E 'KNOTM1|error|failed' "$log" | head -8

n=$(ls -1 "$outdir"/knot-m1-t*.png 2>/dev/null | wc -l | tr -d ' ')
echo "stills: $n of $want in $outdir (log $log)"
[ "$n" = "$want" ] || { echo "error: $n frames, expected $want" >&2; exit 1; }

/usr/bin/python3 - "$outdir" <<'PY'
import os, sys
from PIL import Image
d = sys.argv[1]
names = sorted(f for f in os.listdir(d) if f.endswith(".png"))
sizes = set()
for f in names:
    sizes.add(Image.open(os.path.join(d, f)).size)
print("frames %d, sizes %s" % (len(names), sorted(sizes)))
PY
