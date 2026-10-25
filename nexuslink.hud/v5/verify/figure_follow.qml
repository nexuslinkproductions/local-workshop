import QtQuick
import QtTest

// figure_follow.qml - lane D filmstrip capture for LAUNCHER-FOLLOW.
//
// BAND-ONLY scene: the tree's own live/LauncherArc.qml is created at its
// deck position (x = 1280 - width/2 = 590) on an opaque #06080a strip of
// 2560 x 250 - the same x window the band occupies in the real deck, with
// 65 px of headroom above and below so the arc lift and the row shift are
// both visible. x = 590 is load-bearing: arcY reads root.x + slotX against
// arcCentreX 1280, so only a band whose parent-space x is 590 renders the
// deck's symmetric arc. The deck's tick is mirrored by a 24 Hz wall-clock
// timer (Tokens.ambientHz), and the four Satoshi fonts are loaded from the
// same tree so text is pixel-identical too.
//
// Entry is the REAL path only: QTest mouseMove into win.contentItem lands
// on the band's own MouseArea -> containsMouse -> hovered -> magOn ->
// entryWeight. hoverIndexOverride is never touched (it bypasses the entry
// ramp and the smoothing, so a filmstrip driven by it would lie).
// area.containsMouse, hovered, magOn, hoverWeight and entryWeight are
// printed per frame as evidence that the ramp ran through the MouseArea.
//
// One mark per replay: the entry runs live with real events, then at the
// mark every Timer and Animation reachable under the scene is stopped and
// the grab runs while the software backend takes its ~17 ms. The ACTUAL ms
// printed per frame is the freeze instant measured from the first move that
// landed inside the strip, not the grab completion. The pointer starts
// 200 px left of the band at row centre y and moves right at 800 px/s,
// emitted in ~4 ms steps, stopping 3 pitches inside.
//
// If the events cannot reach the MouseArea in a bare scene the harness
// falls back to replaying the MouseArea handler body at the band API level
// (hoveredIndex + snapPointer/trackPointer + setHoverWeight), marks the
// frames path=api, and the evidence lines show which of containsMouse /
// hovered / magOn / entryWeight failed to animate. Primary path was
// verified on this box: cm=true hovered=true magOn=true ramps running.
//
// Config: /tmp/hud-follow-figure.json (XHR file read, same env flag as
// probe_follow.qml) = {"out": "/abs/outdir", "tag": "BEFORE"}.
// BAND_URL and FONT_DIR below are literal placeholders substituted per
// tree by tools/mac/follow-figures.sh.
TestCase {
    id: test
    name: "FigureFollow"
    when: windowShown
    width: 1600
    height: 900

    property var cfg: ({})
    property var la: null
    property var area: null
    property bool apiPath: false

    function readCfg() {
        var c = {}
        try {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", "file:///tmp/hud-follow-figure.json", false)
            xhr.send()
            c = JSON.parse(String(xhr.responseText))
        } catch (e) {
            console.log("FIG error cfg " + e)
        }
        return c
    }

    Window {
        id: win
        width: 2560
        height: 250
        visible: true
        Rectangle {
            id: scene
            anchors.fill: parent
            color: "#06080a"

            FontLoader { source: "FONT_DIR/Satoshi-Regular.ttf" }
            FontLoader { source: "FONT_DIR/Satoshi-Medium.ttf" }
            FontLoader { source: "FONT_DIR/Satoshi-Bold.ttf" }
            FontLoader { source: "FONT_DIR/Satoshi-Black.ttf" }
        }
    }

    // The deck's single tick, mirrored: ambientHz 24, wall-clock seconds.
    Timer {
        id: ticker
        property double t0: Date.now()
        interval: 42
        repeat: true
        running: true
        onTriggered: if (test.la) test.la.tick = (Date.now() - t0) / 1000
    }

    function makeBand() {
        var comp = Qt.createComponent("BAND_URL")
        if (comp.status !== Component.Ready) {
            console.log("FIG error comp " + comp.errorString())
            return false
        }
        la = comp.createObject(scene, {
            x: 590, y: 65, shown: true,
            apps: [
                { id: "hermes", name: "Hermes", glyph: "hermes", launches: 3, running: true },
                { id: "devin", name: "Devin", glyph: "devin", launches: 8, running: true },
                { id: "files", name: "Files", glyph: "files", launches: 2, running: false },
                { id: "terminal", name: "Terminal", glyph: "terminal", launches: 0, running: false },
                { id: "chromium", name: "Chromium", glyph: "chrome", launches: 0, running: true },
                { id: "discord", name: "Discord", glyph: "discord", launches: 3, running: false },
                { id: "x", name: "X", glyph: "x", launches: 0, running: false },
                { id: "youtube", name: "YouTube", glyph: "youtube", launches: 0, running: false },
                { id: "whatsapp", name: "WhatsApp", glyph: "whatsapp", launches: 0, running: false },
                { id: "obs", name: "OBS Studio", glyph: "obs", launches: 1, running: false },
                { id: "arc-raiders", name: "ARC Raiders", glyph: "arc-raiders", launches: 0, running: false }
            ]
        })
        if (la === null) {
            console.log("FIG error createObject")
            return false
        }
        for (var i = 0; i < la.children.length; i++) {
            var c = la.children[i]
            if (c && c.containsMouse !== undefined)
                area = c
        }
        console.log("FIG band x=" + la.x + " y=" + la.y
                    + " count=" + la.count + " pitch=" + la.pitch
                    + " arcYc=" + la.arcY(la.centreIndex).toFixed(1)
                    + " arcY0=" + la.arcY(0).toFixed(1)
                    + " arcY" + (la.count - 1) + "=" + la.arcY(la.count - 1).toFixed(1)
                    + " area=" + (area !== null))
        return true
    }

    function grab(name) {
        var got = null
        var t0 = Date.now()
        scene.grabToImage(function (res) { got = res }, Qt.size(2560, 250))
        var deadline = Date.now() + 4000
        while (got === null && Date.now() < deadline)
            wait(10)
        if (got === null) {
            console.log("FIG grab failed " + name)
            return false
        }
        console.log("FIG grab " + name + " ms=" + (Date.now() - t0))
        got.saveToFile(cfg.out + "/" + name + ".png")
        return true
    }

    function bandGeom() {
        var p = la.mapToItem(win.contentItem, 0, 0)
        return { left: p.x, right: p.x + la.width, top: p.y,
                 bottom: p.y + la.height, rowY: p.y + 60 }
    }

    function movePtr(x, y) {
        mouseMove(win.contentItem, Math.round(x), Math.round(y))
    }

    function maxAbsOff() {
        var m = 0
        for (var i = 0; i < la.count; i++) {
            var d = Math.abs(la.tileX(i) - la.slotX(i))
            if (d > m)
                m = d
        }
        return m
    }

    // Full state freeze: every Timer and Animation reachable under the
    // scene (band-level ramps, the leave hold, the follow timer, tile
    // decorations, Behavior-owned animations) stops at its current value;
    // the mirrored deck tick stops drift and breath. Nothing in the frame
    // can move during the software grab that follows.
    function stopAll(it) {
        var rs = it.data
        if (!rs)
            return
        for (var k = 0; k < rs.length; k++) {
            var o = rs[k]
            if (!o)
                continue
            if (typeof o.stop === "function") {
                try { o.stop() } catch (e) {}
            }
            if (o.animation && typeof o.animation.stop === "function") {
                try { o.animation.stop() } catch (e) {}
            }
            if (o.data && o.data.length > 0)
                stopAll(o)
        }
    }

    function freezeWorld() {
        ticker.stop()
        stopAll(scene)
    }

    function apiExit() {
        // Fallback-only parking that mirrors the band's own leave path at
        // API level: drop the hover latch and let the real ramps run down.
        la.hoveredIndex = -1
        la.pointerSeen = false
        la.pointerTo = la.pointerX
        la.pointerLast = la.pointerX
        la.pointerV = 0
        la.pointerSpeed = 0
        if (la.resetStroke)
            la.resetStroke(la.pointerX)
        la.setHoverWeight(false)
    }

    function parkBand() {
        if (apiPath)
            apiExit()
        else
            movePtr(30, 20)
        var deadline = Date.now() + 5000
        while (Date.now() < deadline) {
            var rest = !la.magOn && la.hoverWeight <= 0.005
                       && maxAbsOff() < 0.05 && !la.pointerFollowRunning
            if (rest)
                break
            wait(40)
        }
        wait(80)
    }

    // Fallback drive: the MouseArea handler body, verbatim, at band level.
    // Used only if the evidence line shows containsMouse never flips.
    function apiMove(localX) {
        la.hoveredIndex = la.nearestIndex(localX)
        if (!la.pointerSeen || la.pointerX < -9000)
            la.snapPointer(localX)
        else
            la.trackPointer(localX)
        la.pointerSeen = true
    }

    function evidence(tag, i, nom, act) {
        console.log("FIG frame i=" + i
                    + " nom=" + nom
                    + " actual=" + act
                    + " path=" + (apiPath ? "api" : "event")
                    + " cm=" + (area ? area.containsMouse : "?")
                    + " hovered=" + la.hovered
                    + " magOn=" + la.magOn
                    + " hw=" + la.hoverWeight.toFixed(2)
                    + " ew=" + (la.entryWeight !== undefined ? la.entryWeight.toFixed(2) : "na")
                    + " pw=" + (la.pushWeight !== undefined ? la.pushWeight.toFixed(2) : "na")
                    + " to=" + la.pointerTo.toFixed(1)
                    + " x=" + la.pointerX.toFixed(1)
                    + " lag=" + Math.abs(la.pointerTo - la.pointerX).toFixed(1))
    }

    function runMark(nom, i, g, x0, x1, y) {
        movePtr(x0, y)
        wait(60)
        var crossed = false
        var t0c = 0
        var sentFinal = false
        var entered = false
        var t0m = Date.now()
        var deadline = t0m + 6000
        while (Date.now() < deadline) {
            var el = (Date.now() - t0m) / 1000
            var pos = x0 + 800 * el
            if (pos >= x1) {
                pos = x1
                if (!sentFinal) {
                    if (apiPath)
                        apiMove(x1 - g.left)
                    else
                        movePtr(x1, y)
                    sentFinal = true
                }
            } else {
                if (apiPath)
                    apiMove(pos - g.left)
                else
                    movePtr(pos, y)
            }
            if (!crossed && Math.round(pos) >= g.left) {
                crossed = true
                t0c = Date.now()
                if (i === 0)
                    console.log("FIG cross move_ms=" + (t0c - t0m)
                                + " pos=" + pos.toFixed(1)
                                + " path=" + (apiPath ? "api" : "event"))
            }
            if (crossed && apiPath && !entered) {
                entered = true
                la.setHoverWeight(true)   // the onHoveredChanged body
            }
            if (crossed && Date.now() - t0c >= nom)
                break
            wait(4)
        }
        if (!crossed) {
            console.log("FIG error no_cross i=" + i)
            return false
        }
        wait(15)  // let the last queued moves deliver, then freeze
        var act = Date.now() - t0c
        freezeWorld()
        var ok = grab("f" + i)
        evidence(cfg.tag || "?", i, nom, act)
        ticker.start()
        parkBand()
        return ok
    }

    function test_figures() {
        cfg = readCfg()
        if (!makeBand())
            return
        wait(300)
        parkBand()

        // Evidence gate: send one real move inside the band and check the
        // MouseArea actually answers before trusting the event path.
        var g0 = bandGeom()
        movePtr(g0.left + 40, g0.rowY)
        wait(150)
        var okEvent = area !== null && area.containsMouse && la.hovered && la.magOn
        console.log("FIG entrycheck cm=" + (area ? area.containsMouse : "?")
                    + " hovered=" + la.hovered
                    + " magOn=" + la.magOn
                    + " hw=" + la.hoverWeight.toFixed(2)
                    + " eventpath=" + okEvent)
        if (!okEvent) {
            apiPath = true
            console.log("FIG fallback api path: MouseArea did not answer QTest events")
        }
        parkBand()

        var g = bandGeom()
        var x0 = g.left - 200
        var x1 = g.left + 3 * la.pitch
        var y = g.rowY
        console.log("FIG geom left=" + g.left.toFixed(2)
                    + " right=" + g.right.toFixed(2)
                    + " top=" + g.top.toFixed(2)
                    + " bottom=" + g.bottom.toFixed(2)
                    + " rowY=" + y.toFixed(2)
                    + " pitch=" + la.pitch
                    + " x0=" + x0.toFixed(1)
                    + " x1=" + x1.toFixed(1)
                    + " count=" + la.count)

        grab("warmup")  // warm the grab path once; not part of the strip
        var marks = [0, 40, 80, 120, 160, 240, 320, 480]
        for (var i = 0; i < marks.length; i++)
            runMark(marks[i], i, g, x0, x1, y)
        console.log("FIG done tag=" + (cfg.tag || "?"))
    }
}
