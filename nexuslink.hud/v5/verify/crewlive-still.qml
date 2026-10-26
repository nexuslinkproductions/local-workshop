pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import "../kit"
import "../live"

// crewlive-still.qml - 1:1 stills of the crew panel and the job popup for the
// visual gate. Two grabs: the expanded list, and the detail at the end of its
// morph. Both are the real component; nothing is hand painted.
//
//   OUTDIR is substituted by the render command.
//
// The window paints the deck field colour behind the panel, so a popup that is
// not opaque shows the list (or the page) through it in the PNG.
TestCase {
    id: test
    name: "CrewLiveStill"
    when: windowShown

    readonly property string outDir: "OUTDIR"

    property var crewFeed: ({})
    property var jobsFeed: ({})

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

    // The panel height is a 600 ms morph: a grab taken while it is still
    // moving clips the last rows and reads as a layout bug that is not there.
    function settle() {
        var last = -1
        var deadline = Date.now() + 5000
        while (Date.now() < deadline) {
            wait(120)
            var h = Math.round(panel.height)
            if (h === last && Math.abs(panel.detailFade - (panel.detailOpen ? 1 : 0)) < 0.001)
                return h
            last = h
        }
        return Math.round(panel.height)
    }

    function grab(name, w, h) {
        var got = null
        win.contentItem.grabToImage(function (res) { got = res }, Qt.size(w, h))
        var deadline = Date.now() + 5000
        while (got === null && Date.now() < deadline)
            wait(10)
        if (got === null) {
            console.log("STILL grab failed for " + name)
            return false
        }
        got.saveToFile((outDir + "/" + name + ".png").replace("file://", ""))
        console.log("STILL saved " + outDir + "/" + name + ".png " + w + "x" + h)
        return true
    }

    function test_stills() {
        test.crewFeed = test.freshen(test.loadJson("fixtures/crew-live.json"))
        test.jobsFeed = test.loadJson("fixtures/jobs.json")
        verify(test.crewFeed && test.crewFeed.bots, "crew fixture missing")
        verify(test.jobsFeed && test.jobsFeed.jobs, "jobs fixture missing")
        panel.crew = test.crewFeed
        panel.jobs = test.jobsFeed
        var dl = Date.now() + 4000
        while (!win.visible && Date.now() < dl)
            wait(20)
        wait(300)

        // state 1: the list, one lane opened
        panel.detailOpen = false
        panel.morphProgress = -1
        if (panel.members && panel.members.length > 0)
            panel.toggleRole(panel.members[0].role)
        test.settle()
        win.height = Math.ceil(panel.height) + 40
        wait(200)
        test.grab("crew-list-1to1", win.width, win.height)

        // state 2: the detail settled at the end of the morph
        panel.morphProgress = 1
        panel.detailOpen = true
        panel.selectedJob = panel.jobForBot(panel.members[0].bot)
        console.log("STILL job=" + (panel.selectedJob ? panel.selectedJob.title : "nil"))
        test.settle()
        win.height = Math.ceil(panel.height) + 40
        wait(250)
        console.log("STILL detailFade=" + panel.detailFade.toFixed(3)
                    + " listOpacity=" + Math.max(0, 1 - panel.detailFade).toFixed(3))
        test.grab("crew-detail-1to1", win.width, win.height)

        // state 3: the same scene over a loud background. Any part of the panel
        // or the popup that is not opaque shows magenta, which is counted after
        // the run. A near-black backdrop cannot answer the opacity question.
        bg.color = "#ff00ff"
        wait(200)
        test.grab("crew-detail-alpha", win.width, win.height)
        bg.color = "#06080a"
        wait(100)

        panel.detailOpen = false
        panel.morphProgress = -1
        wait(50)
    }

    Window {
        id: win
        width: 900
        height: 820
        visible: true
        color: "#06080a"

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        Rectangle { id: bg; anchors.fill: parent; color: "#06080a" }

        CrewExpanded {
            id: panel
            x: 20
            y: 20
            crew: test.crewFeed
            jobs: test.jobsFeed
            tick: 12
        }
    }
}
