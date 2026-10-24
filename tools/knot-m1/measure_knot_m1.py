"""Acceptance measurements for KNOT-M1-LIVE, read back from rendered pixels only.

Nothing here trusts the shader or the builder: every number comes from the PNG
frames that tools/knot-m1/render-stills.sh wrote (1200 canvas, mark 1000 px
tall, the prototype's own geometry) and the reference mask the builder emitted
from the same raster.

Thresholds and definitions are the prototype's (hud-candidates/knot-r4/src/
checks.py) so the numbers are comparable with the 0.973 it measured:
  silhouette   30 percent of peak luma, then a 3 x 3 binary closing
  speck        a connected silhouette component smaller than 12 px
  drift        max |frame centroid - mean centroid| / 1200 * 100
  breath       max |frame bbox / mean bbox - 1| * 100
  frame delta  max abs difference of 8 x 8 block means (and raw per pixel)
  colour       lit = luma > 40; sat > 0.45 px count; hue outside 190..235 px

Rerun:  tools/knot-m1/render-stills.sh && /usr/bin/python3 tools/knot-m1/measure_knot_m1.py
"""
import json
import os
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import binary_closing, label

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SHADERS = os.path.join(ROOT, 'nexuslink.hud', 'v5', 'live', 'shaders')
CAN = 1200
SPEC_THR = 0.30
SPECK_PX = 12
STILLS = (0.0, 2.75, 5.5, 9.0)
STEP_S = 1.0 / 24.0


def frame_path(d, t):
    s = ('%07.4f' % t)
    return os.path.join(d, 'knot-m1-t%s.png' % s)


def L(path):
    """frame -> 1200 x 1200 luma, the render is 2400 at devicePixelRatio 2."""
    im = Image.open(path).convert('L')
    if im.size != (CAN, CAN):
        im = im.resize((CAN, CAN), Image.BOX)
    return np.asarray(im, dtype=np.float32)


def sil_of(im, thr=SPEC_THR):
    return binary_closing(im > thr * float(im.max()), np.ones((3, 3), bool))


def colour_stats(paths):
    bad_s = bad_h = 0
    peak = 0.0
    for p in paths:
        im = Image.open(p).convert('RGB')
        if im.size != (CAN, CAN):
            im = im.resize((CAN, CAN), Image.BOX)
        a = np.asarray(im, dtype=np.float32) / 255.0
        mx = a.max(2)
        mn = a.min(2)
        d = mx - mn
        lum = mx * 255.0
        s = np.where(mx > 1e-6, d / np.maximum(mx, 1e-6), 0.0)
        r, g, b = a[..., 0], a[..., 1], a[..., 2]
        h = np.zeros_like(mx)
        m = d > 1e-6
        i = m & (mx == r)
        h[i] = np.mod(60 * ((g - b) / np.maximum(d, 1e-6))[i], 360)
        i = m & (mx == g)
        h[i] = (60 * ((b - r) / np.maximum(d, 1e-6)) + 120)[i]
        i = m & (mx == b)
        h[i] = (60 * ((r - g) / np.maximum(d, 1e-6)) + 240)[i]
        lit = lum > 40
        bad_s += int((lit & (s > 0.45)).sum())
        bad_h += int((lit & ((h < 190) | (h > 235))).sum())
        peak = max(peak, float(lum.max()))
    return bad_s, bad_h, peak


def main():
    d = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.environ.get('TMPDIR', '/tmp'), 'knot-m1-stills')
    d = os.path.abspath(d.replace('file://', ''))
    meta = json.load(open(os.path.join(SHADERS, 'knot-m1.meta.json')))
    mask = np.asarray(Image.open(os.path.join(HERE, 'knot-m1-mask1200.png'))) > 127

    files = sorted(f for f in os.listdir(d) if f.startswith('knot-m1-t') and f.endswith('.png'))
    if not files:
        raise SystemExit('no frames in %s' % d)

    iou = {}
    for t in STILLS:
        im = L(frame_path(d, t))
        s = sil_of(im)
        iou['%.2f' % t] = round(float((s & mask).sum()) / float((s | mask).sum()), 4)

    cens, specks, sizes, bright = [], [], [], []
    delta_raw, delta_blk = [], []
    prev = prevb = None
    for f in files:
        im = L(os.path.join(d, f))
        b = im.reshape(CAN // 8, 8, CAN // 8, 8).mean(axis=(1, 3))
        if prev is not None:
            delta_raw.append(float(np.abs(im - prev).max()) / 255.0 * 100.0)
            delta_blk.append(float(np.abs(b - prevb).max()) / 255.0 * 100.0)
        prev, prevb = im, b
        s = sil_of(im)
        ys, xs = np.nonzero(s)
        if len(xs):
            cens.append((xs.mean(), ys.mean()))
            sizes.append((xs.max() - xs.min() + 1, ys.max() - ys.min() + 1))
        lb, _ = label(s)
        specks.append(int((np.bincount(lb.ravel())[1:] < SPECK_PX).sum()))
        bright.append(np.unravel_index(int(np.argmax(im)), im.shape))

    cens = np.array(cens)
    drift = float(np.abs(cens - cens.mean(0)).max()) / CAN * 100.0
    sz = np.array(sizes, dtype=np.float32)
    breath = float(np.abs(sz / sz.mean(0) - 1).max()) * 100.0
    run = best = 1
    for a, b in zip(bright, bright[1:]):
        run = run + 1 if (abs(a[0] - b[0]) <= 3 and abs(a[1] - b[1]) <= 3) else 1
        best = max(best, run)
    bs, bh, peak = colour_stats([frame_path(d, t) for t in STILLS])

    out = dict(
        frames=len(files),
        dots=meta['dots'],
        tex=dict(width=meta['tex_width'], rows=meta['tex_rows'],
                 stride=meta['texel_stride']),
        iou=iou,
        iou_min=min(iou.values()),
        mask_px=int(mask.sum()),
        centroid_drift_pct=round(drift, 3),
        specks_max=max(specks),
        breath_size_pct=round(breath, 2),
        bbox_h_px=[int(sz[:, 1].min()), int(sz[:, 1].max())],
        bbox_w_px=[int(sz[:, 0].min()), int(sz[:, 0].max())],
        frame_delta_blk_pct=round(max(delta_blk), 2),
        frame_delta_raw_pct=round(max(delta_raw), 2),
        sat_gt_045_px=bs,
        hue_out_190_235_px=bh,
        peak_luma=round(peak, 1),
        brightest_dwell_s=round(best * STEP_S, 2),
        frame_step_s=STEP_S,
        render_px=1200,
        peak_centroid_px=[round(float(cens[:, 0].mean()), 2), round(float(cens[:, 1].mean()), 2)],
    )

    checks = {
        'iou t0 >= 0.97': iou['0.00'] >= 0.97,
        'iou crest 2.75 >= 0.97': iou['2.75'] >= 0.97,
        'specks < 20': max(specks) < 20,
        'hue out of 190..235 == 0': bh == 0,
        'breath size <= 1 pct': breath <= 1.0,
        'centroid drift < 0.5 pct': drift < 0.5,
        'frame delta 8x8 <= 6 pct': max(delta_blk) <= 6.0,
    }
    out['checks'] = {k: bool(v) for k, v in checks.items()}
    out['pass'] = all(checks.values())
    json.dump(out, open(os.path.join(HERE, 'measure.json'), 'w'), indent=1)
    print(json.dumps(out, indent=1))
    return 0 if out['pass'] else 1


if __name__ == '__main__':
    sys.exit(main())
