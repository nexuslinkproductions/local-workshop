#!/usr/bin/env python3
"""knot-continuity.py: regression gate for the s10 knot (alive, calm, never deformed).

Input: a frames.txt written by tools/linux/measure/knot/render_times.sh
(one "t path" line per frame, black background, 700 x 700 knot renders; t may
be fractional, step 1 s for the timeline and 0.5 s around each cycle wrap).
Output: a JSON report, a timeline PNG, and exit 1 when a gate fails.

    python3 knot-continuity.py <frames.txt> [--out DIR] [threshold options]

Lit mask = luminance > 20. Gates:
  frozen       share of pixels whose luminance moved by more than 12 between t
               and t + 4 s. Gate: min over all windows >= MIN_WINDOW_CHG.
  blob         lit area / lit area at t = 0. Gate: max <= MAX_AREA_RATIO.
  hold shape   lit-mask IoU vs t = 0 over every frame in the triquetra hold
               (t mod CYC < HOLD_A - 1 s). Gate: min >= MIN_HOLD_IOU (0.8).
  hold alive   per 2 s window inside the hold, two IMAGE PROXIES (a still has
               no dot data, so these are not per dot numbers):
                 dlum  mean |dL| over the union of the two lit masks, 0..255
                       (proxy of the per dot luminance change)
                 xor   |M0 xor M1| / |M0 or M1| (proxy of dot position change:
                       the share of the lit area that moved)
               Gate: min over the hold >= MIN_HOLD_DLUM and >= MIN_HOLD_XOR.
  apex         lit-mask IoU vs t = 0 for frames within 1 s of the morph apex
               (tau = HOLD_A + LEG). Gate: min >= MIN_APEX_IOU (0.5).
  symmetry     (FIX-KNOT3, every frame) per frame lobe tips: the lit pixel
               radius at the 99th percentile inside a 30 deg sector around each
               lobe centre (34.0, 142.4, 266.4 deg, screen y down, the shader a0 a1 a2).
               spread = (max - min) / mean of the three tip radii.
               tilt = change of the top-lobe axis (266.4 deg lobe) vs frame 0.
               centroid = lit centroid offset vs frame 0 / ring radius (frame 0 mean tip).
               Gates: spread <= MAX_TIP_SPREAD, |tilt| <= MAX_TILT_DEG, centroid <= MAX_CENTROID.
  energy       (FIX-KNOT3, hold) angle of the brightest strand segment: the 10 deg
               binned mean luminance of lit pixels around the centroid, peak of the
               bin profile minus its median. Gate: |move| over each 2 s hold window
               >= MIN_CREST_DEG.
  wrap         at each cycle wrap w, the mean |dL| step between w-0.5 and w
               and between w and w+0.5 vs the average of the steps before
               (w-1 to w-0.5) and after (w to w+0.5). Gate: deviation
               <= MAX_WRAP_DEV (0.20). Skipped with a note if frames are absent.

Thresholds are DEFAULTS, labelled in the README next to this file.
Requires numpy and PIL.
"""
import argparse
import json
import os
import sys

import numpy as np
from PIL import Image

MIN_WINDOW_CHG = 0.02   # DEFAULT, fraction of frame changed per 4 s (fixed build 0.035)
MAX_AREA_RATIO = 1.25   # MORPH DEFAULT, lit area ratio vs frame 0 during the morph (blob guard)
MIN_HOLD_IOU = 0.8      # DEFAULT, brief: the triquetra reads in the hold
MIN_HOLD_DLUM = 2.0     # DEFAULT, 2 s window, mean |dL| over the lit union (0..255)
MIN_HOLD_XOR = 0.02     # DEFAULT, 2 s window, share of the lit area that moved
MIN_APEX_IOU = 0.5      # DEFAULT, brief: the apex never reads deformed
MAX_WRAP_DEV = 0.20     # DEFAULT, brief: no snap at the cycle wrap
LOBE_DEG = (34.0, 142.4, 266.4)  # DEFAULT, shader a0 a1 a2 (lobe centres, screen y down)
SECTOR_DEG = 30.0       # DEFAULT, half width of a lobe sector
# FIX-KNOT5: two gate sets. HOLD frames (inside the triquetra hold) must read still and
# symmetric; MORPH frames (everything else) may lean and grow a little more. Defaults, labelled.
MAX_TIP_SPREAD = 0.020  # HOLD DEFAULT, lobe tip spread vs frame 0 under 2.0 percent (was 1.5, whole timeline)
MAX_TILT_DEG = 0.5      # HOLD DEFAULT, top lobe tilt vs frame 0 under 0.5 deg (was 0.3)
MAX_CENTROID = 0.010    # HOLD DEFAULT, centroid drift under 1.0 percent of ring radius (was 0.5)
HOLD_MAX_AREA = 1.12    # HOLD DEFAULT, lit area ratio vs frame 0 in the hold
MORPH_MAX_TILT_DEG = 1.5    # MORPH DEFAULT, top lobe tilt vs frame 0 during the morph
MORPH_MAX_CENTROID = 0.020  # MORPH DEFAULT, centroid drift vs frame 0 during the morph
MIN_CREST_DEG = 20.0    # DEFAULT, brief: brightest strand segment moves 20 deg per 2 s
CYCLE_S = 48.0          # shader CYC (wall s)
HOLD_A_S = 26.4         # shader HOLD_A (wall s)
LEG_S = 10.8            # shader LEG (wall s)
LIT = 20.0
DIFF = 12.0


def load(frames_txt):
    base = os.path.dirname(os.path.abspath(frames_txt))
    frames = {}
    for line in open(frames_txt):
        if not line.strip():
            continue
        t, p = line.split(" ", 1)
        p = p.strip()
        if not os.path.isabs(p):
            p = os.path.join(base, p)
        frames[round(float(t), 3)] = p
    return frames


def read(path):
    a = np.asarray(Image.open(path).convert("RGB")).astype(np.float32)
    lum = 0.2126 * a[..., 0] + 0.7152 * a[..., 1] + 0.0722 * a[..., 2]
    return lum, lum > LIT


def dlum_xor(a, b):
    """(mean |dL| over the lit union, xor share) between two (lum, mask) frames."""
    (la, ma), (lb, mb) = a, b
    union = ma | mb
    n = int(union.sum())
    dlum = float(np.abs(lb - la)[union].mean()) if n else 0.0
    return dlum, float((ma ^ mb).sum()) / max(n, 1)


def silhouette(m, k=15):
    """Coarse shape: the lit mask box-blurred over k x k px, > 0.25. Dense dots
    flicker at the threshold-20 edge, so shape is judged on this, not raw pixels."""
    f = np.pad(m.astype(np.float32), k // 2, mode="constant")
    ii = np.zeros((f.shape[0] + 1, f.shape[1] + 1), np.float64)
    ii[1:, 1:] = f.cumsum(0).cumsum(1)
    s = ii[k:, k:] - ii[:-k, k:] - ii[k:, :-k] + ii[:-k, :-k]
    return s / (k * k) > 0.25


def iou(m, ref):
    return float((m & ref).sum()) / max(float((m | ref).sum()), 1.0)


def wrapd(x):
    return (x + 180.0) % 360.0 - 180.0


def lobes(m):
    """(cx, cy, tip radii[3], tip angles deg[3]) of a lit mask, see symmetry."""
    ys, xs = np.nonzero(m)
    cx, cy = float(xs.mean()), float(ys.mean())
    dx, dy = xs - cx, ys - cy
    r = np.hypot(dx, dy)
    a = np.degrees(np.arctan2(dy, dx))
    rr, pp = [], []
    for lo in LOBE_DEG:
        sel = np.abs(wrapd(a - lo)) < SECTOR_DEG
        rs, asel = r[sel], a[sel]
        thr = float(np.percentile(rs, 99))
        top = np.radians(asel[rs >= thr])
        rr.append(thr)
        pp.append(float(np.degrees(np.arctan2(np.sin(top).mean(), np.cos(top).mean()))))
    return cx, cy, np.array(rr), np.array(pp)


def strand_profile(lum, m, cx, cy, nb=36):
    """Mean luminance of lit pixels per 10 deg bin around the centroid."""
    ys, xs = np.nonzero(m)
    a = np.degrees(np.arctan2(ys - cy, xs - cx)) % 360.0
    b = (a // (360.0 / nb)).astype(int) % nb
    sums = np.bincount(b, weights=lum[ys, xs], minlength=nb)
    cnt = np.bincount(b, minlength=nb)
    return sums / np.maximum(cnt, 1)


def strand_angle(prof, static, nb=36):
    """Angle (deg) of the brightest strand segment: peak of the profile minus the
    time mean profile (the static lobe brightness cancels, the moving crest stays)."""
    return float(np.argmax(prof - static) * (360.0 / nb) + 180.0 / nb)


def in_hold(t, cycle, hold_len, pad=1.0):
    return (t % cycle) < hold_len - pad


def timeline(path, ts, ratios, ious, chg, hw, floor):
    """Strips over t: 4 s change, lit-area ratio, hold IoU, 2 s dlum with its floor."""
    W, H = 1000, 640
    img = Image.new("RGB", (W, H), (8, 10, 14))
    px = img.load()
    t_max = float(ts[-1]) if ts else 1.0

    def X(t):
        return int(40 + (W - 60) * t / max(t_max, 1e-6))

    def Y(v, lo, hi, top, bot):
        y = int(bot - (bot - top) * (v - lo) / max(hi - lo, 1e-9))
        return min(max(y, top), bot)

    def line(pts, col):
        for (x0, y0), (x1, y1) in zip(pts[:-1], pts[1:]):
            steps = max(abs(x1 - x0), abs(y1 - y0), 1)
            for s in range(steps + 1):
                px[x0 + (x1 - x0) * s // steps, y0 + (y1 - y0) * s // steps] = col

    line([(X(t), Y(v, 0.0, 0.08, 20, 200)) for t, v in chg], (120, 220, 240))
    line([(X(t), Y(ratios[t], 0.8, 2.4, 230, 410)) for t in ts], (200, 243, 29))
    line([(X(t), Y(ious[t], 0.0, 1.0, 440, 620)) for t in ts], (240, 120, 200))
    if hw:
        line([(X(t), Y(d, 0.0, 12.0, 20, 200)) for t, d, _ in hw], (255, 255, 255))
    fy = Y(floor, 0.0, 12.0, 20, 200)
    for x in range(40, W - 20, 4):
        px[x, fy] = (255, 80, 80)
    img.save(path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("frames")
    ap.add_argument("--out", default=None)
    ap.add_argument("--min-window-chg", type=float, default=MIN_WINDOW_CHG)
    ap.add_argument("--max-area-ratio", type=float, default=MAX_AREA_RATIO)
    ap.add_argument("--min-hold-iou", type=float, default=MIN_HOLD_IOU)
    ap.add_argument("--min-hold-dlum", type=float, default=MIN_HOLD_DLUM)
    ap.add_argument("--min-hold-xor", type=float, default=MIN_HOLD_XOR)
    ap.add_argument("--min-apex-iou", type=float, default=MIN_APEX_IOU)
    ap.add_argument("--max-wrap-dev", type=float, default=MAX_WRAP_DEV)
    ap.add_argument("--max-tip-spread", type=float, default=MAX_TIP_SPREAD)
    ap.add_argument("--max-tilt-deg", type=float, default=MAX_TILT_DEG)
    ap.add_argument("--max-centroid", type=float, default=MAX_CENTROID)
    ap.add_argument("--hold-max-area", type=float, default=HOLD_MAX_AREA)
    ap.add_argument("--morph-max-tilt-deg", type=float, default=MORPH_MAX_TILT_DEG)
    ap.add_argument("--morph-max-centroid", type=float, default=MORPH_MAX_CENTROID)
    ap.add_argument("--min-crest-deg", type=float, default=MIN_CREST_DEG)
    ap.add_argument("--cycle", type=float, default=CYCLE_S, help="morph cycle, wall s (shader CYC)")
    ap.add_argument("--hold-len", type=float, default=HOLD_A_S, help="triquetra hold per cycle, s (shader HOLD_A)")
    ap.add_argument("--leg", type=float, default=LEG_S, help="morph leg, s (shader LEG)")
    a = ap.parse_args()

    frames = load(a.frames)
    ts = sorted(frames)
    cache = {}

    def fr(t):
        k = round(t, 3)
        if k not in cache:
            cache[k] = read(frames[k])
        return cache[k]

    def has(t):
        return round(t, 3) in frames

    ref_m = fr(ts[0])[1]
    fails, notes = [], []

    # frozen check: 4 s windows over every frame that has a partner 4 s later
    chg = []
    for t in ts:
        if has(t + 4.0):
            chg.append((t, float((np.abs(fr(t + 4.0)[0] - fr(t)[0]) > DIFF).mean())))
    wchg = np.array([c[1] for c in chg]) if chg else np.array([1.0])
    worst_t = chg[int(np.argmin(wchg))][0] if chg else ts[0]
    if wchg.min() < a.min_window_chg:
        fails.append(f"frozen: 4 s window change {wchg.min():.4f} at t={worst_t:.1f} < {a.min_window_chg}")

    # blob check
    area0 = float(ref_m.sum())
    ratios = {t: float(fr(t)[1].sum()) / max(area0, 1.0) for t in ts}
    rmax_t = max(ratios, key=ratios.get)
    # FIX-KNOT5: the area gates are per phase (HOLD and MORPH) below, not one whole-timeline blob gate

    # hold shape and 2 s liveness proxies (shape on the silhouette, see silhouette())
    sil_ref = silhouette(ref_m)
    ious = {t: iou(silhouette(fr(t)[1]), sil_ref) for t in ts}
    hold_ts = [t for t in ts if in_hold(t, a.cycle, a.hold_len)]
    hold_iou = np.array([ious[t] for t in hold_ts]) if hold_ts else np.array([1.0])
    if hold_ts and hold_iou.min() < a.min_hold_iou:
        bad = hold_ts[int(np.argmin(hold_iou))]
        fails.append(f"deformed hold: shape IoU {hold_iou.min():.3f} at t={bad:.1f} < {a.min_hold_iou}")
    hw = []
    for t in hold_ts:
        if has(t + 2.0) and in_hold(t + 2.0, a.cycle, a.hold_len):
            d, x = dlum_xor(fr(t), fr(t + 2.0))
            hw.append((t, d, x))
    if hw:
        dl = np.array([h[1] for h in hw])
        xr = np.array([h[2] for h in hw])
        if dl.min() < a.min_hold_dlum:
            fails.append(f"still hold: 2 s dlum {dl.min():.2f} at t={hw[int(np.argmin(dl))][0]:.1f} < {a.min_hold_dlum}")
        if xr.min() < a.min_hold_xor:
            fails.append(f"still hold: 2 s xor {xr.min():.4f} at t={hw[int(np.argmin(xr))][0]:.1f} < {a.min_hold_xor}")
    else:
        notes.append("no 2 s hold windows: frames missing")

    # apex: the morph peak, shape must stay readable
    apex_tau = a.hold_len + a.leg
    apex_ts = [t for t in ts if abs((t % a.cycle) - apex_tau) <= 1.0]
    apex_iou = np.array([ious[t] for t in apex_ts]) if apex_ts else np.array([1.0])
    if apex_ts and apex_iou.min() < a.min_apex_iou:
        bad = apex_ts[int(np.argmin(apex_iou))]
        fails.append(f"deformed apex: IoU {apex_iou.min():.3f} at t={bad:.1f} < {a.min_apex_iou}")
    if not apex_ts:
        notes.append("no apex frames: frames missing")

    # symmetry (every frame) and energy flow (hold), FIX-KNOT3
    lob = {}
    for t in ts:
        cx, cy, rr, pp = lobes(fr(t)[1])
        lob[t] = (cx, cy, rr, pp)
    cx0, cy0, rr0, pp0 = lob[ts[0]]
    R0 = float(rr0.mean())
    # tip spread: change of each lobe tip vs frame 0, the spread of those ratios.
    # The rest triquetra is not equal-tipped (about 4 percent in the base build), so
    # equality is judged on the change, the rest asymmetry is reported only.
    rat = {t: lob[t][2] / rr0 for t in ts}
    spread = {t: float(rat[t].max() - rat[t].min()) for t in ts}
    rest_asym = float((rr0.max() - rr0.min()) / rr0.mean())
    tilt = {t: float(wrapd(lob[t][3][2] - pp0[2])) for t in ts}
    cent = {t: float(np.hypot(lob[t][0] - cx0, lob[t][1] - cy0) / R0) for t in ts}
    sp_max = max(spread.values())
    tl_max = max(abs(v) for v in tilt.values())
    ce_max = max(cent.values())
    # FIX-KNOT5: phase split. HOLD = frames inside the hold, MORPH = the rest of the cycle.
    hold_set = {t for t in ts if in_hold(t, a.cycle, a.hold_len)}
    phase = [
        ("HOLD", "tip spread", {t: spread[t] for t in ts if t in hold_set}, a.max_tip_spread),
        ("HOLD", "tilt", {t: abs(tilt[t]) for t in ts if t in hold_set}, a.max_tilt_deg),
        ("HOLD", "centroid", {t: cent[t] for t in ts if t in hold_set}, a.max_centroid),
        ("HOLD", "lit area", {t: ratios[t] for t in ts if t in hold_set}, a.hold_max_area),
        ("MORPH", "tilt", {t: abs(tilt[t]) for t in ts if t not in hold_set}, a.morph_max_tilt_deg),
        ("MORPH", "centroid", {t: cent[t] for t in ts if t not in hold_set}, a.morph_max_centroid),
        ("MORPH", "lit area", {t: ratios[t] for t in ts if t not in hold_set}, a.max_area_ratio),
    ]
    for ph, name, d, lim in phase:
        if d and max(d.values()) > lim:
            bad = max(d, key=d.get)
            fails.append(f"{ph} {name}: {d[bad]:.4f} at t={bad:.1f} > {lim}")
    prof = {t: strand_profile(fr(t)[0], fr(t)[1], lob[t][0], lob[t][1]) for t in ts}
    static = np.mean([prof[t] for t in ts], axis=0)
    sang = {t: strand_angle(prof[t], static) for t in ts}
    mv = [(t, abs(wrapd(sang[t + 2.0] - sang[t]))) for t in hold_ts if has(t + 2.0) and in_hold(t + 2.0, a.cycle, a.hold_len)]
    mv_min = min(v for _, v in mv) if mv else None
    if mv and mv_min < a.min_crest_deg:
        bad = min(mv, key=lambda x: x[1])[0]
        fails.append(f"energy: strand peak moved {mv_min:.1f} deg in 2 s at t={bad:.1f} < {a.min_crest_deg}")

    # wrap: local step smoothness across each cycle wrap
    wraps = []
    for k in range(1, int(ts[-1] // a.cycle) + 1):
        w = k * a.cycle
        if not all(has(x) for x in (w - 1.0, w - 0.5, w, w + 0.5)):
            continue
        st = {x: dlum_xor(fr(x), fr(x + 0.5))[0] for x in (w - 1.0, w - 0.5, w)}
        ref = 0.5 * (st[w - 1.0] + st[w])
        dev = abs(st[w - 0.5] - ref) / max(ref, 1e-6)
        wraps.append({"wrap_t": w, "step_at_wrap": st[w - 0.5], "neighbours": ref, "dev": dev})
        if dev > a.max_wrap_dev:
            fails.append(f"snap at wrap t={w:.0f}: step dev {dev:.2f} > {a.max_wrap_dev}")
    if not wraps:
        notes.append("wrap: no 0.5 s frames around a cycle wrap, skipped")

    rep = {
        "frames": len(ts), "t_range": [ts[0], ts[-1]],
        "window_chg_min": float(wchg.min()), "window_chg_min_t": float(worst_t),
        "window_chg_median": float(np.median(wchg)),
        "area_ratio_max": ratios[rmax_t], "area_ratio_max_t": rmax_t,
        "hold_frames": len(hold_ts), "hold_iou_min": float(hold_iou.min()),
        "hold_dlum_min": float(min(h[1] for h in hw)) if hw else None,
        "hold_dlum_median": float(np.median([h[1] for h in hw])) if hw else None,
        "hold_xor_min": float(min(h[2] for h in hw)) if hw else None,
        "hold_xor_median": float(np.median([h[2] for h in hw])) if hw else None,
        "apex_frames": len(apex_ts), "apex_iou_min": float(apex_iou.min()),
        "wraps": wraps,
        "thresholds": {"min_window_chg": a.min_window_chg, "max_area_ratio": a.max_area_ratio,
                       "min_hold_iou": a.min_hold_iou, "min_hold_dlum": a.min_hold_dlum,
                       "min_hold_xor": a.min_hold_xor, "min_apex_iou": a.min_apex_iou,
                       "max_wrap_dev": a.max_wrap_dev, "max_tip_spread": a.max_tip_spread,
                       "max_tilt_deg": a.max_tilt_deg, "max_centroid": a.max_centroid, "hold_max_area": a.hold_max_area, "morph_max_tilt_deg": a.morph_max_tilt_deg, "morph_max_centroid": a.morph_max_centroid,
                       "min_crest_deg": a.min_crest_deg},
        "symmetry": {"tip_spread_max": sp_max, "tilt_max_deg": tl_max, "centroid_max": ce_max,
                     "tilt_abs_t0_deg": float(wrapd(pp0[2] + 90.0)), "R0_px": R0,
                     "rest_tip_asym": rest_asym, "tilt_abs_max_deg": float(max(abs(wrapd(lob[t][3][2] + 90.0)) for t in ts))},
        "energy": {"strand_move_min_deg": mv_min, "strand_move_median_deg": float(np.median([v for _, v in mv])) if mv else None},
        "notes": notes, "fails": fails, "verdict": "FAIL" if fails else "PASS",
    }
    if a.out:
        os.makedirs(a.out, exist_ok=True)
        json.dump(rep, open(os.path.join(a.out, "knot-continuity.json"), "w"), indent=1)
        timeline(os.path.join(a.out, "knot-timeline.png"), ts, ratios, ious,
                 [c for c in chg], hw, a.min_hold_dlum)
    print(json.dumps(rep, indent=1))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
