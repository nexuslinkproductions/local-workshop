import QtQuick
import "../kit"
import "../live"

// crewv2-still.qml - harness still of the Crew v2 panel at 70 percent size
// (644 x 434) for the visual compare against s12 crew-v2-rest.png.
//
// Three markers are rewritten by the render command before the run:
//   FEEDPATH    absolute path to the read only crew.json snapshot
//   VIEWSTATE   rest | stale
//   HOVERSTATE  empty, or a member name
//
// The snapshot is read only. For the stale state only `generated` is moved
// back 300 s, which is the real condition the panel reacts to.
Window {
    id: board
    width: 644
    height: 434
    visible: true
    color: Tokens.field

    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

    readonly property string st: "VIEWSTATE"
    readonly property string hv: "HOVERSTATE"
    readonly property string feedPath: "FEEDPATH"
    readonly property string outPath: "OUTPATH"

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
    function aged(feed, secs) {
        if (!feed || typeof feed !== "object")
            return feed
        var c = JSON.parse(JSON.stringify(feed))
        c.generated = Number(c.generated) - secs
        return c
    }
    // The snapshot on disk is a point in time fixture. Shift every stamp by the
    // same delta so the relative ages are untouched and the panel sees a fresh
    // feed. Nothing about the data relationships changes, only the clock.
    function rebase(feed) {
        if (!feed || typeof feed !== "object")
            return feed
        var c = JSON.parse(JSON.stringify(feed))
        var delta = Date.now() / 1000 - Number(c.generated)
        c.generated = Number(c.generated) + delta
        var bots = Array.isArray(c.bots) ? c.bots : []
        for (var i = 0; i < bots.length; i++) {
            var b = bots[i]
            if (isFinite(Number(b.last_active)) && Number(b.last_active) > 0)
                b.last_active = Number(b.last_active) + delta
            if (Array.isArray(b.events))
                for (var j = 0; j < b.events.length; j++)
                    if (Array.isArray(b.events[j]) && isFinite(Number(b.events[j][0])))
                        b.events[j][0] = Number(b.events[j][0]) + delta
        }
        return c
    }

    readonly property var raw: {
        var f = loadJson(board.feedPath)
        if (f === null)
            return null
        var c = rebase(f)
        // FIXTURE: the snapshot has no board block. The three numbers below are
        // the s12 render's board counts (data.json kanban.mac), injected here so
        // the still shows the row. The live panel hides the row without them.
        if (!c.kanban)
            c.kanban = { "mac": { "running": 1, "blocked": 2, "done": 47 } }
        if (board.st === "stale")
            return aged(c, 300)
        return c
    }
    readonly property var feed: board.raw

    Rectangle {
        anchors.fill: parent
        color: Tokens.field
    }

    CrewExpanded {
        id: panel
        anchors.fill: parent
        crew: board.feed
        hoverId: board.hv
    }

    Timer {
        interval: 700
        running: true
        onTriggered: {
            if (board.raw === null) {
                console.log("STILL FAIL no feed at " + board.feedPath)
                Qt.exit(1)
                return
            }
            board.contentItem.grabToImage(function (r) {
                var ok = r.saveToFile(board.outPath)
                console.log("STILL " + board.outPath + " saved=" + ok
                            + " w=" + panel.width + " h=" + panel.height
                            + " scale=" + panel.panelScale
                            + " running=" + panel.runningCount
                            + " members=" + panel.memberCount
                            + " stale=" + panel.stale)
                Qt.quit()
            })
        }
    }
}
