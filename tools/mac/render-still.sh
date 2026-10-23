#!/usr/bin/env bash
# render-still.sh - render one QML scene to PNG offscreen on macOS.
#
#   tools/mac/render-still.sh <out.png> [scene.qml] [W H]
#
# Default scene is verify/corners-grab.qml: the composed DeckView at 2560x1440,
# self grabbing through grabToImage 1400 ms after the window shows. Same code
# path the Linux box uses when the compiled shot harness cannot build.
# No window appears on any display: the offscreen platform maps nothing.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
verify=$root/nexuslink.hud/v5/verify

out=${1:?usage: render-still.sh <out.png> [scene.qml] [W H]}
scene=${2:-$verify/corners-grab.qml}
w=${3:-2560}
h=${4:-1440}

[ -x "$qt/bin/qml" ] || { echo "error: no qml at $qt/bin/qml (brew install qt)" >&2; exit 2; }
[ -f "$scene" ] || { echo "error: no scene at $scene" >&2; exit 2; }
case $out in
    *.png) ;;
    *) echo "error: output must end in .png" >&2; exit 2 ;;
esac
mkdir -p "$(dirname -- "$out")" || exit 2
rm -f -- "$out"

# corners-grab reads the size from its own root item; the W H arguments are
# only used when the scene exposes width/height properties (it does not, so
# they document the expected frame instead of forcing it).
#
# The grabbing scene calls Qt.exit when it is done, but the qml binary can stay
# alive after that under the offscreen platform, so the render runs under a
# watchdog and success is decided by the PNG, not by the exit code.
( cd "$verify" && perl -e 'alarm 90; exec @ARGV' -- \
    nice -n "${HUD_NICE:-19}" env \
    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND="${HUD_QUICK_BACKEND:-software}" \
    QSG_RENDER_LOOP=basic QML_XHR_ALLOW_FILE_READ=1 \
    PATH="$qt/bin:$PATH" \
    "$qt/bin/qml" "$scene" "$out" ) 2>&1 | grep -E 'error|CORNERS|failed' | head -5

if [ ! -s "$out" ]; then
    echo "error: qml exited 0 but wrote no $out" >&2
    exit 1
fi
python3 - "$out" "$w" "$h" <<'PY'
import sys
from PIL import Image
p, w, h = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
im = Image.open(p).convert("RGB")
cols = len(im.getcolors(maxcolors=1 << 24) or [])
print("still: %s %dx%d colours=%d expected=%dx%d" % (p, im.width, im.height, cols, w, h))
if cols < 32:
    print("error: flat frame, the scene did not draw", file=sys.stderr)
    sys.exit(1)
PY
