import QtQuick

// figure_lag.qml - lane D lag plot for LAUNCHER-FOLLOW.
//
// ONE plot, both trees: pointer target x (one deterministic line) and the
// bulge x (la.pointerX) for the before tree and the after tree, plus a
// light vertical marker where the sweep direction reverses. This is a
// measurement, not a picture of the UI: each band is driven hidden through
// its own deterministic API, exactly like the FOLLOWD block of
// probe_follow.qml - set la.pointerTo per step, one la.stepPointer(0.008)
// per 8 ms tick, sampled every tick. No timer, no frame wait, no OS
// pointer: the numbers are the algorithm, not the host's event loop.
//
// Series: park the bell at the left end of the five centre slots
// (slotX(centreIndex-2)), 25 parked pre-roll ticks, sweep left->right
// across the five slots at 2500 px/s (20 px per tick), reverse at once,
// sweep right->left back, then a 55-tick settle tail.
//
// Per-tree stats (last-third mean and max lag of each pass, run peak,
// settle95/settleHard of the final leg) are printed as FIGLAG lines and
// drawn on the plot.
//
// BAND_URL_BEFORE, BAND_URL_AFTER and FONT_DIR are literal placeholders
// substituted per tree by tools/mac/follow-figures.sh. Config:
// /tmp/hud-follow-figure.json = {"out": "/abs/lag-plot.png"}.
Window {
    id: win
    width: 1600
    height: 900
    visible: true
    color: "#0b0e11"

    property var cfg: ({})
    property var bandA: null   // before
    property var bandB: null   // after
    property var serA: null
    property var serB: null
    property var stA: ({})
    property var stB: ({})
    property var pend: null
    property bool ran: false

    function readCfg() {
        var c = {}
        try {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", "file:///tmp/hud-follow-figure.json", false)
            xhr.send()
            c = JSON.parse(String(xhr.responseText))
        } catch (e) {
            console.log("FIGLAG error cfg " + e)
        }
        return c
    }

    FontLoader { source: "FONT_DIR/Satoshi-Regular.ttf" }
    FontLoader { source: "FONT_DIR/Satoshi-Medium.ttf" }

    Item {
        id: stage
        anchors.fill: parent

        Text {
            x: 28
            y: 18
            color: "#cfd6dc"
            font.pixelSize: 24
            font.family: "Menlo"
            text: "LAUNCHER-FOLLOW lag - pointer x vs bulge x - 2500 px/s deterministic sweep (8 ms ticks)"
        }
        Text {
            id: statsLine
            x: 28
            y: 52
            color: "#8a9199"
            font.pixelSize: 15
            font.family: "Menlo"
            text: ""
        }
        Text {
            x: 28
            y: 76
            color: "#8a9199"
            font.pixelSize: 15
            font.family: "Menlo"
            text: "grey dashed = pointer target   orange = bulge BEFORE c23b1a6   cyan = bulge AFTER ca4f9e4   vertical = direction reversal"
        }

        Canvas {
            id: plot
            x: 0
            y: 100
            width: 1600
            height: 792
            onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                var sA = win.serA, sB = win.serB
                if (!sA || !sB || sA.t.length < 2)
                    return
                var L = 78, R = 30, T = 14, B = 56
                var n = sA.t.length
                var tmax = sA.t[n - 1]
                var vmin = 1e9, vmax = -1e9, i
                for (i = 0; i < n; i++) {
                    if (sA.to[i] < vmin) vmin = sA.to[i]
                    if (sA.to[i] > vmax) vmax = sA.to[i]
                    if (sA.x[i] < vmin) vmin = sA.x[i]
                    if (sA.x[i] > vmax) vmax = sA.x[i]
                    if (sB.x[i] < vmin) vmin = sB.x[i]
                    if (sB.x[i] > vmax) vmax = sB.x[i]
                }
                var pad = (vmax - vmin) * 0.08 + 10
                vmin -= pad
                vmax += pad
                var X = function (t) { return L + (width - L - R) * t / tmax }
                var Y = function (v) { return height - B - (height - B - T) * (v - vmin) / (vmax - vmin) }
                ctx.strokeStyle = "#232a31"
                ctx.fillStyle = "#8a9199"
                ctx.font = "14px Menlo"
                ctx.lineWidth = 1
                var tv
                for (tv = 0; tv <= tmax; tv += 100) {
                    ctx.beginPath(); ctx.moveTo(X(tv), T); ctx.lineTo(X(tv), height - B); ctx.stroke()
                    ctx.fillText(Math.round(tv) + "", X(tv) - 12, height - B + 20)
                }
                var stepv = Math.max(50, Math.round((vmax - vmin) / 7 / 50) * 50)
                for (var vv = Math.ceil(vmin / stepv) * stepv; vv <= vmax; vv += stepv) {
                    ctx.beginPath(); ctx.moveTo(L, Y(vv)); ctx.lineTo(width - R, Y(vv)); ctx.stroke()
                    ctx.fillText(Math.round(vv) + "", 18, Y(vv) + 5)
                }
                ctx.fillStyle = "#aeb6bd"
                ctx.font = "15px Menlo"
                ctx.fillText("ms", width - R - 20, height - B + 22)
                ctx.fillText("x (band local px)", 18, T - 2)
                ctx.fillText("time", width - R - 40, height - B + 44)
                // direction reversal marker
                ctx.strokeStyle = "#4a5560"
                ctx.setLineDash([4, 5])
                ctx.lineWidth = 1.4
                ctx.beginPath(); ctx.moveTo(X(sA.revT), T); ctx.lineTo(X(sA.revT), height - B); ctx.stroke()
                ctx.setLineDash([])
                // pointer target
                ctx.strokeStyle = "#9aa3ab"
                ctx.lineWidth = 1.8
                ctx.setLineDash([7, 5])
                ctx.beginPath()
                ctx.moveTo(X(sA.t[0]), Y(sA.to[0]))
                for (i = 1; i < n; i++)
                    ctx.lineTo(X(sA.t[i]), Y(sA.to[i]))
                ctx.stroke()
                ctx.setLineDash([])
                // bulge BEFORE
                ctx.strokeStyle = "#f0a24a"
                ctx.lineWidth = 2.4
                ctx.beginPath()
                ctx.moveTo(X(sA.t[0]), Y(sA.x[0]))
                for (i = 1; i < n; i++)
                    ctx.lineTo(X(sA.t[i]), Y(sA.x[i]))
                ctx.stroke()
                // bulge AFTER
                ctx.strokeStyle = "#5fd0ff"
                ctx.lineWidth = 2.4
                ctx.beginPath()
                ctx.moveTo(X(sB.t[0]), Y(sB.x[0]))
                for (i = 1; i < n; i++)
                    ctx.lineTo(X(sB.t[i]), Y(sB.x[i]))
                ctx.stroke()
            }
        }
    }

    // Hidden band hosts: the deterministic API never renders.
    Item {
        id: hosts
        visible: false
    }

    function makeBand(url, apps) {
        var comp = Qt.createComponent(url)
        if (comp.status !== Component.Ready) {
            console.log("FIGLAG error comp " + comp.errorString())
            return null
        }
        return comp.createObject(hosts, { x: 590, y: 65, shown: true, apps: apps })
    }

    // One deterministic run on one band. Returns {t, to, x, revT, stats}.
    function runSeries(la, tag) {
        var ci = la.centreIndex
        var lo = la.slotX(ci - 2)
        var hi = la.slotX(ci + 2)
        var v = 2500
        var step = v * 0.008
        var t = []
        var to = []
        var x = []
        var ms = 0
        function rec() {
            ms += 8
            t.push(ms); to.push(la.pointerTo); x.push(la.pointerX)
        }
        la.snapPointer(lo)
        var n = 0
        while ((Math.abs(la.pointerX - la.pointerTo) >= 0.4 || la.pointerV !== 0) && n < 3000) {
            la.stepPointer(0.008)
            n++
        }
        var i
        for (i = 0; i < 25; i++) { la.stepPointer(0.008); rec() }   // parked pre-roll
        var pos = lo
        while (pos < hi) {                                        // left -> right
            pos = Math.min(hi, pos + step)
            la.pointerTo = pos
            la.stepPointer(0.008); rec()
        }
        var revT = ms                                             // reversal here
        pos = hi
        while (pos > lo) {                                        // right -> left
            pos = Math.max(lo, pos - step)
            la.pointerTo = pos
            la.stepPointer(0.008); rec()
        }
        var endLeg = t.length - 1
        var startLag = Math.abs(la.pointerTo - la.pointerX)
        var t95 = -1, tHard = -1
        for (i = 0; i < 55; i++) {                                // settle tail
            la.stepPointer(0.008); rec()
            var l = Math.abs(la.pointerTo - la.pointerX)
            if (tHard < 0 && l <= 0.4)
                tHard = (i + 1) * 8
            if (t95 < 0 && l < 0.05 * startLag && l < 1)
                t95 = (i + 1) * 8
        }
        // stats: last-third mean/max per pass, run peak
        var peak = 0, sum = 0, cnt = 0, maxTail = 0
        var passStart = 25
        var passLen = endLeg - passStart + 1
        var tail0 = passStart + Math.floor(passLen * 2 / 3)
        for (i = passStart; i <= endLeg; i++) {
            var lg = Math.abs(to[i] - x[i])
            if (lg > peak) peak = lg
            if (i >= tail0) { sum += lg; cnt++; if (lg > maxTail) maxTail = lg }
        }
        var stats = { lo: lo, hi: hi, v: v, revT: revT,
                      lagMean: cnt > 0 ? sum / cnt : 0, lagMax: maxTail,
                      lagPeak: peak, settle95: t95, settleHard: tHard,
                      startLag: startLag }
        console.log("FIGLAG tag=" + tag
                    + " v=" + v
                    + " lagMean=" + stats.lagMean.toFixed(2)
                    + " lagMax=" + stats.lagMax.toFixed(2)
                    + " lagPeak=" + stats.lagPeak.toFixed(2)
                    + " settle95=" + t95
                    + " settleHard=" + tHard
                    + " startLag=" + startLag.toFixed(2)
                    + " ticks=" + t.length)
        return { t: t, to: to, x: x, revT: revT, stats: stats }
    }

    function run() {
        ran = true
        var apps = [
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
        bandA = makeBand("BAND_URL_BEFORE", apps)
        bandB = makeBand("BAND_URL_AFTER", apps)
        if (bandA === null || bandB === null) {
            console.log("FIGLAG error band_not_loaded")
            Qt.exit(1)
            return
        }
        serA = runSeries(bandA, "BEFORE")
        serB = runSeries(bandB, "AFTER")
        stA = serA.stats
        stB = serB.stats
        statsLine.text = "BEFORE lagMean=" + stA.lagMean.toFixed(1)
                + " lagMax=" + stA.lagMax.toFixed(1)
                + " lagPeak=" + stA.lagPeak.toFixed(1)
                + " settle95=" + stA.settle95 + " settleHard=" + stA.settleHard
                + "      AFTER lagMean=" + stB.lagMean.toFixed(1)
                + " lagMax=" + stB.lagMax.toFixed(1)
                + " lagPeak=" + stB.lagPeak.toFixed(1)
                + " settle95=" + stB.settle95 + " settleHard=" + stB.settleHard
        plot.requestPaint()
        grabWait.start()
    }

    Timer {
        id: grabWait
        interval: 400
        repeat: false
        onTriggered: stage.grabToImage(function (res) { win.pend = res })
    }

    Timer {
        interval: 60
        repeat: true
        running: true
        onTriggered: {
            if (!win.ran && win.cfg.out !== undefined)
                win.run()
            if (win.pend === null)
                return
            win.pend.saveToFile(win.cfg.out)
            console.log("FIGLAG wrote " + win.cfg.out)
            Qt.exit(0)
        }
    }

    Component.onCompleted: cfg = readCfg()
}
