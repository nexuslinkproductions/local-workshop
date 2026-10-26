#!/usr/bin/env bash
# polish-stills.sh - the RENDERED half of the POPUP-POLISH gate.
#
#   tools/mac/polish-stills.sh [outdir]
#
# Renders nexuslink.hud/v5/verify/polish-stills.qml once per state through
# tools/qml-shot.sh (rhi + Metal, the only mode where the FocusDim blur and the
# glyph MultiEffects actually run on this box) and then checks three things in
# the frames:
#
#   * every launcher tile keeps at least KEEP of the lit pixels it had at rest,
#     so an icon that vanishes behind a popup fails here (this is the rendered
#     half of the icon fix: measured before it, tile 4 went to 0 lit pixels with
#     a popup open)
#   * every deck widget rect is identical in every state
#   * every tile keeps its place inside the launcher band (the focus stage scales
#     by design, so deck coordinates of a dimmed tile move; band coordinates do
#     not)
#
# Default outdir /tmp/polish-stills. Exit 0 pass, 1 a frame failed, 2 toolchain.
set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
qmlscene=$root/nexuslink.hud/v5/verify/polish-stills.qml
shot=$root/tools/qml-shot.sh
py=${HUD_PY:-python3}

out=${1:-/tmp/polish-stills}
states="rest crew agents mac storage find closed"

for f in "$shot" "$qmlscene"; do
    [ -e "$f" ] || { echo "error: missing $f" >&2; exit 2; }
done
"$py" -c 'import PIL' 2>/dev/null || { echo "error: $py has no PIL" >&2; exit 2; }

rm -rf -- "$out" && mkdir -p -- "$out" || exit 2
lines=$out/lines.txt
: > "$lines"

for s in $states; do
    # QML_XHR_ALLOW_FILE_READ: the page reads the real apps.json, never a copy.
    QML_XHR_ALLOW_FILE_READ=1 QML_SHOT_DELAY=${QML_SHOT_DELAY:-1400} \
        HUD_QUICK_BACKEND=rhi "$shot" "$qmlscene" "$out/$s.png" 2560 1440 \
        > "$out/$s.shot-line" 2> "$out/$s.log"
    if [ ! -s "$out/$s.png" ]; then
        echo "error: $s render failed, see $out/$s.log" >&2
        exit 2
    fi
    grep -E '^(qml: )?(ICONBOX|CORNERBOX|RECT|POLISH_STILLS)' "$out/$s.log" \
        | sed "s/^qml: //; s/^/$s /" >> "$lines"
    sed "s/^/$s /" "$out/$s.shot-line" >> "$out/shot-lines.txt"
    printf 'rendered %-8s %s\n' "$s" "$(sed -n 's/.*api=\([a-z]*\).*image=\([0-9x]*\).*/\1 \2/p' "$out/$s.shot-line")"
done

"$py" - "$out" <<'PY'
import sys
from pathlib import Path
from PIL import Image

out = Path(sys.argv[1])
states = "rest crew agents mac storage find closed".split()
LIT_MIN = 26        # a pixel is lit above this max channel (same as icons-rest)
CORR_MIN = 0.75     # shape correlation against the rest frame, per tile and control

boxes = {}          # state -> [(ax, ay, w, h, bandx, bandy, id)]
corners = {}        # state -> [(ax, ay, w, h, label)]
rects = {}          # state -> {name: (x, y, w, h)}
for line in (out / "lines.txt").read_text().splitlines():
    f = line.split()
    if len(f) < 7:
        continue
    state, kind = f[0], f[1]
    if kind == "ICONBOX":
        # state ICONBOX index ax ay w h bandx bandy id
        boxes.setdefault(state, []).append(
            (int(f[3]), int(f[4]), int(f[5]), int(f[6]), int(f[7]), int(f[8]),
             f[9] if len(f) > 9 else "?"))
    elif kind == "CORNERBOX":
        # state CORNERBOX index ax ay w h label
        corners.setdefault(state, []).append(
            (int(f[3]), int(f[4]), int(f[5]), int(f[6]), f[7] if len(f) > 7 else "?"))
    elif kind == "RECT":
        rects.setdefault(state, {})[f[2]] = (int(f[3]), int(f[4]), int(f[5]), int(f[6]))

if "rest" not in boxes or not boxes["rest"]:
    print("POLISH_STILLS FAILED: no ICONBOX lines in the rest frame")
    sys.exit(1)


def lit(im, box):
    px = im.load()
    ax, ay, w, h = box[:4]
    n = 0
    for y in range(ay, ay + h):
        for x in range(ax, ax + w):
            r, g, b = px[x, y][:3]
            if max(r, g, b) >= LIT_MIN:
                n += 1
    return n


def shape(im, box):
    """The box as a luma vector, cropped identically for every state.

    The stored box is (left, top, width, height), not a crop rectangle.
    """
    ax, ay, w, h = box[:4]
    return list(im.crop((ax, ay, ax + w, ay + h)).convert("L").getdata())


def corr(a, b):
    """Pearson correlation of two equally sized luma vectors.

    A glyph that is still drawn keeps its shape under the focus dim and the 10 px
    blur, so it correlates with the rest frame (measured 0.94 to 0.99 on this
    deck). A glyph that drew nothing comes back as flat background and lands at
    0.2 to 0.3. Unlike a lit-pixel count this is immune to how much the popup
    dims the frame, which is what made a brightness threshold report a false
    failure on the corner band.
    """
    n = len(a)
    if n == 0:
        return 0.0
    ma = sum(a) / float(n)
    mb = sum(b) / float(n)
    va = sum((x - ma) ** 2 for x in a) ** 0.5
    vb = sum((y - mb) ** 2 for y in b) ** 0.5
    if va == 0 or vb == 0:
        return 0.0
    return sum((x - ma) * (y - mb) for x, y in zip(a, b)) / (va * vb)


imgs = {s: Image.open(out / (s + ".png")).convert("RGB") for s in states}
base = [lit(imgs["rest"], b) for b in boxes["rest"]]
bad = []

for i, box in enumerate(boxes["rest"]):
    row = ["%s:%d" % ("rest", base[i])]
    for s in states[1:]:
        mine = [b for b in boxes.get(s, []) if b[6] == box[6]]
        if not mine:
            continue
        n = lit(imgs[s], mine[0])
        r = corr(shape(imgs["rest"], box), shape(imgs[s], mine[0]))
        row.append("%s:%d/%.2f" % (s, n, r))
        if base[i] >= 40 and r < CORR_MIN:
            bad.append("tile %d (%s) is not drawn in %s: shape correlation %.2f"
                       % (i, box[6], s, r))
    print("POLISH_ICONS tile %2d %-10s %s" % (i, box[6], "  ".join(row)))

# the five corner controls (chief, all apps, capture, ocr, power). Missing from
# the tile scan above, and the place the sibling effect was still eating glyphs.
# While Find is open the cluster is hidden by design (DeckView: shown && !findOpen),
# so that state is not graded here.
if corners.get("rest"):
    for i, box in enumerate(corners["rest"]):
        base_c = lit(imgs["rest"], box)
        row = ["rest:%d" % base_c]
        for s in states[1:]:
            if s == "find":
                continue
            mine = [b for b in corners.get(s, []) if b[4] == box[4]]
            if not mine:
                continue
            n = lit(imgs[s], mine[0])
            r = corr(shape(imgs["rest"], box), shape(imgs[s], mine[0]))
            row.append("%s:%d/%.2f" % (s, n, r))
            if base_c >= 40 and r < CORR_MIN:
                bad.append("corner control %s is not drawn in %s: shape correlation %.2f"
                           % (box[4], s, r))
        print("POLISH_CORNERS %-8s %s" % (box[4], "  ".join(row)))

# the widget layout rects must be identical in every state
for s in states:
    if rects.get(s) and rects[s] != rects["rest"]:
        for k, v in rects[s].items():
            if rects["rest"].get(k) != v:
                bad.append("rect %s moves in %s: %s -> %s" % (k, s, rects["rest"].get(k), v))

# and the tiles must not move inside their band either: band coordinates are a
# second, transform independent answer to "did the launcher move"
for s in states:
    mine = {b[6]: (b[4], b[5]) for b in boxes.get(s, [])}
    for b in boxes["rest"]:
        if b[6] in mine and mine[b[6]] != (b[4], b[5]):
            bad.append("tile %s moves inside the band in %s: %s -> %s"
                       % (b[6], s, (b[4], b[5]), mine[b[6]]))

print("POLISH_RECTS " + " ".join("%s=%s" % (k, v) for k, v in sorted(rects["rest"].items())))
if bad:
    print("POLISH_STILLS FAILED")
    for b in bad:
        print("  " + b)
    sys.exit(1)
print("POLISH_STILLS ok: %d tiles and %d corner controls hold in %d states, "
      "every widget rect is identical"
      % (len(boxes["rest"]), len(corners.get("rest", [])), len(states)))
PY
