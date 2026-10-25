import QtQuick
import QtTest

// probe_follow.qml - lane H trace probe for the launcher band pointer follow.
//
// MEASUREMENT ONLY. Prints one machine-readable FOLLOW line per case plus
// per-frame trace lines for the side entries and the exit. Asserts nothing
// about the targets, so it passes on the unfixed code and prints the baseline.
// The assertion half lives in tst_launcher_follow.qml and re-uses the same
// helpers verbatim (the lane ships exactly three files, so there is no shared
// lib to import; keep the helper block identical in both).
//
// Method (hard rules):
//   * synthetic events only: QtTest mouseMove on win.contentItem, never the
//     real cursor.
//   * sweep timing on a wall-clock schedule, not per frame: each step emits
//     mouseMove at position = x0 + v * (Date.now() - t0), then wait(4). The
//     band's 8 ms integrator Timer keeps stepping through those waits.
//   * per-frame metrics are sampled inside a FrameAnimation tick, never per
//     wait, so they measure what the compositor actually produced.
//
// Metric definitions (frozen for both builder lanes):
//   lag         = |la.pointerTo - la.pointerX|  (local px)
//   lagX        = cross-check: |tileX(j) - pointerTo| for j = max-scale tile
//   offset_i    = la.tileX(i) - la.slotX(i)
//   frame delta = max over i of |offset_i(n) - offset_i(n-1)| (px/frame)
//   row delta   = |mean over i of offset_i(n) - offset_i(n-1)| (px/frame)
//   px60        = maxPxF * 16.7 / median frame period of the case
//   settle95    = ms from last move until lag <= 0.05*peakLag AND lag < 1.0
//   settleHard  = ms from last move until lag <= 0.4 (integrator snap level)
//   steady      = ms from entry move until hoverWeight >= 0.995 and the last
//                 3 rendered frames each moved every tile <= 0.5 px
//
// Env label: the runner writes /tmp/hud-follow-env.txt; read it through XHR
// (QML_XHR_ALLOW_FILE_READ=1) so the frame line can name its own backend.

TestCase {
    id: test
    name: "FollowProbe"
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

    // ---- shared measurement helpers (keep identical in tst_launcher_follow) --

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

    // Cross-check lag: centre of the max-scale tile vs the pointer target.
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

    // Wall-clock scheduled travel: position is a function of elapsed real
    // time, so the pointer really moves at v px/s regardless of frame rate
    // or wait() slop. One synthetic move per ~4 ms of wall clock.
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

    // Last k recorded frames each moved every tile <= lim px.
    function lastCalm(k, lim) {
        if (ftrace.length < k)
            return false
        for (var i = ftrace.length - k; i < ftrace.length; i++) {
            if (ftrace[i].dmax > lim)
                return false
        }
        return true
    }

    // Median frame period inside the current ftrace window (ms).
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

    function printTrace(tag) {
        var cap = 400
        for (var i = 0; i < ftrace.length && i < cap; i++) {
            var f = ftrace[i]
            console.log("FOLLOW trace case=" + tag
                        + " t=" + f.t.toFixed(2)
                        + " dmax=" + f.dmax.toFixed(2)
                        + " dmean=" + f.dmean.toFixed(2)
                        + " hw=" + f.hw.toFixed(2)
                        + " lag=" + f.lag.toFixed(2))
        }
        if (ftrace.length > cap)
            console.log("FOLLOW trace case=" + tag + " truncated=" + (ftrace.length - cap))
    }

    // ---- deterministic integrator harness (lane H2) ------------------------
    //
    // Drives the band's own public follow functions, never the OS pointer and
    // never a rendered frame: pointerTo is moved by exact amounts and
    // stepPointer advances the integrator one 8 ms tick per call. snapPointer
    // resets each case and stops pointerTimer, so stepPointer only ever runs
    // with the timer stopped: these numbers are the algorithm, not the
    // host's ~31 ms QML timer granularity. Identical block in both files.

    // one simulated 8 ms tick, never a rendered frame
    function tick8() { la.stepPointer(0.008) }

    // Step until lagNow() < lim or the tick cap; returns ticks used.
    function detStepUntil(lim, cap) {
        var n = 0
        while (lagNow() >= lim && n < cap) {
            tick8()
            n++
        }
        return n
    }

    // Move the target from pos to end at v px/s, one tick per v*0.008 px of
    // travel (the last tick clamps on the slot). Records lag after every
    // tick; samples in the last third of the pass feed acc.sum/maxTail,
    // every sample feeds acc.peak.
    function detPass(pos, end, v, acc) {
        var step = v * 0.008
        var dir = end >= pos ? 1 : -1
        var n = Math.ceil(Math.abs(end - pos) / step)
        var tail = Math.floor(n * 2 / 3)
        for (var t = 0; t < n; t++) {
            pos += dir * step
            if ((dir > 0 && pos > end) || (dir < 0 && pos < end))
                pos = end
            la.pointerTo = pos
            tick8()
            var l = lagNow()
            if (l > acc.peak)
                acc.peak = l
            if (t >= tail) {
                acc.sum += l
                acc.cnt++
                if (l > acc.maxTail)
                    acc.maxTail = l
            }
        }
        return pos
    }

    // D1 LAG-DET: pointer at the centre slot, settle it home, then a warm-up
    // leg to the left edge slot and 2 passes across the 5 slots at v px/s.
    // Steady-state lag = mean and max over the last third of each pass;
    // lagPeak = max over the whole run including the warm-up.
    function runLagDet(v) {
        var ci = la.centreIndex
        var lo = la.slotX(ci - 2)
        var hi = la.slotX(ci + 2)
        la.snapPointer(la.slotX(ci))
        detStepUntil(0.4, 2000)
        var acc = { peak: 0, sum: 0, cnt: 0, maxTail: 0 }
        var pos = detPass(la.slotX(ci), lo, v, acc)
        acc.sum = 0
        acc.cnt = 0
        acc.maxTail = 0
        pos = detPass(pos, hi, v, acc)
        pos = detPass(pos, lo, v, acc)
        var mean = acc.cnt > 0 ? acc.sum / acc.cnt : 0
        console.log("FOLLOWD lag v=" + v
                    + " lagMean=" + mean.toFixed(2)
                    + " lagMax=" + acc.maxTail.toFixed(2)
                    + " lagPeak=" + acc.peak.toFixed(2))
        return { lagMean: mean, lagMax: acc.maxTail, lagPeak: acc.peak }
    }

    // D2 SETTLE-DET: sweep at v px/s for half a pass, freeze pointerTo, then
    // tick until lag < 0.05*startLag AND lag < 1 px. settle95 and settleHard
    // (lag <= 0.4) are integer ms = ticks * 8.
    function runSettleDet(v) {
        var ci = la.centreIndex
        var lo = la.slotX(ci - 2)
        var hi = la.slotX(ci + 2)
        la.snapPointer(lo)
        var step = v * 0.008
        var warm = Math.floor((hi - lo) / step / 2)
        var pos = lo
        for (var t = 0; t < warm; t++) {
            pos += step
            la.pointerTo = pos
            tick8()
        }
        var startLag = lagNow()
        var t95 = -1
        var tHard = -1
        var n = 0
        while ((t95 < 0 || tHard < 0) && n < 4000) {
            tick8()
            n++
            var l = lagNow()
            if (tHard < 0 && l <= 0.4)
                tHard = n * 8
            if (t95 < 0 && l < 0.05 * startLag && l < 1)
                t95 = n * 8
        }
        console.log("FOLLOWD settle v" + v
                    + " settle95=" + t95
                    + " settleHard=" + tHard)
        return { settle95: t95, settleHard: tHard, startLag: startLag }
    }

    // D3 OVERSHOOT-DET: from home, move pointerTo by dx in one tick and tick
    // until the integrator snaps home. overshootPct = max(pointerX - target)
    // as a percent of dx (signed: negative means it never reached target).
    // monotone = false on any reversal of the pointerX direction.
    function runStepDet(dx) {
        var home = la.slotX(la.centreIndex)
        la.snapPointer(home)
        var target = home + dx
        la.pointerTo = target
        var over = -1000000
        var prev = la.pointerX
        var monotone = true
        var n = 0
        while (la.pointerX !== target && n < 4000) {
            tick8()
            n++
            var x = la.pointerX
            var d = x - prev
            if (d !== 0 && (d > 0) !== (dx > 0))
                monotone = false
            if (x - target > over)
                over = x - target
            prev = x
        }
        var pct = over / dx * 100
        console.log("FOLLOWD step overshootPct=" + pct.toFixed(2)
                    + " monotone=" + (monotone ? "true" : "false"))
        return { overshootPct: pct, monotone: monotone }
    }

    // D4 PAUSE-DET: sweep at v, freeze pointerTo mid-pass, sample lag every
    // tick for 200 ticks. jitterPx = maximum lag increase between
    // consecutive ticks (negative means the decay never reversed);
    // landed = lag <= 0.4 px after the 200.
    function runPauseDet(v) {
        var ci = la.centreIndex
        var lo = la.slotX(ci - 2)
        var hi = la.slotX(ci + 2)
        la.snapPointer(lo)
        var step = v * 0.008
        var warm = Math.floor((hi - lo) / step / 2)
        var pos = lo
        for (var t = 0; t < warm; t++) {
            pos += step
            la.pointerTo = pos
            tick8()
        }
        var prevLag = lagNow()
        var jitter = -1000000
        for (var i = 0; i < 200; i++) {
            tick8()
            var l = lagNow()
            if (l - prevLag > jitter)
                jitter = l - prevLag
            prevLag = l
        }
        var landed = lagNow() <= 0.4
        console.log("FOLLOWD pause jitterPx=" + jitter.toFixed(2)
                    + " landed=" + (landed ? "true" : "false"))
        return { jitterPx: jitter, landed: landed }
    }

    // D1..D5 driver: same deterministic code path for every build. D5 prints
    // right after the D2 settle lands. Ends with restBand so the band is
    // back at rest for whatever runs next.
    function runDetAll() {
        runLagDet(400)      // D1
        runLagDet(1200)     // D1
        runLagDet(2500)     // D1
        runSettleDet(1200)  // D2
        // D5 STOP-DET: after the settle lands, the follow timer is stopped.
        console.log("FOLLOWD stop running=" + (la.pointerFollowRunning ? "true" : "false"))
        runStepDet(100)     // D3
        runPauseDet(1200)   // D4
        restBand()
    }

    // ---- cases -------------------------------------------------------------

    // S1..S3: enter at the centre slot, sweep slots centreIndex-2..+2,
    // 3 passes each direction, wall-clock constant speed, then settle.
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
        console.log("FOLLOW sweep v=" + v
                    + " peakLag=" + peakLag.toFixed(2)
                    + " lagX=" + peakLagX.toFixed(2)
                    + " settle95=" + (t95 < 0 ? -1 : t95).toFixed(2)
                    + " settleHard=" + (tHard < 0 ? -1 : tHard).toFixed(2)
                    + " frames=" + fr
                    + " maxPxF=" + maxPxF.toFixed(2)
                    + " px60=" + px60().toFixed(2)
                    + " rowPxF=" + maxRowF.toFixed(2))
        return { peakLag: peakLag, settle95: t95, settleHard: tHard,
                 maxPxF: maxPxF, px60: px60(), rowPxF: maxRowF, frames: fr }
    }

    // S4..S6: pointer starts 200 px outside one edge, crosses at v px/s,
    // stops 3 slot pitches inside, then we watch the row go steady.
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
        console.log("FOLLOW entry side=" + side
                    + " v=" + v
                    + " maxPxF=" + maxPxF.toFixed(2)
                    + " px60=" + px60().toFixed(2)
                    + " rowPxF=" + maxRowF.toFixed(2)
                    + " steady=" + (steady < 0 ? -1 : steady).toFixed(2)
                    + " peakLag=" + peakLag.toFixed(2)
                    + " lagX=" + peakLagX.toFixed(2)
                    + " frames=" + fr)
        printTrace(tag)
        return { maxPxF: maxPxF, px60: px60(), rowPxF: maxRowF,
                 steady: steady, peakLag: peakLag, frames: fr }
    }

    // S7: settled hover at centre, exit right at v px/s, stop outside.
    // Whole-row translation per frame must stay under 10 px; then rest.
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
        console.log("FOLLOW exit v=" + v
                    + " rowPxF=" + maxRowF.toFixed(2)
                    + " maxPxF=" + maxPxF.toFixed(2)
                    + " px60=" + px60().toFixed(2)
                    + " rest=" + (rest < 0 ? -1 : rest).toFixed(2)
                    + " under10=" + (maxRowF <= 10 ? 1 : 0)
                    + " frames=" + fr)
        printTrace(tag)
        return { rowPxF: maxRowF, maxPxF: maxPxF, rest: rest, frames: fr }
    }

    // S8: pointer outside. pointerFollowRunning must be false and 500 ms of
    // frames must move nothing.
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
        console.log("FOLLOW idle followRunning=" + (running ? 1 : 0)
                    + " offsetMax=" + maxPxF.toFixed(2)
                    + " frames=" + fr)
        return { running: running, offsetMax: maxPxF, frames: fr }
    }

    // ---- driver ------------------------------------------------------------
    function test_probe_all() {
        if (la === null) {
            console.log("FOLLOW error band_not_loaded")
            return
        }
        envLabel = readEnvLabel()
        var g = bandGeom()
        console.log("FOLLOW geom left=" + g.left.toFixed(2)
                    + " right=" + g.right.toFixed(2)
                    + " rowY=" + g.rowY.toFixed(2)
                    + " count=" + la.count
                    + " centreIndex=" + la.centreIndex)

        runSweep(400)     // S1
        runSweep(1200)    // S2
        runSweep(2500)    // S3
        runEntry("left", 800, "S4")
        runEntry("left", 2000, "S5")
        runEntry("right", 2000, "S6")
        runExit(2000, "S7")
        runIdle()         // S8
        runDetAll()       // D1..D5 deterministic integrator cases

        var ps = periodStats()
        console.log("FOLLOW frame period_med=" + ps.med.toFixed(2)
                    + " period_p95=" + ps.p95.toFixed(2)
                    + " " + envLabel
                    + " frames=" + ps.n)
        console.log("FOLLOW done")
    }
}
