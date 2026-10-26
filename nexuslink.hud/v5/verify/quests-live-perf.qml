import QtQuick
import "../kit"
import "../live"

// quests-live-perf.qml - the idle cost probe for the Quests card.
//
// tools/mac/measure-quests-live.sh runs it three times on the same
// 2560 x 1440 field, with the deck's own clock (24 Hz, Tokens.ambientHz):
//   MODE 0  the card hidden (shown false): no seam, no typing, no rotation
//           timer. This is the process floor.
//   MODE 1  the card drawn and at rest. Nothing animates between rotations, so
//           this is the idle number the card's acceptance names.
//   MODE 2  the card drawn, and one rotation step fired every 2 s, so the seam
//           and the typing run continuously. This is the busiest the card ever
//           gets, and the number to read against 0.5 percent of a core.
// The difference against MODE 0 is the card's own cost; the absolute figure
// includes the rasterizer. MODE and QUITMS are substituted by the script.
//
// The clock here is the deck's: one Timer at the ambient rate writing `tick`,
// exactly what DeckView does. The card itself must not add a second one
// (tst_quests_transition counts them).
Item {
    id: root
    width: 2560
    height: 1440

    readonly property int mode: MODE
    readonly property bool live: root.mode !== 0
    readonly property int quitMs: QUITMS
    property real tick: 0

    // The open pool shape feeds/jobs.sh produces, four rows, so the card has a
    // title to type and a pager with four segments.
    property var jobs: ({
        "fetchedAt": 1792849000, "host": "both",
        "jobs": [
            { "id": "t_a1", "title": "Quests live card in the today slot", "state": "running",
              "host": "Mac", "age_s": 5400, "sub": "started 1h ago", "next": "" },
            { "id": "t_b2", "title": "Verifier verdict on the repaired seam", "state": "blocked",
              "host": "Linux", "age_s": 190000, "sub": "blocked: two rulings fail as written",
              "next": "two rulings fail as written, rerun after the repair" },
            { "id": "t_c3", "title": "Storage popup utilities", "state": "waiting",
              "host": "Mac", "age_s": 900, "sub": "todo, not started", "next": "" },
            { "id": "t_d4", "title": "Fleet digest for the week", "state": "waiting",
              "host": "Linux", "age_s": 400000, "sub": "todo, not started", "next": "" }
        ]
    })

    Rectangle {
        anchors.fill: parent
        color: Tokens.field
    }

    Timer {
        id: ticker
        property double t0: Date.now()
        interval: Math.round(1000 / Tokens.ambientHz)
        repeat: true
        running: true
        onTriggered: root.tick = (Date.now() - t0) / 1000
    }

    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

    QuestsWidget {
        id: card
        x: 2060
        y: 84
        tick: root.tick
        shown: root.live
        jobs: root.jobs
    }

    // MODE 2 only: fire the rotation the way the 45 s Timer does, often enough
    // that the seam and the typing never stop. Harness timer, not card timer.
    Timer {
        interval: 2000
        repeat: true
        running: root.mode === 2
        onTriggered: card.next()
    }

    Timer {
        interval: root.quitMs
        running: true
        onTriggered: Qt.quit()
    }
}
