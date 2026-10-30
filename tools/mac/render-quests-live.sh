#!/usr/bin/env bash
# render-quests-live.sh - the six 1:1 frames card QUESTS-LIVE asks for.
#
#   tools/mac/render-quests-live.sh [outdir]
#
# States (the scene reads the state from the png name, see verify/deck.qml):
#   rest.png             the card at rest, first row of the open pool
#   seam-scanline.png    ScanlineReveal, mid window (the default pick)
#   seam-datacolumn.png  DataColumnWipe, mid window
#   seam-holo.png        HologramFlicker, mid window
#   list.png             the shared job list popup
#   detail.png           JobDetail for the first row
#   picker.png           the transition picker open on the card (the no-dot rule
#                        covers the picker too, so it gets a frame of its own)
#
# rhi + Metal, because the seam is a ShaderEffect and the software rasterizer
# draws no shader at all: a seam frame on the software backend would be a still
# of the card, which is exactly the failure this gate exists to catch.
#
# Checks per frame: 2560x1440, at least 32 distinct colours, no QML error in the
# log, and the quests card box (2060, 84, 420 x 154) differs from the field
# colour, so a card that failed to load cannot pass as a dark deck.
#
# Default outdir /tmp/quests-live-stills. Exit 0 pass, 1 a frame failed,
# 2 toolchain.
set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
shot=$root/tools/qml-shot.sh
scene=$verify/deck.qml
# python3 on PATH is not always one with PIL: on this Mac /usr/bin/python3 has
# none, and a backgrounded run does not inherit the interactive PATH. Pick the
# first candidate that can import what the frame check needs.
python_with_pil() {
    local c
    for c in ${HUD_PY:-} python3 /opt/homebrew/bin/python3 /usr/local/bin/python3; do
        [ -n "$c" ] || continue
        "$c" -c 'import PIL, numpy' 2>/dev/null && { printf '%s' "$c"; return 0; }
    done
    return 1
}
py=$(python_with_pil) || { echo "error: no python3 with PIL and numpy (set HUD_PY)" >&2; exit 2; }

out=${1:-/tmp/quests-live-stills}
# at-N: the card at rest on rotation step N, with the seam NOT armed. They are
# the reference frames check-seam-mix.py compares each seam against, so a seam
# that shows one card instead of two fails here.
# QUESTS-OPS part B2 stills on the same checks:
#   ops-middle.png    the 30 row fixture scrolled to the middle, selection ~15
#   ops-filtered.png  the category row with HUD active and its counts
#   ops-priority.png  the P1..P4 ranks plus the JobDetail PRIORITY control
#   ops-bundling.png  three ticks and BUNDLE 3 in the footer
#   ops-sprint.png    the sprint detail with its order and action row
states="rest at-1 at-2 at-3 at-4 seam-scanline seam-datacolumn seam-holo list detail picker ops-middle ops-filtered ops-priority ops-bundling ops-sprint"

# deck.qml carries two markers that the render scripts rewrite (audit.sh does
# the same). The scene is copied next to the original, so its relative imports
# still resolve, and removed after the run.
scene_run=$verify/_deck_quests_still.qml
sed -e "s/VIEWSTATE//" -e "s/FINDSTATE/false/g" "$scene" > "$scene_run" || exit 2
trap 'rm -f -- "$scene_run"' EXIT
scene=$scene_run

for f in "$shot" "$scene"; do
    [ -e "$f" ] || { echo "error: missing $f" >&2; exit 2; }
done
rm -rf -- "$out" && mkdir -p -- "$out" || exit 2

fail=0
for s in $states; do
    QML_XHR_ALLOW_FILE_READ=1 QML_SHOT_DELAY=${QML_SHOT_DELAY:-1400} \
        HUD_QUICK_BACKEND=rhi "$shot" "$scene" "$out/$s.png" 2560 1440 \
        > "$out/$s.shot-line" 2> "$out/$s.log"
    if [ ! -s "$out/$s.png" ]; then
        echo "error: $s render failed" >&2
        tail -n 5 "$out/$s.log" >&2
        fail=1
        continue
    fi
    if grep -qE '^error:|is not a type|Cannot assign|Unable to assign|ReferenceError|TypeError' "$out/$s.log"; then
        echo "FAIL $s: qml error in the render log" >&2
        grep -E '^error:|is not a type|Cannot assign|Unable to assign|ReferenceError|TypeError' "$out/$s.log" | head -n 3 >&2
        fail=1
    fi
    line=$(grep -oE 'mode=[a-z]+|image=[0-9]+x[0-9]+|distinct=[0-9]+' "$out/$s.shot-line" | tr '\n' ' ')
    printf '%-18s %s\n' "$s" "$line"
done

"$py" - "$out" $states <<'PY'
import sys
from PIL import Image

out, states = sys.argv[1], sys.argv[2:]
fail = 0
for s in states:
    p = "%s/%s.png" % (out, s)
    try:
        im = Image.open(p).convert("RGB")
    except Exception as exc:            # noqa: BLE001 - report, do not crash
        print("FAIL %-18s unreadable: %s" % (s, exc))
        fail = 1
        continue
    w, h = im.size
    cols = len(im.getcolors(maxcolors=1 << 24) or [])
    box = im.crop((2060, 84, 2480, 238))
    card_cols = len(box.getcolors(maxcolors=1 << 24) or [])
    field = im.getpixel((1200, 1300))
    diff = 0
    px = box.load()
    for y in range(0, box.size[1], 7):
        for x in range(0, box.size[0], 7):
            if px[x, y] != field:
                diff += 1
    ok = w == 2560 and h == 1440 and cols >= 32 and card_cols >= 8 and diff > 40
    print("%-4s %-18s %dx%d colours=%-6d card_colours=%-4d card_px_diff=%d"
          % ("ok" if ok else "FAIL", s, w, h, cols, card_cols, diff))
    if not ok:
        fail = 1
sys.exit(fail)
PY
rc=$?
echo
if [ -f "$here/check-seam-mix.py" ]; then
    "$py" "$here/check-seam-mix.py" "$out" || fail=1
    echo
fi
if [ "$fail" -ne 0 ] || [ "$rc" -ne 0 ]; then
    echo "RESULT: FAIL (frames in $out)"
    exit 1
fi
echo "RESULT: PASS ($(ls -1 "$out"/*.png | wc -l | tr -d ' ') frames in $out)"
