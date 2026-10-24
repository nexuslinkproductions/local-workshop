# Build the v5 launcher glyphs as standalone SVGs, in two tones.
#
# One 24 grid, solid glyphs, no outlines, no masks (Qt SVG is SVG 1.2 Tiny and
# drops mask, so detail is cut with fill-rule="evenodd" subpaths or drawn as a
# second layer instead).
#
# TWO TONES
# Every glyph is written twice:
#   <id>.svg              the structure layer, fill #eaf4f8 (Tokens.ink), on top.
#   <id>-accent.svg       the accent layer at full saturation, under it.
#   <id>-accent-rest.svg  the same layer at 55 percent saturation (rest tone).
# The hue is baked from apps.json (launcher) and CORNERS (corner controls), so
# live/ToneGlyph.qml only cross fades two cached images per state instead of
# running a colorization effect per glyph per frame.
#
# Which parts go where is a designed choice per icon:
#   * mass in the accent, structural detail in ink (folders, the shell body,
#     the YouTube body with an ink play mark, the chief disc with ink bars);
#   * or a small accent detail on an ink body (Hermes crossbar, capture centre,
#     power bar, Arc Raiders arch).
# Two icons stay baked in their own colours and carry no accent layer:
#   chrome (four muted hues) and devin-next (the raster reference mark, authored
#   by hand, see assets/icons/devin-next.svg).
#
# Brand marks: real simple-icons paths from the s3 design tree, with the same
# optical scale and the same round-joined stroke fattening that s3/src/icons.py
# applies to thin marks. The marks are trademarks of their owners; the icon
# files are CC0 (see simple-icons-LICENSE-CC0.md and -DISCLAIMER.md here).
#
# Run:
#   python3 nexuslink.hud/v5/live/assets/build_icons.py          write every svg
#   python3 nexuslink.hud/v5/live/assets/build_icons.py --check   self-check only
# Output: this directory, icons/<id>.svg and icons/<id>-accent.svg.
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(HERE, "icons")
# s3 design truth (read only). Set HUD_S3 to point elsewhere.
S3 = os.environ.get("HUD_S3", os.path.expanduser(
    "~/NEXUS_AI_CENTER/04_PROJECTS/HUD/hud-candidates/comp-r1/s3"))
BRAND_DIR = os.path.join(S3, "src", "brand")
INK = "#eaf4f8"      # Tokens.ink
ACCENT = "#ffffff"   # colorized at run time, never rendered as white

# ---- path helpers ---------------------------------------------------------
_CMD = re.compile(r"[MmLlHhVvCcSsQqTtAaZz]")
_NUM = re.compile(r"-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")


def _tokens(d):
    """[(command letter, raw number text)] for a path d string."""
    out = []
    i = 0
    while True:
        m = _CMD.search(d, i)
        if not m:
            return out
        nxt = _CMD.search(d, m.start() + 1)
        end = nxt.start() if nxt else len(d)
        out.append((m.group(0), d[m.start() + 1:end]))
        i = end


def split_subpaths(d):
    """Split a path d string into subpaths, each starting with an absolute M.

    Only the moveto is rewritten; every other command is copied verbatim, so
    nothing is re-rounded. A relative m after a z resolves against the subpath
    start, which is what Qt does; leftovers of a moveto stay implicit linetos
    and keep their meaning because the new current point is the same point.
    """
    out = []
    cur = start = None
    buf = ""
    for cmd, raw in _tokens(d):
        nums = [float(t) for t in _NUM.findall(raw)]
        if cmd in "Zz":
            buf += cmd
            if cur is not None:
                cur = start
        elif cmd in "Mm":
            if cmd == "m":
                if cur is None:
                    raise SystemExit("relative m with no current point")
                cur = (cur[0] + nums[0], cur[1] + nums[1])
            else:
                cur = (nums[0], nums[1])
            if buf.strip():
                out.append(buf)
            buf = "M%s %s" % (_fmt(cur[0]), _fmt(cur[1]))
            start = cur
            rest = raw[_num_end(raw, 2):].strip() if len(nums) > 2 else ""
            if rest:
                buf += rest
                cur = (nums[-2], nums[-1])
        else:
            buf += cmd + raw
            if cmd in "Hh":
                x = nums[-1] if cmd == "H" else cur[0] + nums[-1]
                cur = (x, cur[1])
            elif cmd in "Vv":
                y = nums[-1] if cmd == "V" else cur[1] + nums[-1]
                cur = (cur[0], y)
            elif nums:
                if cmd.isupper():
                    cur = (nums[-2], nums[-1])
                else:
                    cur = (cur[0] + nums[-2], cur[1] + nums[-1])
    if buf.strip():
        out.append(buf)
    return [s.strip() for s in out]


def _num_end(raw, count):
    """Index in raw just past the count-th number."""
    pos = 0
    seen = 0
    for m in _NUM.finditer(raw):
        seen += 1
        pos = m.end()
        if seen == count:
            return pos
    return pos


def _fmt(v):
    return ("%d" % int(v)) if v == int(v) else ("%.4f" % v).rstrip("0").rstrip(".")


def brand_path(name):

    with open(os.path.join(BRAND_DIR, name + ".svg"), "r", encoding="utf-8") as fh:
        src = fh.read()
    m = re.search(r'<path d="([^"]+)"', src)
    if not m:
        raise SystemExit("no path in brand/" + name + ".svg")
    return m.group(1)


# ---- designed geometry ----------------------------------------------------
# id: {layer: markup}. "s" = structure (ink), "a" = accent (hue at run time).
CUSTOM = {
    # slanted-stem H: ink stems, accent rising crossbar
    "hermes": {
        "s": '<rect x="3.8" y="3.2" width="4.2" height="17.6" rx="2.1"/>'
             '<rect x="16" y="3.2" width="4.2" height="17.6" rx="2.1"/>',
        "a": '<path d="M7 14.6L17 8.6V12.6L7 18.6z"/>',
    },
    # D with an offset counter (kept: the s3 mark, not used by apps.json)
    "devin": {
        "a": '<path fill-rule="evenodd" d="M4.2 4.4h6.6a7.6 7.6 0 0 1 0 15.2H4.2z'
             'M8.2 8.2v7.6h2.6a3.8 3.8 0 0 0 0-7.6z"/>',
    },
    # folder with a slot between tab and body: accent body, ink slot
    "files": {
        "a": '<path fill-rule="evenodd" d="M2.4 7.2A2.7 2.7 0 0 1 5.1 4.5h3.9'
             'c.6 0 1.1.2 1.5.7l1.1 1.4c.3.4.8.6 1.3.6h6A2.7 2.7 0 0 1 21.6 9.9v8'
             'A2.7 2.7 0 0 1 18.9 20.6H5.1A2.7 2.7 0 0 1 2.4 17.9z'
             'M2.4 10.2h19.2v1.3H2.4z"/>',
        "s": '<path d="M2.4 10.2h19.2v1.3H2.4z"/>',
    },
    # rounded shell with a prompt cut: accent shell, ink prompt
    "terminal": {
        "a": '<path fill-rule="evenodd" d="M7 3.8h10A4.6 4.6 0 0 1 21.6 8.4v7.2'
             'A4.6 4.6 0 0 1 17 20.2H7A4.6 4.6 0 0 1 2.4 15.6V8.4A4.6 4.6 0 0 1 7 3.8z'
             'M7.2 8.9L11.1 12 7.2 15.1z'
             'M13.1 14.3h4v1.8h-4z"/>',
        "s": '<path d="M7.2 8.9L11.1 12 7.2 15.1z"/>'
             '<path d="M13.1 14.3h4v1.8h-4z"/>',
    },
    # arch in the accent, ink dot in its opening
    "arc-raiders": {
        "a": '<path d="M2.6 20.6v-7.4a9.4 9.4 0 0 1 18.8 0v7.4h-4.9v-7.4'
             'a4.5 4.5 0 0 0-9 0v7.4z"/>',
        "s": '<circle cx="12" cy="14.6" r="1.9"/>',
    },
    # 3 x 3 dot glyph, ice by design (the all apps control is structural)
    "all-apps": {
        "a": "".join(
            '<circle cx="%s" cy="%s" r="2"/>' % (x, y)
            for y in (5.5, 12, 18.5) for x in (5.5, 12, 18.5)),
    },
    # chief: accent disc, ink waveform bars. Was a mask (dropped by Qt SVG, so it
    # rendered as a plain disc); bars on top of a filled disc need no mask at all.
    "chief": {
        "a": '<circle cx="12" cy="12" r="9.6"/>',
        "s": '<path fill="none" stroke-width="1.7" stroke-linecap="round"'
             ' d="M8.6 10v4M12 7.6v8.8M15.4 10v4"/>',
    },
    # capture: ink brackets, accent centre dot
    "capture": {
        "s": '<path d="M2.6 8.6V6.4A3.8 3.8 0 0 1 6.4 2.6h2.2v2.2H6.4a1.6 1.6 0 0 0-1.6 1.6v2.2z'
             'M15.4 2.6h2.2a3.8 3.8 0 0 1 3.8 3.8v2.2h-2.2V6.4a1.6 1.6 0 0 0-1.6-1.6h-2.2z'
             'M21.4 15.4v2.2a3.8 3.8 0 0 1-3.8 3.8h-2.2v-2.2h2.2a1.6 1.6 0 0 0 1.6-1.6v-2.2z'
             'M8.6 21.4H6.4a3.8 3.8 0 0 1-3.8-3.8v-2.2h2.2v2.2a1.6 1.6 0 0 0 1.6 1.6h2.2z"/>',
        "a": '<circle cx="12" cy="12" r="3"/>',
    },
    # ocr: ink brackets, the T in the accent (ice by design)
    "ocr": {
        "s": '<path d="M2.6 8.6V6.4A3.8 3.8 0 0 1 6.4 2.6h2.2v2.2H6.4a1.6 1.6 0 0 0-1.6 1.6v2.2z'
             'M15.4 2.6h2.2a3.8 3.8 0 0 1 3.8 3.8v2.2h-2.2V6.4a1.6 1.6 0 0 0-1.6-1.6h-2.2z'
             'M21.4 15.4v2.2a3.8 3.8 0 0 1-3.8 3.8h-2.2v-2.2h2.2a1.6 1.6 0 0 0 1.6-1.6v-2.2z'
             'M8.6 21.4H6.4a3.8 3.8 0 0 1-3.8-3.8v-2.2h2.2v2.2a1.6 1.6 0 0 0 1.6 1.6h2.2z"/>',
        "a": '<path d="M7.8 8.8h8.4v1.9h-3.2v5.5h-2V10.7H7.8z"/>',
    },
    # power: ink C ring, accent stem
    "power": {
        "s": '<path d="M7.4 5.2a1.2 1.2 0 0 1 1.4 1.9 6.4 6.4 0 1 0 6.4 0 1.2 1.2 0 0 1'
             ' 1.4-1.9 8.8 8.8 0 1 1-9.2 0z"/>',
        "a": '<path d="M10.8 2.4a1.2 1.2 0 0 1 2.4 0v8a1.2 1.2 0 0 1-2.4 0z"/>',
    },
}

# Brand marks: simple-icons file, optical scale, stroke fattening, and the
# subpath split (index into split_subpaths of the brand path -> layer).
BRAND = {
    # the whole mark is the accent mass; no natural ink detail
    "discord":  ("discord",    0.96, 0.0, None),
    "x":        ("x",          0.96, 0.95, None),
    "whatsapp": ("whatsapp",   0.97, 0.8, None),
    "obs":      ("obsstudio",  0.95, 1.0, None),
    # body in the accent (the full path keeps its hole by winding), play mark
    # in ink over that hole (subpath 1 is the triangle)
    "youtube":  ("youtube",    0.98, 0.0, [(-1, "a"), (1, "s")]),
}

# Baked multi-colour marks: written as one file, no accent layer.
# chrome keeps its four hues, muted toward the HUD palette (saturation x 0.62,
# lightness 0.58, 12 percent ice): the only glyph that ships more than one hue.
CHROME_HUES = ["#ce7770", "#7fbe92", "#d7bb67", "#6a93d4"]
BAKED_IDS = {"chrome", "devin-next"}


def wrap(markup, colour):
    """Explicit fill on every drawn node; an existing fill="none" wins."""
    markup = re.sub(r'<(path|rect|circle)\b(?![^>]*\bfill=)',
                    r'<\1 fill="%s"' % colour, markup)
    markup = re.sub(r'<path\b(?=[^>]*\bstroke-width=)(?![^>]*\bstroke=)',
                    r'<path stroke="%s"' % colour, markup)
    return markup


def svg(markup, colour="", baked=False):
    head = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" '
            'width="24" height="24"')
    if not baked:
        head += ' fill="%s"' % colour
    return head + ">" + markup + "</svg>\n"


def brand_markup(name, scale, stroke, parts):
    """Subpath index -1 means the whole path (holes by winding), else the
    subpath at that index. Returns {'a': markup, 's': markup}."""
    path = brand_path(name)
    subs = split_subpaths(path)
    if parts is None:
        parts = [(-1, "a")]
    out = {}
    for idx, layer in parts:
        d = path if idx < 0 else subs[idx]
        stroke_attr = (' stroke-width="%.2f" stroke-linejoin="round"'
                       % stroke) if stroke else ""
        out.setdefault(layer, "")
        out[layer] += ('<g transform="translate(12 12) scale(%.2f) translate(-12 -12)">'
                       '<path d="%s"%s/></g>' % (scale, d, stroke_attr))
    return out


def chrome_markup():
    subs = split_subpaths(brand_path("googlechrome"))
    if len(subs) != 4:
        raise SystemExit("chrome: expected 4 subpaths, got %d" % len(subs))
    # Order from the simple-icons path: top, lower left, lower right, hub.
    out = ""
    for idx, d in enumerate(subs):
        out += ('<g transform="translate(12 12) scale(0.94) translate(-12 -12)">'
                '<path d="%s" fill="%s" stroke="%s" stroke-width="0.5"'
                ' stroke-linejoin="round"/></g>'
                % (d, CHROME_HUES[idx], CHROME_HUES[idx]))
    return out


def accents():
    """glyph id -> accent hue: launcher hues from apps.json, corner hues here.

    apps.json is the single source for the launcher. The corner controls keep
    their hues in CornerControls.qml (they are not app models); this table is
    the source for their FILES, and check() fails if the QML drifts from it.
    """
    out = {}
    with open(os.path.join(HERE, "apps.json"), "r", encoding="utf-8") as fh:
        for app in json.load(fh)["apps"]:
            if app.get("tone") != "baked":
                out[app["glyph"]] = app["accent"]
    out.update(CORNERS)
    # Legacy / test mark: apps.json points at devin-next, but the s3 D monogram
    # is still rendered by the harness suites, so it needs a hue of its own.
    out.setdefault("devin", "#3d86e8")
    return out


# Corner control hues (CornerControls.qml passes the same strings).
# icons-r2: cool family, power is the one warm complement.
CORNERS = {
    "chief": "#35d6e8",
    "all-apps": "#8fa8ff",
    "capture": "#5aa9ff",
    "ocr": "#3fd0c9",
    "power": "#ffb454",
}
# Rest tone: saturation x 0.55, the same rule as AccentMath.muted() in QML.
REST_SAT = 0.55


def hsl(hex_hue):
    h = hex_hue.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))
    mx, mn = max(r, g, b), min(r, g, b)
    light = (mx + mn) / 2
    if mx == mn:
        return 0.0, 0.0, light
    d = mx - mn
    sat = d / (2 - mx - mn) if light > 0.5 else d / (mx + mn)
    if mx == r:
        hue = ((g - b) / d + (6 if g < b else 0)) / 6
    elif mx == g:
        hue = ((b - r) / d + 2) / 6
    else:
        hue = ((r - g) / d + 4) / 6
    return hue, sat, light


def from_hsl(hue, sat, light):
    c = (1 - abs(2 * light - 1)) * sat
    hp = hue * 6
    x = c * (1 - abs(hp % 2 - 1))
    m = light - c / 2
    seg = int(hp) % 6
    rgb = [(c, x, 0), (x, c, 0), (0, c, x), (0, x, c), (x, 0, c), (c, 0, x)][seg]
    return "#%02x%02x%02x" % tuple(
        max(0, min(255, int(round((v + m) * 255)))) for v in rgb)


def muted(hex_hue, factor):
    hue, sat, light = hsl(hex_hue)
    return from_hsl(hue, sat * factor, light)


def build():
    """Return {filename: svg text} for every glyph."""
    files = {}
    hues = accents()
    # chrome first: one baked file, four hues
    files["chrome.svg"] = svg(chrome_markup(), baked=True)

    def emit(gid, acc_markup, struct_markup):
        # Two accent variants, both baked: the hue and its 55 percent rest tone.
        # No MultiEffect is needed on the accent layer at run time then, only a
        # cross fade between two files, which keeps the glyph cheap.
        hue = hues.get(gid)
        if acc_markup and hue:
            files[gid + "-accent.svg"] = svg(wrap(acc_markup, hue), hue)
            files[gid + "-accent-rest.svg"] = svg(wrap(acc_markup, muted(hue, REST_SAT)),
                                                  muted(hue, REST_SAT))
        elif not acc_markup:
            # Accent-only or baked: an empty file, so ToneGlyph never asks for a
            # missing url while its delegate properties land.
            files[gid + "-accent.svg"] = svg("<g/>", ACCENT)
            files[gid + "-accent-rest.svg"] = svg("<g/>", ACCENT)
        # An accent-only glyph carries an empty structure layer: the accent file
        # is the whole mark, and an ink copy on top would hide it.
        files[gid + ".svg"] = svg(wrap(struct_markup, INK) if struct_markup else "<g/>", INK)

    for gid, layers in CUSTOM.items():
        emit(gid, layers.get("a", ""), layers.get("s", ""))

    for gid, (name, scale, stroke, parts) in BRAND.items():
        layers = brand_markup(name, scale, stroke, parts)
        emit(gid, layers.get("a", ""), layers.get("s", ""))

    for gid in BAKED_IDS:
        files[gid + "-accent.svg"] = svg("<g/>", ACCENT)
        files[gid + "-accent-rest.svg"] = svg("<g/>", ACCENT)
    return files


def accent_of(text):
    """The first hex colour in one of our own generated files, or None."""
    m = re.search(r'#([0-9a-fA-F]{6})', text)
    return "#" + m.group(1) if m else None


def check(files):
    bad = []
    for name, text in files.items():
        if "mask" in text:
            bad.append(name + ": uses a mask (Qt SVG drops it)")
        try:
            text.encode("ascii")
        except UnicodeEncodeError:
            bad.append(name + ": not ASCII")
        if "<path" not in text and "<circle" not in text and "<rect" not in text:
            if "<g/>" not in text:
                bad.append(name + ": nothing drawn")
    # every apps.json glyph must have both layers, except the baked marks
    with open(os.path.join(HERE, "apps.json"), "r", encoding="utf-8") as fh:
        apps = json.load(fh)["apps"]
    for app in apps:
        g = app["glyph"]
        if g in BAKED_IDS:
            continue
        for suffix in ("", "-accent", "-accent-rest"):
            if g + suffix + ".svg" not in files:
                bad.append("apps.json glyph %s has no %s%s.svg" % (g, g, suffix))
        got = accent_of(files[g + "-accent.svg"])
        if got is None or got.lower() != app["accent"].lower():
            bad.append("%s: accent file is %s, apps.json says %s"
                       % (g, got, app["accent"]))
        rest = accent_of(files[g + "-accent-rest.svg"])
        if rest is None:
            bad.append("%s: no rest accent colour" % g)
    # the corner hues live in two places on purpose (files here, QML there)
    # because they are not app models; this is the drift guard.
    qml = os.path.join(HERE, "..", "CornerControls.qml")
    with open(qml, "r", encoding="utf-8") as fh:
        text = fh.read()
    for gid, hue in CORNERS.items():
        m = re.search(r'glyph: "%s"\s*\n\s*accent: "(#[0-9a-fA-F]{6})"' % re.escape(gid), text)
        if not m:
            bad.append("CornerControls.qml: no accent next to glyph %s" % gid)
        elif m.group(1).lower() != hue.lower():
            bad.append("CornerControls.qml: %s accent %s, build_icons says %s"
                       % (gid, m.group(1), hue))
    bad += raster_check(files)
    if bad:
        print("CHECK FAILED")
        for b in bad:
            print("  " + b)
        raise SystemExit(1)
    print("check ok: %d files, %d ids, no mask, ASCII" % (len(files), len(apps)))


# How the two layers are supposed to sit. A wrong split (an ink copy smothering
# the accent mass, or a hole left unfilled) is invisible in the file text and
# obvious in the pixels, so the check rasterizes both layers and measures.
#   mass   structure layer is empty, the accent file is the whole mark
#   holes  the structure sits inside the accent holes (files, terminal, youtube)
#   split  the two layers are disjoint parts of one glyph
#   over   the structure sits on top of the accent mass (chief bars on its disc)
LAYERS = {
    "mass": ("discord", "x", "whatsapp", "obs", "all-apps", "devin"),
    "holes": ("files", "terminal", "youtube"),
    "split": ("hermes", "arc-raiders", "capture", "power", "ocr"),
    "over": ("chief",),
}
RASTER_PX = 192


def _raster_masks(files, ids):
    """Alpha masks for both layers of every id, as {(id, layer): [bool]}.

    One headless Chrome page renders every layer in a 192 px slot at a known
    position, so the whole check is one screenshot. Chrome is used because it
    renders fill-rule="evenodd" the way Qt does; ImageMagick's internal SVG
    renderer does not (it fills the holes, which is the exact bug this check
    exists to catch).
    """
    import shutil
    import tempfile
    chrome = (os.environ.get("HUD_CHROME")
              or "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    if not os.path.exists(chrome):
        print("raster check skipped: no Chrome (set HUD_CHROME)")
        return None
    try:
        from PIL import Image
    except ImportError:
        print("raster check skipped: no PIL")
        return None
    tmp = tempfile.mkdtemp(prefix="hud-icons-")
    cols = 3
    px = RASTER_PX
    gap = 16
    slots = []
    for n, gid in enumerate(sorted(ids)):
        row, col = divmod(n, cols)
        for j, suffix in enumerate(("-accent", "")):
            slots.append((gid, suffix,
                          col * (2 * px + gap) + j * px, row * px))
    width = cols * (2 * px + gap) + gap
    height = ((len(ids) + cols - 1) // cols) * px
    body = ""
    for gid, suffix, x, y in slots:
        name = gid + suffix + ".svg"
        if name not in files:
            continue
        body += ('<div style="position:absolute;left:%dpx;top:%dpx;'
                 'width:%dpx;height:%dpx">%s</div>'
                 % (x, y, px, px, files[name]))
    html = ('<!doctype html><meta charset="utf-8"><style>'
            'html,body{margin:0;padding:0;background:transparent}'
            'div svg{width:%dpx;height:%dpx;display:block}</style>%s'
            % (px, px, body))
    page = os.path.join(tmp, "layers.html")
    with open(page, "w", encoding="utf-8") as fh:
        fh.write(html)
    png = os.path.join(tmp, "layers.png")
    import subprocess
    subprocess.run([chrome, "--headless", "--disable-gpu", "--hide-scrollbars",
                    "--force-device-scale-factor=1",
                    "--default-background-color=00000000",
                    "--window-size=%d,%d" % (width, height),
                    "--screenshot=" + png, "file://" + page],
                   check=True, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
    im = Image.open(png).convert("RGBA")
    if im.size != (width, height):
        print("raster check skipped: screenshot came back %s, wanted %s"
              % (str(im.size), str((width, height))))
        return None
    alpha = im.split()[3]
    out = {}
    for gid, suffix, x, y in slots:
        layer = "accent" if suffix else "struct"
        crop = alpha.crop((x, y, x + px, y + px))
        out[(gid, layer)] = [p > 127 for p in crop.getdata()]
    shutil.rmtree(tmp, ignore_errors=True)
    return out


def raster_check(files):
    """Assert the layer relation each icon must have, measured on pixels."""
    role_of = {}
    for role, ids in LAYERS.items():
        for gid in ids:
            role_of[gid] = role
    masks = _raster_masks(files, role_of.keys())
    if masks is None:
        return []
    bad = []
    for gid, role in sorted(role_of.items()):
        st = masks.get((gid, "struct"))
        ac = masks.get((gid, "accent"))
        n_st = sum(st) if st else 0
        n_ac = sum(ac) if ac else 0
        tag = "%s (%s)" % (gid, role)
        if role == "mass":
            if n_st > 0.01 * RASTER_PX * RASTER_PX:
                bad.append(tag + ": structure layer is not empty (%d px)" % n_st)
            if n_ac < 0.01 * RASTER_PX * RASTER_PX:
                bad.append(tag + ": accent layer draws nothing")
            continue
        if not n_st:
            bad.append(tag + ": structure layer draws nothing")
            continue
        if not ac:
            bad.append(tag + ": accent layer draws nothing")
            continue
        overlap = sum(1 for a, b in zip(st, ac) if a and b)
        outside = sum(1 for a, b in zip(st, ac) if a and not b)
        if role == "over" and overlap < 0.90 * n_st:
            bad.append(tag + ": structure is not sitting on the accent mass "
                       "(%d of %d px on it)" % (overlap, n_st))
        if role == "holes":
            if outside < 0.90 * n_st:
                bad.append(tag + ": structure covers the accent mass instead of "
                           "filling its holes (%d of %d px outside)"
                           % (outside, n_st))
            if n_st > 0.40 * n_ac:
                bad.append(tag + ": structure is too large for a detail layer "
                           "(%d of %d px)" % (n_st, n_ac))
        if role == "split":
            if overlap > 0.10 * n_st:
                bad.append(tag + ": the two layers collide (%d of %d px)"
                           % (overlap, n_st))
            if n_st < 0.02 * n_ac:
                bad.append(tag + ": structure detail is too small to read "
                           "(%d of %d px)" % (n_st, n_ac))
    return bad




def main():
    files = build()
    if "--check" in sys.argv:
        check(files)
        return
    os.makedirs(OUT_DIR, exist_ok=True)
    for name, text in sorted(files.items()):
        with open(os.path.join(OUT_DIR, name), "w", encoding="utf-8") as fh:
            fh.write(text)
        print("wrote", name)
    check(files)
    print(len(files), "files")


if __name__ == "__main__":
    main()
