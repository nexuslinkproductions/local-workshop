#!/usr/bin/env bash
# knot-remap.sh - pixel gate: the knot after a surface remap and at 6 h.
#
#   tools/linux/measure/knot-remap.sh [artifact-dir]
#
# Renders the rest deck three times through the GL harness (tools/linux/v5-shot.sh,
# QQuickRenderControl, Arc B580, no surface on any monitor):
#
#   t0     tick 12.3, no remap
#   remap  tick 12.3, hostVisible false -> true before the frame
#   6h     tick 21600 (six hours of wall clock on the shader uniform)
#
# and requires the knot box (centre 1280,550, 600 x 560) in all three to agree
# within 3 percent on mean luma, with the knot actually lit (lit>60 above 1000).
#
# What this cannot show: the live loss itself. Qt drops the layer texture when
# the layer surface is unmapped, and QQuickRenderControl never unmaps one, so
# the base commit renders all three frames fine and only tst_knot_remap.qml
# (the state machine) is red on it. This script is the anti-regression half:
# it proves the fix does not change what the pixel path draws at t0, after the
# remap seam, or after a wrapped shader clock.
set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../../.." && pwd -P)
V5=$root/nexuslink.hud/v5
art=${1:-${TMPDIR:-/tmp}/knot-remap}
mkdir -p "$art" || exit 3
art=$(cd -- "$art" && pwd -P)
tmp=$(mktemp -d "$V5/verify/knot-remap.XXXXXX") || exit 3
trap 'rm -rf -- "$tmp"' EXIT

# scenes are sed edits of the shipped rest deck, so the composition and every
# fixture stay the deck's own (VIEWSTATE/FINDSTATE stay at rest).
mk() { # mk <name> <tick> <remap: 0|1>
    local out=$tmp/$1.qml
    # the scene sits outside the tree, so the deck's relative imports are
    # rewritten to the tree's own directories (same files, no copy)
    sed -e "s/tick: 12.3/tick: $2/" \
        -e "s|\"../kit\"|\"file://$V5/kit\"|" \
        -e "s|\"../live\"|\"file://$V5/live\"|" \
        "$V5/verify/deck.qml" > "$out"
    if [ "$3" = 1 ]; then
        # the seam DeckV5 wires from the host window, driven synchronously so
        # the single rendered frame is the post-remap state
        sed -i "s|anchors.fill: parent|anchors.fill: parent\n        Component.onCompleted: { hostVisible = false; hostVisible = true }|" "$out"
    fi
    printf '%s' "$out"
}

fail=0
for spec in "t0 12.3 0" "remap 12.3 1" "6h 21600 0"; do
    set -- $spec
    name=$1 tick=$2 rem=$3
    scene=$(mk "$name" "$tick" "$rem") || { echo "knot-remap: scene build failed for $name"; exit 3; }
    echo "knot-remap: render $name (tick $tick, remap $rem)"
    env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE DISPLAY=${DISPLAY:-:0} \
        "$root/tools/linux/v5-shot.sh" "$scene" "$art/$name.png" >"$art/$name.log" 2>&1
    rc=$?
    tail -n 1 "$art/$name.log"
    [ "$rc" -eq 0 ] || { echo "knot-remap: FAIL render $name rc=$rc"; fail=1; }
done
[ "$fail" -eq 0 ] || exit 1

python3 - "$art" <<'PY' || exit 1
import sys
from PIL import Image
import numpy as np

art = sys.argv[1]
X, Y, W, H = 1280, 550, 600, 560
box = (Y - H // 2, Y + H // 2, X - W // 2, X + W // 2)

def read(name):
    a = np.asarray(Image.open(f"{art}/{name}.png").convert("RGB"), dtype=np.float32).mean(axis=2)
    return a[box[0]:box[1], box[2]:box[3]]

ref = read("t0")
rows = []
ok = True
for name in ("t0", "remap", "6h"):
    r = read(name)
    mean = float(r.mean())
    lit = int((r > 60).sum())
    dev = 0.0 if name == "t0" else abs(mean - float(ref.mean())) / float(ref.mean()) * 100.0
    good = lit > 1000 and dev <= 3.0
    ok = ok and good
    rows.append((name, mean, int(r.max()), lit, dev, good))

print("KNOT-REMAP  state  mean  max  lit>60  dev%  verdict")
for name, mean, mx, lit, dev, good in rows:
    print(f"KNOT-REMAP  {name:6s} {mean:6.2f} {mx:4d} {lit:7d} {dev:5.2f}  {'PASS' if good else 'FAIL'}")
print("KNOT-REMAP: " + ("PASS" if ok else "FAIL") + " (limit: lit>60 above 1000, mean within 3 percent of t0)")
sys.exit(0 if ok else 1)
PY
