import QtQuick
import QtTest

// tst_launcher_magnify.qml - macOS dock magnification of the live launcher
// (LauncherArc.qml) plus the hover, press and launch microanimations.
//
// Real synthetic pointer events into the composed DeckView, GPU backend:
//   QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=metal (macOS) or QSG_RHI_BACKEND=opengl
//   DISPLAY=:0 (Linux), under the render lock. Software frames are too coarse
//   for the sweep and the hop.
//
// macOS seam: the offscreen platform has no vsync source, so Qt's basic render
// loop ticks animations at 55 to 90 ms here against 16.7 ms on Linux. Samples
// that the Linux box takes at 40 ms are taken at one frame instead, through
// waitFrames(), and the ripple stagger is asserted as "the second ring waits or
// lags", which is what an 80 ms stagger means at any frame period.
//
// Asserts (defaults from the round 7 design, round 6 numbers kept):
//   peak 1.30 +/- 0.03, d=1 neighbour 1.15 +/- 0.04, d>=3 exactly 1.0,
//   no tile overlap at peak, a pointer sweep is monotone and continuous
//   (max frame-to-frame delta under the curve geometry for the sweep's step
//   size, see the derivation at the assert), the press dips to 0.88..0.92 and
//   returns, the launch hop is 9 px (+/- 1), the ripple fires once per entry
//   with two rings, and leaving the row holds the magnified state for 140 ms
//   before the return ramp starts (a re-entry inside that window never drops
//   below 0.98 of peak).
TestCase {
    id: test
    name: "LauncherMagnify"
    when: windowShown
    width: 2560
    height: 1440

    readonly property int idx: 2
    property int frameTicks: 0

    FrameAnimation {
        running: true
        onTriggered: test.frameTicks++
    }

    // Wait for n rendered frames (bounded: 2 s, so a stalled loop cannot hang).
    function waitFrames(n) {
        var target = frameTicks + n
        var guard = Date.now() + 2000
        while (frameTicks < target && Date.now() < guard)
            wait(5)
        return frameTicks >= target
    }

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

    readonly property var la: deckLoader.item ? deckLoader.item.launcherBand : null

    function centreOf(i) {
        var t = la.tileAt(i)
        return t.mapToItem(win.contentItem, 32, 32)
    }
    function hoverTile(i) {
        var c = centreOf(i)
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(320)
    }
    function leaveBand() {
        mouseMove(win.contentItem, 30, 1420)
        wait(700)
    }

    function init() {
        leaveBand()
    }

    // ---- the curve ---------------------------------------------------------
    function test_peak_and_neighbours() {
        verify(la !== null, "launcher band loaded")
        hoverTile(idx)
        var peak = la.tileAt(idx).scale
        compare(Math.abs(peak - 1.30) <= 0.03, true,
                "hovered peak 1.30 +/- 0.03, got " + peak.toFixed(4))
        var left = la.tileAt(idx - 1).scale
        var right = la.tileAt(idx + 1).scale
        compare(Math.abs(left - 1.15) <= 0.04, true,
                "d=1 neighbour 1.15 +/- 0.04, got " + left.toFixed(4))
        compare(Math.abs(right - 1.15) <= 0.04, true,
                "d=1 mirror neighbour 1.15 +/- 0.04, got " + right.toFixed(4))
        // Mirror in scale about the hovered slot.
        compare(Math.abs(left - right) <= 0.005, true,
                "neighbours mirror: " + left.toFixed(4) + " vs " + right.toFixed(4))
        for (var i = 0; i < la.count; i++) {
            if (Math.abs(i - idx) < 3)
                continue
            var s = la.tileAt(i).scale
            compare(Math.abs(s - la.slotScale(i)) <= 0.01, true,
                    "d>=3 at slot " + i + " stays at its base scale, got " + s.toFixed(4))
        }
    }

    function test_no_overlap_at_peak() {
        hoverTile(idx)
        var worst = 999
        var worstPair = ""
        for (var i = 0; i < la.count - 1; i++) {
            var a = la.tileAt(i)
            var b = la.tileAt(i + 1)
            var dx = Math.abs((b.x + 32) - (a.x + 32))
            var need = (64 * a.scale + 64 * b.scale) / 2 + 4
            if (dx - need < worst) {
                worst = dx - need
                worstPair = i + "/" + (i + 1) + " gap=" + (dx - need).toFixed(2)
            }
        }
        compare(worst >= 0, true, "every pair keeps 4 px of air, worst " + worstPair)
    }

    function test_arc_lift() {
        hoverTile(idx)
        var t = la.tileAt(idx)
        var rest = la.arcY(idx) + la.driftY(idx)
        var lift = rest - (t.y + 32)
        // 3 px per 0.1 of scale on the hovered tile: 0.30 -> 9 px.
        compare(Math.abs(lift - 9) <= 1.5, true, "hovered arc lift 9 px +/- 1.5, got " + lift.toFixed(2))
    }

    // ---- sweep across the row ---------------------------------------------
    function test_sweep_monotone_and_continuous() {
        var from = Math.round(centreOf(1).x)
        var to = Math.round(centreOf(la.count - 2).x)
        var centerY = Math.round(centreOf(1).y)
        var steps = 30
        // Start left of slot 1 so the sweep only moves right.
        mouseMove(win.contentItem, from - 40, centerY)
        wait(220)
        var near = la.tileAt(1)
        var samples = []
        for (var s = 0; s <= steps; s++) {
            var x = from - 40 + (to - from + 80) * s / steps
            mouseMove(win.contentItem, Math.round(x), Math.round(centerY))
            // Two samples per pointer step, 8 ms apart, so consecutive samples
            // are at most one rendered frame at 60 Hz (a 17 ms wait sometimes
            // spans two frames and doubled the measured delta).
            wait(8)
            samples.push({ x: x, scale: near.scale })
            wait(9)
            samples.push({ x: x, scale: near.scale })
        }
        var dmax = 0
        var dmaxAt = ""
        for (var k = 1; k < samples.length; k++) {
            var d = Math.abs(samples[k].scale - samples[k - 1].scale)
            if (d > dmax) {
                dmax = d
                dmaxAt = "at x=" + Math.round(samples[k].x)
            }
        }
        console.log("MAGNIFY sweep_max_delta=" + dmax.toFixed(4) + " " + dmaxAt
                    + " peak=" + Math.max.apply(null, samples.map(function (p) { return p.scale })).toFixed(4))
        console.log("MAGNIFY samples=" + samples.map(function (p) { return Math.round(p.x) + ":" + p.scale.toFixed(3) }).join(" "))
        // Geometry bound, not a fixed 0.06. dm/dx at the steepest point of the
        // magnification curve is A*pi/(2R) = 0.30*3.1416/510 = 0.00185 per px;
        // this sweep steps the pointer about 34 px per sample, so a bell that
        // follows with ZERO lag changes scale by about 0.062 per step. The old
        // 0.06 was calibrated when the bell trailed by 240 to 270 px (the base
        // reads 0.023), which made it a lag requirement in disguise. The bound
        // below is the geometry of this sweep with 20 percent of headroom, so it
        // still catches overshoot and instability, and no longer demands lag.
        var geoBound = 0.00185 * Math.abs((to - from + 80) / steps) * 1.2
        compare(dmax < geoBound, true, "max frame to frame scale delta < " + geoBound.toFixed(4)
                + " (curve geometry for this step size), got " + dmax.toFixed(4) + " " + dmaxAt)
        // Monotone up while the pointer is left of the tile, down after it.
        var tileX = la.slotX(1) + la.x
        var prev = null
        var bumps = 0
        for (var j = 1; j < samples.length; j++) {
            var rising = samples[j].x < tileX
            var delta = samples[j].scale - samples[j - 1].scale
            if (prev !== null && prev === rising) {
                if (rising && delta < -0.004)
                    bumps++
                if (!rising && delta > 0.004)
                    bumps++
            }
            prev = rising
        }
        compare(bumps, 0, "scale rises then falls with the pointer, non monotone steps " + bumps)
    }

    // ---- microanimations ---------------------------------------------------
    function test_press_dip_and_return() {
        hoverTile(idx)
        var t = la.tileAt(idx)
        var c = centreOf(idx)
        mousePress(win.contentItem, Math.round(c.x), Math.round(c.y), Qt.LeftButton)
        var lo = 9
        for (var i = 0; i < 14; i++) {
            wait(8)
            lo = Math.min(lo, t.pressVis)
        }
        compare(lo >= 0.88 && lo <= 0.92, true, "press dip reaches 0.88..0.92, got " + lo.toFixed(3))
        mouseRelease(win.contentItem, Math.round(c.x), Math.round(c.y), Qt.LeftButton)
        wait(420)
        compare(Math.abs(t.pressVis - 1) <= 0.01, true, "press returns to rest, got " + t.pressVis.toFixed(3))
    }

    function test_launch_hop() {
        hoverTile(idx)
        var t = la.tileAt(idx)
        var c = centreOf(idx)
        mousePress(win.contentItem, Math.round(c.x), Math.round(c.y), Qt.LeftButton)
        mouseRelease(win.contentItem, Math.round(c.x), Math.round(c.y), Qt.LeftButton)
        wait(0)
        var lo = 0
        var seen = 0
        for (var i = 0; i < 110; i++) {
            wait(8)
            var off = t.y + 32 - la.tileRestY(idx)
            lo = Math.min(lo, off)
            if (off < -1)
                seen++
        }
        console.log("MAGNIFY hop_min=" + lo.toFixed(2) + " frames_airborne=" + seen)
        // Round 7: two hops of 9 px over 1100 ms.
        compare(lo <= -8 && lo >= -10, true, "launch hop 9 px +/- 1, got " + lo.toFixed(2))
        wait(1200)
        compare(Math.abs(la.hopAt(idx)) < 0.01, true, "hop ends on its own")
    }

    // Hysteresis: the row must not collapse the instant the pointer leaves.
    // 140 ms hold, then the 480 ms return ramp. Re-entering inside the hold
    // never dips below 0.98 of the peak.
    function test_hysteresis_hold_and_reentry() {
        hoverTile(idx)
        var t = la.tileAt(idx)
        var peak = t.scale
        var c = centreOf(idx)
        var wPeak = la.hoverWeight
        mouseMove(win.contentItem, 30, 1420)
        wait(100)
        var held = t.scale
        var wHeld = la.hoverWeight
        console.log("MAGNIFY hysteresis peak=" + peak.toFixed(3) + " held_100ms=" + held.toFixed(3)
                    + " weight=" + wHeld.toFixed(3))
        compare(held >= peak * 0.98, true,
                "still within 2 percent of peak 100 ms after leaving, got " + held.toFixed(3))
        compare(wHeld > 0.999, true, "hoverWeight holds at 1 during the hold, got " + wHeld.toFixed(3))
        // re-enter inside the window
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(60)
        compare(t.scale >= peak * 0.98, true,
                "re-entry inside the hold never drops below 0.98 of peak, got " + t.scale.toFixed(3))
        // and the ramp does start once the hold is really over
        mouseMove(win.contentItem, 30, 1420)
        wait(260)
        // the hold timer can be coalesced at low priority here; give it frames
        waitFrames(3)
        compare(la.hoverWeight < wPeak * 0.95, true,
                "the return ramp runs after the hold, got " + la.hoverWeight.toFixed(3))
        wait(600)
        compare(Math.abs(la.hoverWeight) < 0.01, true, "and lands at rest on its own")
    }

    function test_ring_once_per_entry() {
        leaveBand()
        var t = la.tileAt(idx)
        var before = t.ringPulse
        compare(t.rippleRingCount, 2, "the ripple is two rings")
        hoverTile(idx)
        compare(t.ringPulse, before + 1, "one ring on hover entry")
        // Holding inside the same tile does not re-ring.
        var c = centreOf(idx)
        mouseMove(win.contentItem, Math.round(c.x) + 1, Math.round(c.y))
        wait(300)
        mouseMove(win.contentItem, Math.round(c.x) - 1, Math.round(c.y))
        wait(600)
        compare(t.ringPulse, before + 1, "no second ring while the pointer stays on the tile")
        // Leaving and re-entering rings again.
        leaveBand()
        hoverTile(idx)
        compare(t.ringPulse, before + 2, "a new entry rings again")
    }

    // Both rings animate after one call, with the 80 ms stagger: the second
    // ring is still at rest while the first is already expanding.
    function test_ripple_two_rings_staggered() {
        leaveBand()
        var t = la.tileAt(idx)
        var c = centreOf(idx)
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        // macOS: one frame registers the ripple animation and the next advances
        // it; the Linux box covered both inside its 40 ms sample.
        var n = 0
        while (n < 3 && t.rippleProgressA < 0.02) {
            waitFrames(1)
            n++
        }
        var a1 = t.rippleProgressA
        var b1 = t.rippleProgressB
        wait(160)
        var a200 = t.rippleProgressA
        var b200 = t.rippleProgressB
        console.log("MAGNIFY ripple a1=" + a1.toFixed(3) + " b1=" + b1.toFixed(3)
                    + " a200=" + a200.toFixed(3) + " b200=" + b200.toFixed(3))
        compare(a1 > 0.05 && a1 < 0.999, true, "first ring is expanding within one frame, got " + a1.toFixed(3))
        compare(b1 > 0.999 || b1 < a1, true, "second ring waits for the stagger or lags it, got b="
                + b1.toFixed(3) + " a=" + a1.toFixed(3))
        compare(a200 > a1 && b200 > 0.05 && b200 < 0.999, true,
                "both rings run by 200 ms, got " + a200.toFixed(3) + " / " + b200.toFixed(3))
        compare(a200 > b200, true, "the first ring leads the second")
        wait(900)
        compare(t.rippleProgressA > 0.999 && t.rippleProgressB > 0.999, true,
                "both rings end and free their items")
    }
}
