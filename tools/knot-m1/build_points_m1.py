"""Build the knot point asset for the live HUD from the logo raster.

The logo is ground truth. Every dot is sampled INSIDE the strokes of
mask4096.png (the 4096 px raster of the untouched SVG) on a jittered hex
lattice; size and luma come from the signed distance field. Nothing is
re-traced, symmetrised or re-shaped.

M1 "mark-sampled dust", LEVELLED: the whole mark rotated one rigid -1.363 deg
(the artwork's own recorded tilt, +1.36 in the sampler below) so it stands
upright. Same maths as hud-candidates/knot-r4/src/build.py, M1 branch, so the
port is the same mark the prototype measured (IoU 0.973).

8 floats per dot, one instanced quad per dot in the shader:
    x, y      canvas px, 1200 canvas, mark 1000 px tall, 16 bit each
    radius    dot radius in canvas px, 0..2, 8 bit
    alpha     edge fade at rest, 0..1, 8 bit (carried, the shader lights with
              luma; kept so a later tune has the field)
    luma      rest brightness 0.62..1.00, 8 bit
    core      core colour mix 0..1, 8 bit
    phase     polar angle about the mark centroid, 0..1 loop, 16 bit
    pad       0

Packed as 3 texels per dot into an RGB PNG (Qt uploads it once, see
nexuslink.hud/v5/live/KnotSwarm.qml). Rerun:

    /usr/bin/python3 tools/knot-m1/build_points_m1.py

Writes nexuslink.hud/v5/live/shaders/knot-m1.png and knot-m1.meta.json, plus
knot-m1-mask1200.png (the coverage the measurement compares against).
"""
import hashlib
import json
import math
import os

import numpy as np
from PIL import Image
from scipy.ndimage import distance_transform_edt, map_coordinates

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
OUT = os.path.join(ROOT, 'nexuslink.hud', 'v5', 'live', 'shaders')

MASK = os.path.join(HERE, 'mask4096.png')
CAN = 1200                            # canvas the dots are baked in
SS = 2                                # supersample used to build the SDF
G = CAN * SS
MARK_H = 1000.0                       # mark height inside the canvas
C = np.array([CAN / 2.0, CAN / 2.0])  # breath and jitter centre
LEV_DEG = 1.36                        # levelled: one rigid rotation of the mark
SPACING = 2.0                         # hex lattice pitch, canvas px
TEX_WIDTH = 2048
TEXEL_STRIDE = 3                      # texels per dot
RNG = np.random.default_rng(20261024)


def load_mask():
    m = np.asarray(Image.open(MASK), dtype=np.float32) / 255.0
    ys, xs = np.nonzero(m > 0.5)
    return m, np.array([xs.mean(), ys.mean()]), float(ys.max() - ys.min() + 1)


def sampler(mask, c_mask, k):
    """canvas px -> mask sample, with the mark centred and one rigid rotation."""
    a = math.radians(LEV_DEG)
    rot = np.array([[math.cos(a), -math.sin(a)], [math.sin(a), math.cos(a)]])

    def f(p):
        d = (p - C) * k
        m = d @ rot + c_mask
        return map_coordinates(mask, [m[:, 1] - 0.5, m[:, 0] - 0.5], order=1, mode='constant')

    return f


def edge_fade(sdf, w):
    f = np.clip(sdf / w, 0, 1)
    return f * f * (3 - 2 * f)


def quant16(v, span):
    q = np.clip(np.round(v / span * 65535.0), 0, 65535).astype(np.int32)
    return q


def main():
    mask, c_mask, h = load_mask()
    k = h / MARK_H
    smp = sampler(mask, c_mask, k)
    gy, gx = np.mgrid[0:G, 0:G]
    grid = np.c_[((gx + 0.5) / SS).ravel(), ((gy + 0.5) / SS).ravel()]
    cov = smp(grid).reshape(G, G).astype(np.float32)
    inside = cov > 0.5
    assert inside.sum() > 100000, 'thin mask'
    sdf = distance_transform_edt(inside) / SS
    halfw = float(np.percentile(sdf[inside], 95))
    cov12 = cov.reshape(CAN, SS, CAN, SS).mean(axis=(1, 3))

    # hex lattice, jittered by 0.55 px: gap free and clump free by construction
    bb = np.nonzero(inside.any(1))[0]
    bbx = np.nonzero(inside.any(0))[0]
    y0, y1 = bb[0] / SS, (bb[-1] + 1) / SS
    x0, x1 = bbx[0] / SS, (bbx[-1] + 1) / SS
    rows_ = []
    for i, y in enumerate(np.arange(y0, y1, SPACING * 0.8660254)):
        xs = np.arange(x0 + (i % 2) * SPACING / 2, x1, SPACING)
        rows_.append(np.c_[xs, np.full(len(xs), y)])
    cand = np.vstack(rows_)
    cand = cand + RNG.uniform(-0.55, 0.55, cand.shape)
    s_c = map_coordinates(sdf, [cand[:, 1] * SS, cand[:, 0] * SS], order=1)
    keep = s_c > 0.75
    pd, sd = cand[keep], s_c[keep]
    fw = min(4.0, 0.12 * halfw)
    al = edge_fade(sd, fw)
    live = al > 0.05
    pd, sd, al = pd[live], sd[live], al[live]

    rad = (0.70 * SPACING - 0.02) * (0.72 + 0.28 * al)
    lum = 0.62 + 0.38 * np.clip(sd / max(halfw, 1e-6), 0, 1)
    core = np.clip(sd / max(halfw * 0.85, 1e-6), 0, 1)
    core = np.maximum(core, 1.0 - 2.0 * al)
    ang = np.mod(np.arctan2(pd[:, 1] - pd[:, 1].mean(), pd[:, 0] - pd[:, 0].mean())
                 / (2 * np.pi), 1.0)
    pts = np.c_[pd[:, 0], pd[:, 1], rad, al, lum, core, ang, np.zeros(len(pd))]

    # 4 texels per dot: (x16 | y_high), (y_low | r | a), (luma | core | phase_high),
    # (phase_low | pad | pad)
    n = len(pts)
    tex = np.zeros((n * 4, 3), dtype=np.uint8)
    x16 = quant16(pts[:, 0], CAN)
    y16 = quant16(pts[:, 1], CAN)
    p16 = quant16(pts[:, 6], 1.0)
    tex[0::4, 0] = x16 >> 8
    tex[0::4, 1] = x16 & 255
    tex[0::4, 2] = y16 >> 8
    tex[1::4, 0] = y16 & 255
    tex[1::4, 1] = np.clip(np.round(pts[:, 2] / 2.0 * 255.0), 0, 255)
    tex[1::4, 2] = np.clip(np.round(pts[:, 3] * 255.0), 0, 255)
    tex[2::4, 0] = np.clip(np.round(pts[:, 4] * 255.0), 0, 255)
    tex[2::4, 1] = np.clip(np.round(pts[:, 5] * 255.0), 0, 255)
    tex[2::4, 2] = p16 >> 8
    tex[3::4, 0] = p16 & 255

    rows = int(math.ceil(len(tex) / TEX_WIDTH))
    img = np.zeros((rows * TEX_WIDTH, 3), dtype=np.uint8)
    img[:len(tex)] = tex
    img = img.reshape(rows, TEX_WIDTH, 3)

    ys_, xs_ = np.nonzero(inside)
    cx_px = float(pd[:, 0].mean())
    cy_px = float(pd[:, 1].mean())
    meta = dict(
        method='m1', variant='levelled', lev_deg=LEV_DEG,
        dots=int(n), texel_stride=4, tex_width=TEX_WIDTH, tex_rows=rows,
        canvas=CAN, mark_h=MARK_H, halfw_px=round(halfw, 2),
        mask_px=int(inside.sum()),
        centroid=dict(x=round(cx_px, 3), y=round(cy_px, 3)),
        bbox=dict(
            x0=round(float(pd[:, 0].min()), 3), x1=round(float(pd[:, 0].max()), 3),
            y0=round(float(pd[:, 1].min()), 3), y1=round(float(pd[:, 1].max()), 3)),
        radius_px=[round(float(rad.min()), 3), round(float(rad.max()), 3)],
        lattice_px=SPACING, core='#cfe4ff', falloff='#8fd8e8', bg='#04070f')

    png = os.path.join(OUT, 'knot-m1.png')
    Image.fromarray(img).save(png, optimize=True)
    ref = os.path.join(HERE, 'knot-m1-mask1200.png')
    Image.fromarray(((cov12 > 0.5) * 255).astype(np.uint8)).save(ref, optimize=True)
    meta['sha256_png'] = hashlib.sha256(open(png, 'rb').read()).hexdigest()
    json.dump(meta, open(os.path.join(OUT, 'knot-m1.meta.json'), 'w'), indent=1)

    if not (50000 <= n <= 58000):
        raise SystemExit('dot count out of range: %d' % n)
    print(json.dumps({k_: meta[k_] for k_ in
                      ('dots', 'tex_rows', 'centroid', 'bbox', 'halfw_px', 'sha256_png')}))
    print('wrote', png, os.path.getsize(png), 'bytes')


if __name__ == '__main__':
    main()
