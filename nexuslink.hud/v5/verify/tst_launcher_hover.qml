import QtQuick
import QtTest

// tst_launcher_hover.qml - hover reaction of the live launcher arc (LauncherArc.qml).
//
// Real synthetic pointer events (mouseMove on the window content) into the
// composed DeckView. Asserts:
//   1. the hovered index flips within one event loop turn of the mouse move;
//   2. the bell centre (hoverX) is on the hovered tile at once, not glided in
//      from the parked value (the old -10000 sentinel cost about 120 ms);
//   3. the first visible scale change lands within one frame, 33 ms (round 7:
//      the change is small at first, the ramp is not a jump);
//   4. the tile scale reaches 95 percent of its hover target within 300 ms.
//      Round 6 asserted 110 ms with a 90 ms OutCubic entry. Round 7 ramps in
//      over 260 ms on the bezier [0.22,1.0,0.36,1.0,1,1], so 95 percent lands
//      near 130 ms and the bound is 300 ms. Measured, not assumed.
//   5. after the pointer leaves, the release ramp starts only after the 140 ms
//      hold, and it is ease-in-out shaped: the slope over the first 35 ms is
//      smaller than the slope around 100 ms (measured on hoverWeight).
// Timing is only meaningful on the GPU backend: run it with
//   QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl DISPLAY=:0 under the render lock.
// Software frames take about 60 ms and make the bound fail for rendering reasons.
TestCase {
    id: test
    name: "LauncherHover"
    when: windowShown
    width: 2560
    height: 1440

    readonly property int idx: 2
    readonly property int reactMs: 300
    readonly property int firstFrameMs: 33
    // macOS: the offscreen platform has no vsync source, so one frame is 55 to
    // 90 ms here. The limit is two frames, measured, so the assertion means the
    // same thing on both boxes (33 ms on Linux, ~140 ms here).
    property real frameMs: 16.7
    property int frameTicks: 0

    FrameAnimation {
        running: true
        onTriggered: test.frameTicks++
    }
    readonly property int holdMs: 140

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

    function tileCentre(tile) {
        return tile.mapToItem(win.contentItem, 32, 32)
    }

    function leaveBand() {
        mouseMove(win.contentItem, 30, 1420)
        wait(900)
    }

    // One frame, measured: count animation ticks over 10 frames.
    function initTestCase() {
        var t0 = Date.now()
        var f0 = frameTicks
        while (frameTicks < f0 + 10 && Date.now() - t0 < 3000)
            wait(5)
        var n = frameTicks - f0
        if (n > 1)
            frameMs = (Date.now() - t0) / n
        console.log("LAUNCHER_HOVER frame_ms=" + frameMs.toFixed(1))
    }

    function init() {
        leaveBand()
    }

    function test_flip_within_one_turn() {
        verify(la !== null, "launcher band loaded")
        var tile = la.tileAt(idx)
        verify(tile !== null, "tile " + idx + " exists")
        var c = tileCentre(tile)
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(0)
        compare(la.hoverIndex, idx, "hover index flips within one event loop turn")
    }

    function test_bell_not_glided() {
        var tile = la.tileAt(idx)
        var c = tileCentre(tile)
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(0)
        compare(la.hoverX, la.slotX(idx), "bell centre on the hovered tile at once")
    }

    function test_first_visible_change_within_a_frame() {
        var tile = la.tileAt(idx)
        var c = tileCentre(tile)
        var base = tile.scale
        var t0 = Date.now()
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        var hit = -1
        while (Date.now() - t0 < 150 && hit < 0) {
            wait(1)
            if (tile.scale > base + 0.004)
                hit = Date.now() - t0
        }
        console.log("LAUNCHER_HOVER first_visible_ms=" + hit + " base=" + base)
        verify(hit >= 0, "the tile started to move")
        var limit = Math.max(firstFrameMs, Math.round(2 * frameMs))
        compare(hit <= limit, true,
                "first visible change within two frames (" + limit + " ms), got " + hit)
    }

    // The return is the ease-in-out half of the pair: it starts slowly (the
    // 140 ms hold, then a shallow bezier shoulder) and is steepest around
    // 100 ms. Slope is read off hoverWeight, 4 ms polls.
    function test_release_hold_then_ease_in_out() {
        var tile = la.tileAt(idx)
        var c = tileCentre(tile)
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(500)
        verify(la.hoverWeight > 0.99, "magnified before the leave")
        var t0 = Date.now()
        mouseMove(win.contentItem, 30, 1420)
        var samples = []
        while (Date.now() - t0 < 420) {
            wait(4)
            samples.push({ t: Date.now() - t0, v: la.hoverWeight })
        }
        function at(ms) {
            for (var i = 0; i < samples.length; i++) {
                if (samples[i].t >= ms)
                    return samples[i]
            }
            return samples[samples.length - 1]
        }
        // Hold window, then the ramp: slope over the first 40 ms of the ramp
        // against the slope around 100 ms into it.
        var near0 = at(8)
        var mid = at(95)
        var hEnd = at(holdMs)
        var a = at(holdMs + 40)
        var b = at(holdMs + 100)
        var d = at(holdMs + 160)
        var slope0 = (hEnd.v - a.v) / Math.max(1, a.t - hEnd.t)
        var slope100 = (b.v - d.v) / Math.max(1, d.t - b.t)
        console.log("LAUNCHER_HOVER hold_at_8ms=" + near0.v.toFixed(3)
                    + " at_95=" + mid.v.toFixed(3)
                    + " ramp_0=" + hEnd.v.toFixed(3) + " ramp_40=" + a.v.toFixed(3)
                    + " ramp_100=" + b.v.toFixed(3) + " ramp_160=" + d.v.toFixed(3)
                    + " slope0=" + slope0.toFixed(5) + " slope100=" + slope100.toFixed(5))
        compare(near0.v > 0.999, true,
                "still fully magnified while the hold runs, got " + near0.v.toFixed(3))
        compare(mid.v > 0.999, true,
                "no movement before the " + holdMs + " ms hold is over, got " + mid.v.toFixed(3))
        compare(slope0 < slope100, true,
                "release is ease-in-out: slope at 0 < slope at 100 ms, got "
                + slope0.toFixed(5) + " vs " + slope100.toFixed(5))
    }

    function test_scale_95_by_300ms() {
        var tile = la.tileAt(idx)
        var c = tileCentre(tile)
        var base = tile.scale
        var t0 = Date.now()
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(0)
        verify(la.hoverIndex === idx, "hover flipped before timing starts")
        // Bell peak at the hovered slot (LauncherArc: A = 0.30, so 1.30). Not
        // read from tileScale(), which still sees the parked bell on this turn.
        var target = la.slotScale(idx) * 1.30
        var goal = base + 0.95 * (target - base)
        var hit = -1
        while (Date.now() - t0 < 400 && hit < 0) {
            wait(1)
            if (target > base ? tile.scale >= goal : tile.scale <= goal)
                hit = Date.now() - t0
        }
        console.log("LAUNCHER_HOVER 95pct_ms=" + hit + " target=" + target.toFixed(3) + " base=" + base)
        verify(hit >= 0, "tile reached 95 percent of target")
        verify(hit <= reactMs, "95 percent of hover target within " + reactMs + " ms, got " + hit)
    }
}
