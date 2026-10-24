// bench_gpu.qml - frame time of the knot pass, new against old, 2560 x 1440.
//
//   tools/knot-m1/bench_gpu.sh        (writes the config, runs the matrix)
//
// The config is a JSON file at <temp>/knot-bench/cfg.json, read here with a
// synchronous XHR (the script sets QML_XHR_ALLOW_FILE_READ=1):
//   mode    "new" | "old" | "floor"   floor = the new knot with running false
//   newUrl  file:...live/KnotSwarm.qml      the M1 knot, 54068 dots, 4 slices
//   oldUrl  file:...knot-old/KnotSwarm.qml  the R5 knot, 33000 points, 3 slices
//   copies  the same knot N times on a grid, to push the frame past vsync
//   frames  intervals to keep, warmup  frames to drop first
//   png     optional still, written after the measurement
// Config lives in a file because the qml binary treats every positional
// argument as a component to load: a file: url argument loads the knot as a
// second window, which then makes this window occluded and hidden and the
// render loop stops. That costs an afternoon; do not put urls on the command
// line of this scene.
//
// The scene is the deck's: a 2560 x 1440 window, near black, one knot 700 x 700
// at 1280, 550 with knotPx 540. floor is the new knot with running false: same
// tree, nothing drawn, so it is the cost of everything that is not the knot.
//
// The render loop is kept busy on purpose: a 4 ms timer writes the knot's t
// (the same uniform the deck writes at 24-30 Hz) and an 8 px heartbeat rect
// animates, so a frame is always queued. Without them the scene goes idle and
// frameSwapped never fires again.
//
// Every Window frameSwapped is timestamped and the raw intervals go to stdout;
// the script does all the arithmetic. This is a benchmark, not a test.
import QtQuick
import QtCore

Window {
    id: win

    property string mode: "new"
    property string newUrl: ""
    property string oldUrl: ""
    property int copies: 1
    property int wantFrames: 300
    property int warmup: 120
    property string png: ""

    // the only clock the knot reads, same as the deck: the deck writes t
    property real t: 0
    property int seen: 0
    property real lastMs: -1
    property real beginMs: -1
    property var intervals: []
    property var knots: []
    property bool done: false

    readonly property string cfgPath: String(StandardPaths.writableLocation(
                                             StandardPaths.TempLocation)).replace("file://", "")
                                       + "/knot-bench/cfg.json"

    width: 2560
    height: 1440
    visible: true
    color: "#08090a"

    onFrameSwapped: {
        if (win.done)
            return
        const now = Date.now()
        win.seen++
        if (win.lastMs >= 0 && win.seen > win.warmup
                && win.intervals.length < win.wantFrames) {
            if (win.beginMs < 0)
                win.beginMs = win.lastMs
            win.intervals.push(Math.round(now - win.lastMs))
        }
        win.lastMs = now
        if (win.seen > win.warmup && win.intervals.length >= win.wantFrames)
            win.finish()
    }

    // keeps a frame queued, and writes the uniform the knot actually consumes
    Timer {
        interval: 4
        repeat: true
        running: !win.done
        onTriggered: win.t += 0.004
    }

    // same colour as the background: zero visual cost, but it is an animating
    // item, so the scene graph is never idle and the window keeps swapping
    Rectangle {
        width: 8
        height: 8
        color: win.color
        NumberAnimation on x {
            from: 0
            to: 1
            duration: 1000
            loops: -1
            running: true
        }
    }

    Component.onCompleted: {
        const xhr = new XMLHttpRequest()
        try {
            xhr.open("GET", "file://" + win.cfgPath, false)
            xhr.send()
        } catch (e) {
            console.log("BENCHERR|cannot read " + win.cfgPath + ": " + e)
            Qt.exit(2)
            return
        }
        let cfg
        try {
            cfg = JSON.parse(xhr.responseText)
        } catch (e) {
            console.log("BENCHERR|bad config " + win.cfgPath + ": " + e)
            Qt.exit(2)
            return
        }
        win.mode = cfg.mode
        win.newUrl = cfg.newUrl
        win.oldUrl = cfg.oldUrl
        win.copies = cfg.copies !== undefined ? cfg.copies : 1
        win.wantFrames = cfg.frames !== undefined ? cfg.frames : 300
        win.warmup = cfg.warmup !== undefined ? cfg.warmup : 120
        win.png = cfg.png !== undefined ? cfg.png : ""

        const url = win.mode === "old" ? win.oldUrl : win.newUrl
        if (!url) {
            console.log("BENCHERR|no component url for mode " + win.mode)
            Qt.exit(2)
            return
        }
        const comp = Qt.createComponent(url, Component.Synchronous)
        if (comp.status !== Component.Ready) {
            console.log("BENCHERR|cannot load " + url + ": " + comp.errorString())
            Qt.exit(2)
            return
        }
        const cols = Math.ceil(Math.sqrt(win.copies))
        const cw = win.width / cols
        const ch = win.height / Math.ceil(win.copies / cols)
        for (let i = 0; i < win.copies; i++) {
            const x = win.copies === 1 ? 1280 - 350 : (i % cols) * cw + cw / 2 - 350
            const y = win.copies === 1 ? 550 - 350
                                         : Math.floor(i / cols) * ch + ch / 2 - 350
            const it = comp.createObject(win, {
                "x": x, "y": y, "width": 700, "height": 700, "knotPx": 540,
                "running": win.mode !== "floor"
            })
            if (!it) {
                console.log("BENCHERR|cannot create instance of " + url)
                Qt.exit(2)
                return
            }
            it.t = Qt.binding(function () { return win.t })
            win.knots.push(it)
        }
        console.log("BENCHLOAD|" + win.mode + "|" + win.knots[0].pointCount + "|"
                    + win.knots[0].sliceCount + "|" + win.copies + "|"
                    + Math.round(win.width) + "x" + Math.round(win.height) + "|"
                    + win.wantFrames + "|" + win.warmup)
    }

    // one guard for both failure modes: no frames, or a run that never fills
    Timer {
        interval: 30000
        running: !win.done
        onTriggered: {
            console.log("BENCHERR|" + win.mode + "|stalled: " + win.seen + " frames, "
                        + win.intervals.length + " of " + win.wantFrames
                        + " (warmup " + win.warmup + "), window " + win.width + "x" + win.height)
            Qt.exit(3)
        }
    }

    function finish() {
        win.done = true
        const pts = win.knots.length > 0 ? win.knots[0].pointCount : -1
        const sl = win.knots.length > 0 ? win.knots[0].sliceCount : -1
        console.log("BENCHRAW|" + win.mode + "|" + pts + "|" + sl + "|" + win.copies + "|"
                    + Screen.devicePixelRatio + "|" + Screen.width + "x" + Screen.height + "|"
                    + Math.round(win.width) + "x" + Math.round(win.height) + "|"
                    + (win.lastMs - win.beginMs) + "|" + win.intervals.length + "|"
                    + win.intervals.join(" "))
        if (win.png !== "") {
            win.contentItem.grabToImage(function (r) {
                r.saveToFile(win.png)
                console.log("BENCHPNG|" + win.png)
                quitTimer.start()
            }, Qt.size(win.width, win.height))
        } else {
            Qt.quit()
        }
    }

    Timer {
        id: quitTimer
        interval: 600
        onTriggered: Qt.quit()
    }
}
