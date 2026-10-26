import QtQuick
import "../kit"
import "../live"

// crewlive-perf.qml - the idle cost probe for the crew list and its popup.
//
// The deck is loaded with its real 24 Hz ambient tick and left alone. OPENPANEL
// is substituted by tools/mac/measure-crewlive.sh: 0 is the deck at rest (crew
// panel closed), 1 opens the crew list, 2 opens the list and then a job detail,
// which is the worst case he can leave on screen.
//
// Nothing here forces a repaint: the number the tool reports is whatever the
// deck asks for by itself, sampled from the process, not from a frame counter.
// QUITMS is the run length.
Item {
    id: root
    width: 2560
    height: 1440

    readonly property int openPanel: OPENPANEL
    readonly property int quitMs: QUITMS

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
        try {
            return JSON.parse(xhr.responseText)
        } catch (e) {
            return null
        }
    }

    Component.onCompleted: {
        root.crewFeed = root.freshen(root.loadJson("fixtures/crew-live.json"))
        root.jobsFeed = root.loadJson("fixtures/jobs.json")
        if (root.openPanel > 0)
            deck.view = "crew"
        if (root.openPanel > 1) {
            var panel = deck.crewPanelItem
            if (panel && panel.memberCount > 0)
                panel.openJob(panel.members[0])
        }
        console.log("PERF open=" + root.openPanel + " members="
                    + (root.crewFeed && root.crewFeed.bots ? root.crewFeed.bots.length : 0))
    }

    DeckView {
        id: deck
        width: 2560
        height: 1440
        shown: true
        autoTick: true
        now: new Date()
        crew: root.crewFeed
        jobs: root.jobsFeed
        agents: ({ "status": "fresh", "running": 3, "blocked": 2, "waiting": 4,
                   "byHost": { "mac": { "state": "fresh", "running": 3 } } })
        apps: []
    }

    Timer {
        interval: root.quitMs
        running: true
        onTriggered: Qt.exit(0)
    }
}
