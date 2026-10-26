import QtQuick
import "../kit"
import "../live"

// agents-brief-still.qml - self-grabbing stills for card AGENTS-BRIEF, modelled
// on corners-grab.qml. The output filename chooses the state:
//
//   tools/mac/render-still.sh <dir>/rest-3.png  <abs>/nexuslink.hud/v5/verify/agents-brief-still.qml
//   tools/mac/render-still.sh <dir>/rest-5.png  <abs>/nexuslink.hud/v5/verify/agents-brief-still.qml
//   tools/mac/render-still.sh <dir>/rest-0.png  <abs>/nexuslink.hud/v5/verify/agents-brief-still.qml
//   tools/mac/render-still.sh <dir>/popup.png   <abs>/nexuslink.hud/v5/verify/agents-brief-still.qml
//
// The scene path must be ABSOLUTE: render-still.sh tests -f "$scene" before it
// cds into verify/, so a relative path fails with "QQmlApplicationEngine failed
// to load component" (and the frame it writes is a stale/blank one).
// rest-3: the doc fixture, exactly three running rows (counts 3/15/13, linux
//         stale 7d): three job lines, no "+N more".
// rest-5: five rows, two running then three blocked: the amber bar shows inside
//         the three lines and the fourth line is "+2 more".
// rest-0: a live feed with no running and no blocked rows ("nothing running").
// popup:  the doc fixture with the Agents popup open over the deck.
Window {
    id: win
    width: 2560
    height: 1440
    visible: true
    color: Tokens.field

    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

    Environment {
        anchors.fill: parent
        origin: Qt.point(0, 0)
        world: Qt.rect(0, 0, 2560, 1440)
    }

    readonly property string outPath: {
        var a = Qt.application.arguments
        for (var i = a.length - 1; i >= 0; i--) {
            if (a[i].length > 4 && a[i].substr(a[i].length - 4) === ".png")
                return a[i]
        }
        return "/tmp/agents-brief-rest-3.png"
    }
    readonly property string mode: {
        var base = win.outPath
        var slash = base.lastIndexOf("/")
        if (slash >= 0)
            base = base.substr(slash + 1)
        return base.substr(0, base.length - 4)
    }

    readonly property var feed3: ({
        "fetchedAt": 1793025502, "host": "both",
        "jobs": [
            { "id": "t_a", "title": "M3 repair r1 zero dashes proof", "state": "running",
              "host": "Mac", "assignee": "tenten", "age_s": 933,
              "sub": "started 15m ago", "next": "prove zero dashes",
              "events": [ { "ts": 1793025442, "kind": "heartbeat", "text": "" },
                          { "ts": 1793025419, "kind": "heartbeat",
                            "text": "D1 dashes fixed, D2 test rewritten (green on head)" } ] },
            { "id": "t_b", "title": "Find opens a real directory overview", "state": "running",
              "host": "Linux", "assignee": "levi", "age_s": 612,
              "sub": "started 10m ago", "next": "", "events": [] },
            { "id": "t_c", "title": "Quests card live rows", "state": "running",
              "host": "Mac", "assignee": "yamato", "age_s": 240,
              "sub": "started 4m ago", "next": "", "events": [] }
        ]
    })
    readonly property var feed5: ({
        "fetchedAt": 1793025502, "host": "both",
        "jobs": [
            { "id": "t_a", "title": "M3 repair r1 zero dashes proof", "state": "running",
              "host": "Mac", "assignee": "tenten", "age_s": 933,
              "sub": "started 15m ago", "next": "prove zero dashes",
              "events": [ { "ts": 1793025419, "kind": "heartbeat",
                            "text": "D1 dashes fixed, D2 test rewritten (green on head)" } ] },
            { "id": "t_b", "title": "Find opens a real directory overview", "state": "running",
              "host": "Linux", "assignee": "levi", "age_s": 612,
              "sub": "started 10m ago", "next": "", "events": [] },
            { "id": "t_c", "title": "Verifier verdict replay", "state": "blocked",
              "host": "Linux", "assignee": "neji", "age_s": 5400,
              "sub": "blocked 1h ago", "next": "wait on the board read", "events": [] },
            { "id": "t_d", "title": "Storage popup repair", "state": "blocked",
              "host": "Mac", "assignee": "shino", "age_s": 7200,
              "sub": "blocked 2h ago", "next": "no disk data", "events": [] },
            { "id": "t_e", "title": "Feed sanitise round two", "state": "blocked",
              "host": "Linux", "assignee": "roger", "age_s": 9000,
              "sub": "blocked 2h ago", "next": "read the feed contract", "events": [] }
        ]
    })
    readonly property var feed0: ({ "fetchedAt": 1793025502, "host": "both", "jobs": [] })
    // popup: three blocked rows, one per precedence case of the "what it is
    // doing" field (event text, then next, then "no update"), so the render
    // shows the field the card asked for instead of an empty list.
    readonly property var feedP: ({
        "fetchedAt": 1793025502, "host": "both",
        "jobs": [
            { "id": "b_1", "title": "Verifier verdict replay", "state": "blocked",
              "host": "Linux", "assignee": "neji", "age_s": 5400,
              "sub": "blocked 1h ago", "next": "wait on the board read",
              "events": [ { "ts": 1793025419, "kind": "blocked",
                            "text": "waiting on the Mac board read" } ] },
            { "id": "b_2", "title": "Storage popup repair", "state": "blocked",
              "host": "Mac", "assignee": "shino", "age_s": 7200,
              "sub": "blocked 2h ago", "next": "no disk data",
              "events": [ { "ts": 1793025000, "kind": "heartbeat", "text": "" } ] },
            { "id": "b_3", "title": "Feed sanitise round two", "state": "blocked",
              "host": "Linux", "assignee": "roger", "age_s": 9000,
              "sub": "blocked 2h ago", "next": "", "events": [] }
        ]
    })

    readonly property var counts3: ({
        "status": "fresh", "running": 3, "blocked": 15, "waiting": 13, "ageS": 30,
        "blockedWindowDays": 7,
        "byHost": {
            "mac": { "state": "fresh", "ok": true, "running": 3, "blocked": 15,
                     "waiting": 13, "ageS": 30 },
            "linux": { "state": "stale", "ok": true, "running": 0, "blocked": 0,
                       "waiting": 0, "ageS": 604800 }
        }
    })
    readonly property var counts0: ({
        "status": "fresh", "running": 0, "blocked": 0, "waiting": 0, "ageS": 30,
        "blockedWindowDays": 7,
        "byHost": {
            "mac": { "state": "fresh", "ok": true, "running": 0, "blocked": 0,
                     "waiting": 0, "ageS": 30 },
            "linux": { "state": "fresh", "ok": true, "running": 0, "blocked": 0,
                       "waiting": 0, "ageS": 30 }
        }
    })

    readonly property var countsP: ({
        "status": "fresh", "running": 2, "blocked": 3, "waiting": 13, "ageS": 30,
        "blockedWindowDays": 7,
        "byHost": {
            "mac": { "state": "fresh", "ok": true, "running": 2, "blocked": 2,
                     "waiting": 13, "ageS": 30 },
            "linux": { "state": "stale", "ok": true, "running": 0, "blocked": 1,
                       "waiting": 0, "ageS": 604800 }
        }
    })

    readonly property bool isPopup: win.mode === "popup"
    readonly property bool isEmpty: win.mode === "rest-0"
    readonly property bool isFive: win.mode === "rest-5"

    DeckView {
        id: deck
        anchors.fill: parent
        underEnvironment: true
        autoTick: false
        tick: 12.3
        now: new Date(2026, 9, 26, 12, 0, 0)
        agents: win.isEmpty ? win.counts0
                : ((win.isPopup || win.isFive) ? win.countsP : win.counts3)
        jobs: win.isEmpty ? win.feed0
              : (win.isPopup ? win.feedP : (win.isFive ? win.feed5 : win.feed3))
        instantFocus: win.isPopup
        view: win.isPopup ? "agents" : ""
    }

    Timer {
        interval: 2600
        running: true
        repeat: false
        onTriggered: {
            win.contentItem.grabToImage(function (res) {
                res.saveToFile(win.outPath)
                // No size guard here: Qt 6's grab result carries no width on
                // this build (it logged "undefinedxundefined"), so the guard
                // could never fire. The real net is one layer up:
                // tools/mac/render-still.sh removes the file first and fails
                // when the PNG is absent or flat.
                console.log("BRIEF grab " + win.outPath)
                Qt.exit(0)
            })
        }
    }
}
