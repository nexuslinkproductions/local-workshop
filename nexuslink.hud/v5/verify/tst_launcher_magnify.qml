import QtQuick
import QtTest

// tst_launcher_magnify.qml - macOS dock magnification of the live launcher
// (LauncherArc.qml) plus the hover, press and launch microanimations.
//
// Real synthetic pointer events into the composed DeckView, GPU backend:
//   QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl DISPLAY=:0, under the render
//   lock. Software frames are too coarse for the sweep and the hop.
//
// Asserts (defaults from the round 6 design):
//   peak 1.30 +/- 0.03, d=1 neighbour 1.15 +/- 0.04, d>=3 exactly 1.0,
//   no tile overlap at peak, a pointer sweep is monotone and continuous
//   (max frame-to-frame delta < 0.06), the press dips to 0.88..0.92 and
//   returns, the launch hop is 6..8 px, and the hover ring fires once.
TestCase {
    id: test
    name: "LauncherMagnify"
    when: windowShown
    width: 2560
    height: 1440

    readonly property int idx: 2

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
        compare(dmax < 0.06, true, "max frame to frame scale delta < 0.06, got " + dmax.toFixed(4) + " " + dmaxAt)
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
        compare(lo <= -6 && lo >= -8, true, "launch hop 6..8 px, got " + lo.toFixed(2))
        wait(1200)
        compare(Math.abs(la.hopAt(idx)) < 0.01, true, "hop ends on its own")
    }

    function test_ring_once_per_entry() {
        leaveBand()
        var t = la.tileAt(idx)
        var before = t.ringPulse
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
}
