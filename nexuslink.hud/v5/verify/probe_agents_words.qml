// probe_agents_words.qml - the deck word counter of tst_quests_live test_10,
// run against a DECK WITH FEEDS: three running jobs on the boards, three rows
// in the jobs feed. Prints "deck words: N | ..." and exits.
//
//   ( cd nexuslink.hud/v5/verify && QT_QPA_PLATFORM=offscreen \
//     QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic QML_XHR_ALLOW_FILE_READ=1 \
//     /opt/homebrew/opt/qt/bin/qml probe_agents_words.qml )
//
// Same counter as the suite on purpose: the card compares its number against
// the one that counter prints on the base head, so both must be the same code.
import QtCore
import QtQuick
import "../kit"
import "../live"

Window {
    id: win
    width: 2560
    height: 1440
    visible: true
    color: Tokens.field

    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

    Rectangle { anchors.fill: parent; color: Tokens.field }

    // three running jobs, the face Marcel quoted for the live deck
    // (4 running, 15 blocked, 13 waiting, L 0, M 4, L stale 7d): three rows,
    // counts 3 running, 15 blocked, 13 waiting, the Linux board a week quiet.
    readonly property var feed: ({
        "fetchedAt": 1793025502,
        "host": "both",
        "jobs": [
            { "id": "t_a", "title": "M3 repair r1 zero dashes proof", "state": "running",
              "host": "Mac", "assignee": "tenten", "age_s": 933,
              "sub": "started 15m ago", "next": "", "events": [] },
            { "id": "t_b", "title": "Find opens a real directory overview", "state": "running",
              "host": "Linux", "assignee": "levi", "age_s": 612,
              "sub": "started 10m ago", "next": "", "events": [] },
            { "id": "t_c", "title": "Quests card live rows", "state": "running",
              "host": "Mac", "assignee": "yamato", "age_s": 240,
              "sub": "started 4m ago", "next": "", "events": [] }
        ]
    })

    readonly property var counts: ({
        "status": "fresh", "running": 3, "blocked": 15, "waiting": 13, "ageS": 30,
        "blockedWindowDays": 7,
        "byHost": {
            "mac": { "state": "fresh", "ok": true, "running": 3, "blocked": 15,
                     "waiting": 13, "ageS": 30 },
            "linux": { "state": "stale", "ok": true, "running": 0, "blocked": 0,
                       "waiting": 0, "ageS": 604800 }
        }
    })

    DeckView {
        id: deck
        x: 0
        y: 0
        width: 2560
        height: 1440
        autoTick: false
        tick: 12.3
        agents: win.counts
        jobs: win.feed
    }

    function drawnWords(item, out) {
        var n = 0
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c.visible === false)
                continue
            if (c.text !== undefined && String(c.text).length > 0) {
                var w = String(c.text).trim().split(/\s+/).length
                n += w
                if (out !== undefined)
                    out.push(w + ":" + String(c.text))
            }
            n += drawnWords(c, out)
        }
        return n
    }

    Timer {
        interval: 900
        running: true
        onTriggered: {
            var out = []
            var n = win.drawnWords(deck, out)
            console.log("deck words: " + n + " | " + out.join(" / "))
            Qt.exit(0)
        }
    }
}
