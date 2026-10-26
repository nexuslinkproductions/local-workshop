import QtQuick
import "../kit"
import "../live"

// quests-r6-still.qml - one still of the card, at 2x, for review.
//
// Top half: the card at rest with the 2 px caret after a typed title.
// Bottom half: the transition picker open, all nine names listed (the eight
// digital candidates plus Slide). No name is hovered: a hover dims the panel to
// 0.10 by design, and this still is for the panel's layout, not for the preview
// path, which tst_quests_transition proves with real pointer events.
//
// Render it with tools/qml-shot.sh, which cannot set properties, hence the two
// widgets in one root:
//
//   tools/qml-shot.sh nexuslink.hud/v5/verify/quests-r6-still.qml /tmp/q6.png 840 640
Item {
    id: root
    width: 840
    height: 640

    readonly property var pool: [
        { "id": "hud-knot-m1", "title": "Knot M1", "short": "Knot M1", "state": "active",
          "reason": "commits landed 1 h ago, nothing waiting on you", "host": "mac",
          "tracked": true, "last_h": 1, "next": "install the M1 shader on Linux, then the idle CPU gate" },
        { "id": "crew-v2", "title": "Crew v2", "short": "Crew v2", "state": "active",
          "reason": "the lane split is open, four roles unfilled", "host": "mac",
          "tracked": true, "last_h": 11, "next": "decide the lane split before Friday" },
        { "id": "vari8-verify", "title": "Vari8 verify", "short": "Vari8 verify", "state": "blocked",
          "reason": "waiting on the pg17 dump from the old box", "host": "linux",
          "tracked": true, "last_h": 52, "next": "ask Mike for the dump" }
    ]

    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

    Rectangle { anchors.fill: parent; color: Tokens.field }

    QuestsConfig { id: qcfg }

    // ---- top: at rest, caret solid after typing
    QuestsWidget {
        x: 0
        y: 0
        scale: 2
        transformOrigin: Item.TopLeft
        tick: 20.0
        pool: root.pool
        config: qcfg
    }

    // ---- bottom: the picker. The one second hover preview dims the panel to
    // 0.10 by design, so it is not triggered here: this still is for the
    // panel's layout, tst_quests_transition proves the preview path.
    QuestsWidget {
        id: openCard
        x: 0
        y: 320
        scale: 2
        transformOrigin: Item.TopLeft
        tick: 60.0
        pool: root.pool
        config: qcfg
        pickerOpen: true
    }
}
