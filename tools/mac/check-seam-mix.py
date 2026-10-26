#!/usr/bin/env python3
"""check-seam-mix - prove a mid-transition still is really two cards, not one.

The quest seam is a ShaderEffect, so the only honest check on this box is the
frame itself. For each seam still (rendered at half the transition window) this
compares the card box against the two rest frames it sits between:

    seam-scanline.png    at-1.png  -> at-2.png  (ScanlineReveal)
    seam-datacolumn.png  at-2.png  -> at-3.png  (DataColumnWipe)
    seam-holo.png        at-3.png  -> at-4.png  (HologramFlicker)

A frame that shows only the old card, or only the new one, is a failed seam: the
shader stayed at 0 or 1, or the old layer never got captured. So each seam must
pass three assertions on the card box (2060, 84, 420 x 154):

  mix     between 15 and 85 percent of pixels are closer to one layer than the
          other: a real spatial mix, neither card alone
  split   at least 12 percent of pixels are closer to the OLD layer, and at
          least 12 percent closer to the NEW one
  moved   the seam differs from every pixel-identical blend of nothing special:
          mean abs difference to each layer is over 1.5 levels

Usage: tools/mac/check-seam-mix.py <stills-dir>    (needs PIL and numpy;
run it with a python3 that has them, render-quests-live.sh picks one)
Exit 0 pass, 1 a seam failed, 2 missing input.
"""
import os
import sys

try:
    from PIL import Image
    import numpy as np
except Exception as exc:                # noqa: BLE001
    print("error: needs PIL and numpy: %s" % exc, file=sys.stderr)
    sys.exit(2)

BOX = (2060, 84, 2480, 238)             # the card, deck pixels
PAIRS = [
    ("seam-scanline", "at-1", "at-2"),
    ("seam-datacolumn", "at-2", "at-3"),
    ("seam-holo", "at-3", "at-4"),
]


def card(path):
    im = Image.open(path).convert("RGB")
    return np.asarray(im.crop(BOX), dtype=np.int16)


def main(argv):
    if len(argv) < 2:
        print("usage: check-seam-mix.py <stills-dir>", file=sys.stderr)
        return 2
    out = argv[1]
    fail = 0
    for seam, old, new in PAIRS:
        paths = [os.path.join(out, n + ".png") for n in (seam, old, new)]
        missing = [p for p in paths if not os.path.isfile(p)]
        if missing:
            print("SKIP %-18s missing %s" % (seam, ", ".join(missing)))
            fail = 1
            continue
        s, a, b = card(paths[0]), card(paths[1]), card(paths[2])
        # Only the pixels where the two cards actually differ can say which
        # layer the seam shows: the card has no fill, so most of the box is the
        # same black in all three frames and would otherwise count as "new".
        informative = np.abs(a - b).max(axis=2) > 8
        n = int(informative.sum())
        if n < 200:
            print("FAIL %-18s only %d pixels differ between the two cards"
                  % (seam, n))
            fail = 1
            continue
        da = np.abs(s - a).mean(axis=2)[informative]
        db = np.abs(s - b).mean(axis=2)[informative]
        old_px = float((da < db).mean())
        new_px = 1.0 - old_px
        moved = float(min(da.mean(), db.mean()))
        ys, xs = np.nonzero(informative)
        row_mask = np.zeros(a.shape[0])
        for y in np.unique(ys):
            sel = ys == y
            row_mask[y] = float((da[sel] < db[sel]).mean()) if sel.any() else 0.5
        rows_old = int((row_mask > 0.5).sum())
        rows_new = int(a.shape[0]) - rows_old
        col_mask = np.zeros(a.shape[1])
        for x in np.unique(xs):
            sel = xs == x
            col_mask[x] = float((da[sel] < db[sel]).mean()) if sel.any() else 0.5
        cols_old = int((col_mask > 0.5).sum())
        cols_new = int(a.shape[1]) - cols_old
        ok = (0.15 <= old_px <= 0.85) and old_px >= 0.12 and new_px >= 0.12 and moved > 1.5
        print("%-4s %-18s old=%.0f%% new=%.0f%% informative=%d rows=%d/%d cols=%d/%d meanAdiff=%s"
              % ("ok" if ok else "FAIL", seam, old_px * 100, new_px * 100, n,
                 rows_old, rows_new, cols_old, cols_new,
                 "%.2f" % moved))
        if not ok:
            fail = 1
    print()
    if fail:
        print("RESULT: FAIL (a seam still is one card, not two)")
        return 1
    print("RESULT: PASS (every seam still is a spatial mix of the two cards)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
