import QtQuick
import QtTest

// tst_easing_curves.qml - the motion CURVE gate (not just the timing gate).
//
// Why this file exists: LAUNCHER3/CORNERS landed with `Easing.BezierCurve` and
// `Easing.Bezier` (no such enum here; the name is `Easing.BezierSpline`), and
// corner curves with 4 numbers, which Qt rejects (empty curve). Measured: the
// launcher ramp was identical before and after the fix (setting bezierCurve
// switches the type), the corner curves were not. The real probe is qs-probe.sh.
// So this test checks the curve itself, twice:
//
//   1. STRUCTURE: every animation under the launcher band, the launcher tiles
//      and the corner controls carries a real easing type, and every
//      BezierSpline one carries a 6-number bezierCurve. A missing enum name
//      shows up here as `undefined`.
//   2. BEHAVIOUR: the scale ramp after a hover step is sampled and matched
//      against a cubic bezier solved in the test. The default OutQuad ramp is
//      nowhere near the sampled values, so a silent fallback fails.
//
// Timing numbers are only meaningful on the GPU backend: run it with
//   QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl DISPLAY=:0
// under the render lock, like tst_launcher_hover.qml.
TestCase {
    id: test
    name: "EasingCurves"
    when: windowShown
    width: 2560
    height: 1440

    readonly property int idx: 2
    readonly property int rampMs: 260

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true

        Rectangle { anchors.fill: parent; color: "#06080a" }

        Loader {
            id: deckLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.autoTick = true
                item.shown = true
                item.apps = [
                    { id: "hermes", name: "Hermes", glyph: "hermes", launches: 3, running: true },
                    { id: "devin", name: "Devin", glyph: "devin", launches: 8, running: false },
                    { id: "files", name: "Files", glyph: "files", launches: 2, running: false },
                    { id: "terminal", name: "Terminal", glyph: "terminal", launches: 0, running: false },
                    { id: "chromium", name: "Chromium", glyph: "chrome", launches: 0, running: false },
                    { id: "discord", name: "Discord", glyph: "discord", launches: 3, running: false },
                    { id: "x", name: "X", glyph: "x", launches: 0, running: false },
                    { id: "youtube", name: "YouTube", glyph: "youtube", launches: 0, running: false },
                    { id: "whatsapp", name: "WhatsApp", glyph: "whatsapp", launches: 0, running: false },
                    { id: "obs", name: "OBS Studio", glyph: "obs", launches: 1, running: false },
                    { id: "arc-raiders", name: "ARC Raiders", glyph: "arc-raiders", launches: 0, running: false }
                ]
            }
        }
    }

    readonly property var deck: deckLoader.item
    readonly property var la: deck ? deck.launcherBand : null
    readonly property var cc: deck ? deck.cornerControls : null

    // ---- cubic bezier, solved in the test (no library) ---------------------
    // Control points (x1,y1,x2,y2) plus the fixed (0,0) and (1,1) ends.
    function bez(t, a, b) {
        var u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
    // y for a given x on [x1,y1,x2,y2]; bisection is plenty at this precision.
    function bezierY(x1, y1, x2, y2, x) {
        if (x <= 0)
            return 0
        if (x >= 1)
            return 1
        var lo = 0, hi = 1, t = 0.5
        for (var i = 0; i < 40; i++) {
            t = (lo + hi) / 2
            if (bez(t, x1, x2) < x)
                lo = t
            else
                hi = t
        }
        return bez(t, y1, y2)
    }
    function outQuad(x) { return 1 - (1 - x) * (1 - x) }

    // ---- animation collection (structural seam, no production change) ------
    // Walks the QML object tree: Item `data` holds declared non-visual children
    // (Behavior included) and `animations` holds the children of a Behavior or
    // of a Sequential/ParallelAnimation.
    function collect(o, out, depth) {
        if (!o || depth > 30)
            return out
        if (o.easing !== undefined && o.easing !== null && o.duration !== undefined)
            out.push(o)
        var i
        if (o.animations !== undefined && o.animations !== null) {
            for (i = 0; i < o.animations.length; i++)
                collect(o.animations[i], out, depth + 1)
        }
        if (o.data !== undefined && o.data !== null) {
            for (i = 0; i < o.data.length; i++)
                collect(o.data[i], out, depth + 1)
        }
        return out
    }

    function checkGroup(label, root, minBezier) {
        var anims = collect(root, [], 0)
        var nBez = 0
        var bad = []
        for (var i = 0; i < anims.length; i++) {
            var a = anims[i]
            var ty = a.easing.type
            if (ty === undefined || ty === null) {
                bad.push("undefined easing type on " + a)
                continue
            }
            // a spring carries no easing curve at all, its default reads Linear
            if (ty === Easing.Linear && a.spring === undefined)
                bad.push("linear easing on " + a + " property=" + a.property)
            if (ty !== Easing.BezierSpline) {
                // Springs carry no curve. The press dip is deliberately OutBack
                // (the ~4 percent overshoot). Anything else is a silent fallback.
                if (a.spring !== undefined)
                    continue
                if (a.property === "pressVis" && ty === Easing.OutBack)
                    continue
                bad.push("non-bezier easing " + ty + " on " + a.property + " dur " + a.duration)
                continue
            }
            nBez++
            var c = a.easing.bezierCurve
            if (c === undefined || c === null || c.length !== 6) {
                bad.push("bezierCurve length " + (c ? c.length : "null")
                         + " on " + a.property)
                continue
            }
            for (var k = 0; k < 6; k++) {
                if (typeof c[k] !== "number" || isNaN(c[k]))
                    bad.push("bezierCurve[" + k + "] not a number on " + a.property)
            }
        }
        console.log("EASING_CURVE " + label + " animations=" + anims.length
                    + " bezierSpline=" + nBez)
        compare(bad.length, 0, label + ": " + bad.join(" | "))
        verify(nBez >= minBezier,
               label + ": expected at least " + minBezier + " bezier-spline animations, got " + nBez)
        return nBez
    }

    // ---- 1. structure ------------------------------------------------------
    function test_launcher_band_curves() {
        verify(la !== null, "launcher band loaded")
        checkGroup("launcherBand", la, 2)
    }

    function test_tile_curves() {
        verify(la !== null, "launcher band loaded")
        var total = 0
        for (var i = 0; i < 4; i++) {
            var tile = la.tileAt(i)
            if (tile === null)
                continue
            total += checkGroup("tile" + i, tile, 3)
        }
        verify(total >= 6, "tile ripple and press curves present, got " + total)
    }

    function test_corner_curves() {
        verify(cc !== null, "corner controls loaded")
        // CornerControls.qml: 7 BezierSpline sites (hover, label fade, press,
        // ripple scale + opacity, hold timer fill, hold release).
        checkGroup("cornerControls", cc, 7)
    }

    // ---- 2. behaviour: the ramp is the bezier, not the default -------------
    // Sampled on tile.scale, normalised by its full magnification so the number
    // is the eased progress 0..1. Expected value comes from the bezier solver at
    // the MEASURED elapsed time, with a one-frame band so a late frame is not a
    // failure. Default OutQuad at these times is far outside the band.
    function test_hover_ramp_matches_bezier() {
        verify(la !== null, "launcher band loaded")
        mouseMove(win.contentItem, 30, 1420)
        wait(900)

        var tile = la.tileAt(idx)
        verify(tile !== null, "tile " + idx + " exists")
        var rest = tile.scale

        var c = tile.mapToItem(win.contentItem, 32, 32)
        var t0 = Date.now()
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))

        var want = [20, 40, 60, 80, 120]
        var got = []
        var wi = 0
        while (wi < want.length && Date.now() - t0 < 400) {
            wait(4)
            if (Date.now() - t0 >= want[wi]) {
                got.push({ t: Date.now() - t0, s: tile.scale })
                wi++
            }
        }
        // settle, then normalise: the steady magnification is the 1.0 of the ramp
        wait(600)
        var settled = tile.scale
        mouseMove(win.contentItem, 30, 1420)

        verify(got.length === want.length, "sampled all 5 points, got " + got.length)
        var full = settled - rest
        verify(full > rest * 0.1, "hover magnification is real: rest=" + rest
               + " settled=" + settled)

        var lines = []
        var bad = []
        for (var i = 0; i < got.length; i++) {
            var v = (got[i].s - rest) / full
            var x = got[i].t / rampMs
            var y = bezierY(0.22, 1.0, 0.36, 1.0, x)
            // one frame of start jitter: 20 ms of a 260 ms ramp
            var lo = bezierY(0.22, 1.0, 0.36, 1.0, Math.max(0, x - 0.077)) - 0.05
            var hi = bezierY(0.22, 1.0, 0.36, 1.0, Math.min(1, x + 0.077)) + 0.05
            var q = outQuad(x)
            lines.push(got[i].t + "ms scale_p=" + v.toFixed(3)
                       + " bezier=" + y.toFixed(3) + " outQuad=" + q.toFixed(3))
            if (v < lo || v > hi)
                bad.push("t=" + got[i].t + "ms p=" + v.toFixed(3)
                         + " outside [" + lo.toFixed(3) + "," + hi.toFixed(3) + "]")
        }
        console.log("EASING_RAMP rest=" + rest.toFixed(4) + " settled=" + settled.toFixed(4)
                    + " " + lines.join(" | "))
        compare(bad.length, 0, bad.join(" | "))
    }
}
