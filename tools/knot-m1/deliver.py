"""Collect the KNOT-M1-LIVE deliverable images from the rendered frames.

Input: the 336 frames tools/knot-m1/render-stills.sh wrote (1200 canvas at
devicePixelRatio 2 = 2400 px) plus the deck frame tools/knot-m1/render-scene.sh
wrote (5120 x 2880 for a 2560 x 1440 frame).

Output, into the deliverable folder (default hud-candidates/knot-m1-live):
  still-t0.jpg / t2.75 / t5.5 / t9   1200 px, JPEG q90
  crop-crossing-400.jpg              the mark's own thickest crossing at 400
                                     percent of the 1200 canvas
  in-scene-2560x1440.jpg             the deck frame, under 1 MB

Every row prints its file size so the report can quote the real artefacts.
"""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageChops
from scipy.ndimage import distance_transform_edt

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
FRAMES = os.path.join(os.environ.get('TMPDIR', '/tmp'), 'knot-m1-stills')
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    '/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD/hud-candidates', 'knot-m1-live')
STILLS = (0.0, 2.75, 5.5, 9.0)


def frame(t):
    p = os.path.join(FRAMES, 'knot-m1-t%07.4f.png' % t)
    if not os.path.exists(p):
        raise SystemExit('missing frame %s' % p)
    return Image.open(p).convert('RGB')


def main():
    os.makedirs(OUT, exist_ok=True)
    rows = []
    for t in STILLS:
        im = frame(t)
        if im.size != (1200, 1200):
            im = im.resize((1200, 1200), Image.LANCZOS)
        p = os.path.join(OUT, 'still-t%s.jpg' % ('%.2f' % t))
        im.save(p, quality=90, optimize=True)
        rows.append((os.path.basename(p), im.size, os.path.getsize(p)))

    # the crossing: the mask's own thickest point, same rule as the prototype
    mask = np.asarray(Image.open(os.path.join(HERE, 'knot-m1-mask1200.png'))) > 127
    sdf = distance_transform_edt(mask)
    cy, cx = np.unravel_index(int(np.argmax(sdf)), sdf.shape)
    big = frame(0.0)                      # 2400 px, 2x the 1200 canvas
    box = 520                             # 260 canvas px = 400 percent at 1040
    x0 = max(0, min(big.width - box, int(cx * 2) - box // 2))
    y0 = max(0, min(big.height - box, int(cy * 2) - box // 2))
    crop = big.crop((x0, y0, x0 + box, y0 + box)).resize((1040, 1040), Image.LANCZOS)
    p = os.path.join(OUT, 'crop-crossing-400.jpg')
    crop.save(p, quality=92, optimize=True)
    rows.append((os.path.basename(p), crop.size, os.path.getsize(p)))

    raw = os.path.join(OUT, 'in-scene-2560x1440.png')
    if os.path.exists(raw):
        deck = Image.open(raw).convert('RGB').resize((2560, 1440), Image.LANCZOS)
        p = os.path.join(OUT, 'in-scene-2560x1440.jpg')
        q = 88
        while q > 45:
            deck.save(p, quality=q, optimize=True)
            if os.path.getsize(p) < 1024 * 1024:
                break
            q -= 4
        rows.append((os.path.basename(p), deck.size, os.path.getsize(p)))
    else:
        print('warn: no deck frame at %s, run tools/knot-m1/render-scene.sh' % raw)

    # the card's own composite: the rendered mark, 1:1 and already at its deck
    # size, screened onto the s10 rest frame. The prototype's recipe (isolate
    # the mark by subtracting the field colour, then ImageChops.screen) with the
    # real render instead of a downscaled canvas.
    rest = '/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD/hud-candidates/comp-r1/s10/s10-rest.png'
    if os.path.exists(raw) and os.path.exists(rest):
        deck = Image.open(raw).convert('RGB')
        if deck.size != (2560, 1440):
            deck = deck.resize((2560, 1440), Image.LANCZOS)
        room = Image.open(rest).convert('RGB')
        box = (930, 200, 1630, 900)          # the knot item, deck centre 1280,550
        win = deck.crop(box)
        field = win.getpixel((0, 0))         # this frame's own background
        isolate = ImageChops.subtract(win, Image.new('RGB', win.size, field))
        pad = Image.new('RGB', room.size, (0, 0, 0))
        pad.paste(isolate, box[:2])
        out = ImageChops.screen(room, pad)
        p = os.path.join(OUT, 'in-scene-on-s10-rest.jpg')
        q = 90
        while q > 45:
            out.save(p, quality=q, optimize=True)
            if os.path.getsize(p) < 1024 * 1024:
                break
            q -= 4
        rows.append((os.path.basename(p), out.size, os.path.getsize(p)))
        print('s10 composite: field pixel %s in the knot window' % (field,))

    meas = os.path.join(HERE, 'measure.json')
    if os.path.exists(meas):
        m = json.load(open(meas))
        rows.append(('measure.json', '-', os.path.getsize(meas)))

    print('%-28s %-12s %s' % ('file', 'size', 'bytes'))
    for name, size, n in rows:
        print('%-28s %-12s %d' % (name, str(size), n))
    print('outdir', OUT)


if __name__ == '__main__':
    main()
