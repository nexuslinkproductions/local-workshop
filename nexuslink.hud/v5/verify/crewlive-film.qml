pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import "../kit"
import "../live"

// crewlive-film.qml - the transform strip for the crew list and its popup.
//
// Ten frames, each a real component driven to one point of the morph, then the
// ten frames are tiled into one PNG with a time label under each. Nothing is
// hand painted: frame k is the panel (or the rest widget) at the exact progress
// the shipped curve gives it, so the strip cannot flatter the code.
//
// Curve: Easing.BezierSpline [0.65, 0, 0.35, 1] over 600 ms (CrewExpanded
// .transformCurve). Progress at frame k is bezierAt of the panel's own curve.
// The first three frames are the panel arriving (rest, 0.96 scale to 1), the
// rest is the list settling into the detail.
//
// OUTDIR is substituted by tools/mac/film-crewlive.sh.
TestCase {
    id: test
    name: "CrewLiveFilm"
    when: windowShown

    readonly property string outDir: "OUTDIR"
    readonly property int frames: 10
    readonly property int cellW: 900
    readonly property int cellH: 1000
    readonly property int cols: 5

    property var crewFeed: ({})
    property var jobsFeed: ({})


    // The fixture is a real snapshot, so its timestamps are as old as the day it
    // was taken. Shift them so `generated` is now: the panel reads the wall
    // clock, and a test that renders a two hour old snapshot as if it were live
    // would only be measuring its own staleness.
    function freshen(feed) {
        if (!feed || !feed.generated || !feed.bots)
            return feed
        var now = Date.now() / 1000
        var delta = now - feed.generated
        var out = JSON.parse(JSON.stringify(feed))
        out.generated = now
        for (var i = 0; i < out.bots.length; i++) {
            var b = out.bots[i]
            if (typeof b.last_active === "number")
                b.last_active = b.last_active + delta
            if (Array.isArray(b.events))
                for (var j = 0; j < b.events.length; j++) {
                    var ev = b.events[j]
                    if (Array.isArray(ev) && typeof ev[0] === "number") {
                        ev[0] = ev[0] + delta
                        if (typeof ev[1] === "number")
                            ev[1] = ev[1] + delta
                    }
                }
        }
        return out
    }

    function loadJson(path) {
        var xhr = new XMLHttpRequest()
        try {
            xhr.open("GET", path, false)
            xhr.send()
        } catch (e) {
            return null
        }
        if (!xhr.responseText)
            return null
        try {
            return JSON.parse(xhr.responseText)
        } catch (e) {
            return null
        }
    }

    function waitShown() {
        var deadline = Date.now() + 4000
        while (!win.visible && Date.now() < deadline)
            wait(20)
        wait(120)
    }

    Window {
        id: win
        width: 1400
        height: 1100
        visible: true
        color: "#06080a"

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        Rectangle { anchors.fill: parent; color: "#06080a" }

        // frame 0: the rest form, the widget he taps
        CrewWidget {
            id: restWidget
            x: 40
            y: 40
            width: 408
            height: 330
            tick: 12
            shown: true
            crew: test.crewFeed
        }

        // frames 1 to 9: the panel, one level at a time
        CrewExpanded {
            id: panel
            x: 40
            y: 40
            crew: test.crewFeed
            jobs: test.jobsFeed
            tick: 12
            visible: test.frameIndex > 0
        }

        Text {
            id: frameLabel
            x: 40
            y: 400
            color: "#f4f8fb"
            font.family: "Satoshi"
            font.pixelSize: 20
            text: ""
        }
    }

    property int frameIndex: 0

    function grabOne(x, y, w, h) {
        var got = null
        win.contentItem.grabToImage(function (res) { got = res }, Qt.size(w, h))
        var deadline = Date.now() + 4000
        while (got === null && Date.now() < deadline)
            wait(10)
        if (got === null)
            return null
        var url = outDir + "/crewlive-frame-" + (test.frameIndex < 10 ? "0" : "")
                  + test.frameIndex + ".png"
        got.saveToFile(url.replace("file://", ""))
        return url
    }

    function test_strip() {
        test.crewFeed = test.freshen(test.loadJson("fixtures/crew-live.json"))
        test.jobsFeed = test.loadJson("fixtures/jobs.json")
        verify(test.crewFeed && test.crewFeed.bots, "crew fixture missing")
        verify(test.jobsFeed && test.jobsFeed.jobs, "jobs fixture missing")
        panel.crew = test.crewFeed
        panel.jobs = test.jobsFeed
        test.waitShown()

        var curve = panel.transformCurve
        var total = panel.transformMillis
        var files = []
        for (var i = 0; i < test.frames; i++) {
            test.frameIndex = i
            var t = total * i / (test.frames - 1)
            var p = panel.bezierAt(t / total)
            panel.detailOpen = false
            panel.morphProgress = -1
            restWidget.visible = (i === 0)
            panel.visible = (i > 0)
            if (i === 0) {
                frameLabel.text = "0 ms  rest"
            } else if (i <= 2) {
                // the panel arriving: scale 0.96 -> 1 on the same curve
                panel.opacity = 0.35 + 0.65 * p
                panel.scale = 0.96 + 0.04 * p
                frameLabel.text = Math.round(t) + " ms  list opens"
            } else if (i <= 5) {
                panel.opacity = 1
                panel.scale = 1
                frameLabel.text = Math.round(t) + " ms  list"
            } else {
                // list cross fading into the detail on the same curve
                panel.opacity = 1
                panel.scale = 1
                panel.detailOpen = true
                panel.selectedJob = panel.jobForBot(panel.members[0].bot)
                // freeze the morph at this frame's progress: the strip is the
                // code's own cross fade, not a hand drawn approximation
                panel.morphProgress = p
                console.log("FRAME " + i + " job=[" + String(panel.selectedJob ? panel.selectedJob.title : "nil") + "] open=" + panel.detailOpen + " h=" + panel.panelH)
                frameLabel.text = Math.round(t) + " ms  detail " + Math.round(p * 100) + "%"
            }
            wait(40)
            console.log("GRAB " + i + " vis=" + panel.visible + " op=" + panel.opacity.toFixed(2) + " h=" + Math.round(panel.height) + " w=" + panel.width + " do=" + panel.detailOpen + " mh=" + Math.round(panel.height) + " mp=" + panel.morphProgress.toFixed(2) + " detailOp=" + (panel.children.length ? panel.children[panel.children.length-1].opacity : "?"))
            var url = test.grabOne(0, 0, test.cellW, test.cellH)
            if (url)
                files.push(url)
        }
        console.log("FILM frames: " + files.length)
        panel.detailOpen = false
        panel.morphProgress = -1
        wait(30)
        test.assemble(files)
    }

    // the strip itself: the ten frames tiled, labelled, grabbed once
    function assemble(files) {
        strip.model = files
        stripIndex.model = files
        stripRoot.visible = true
        wait(300)
        var got = null
        stripRoot.grabToImage(function (res) { got = res }, Qt.size(stripRoot.width, stripRoot.height))
        var dl = Date.now() + 4000
        while (got === null && Date.now() < dl)
            wait(10)
        if (got === null) {
            console.log("FILM assembly grab failed")
            return
        }
        got.saveToFile((outDir + "/crew-live-transform.png").replace("file://", ""))
        console.log("FILM strip saved: " + outDir + "/crew-live-transform.png")
    }

    Item {
        id: stripRoot
        visible: false
        x: -20000          // off screen: it exists only to be grabbed
        y: -20000
        width: test.cols * (test.cellW + 20) + 20
        height: Math.ceil(test.frames / test.cols) * (test.cellH + 70) + 40

        Rectangle { anchors.fill: parent; color: "#06080a" }

        Repeater {
            id: strip
            model: []

            delegate: Item {
                required property string modelData
                required property int index
                x: 20 + (index % test.cols) * (test.cellW + 20)
                y: 20 + Math.floor(index / test.cols) * (test.cellH + 70)

                Image {
                    width: test.cellW
                    height: test.cellH
                    fillMode: Image.PreserveAspectFit
                    source: modelData !== "" ? ("file://" + modelData) : ""
                    asynchronous: false
                }
            }
        }

        Repeater {
            id: stripIndex
            model: []

            delegate: Text {
                required property string modelData
                required property int index
                x: 20 + (index % test.cols) * (test.cellW + 20)
                y: 20 + Math.floor(index / test.cols) * (test.cellH + 70) + test.cellH + 8
                color: "#b3d0da"
                readonly property int ms: Math.round(600 * index / 9)
                text: index === 0 ? "0 ms  rest"
                    : (index <= 2 ? ms + " ms  list opens"
                       : (index <= 5 ? ms + " ms  list" : ms + " ms  detail"))
                font.family: "Satoshi"
                font.pixelSize: 18
            }
        }
    }
}
