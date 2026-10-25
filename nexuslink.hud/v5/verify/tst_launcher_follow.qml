import QtQuick
import QtTest

// tst_launcher_follow.qml - lane H assertions for the launcher band pointer
// follow. Re-runs the measurement helpers from probe_follow.qml (identical
// helper block; the lane ships exactly three files, no shared lib) and
// asserts the five DEFAULT targets below on S3 (sweep 2500 px/s), S5 (side
// entry left 2000 px/s) and S8 (idle).
//
// EXPECTED TO FAIL on the unfixed code: the 90 ms critically damped
// integrator lags a fast sweep far beyond 14 px. The failure count and the
// measured values are the baseline the builder lanes work against.
//
// DEFAULT targets (invented numbers, not a spec):
//   peak lag at 2500 px/s        <= 14 px        (S3)
//   95 percent settle after stop <= 160 ms       (S3)
//   max row offset change        <= 6 px/frame at 60 Hz (px60, S5)
//   whole row translation        <= 10 px/frame  (rowPxF, S5)
//   idle: pointerFollowRunning false, zero offset change (S8)

TestCase {
    id: test
    name: "LauncherFollow"
    when: windowShown
    width: 2560
    height: 1440

    property int frameTicks: 0
    property var frameTimes: []
    property bool rec: false
    property var prevOff: null
    property real maxPxF: 0
    property real maxRowF: 0
    property real peakLag: 0
    property real peakLagX: 0
    property int frameStart: 0
    property double recT0: 0
    property var ftrace: []
    property string envLabel: "backend=unknown platform=unknown"

    FrameAnimation {
        running: true
        onTriggered: test.onFrame()
    }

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

    // ---- shared measurement helpers (identical to probe_follow.qml) --------

    function onFrame() {
        var now = Date.now()
        frameTicks++
        frameTimes.push(now)
        if (frameTimes.length > 8000)
            frameTimes.shift()
        if (!rec || la === null)
            return
        var off = offsets()
        if (prevOff !== null) {
            var dmax = 0
            var sum = 0
            for (var i = 0; i < off.length; i++) {
                var d = Math.abs(off[i] - prevOff[i])
                if (d > dmax)
                    dmax = d
                sum += off[i] - prevOff[i]
            }
            var dmean = Math.abs(sum) / off.length
            if (dmax > maxPxF)
                maxPxF = dmax
            if (dmean > maxRowF)
                maxRowF = dmean
            ftrace.push({ t: now - recT0, dmax: dmax, dmean: dmean,
                          hw: la.hoverWeight, lag: lagNow() })
        }
        prevOff = off
        sampleLag()
    }

    function offsets() {
        var out = []
        for (var i = 0; i < la.count; i++)
            out.push(la.tileX(i) - la.slotX(i))
        return out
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

    function lagNow() {
        return Math.abs(la.pointerTo - la.pointerX)
    }

    function sampleLag() {
        if (la === null)
            return 0
        var l = lagNow()
        if (l > peakLag) {
            peakLag = l
            peakLagX = crossLag()
        }
        return l
    }

    function crossLag() {
        var j = -1
        var smax = -1
        for (var i = 0; i < la.count; i++) {
            var t = la.tileAt(i)
            if (t && t.scale > smax) {
                smax = t.scale
                j = i
            }
        }
        if (j < 0)
            return 0
        return Math.abs(la.tileX(j) - la.pointerTo)
    }

    function bandGeom() {
        var p = la.mapToItem(win.contentItem, 0, 0)
        return { left: p.x, right: p.x + la.width, rowY: p.y + 60, laX: p.x }
    }

    function slotCX(i) {
        var g = bandGeom()
        return g.laX + la.slotX(i)
    }

    function movePtr(x, y) {
        mouseMove(win.contentItem, Math.round(x), Math.round(y))
    }

    function restBand() {
        movePtr(30, 1420)
        var lim = Date.now() + 5000
        while (Date.now() < lim) {
            if (!la.pointerFollowRunning && la.hoverWeight <= 0.005 && maxAbsOff() < 0.05)
                return true
            wait(20)
        }
        return false
    }

    function beginRec() {
        ftrace = []
        prevOff = offsets()
        maxPxF = 0
        maxRowF = 0
        peakLag = 0
        peakLagX = 0
        recT0 = Date.now()
        frameStart = frameTicks
        rec = true
    }

    function endRec() {
        rec = false
        prevOff = null
    }

    function travel(x0, x1, v, y) {
        var t0 = Date.now()
        var dir = x1 >= x0 ? 1 : -1
        while (true) {
            var el = (Date.now() - t0) / 1000
            var p = x0 + dir * v * el
            if ((dir > 0 && p >= x1) || (dir < 0 && p <= x1)) {
                movePtr(x1, y)
                wait(4)
                sampleLag()
                break
            }
            movePtr(p, y)
            wait(4)
            sampleLag()
        }
    }

    function lastCalm(k, lim) {
        if (ftrace.length < k)
            return false
        for (var i = ftrace.length - k; i < ftrace.length; i++) {
            if (ftrace[i].dmax > lim)
                return false
        }
        return true
    }

    function caseMedMs() {
        if (ftrace.length < 2)
            return 0
        var d = []
        for (var i = 1; i < ftrace.length; i++)
            d.push(ftrace[i].t - ftrace[i - 1].t)
        d.sort(function (a, b) { return a - b })
        return d[Math.floor((d.length - 1) / 2)]
    }

    function px60() {
        var m = caseMedMs()
        return m > 0 ? maxPxF * 16.7 / m : 0
    }

    function periodStats() {
        var d = []
        for (var i = 1; i < frameTimes.length; i++)
            d.push(frameTimes[i] - frameTimes[i - 1])
        d.sort(function (a, b) { return a - b })
        var n = d.length
        var med = n ? d[Math.floor((n - 1) / 2)] : 0
        var p95 = n ? d[Math.min(n - 1, Math.ceil(n * 0.95) - 1)] : 0
        return { med: med, p95: p95, n: n }
    }

    function readEnvLabel() {
        var label = "backend=unknown platform=unknown"
        try {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", "file:///tmp/hud-follow-env.txt", false)
            xhr.send()
            var t = String(xhr.responseText).replace(/\s+/g, " ").replace(/^\s+|\s+$/g, "")
            if (t.length > 0)
                label = t
        } catch (e) {
        }
        return label
    }

    // ---- case drivers (same measurement code as the probe) ------------------

    function runSweep(v) {
        restBand()
        var g = bandGeom()
        var ci = la.centreIndex
        var xC = g.laX + la.slotX(ci)
        movePtr(xC, g.rowY)
        wait(400)
        var lo = g.laX + la.slotX(ci - 2)
        var hi = g.laX + la.slotX(ci + 2)
        beginRec()
        var path = [lo, hi, lo, hi, lo, hi]
        var pos = xC
        for (var i = 0; i < path.length; i++) {
            travel(pos, path[i], v, g.rowY)
            pos = path[i]
        }
        var tStop = Date.now()
        var t95 = -1
        var tHard = -1
        var lim = tStop + 3000
        var finalTo = la.slotX(ci + 2)
        while (Date.now() < lim && (t95 < 0 || tHard < 0)) {
            wait(4)
            var l = sampleLag()
            var done = Math.abs(la.pointerTo - finalTo) < 0.5
            if (tHard < 0 && done && l <= 0.4)
                tHard = Date.now() - tStop
            if (t95 < 0 && done && l <= 0.05 * peakLag && l < 1.0)
                t95 = Date.now() - tStop
        }
        var fr = frameTicks - frameStart
        endRec()
        return { peakLag: peakLag, settle95: t95, settleHard: tHard,
                 maxPxF: maxPxF, px60: px60(), rowPxF: maxRowF, frames: fr }
    }

    function runEntry(side, v, tag) {
        restBand()
        var g = bandGeom()
        var x0 = side === "left" ? g.left - 200 : g.right + 200
        var x1 = side === "left" ? g.left + 3 * la.pitch : g.right - 3 * la.pitch
        movePtr(x0, g.rowY)
        wait(60)
        beginRec()
        var t0 = Date.now()
        travel(x0, x1, v, g.rowY)
        var steady = -1
        var lim = Date.now() + 5000
        while (Date.now() < lim) {
            wait(4)
            sampleLag()
            if (la.hoverWeight >= 0.995 && lastCalm(3, 0.5)) {
                steady = Date.now() - t0
                break
            }
        }
        var fr = frameTicks - frameStart
        endRec()
        return { maxPxF: maxPxF, px60: px60(), rowPxF: maxRowF,
                 steady: steady, peakLag: peakLag, frames: fr }
    }

    function runExit(v, tag) {
        restBand()
        var g = bandGeom()
        var xC = slotCX(la.centreIndex)
        movePtr(xC, g.rowY)
        wait(900)
        beginRec()
        var t0 = Date.now()
        travel(xC, g.right + 200, v, g.rowY)
        var rest = -1
        var lim = Date.now() + 6000
        while (Date.now() < lim) {
            wait(4)
            sampleLag()
            if (la.hoverWeight <= 0.005 && !la.magOn && maxAbsOff() < 0.05) {
                rest = Date.now() - t0
                break
            }
        }
        var fr = frameTicks - frameStart
        endRec()
        return { rowPxF: maxRowF, maxPxF: maxPxF, rest: rest, frames: fr }
    }

    function runIdle() {
        restBand()
        var lim0 = Date.now() + 3000
        while (Date.now() < lim0 && (la.magOn || la.hoverWeight > 0.001))
            wait(20)
        var running = la.pointerFollowRunning
        beginRec()
        wait(500)
        var fr = frameTicks - frameStart
        endRec()
        return { running: running, offsetMax: maxPxF, frames: fr }
    }

    function init() {
        verify(la !== null, "launcher band loaded")
        restBand()
    }

    // ---- the five DEFAULT targets ------------------------------------------

    // S3: sweep at 2500 px/s. DEFAULT: peak lag <= 14 px, settle95 <= 160 ms.
    function test_s3_fast_sweep() {
        var r = runSweep(2500)
        console.log("FOLLOW test s3 peakLag=" + r.peakLag.toFixed(2)
                    + " settle95=" + (r.settle95 < 0 ? -1 : r.settle95).toFixed(2)
                    + " settleHard=" + (r.settleHard < 0 ? -1 : r.settleHard).toFixed(2)
                    + " maxPxF=" + r.maxPxF.toFixed(2) + " px60=" + r.px60.toFixed(2)
                    + " rowPxF=" + r.rowPxF.toFixed(2))
        compare(r.peakLag <= 14, true,
                "DEFAULT peakLag <= 14 px at 2500 px/s, measured " + r.peakLag.toFixed(2))
        compare(r.settle95 >= 0 && r.settle95 <= 160, true,
                "DEFAULT settle95 <= 160 ms, measured " + (r.settle95 < 0 ? -1 : r.settle95).toFixed(2))
    }

    // S5: side entry left at 2000 px/s. DEFAULT: row offset change <= 6
    // px/frame at 60 Hz, whole row <= 10 px/frame.
    function test_s5_fast_entry() {
        var r = runEntry("left", 2000, "S5")
        console.log("FOLLOW test s5 maxPxF=" + r.maxPxF.toFixed(2)
                    + " px60=" + r.px60.toFixed(2) + " rowPxF=" + r.rowPxF.toFixed(2)
                    + " steady=" + (r.steady < 0 ? -1 : r.steady).toFixed(2)
                    + " peakLag=" + r.peakLag.toFixed(2))
        compare(r.px60 <= 6, true,
                "DEFAULT max row offset change <= 6 px/frame at 60 Hz, measured " + r.px60.toFixed(2)
                + " (raw " + r.maxPxF.toFixed(2) + " px/frame)")
        compare(r.rowPxF <= 10, true,
                "DEFAULT whole row <= 10 px/frame, measured " + r.rowPxF.toFixed(2))
    }

    // S8: idle. DEFAULT: pointerFollowRunning false, zero offset change.
    function test_s8_idle() {
        var r = runIdle()
        console.log("FOLLOW test s8 running=" + (r.running ? 1 : 0)
                    + " offsetMax=" + r.offsetMax.toFixed(2))
        compare(r.running, false,
                "DEFAULT pointerFollowRunning false at idle, measured " + r.running)
        compare(r.offsetMax <= 0.01, true,
                "DEFAULT zero tile offset change over 500 ms, measured " + r.offsetMax.toFixed(2))
    }
}
