import QtQuick
import "../kit"
import "../live"

// crew-still.qml - harness still of CrewExpanded at 1:1 (1100 x 760) for the
// visual compare against the approved s11 mockup panel. Two markers are
// rewritten by the render command:
//   VIEWSTATE  rest | stale
//   HOVERSTATE empty, or a member name (sets the hover property directly, the
//              same path a real pointer takes through the hit MouseArea)
// The feed is the real crew.json snapshot, read only. For the stale state the
// `generated` stamp is moved back 300 s, which is the real condition the panel
// reacts to; nothing else about the data changes.
Window {
    id: board
    width: 1100
    height: 760
    visible: true
    color: Tokens.field

    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Black.ttf") }

    readonly property string st: "VIEWSTATE"
    readonly property string hv: "HOVERSTATE"
    readonly property string outDir: "/home/nexuslink/.hermes/cache/scratch/hud-live/crew"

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

    readonly property var raw: loadJson("/home/nexuslink/.local/state/nexuslink/crew.json")
    readonly property var feed: board.st === "stale" ? board.aged(board.raw, 300) : board.raw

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
        interval: 600
        running: true
        onTriggered: {
            if (board.raw === null) {
                console.log("STILL FAIL no feed")
                Qt.exit(1)
                return
            }
            board.contentItem.grabToImage(function (r) {
                var name = board.hv !== "" ? "crew-hover.png" : (board.st === "stale" ? "crew-stale.png" : "crew-rest.png")
                var ok = r.saveToFile(board.outDir + "/" + name)
                console.log("STILL " + name + " saved=" + ok
                            + " running=" + panel.runningCount
                            + " members=" + panel.nodeCount
                            + " clusters=" + panel.nodes.length
                            + " stale=" + panel.stale
                            + " dots=" + panel.dots.length
                            + " rows=" + panel.rows.length)
                Qt.quit()
            })
        }
    }
}
