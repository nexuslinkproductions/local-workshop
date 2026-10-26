import QtQuick
import "../kit"
import "../live"

// rest-perf.qml - idle cost probe for the deck AT REST (no popup open).
//
// The ablation rig behind tools/mac/measure-rest.sh. Three markers are rewritten
// per run, so one scene serves every row of the table:
//   AUTOTICK  1 the shipped 24 Hz ambient tick, 0 a frozen deck
//   FEEDS     1 real crew and jobs fixtures, 0 empty feeds
//   QUITMS    run length in ms
// Nothing here forces a repaint: the deck asks for its own frames and the
// sampling reads CPU time from the process, never from a frame counter.
// QUITMS must outlast the sample window in tools/mac/measure-rest.sh.
Item {
    id: root
    width: 2560
    height: 1440

    readonly property int autoTickOn: AUTOTICK
    readonly property int feedsOn: FEEDS
    readonly property int quitMs: QUITMS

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
        try {
            return JSON.parse(xhr.responseText)
        } catch (e) {
            return null
        }
    }

    Component.onCompleted: {
        if (root.feedsOn) {
            root.crewFeed = root.freshen(root.loadJson("fixtures/crew-live.json"))
            root.jobsFeed = root.loadJson("fixtures/jobs.json")
        }
        console.log("PERF autotick=" + root.autoTickOn + " feeds=" + (root.feedsOn ? 1 : 0)
                    + " members=" + (root.crewFeed && root.crewFeed.bots ? root.crewFeed.bots.length : 0))
    }

    DeckView {
        id: deck
        width: 2560
        height: 1440
        shown: true
        autoTick: root.autoTickOn === 1
        now: new Date()
        crew: root.crewFeed
        jobs: root.jobsFeed
        agents: root.feedsOn
                ? ({ "status": "fresh", "running": 3, "blocked": 2, "waiting": 4,
                     "byHost": { "mac": { "state": "fresh", "running": 3 } } })
                : ({})
        apps: []
    }

    Timer {
        interval: root.quitMs
        running: true
        onTriggered: Qt.exit(0)
    }
}
