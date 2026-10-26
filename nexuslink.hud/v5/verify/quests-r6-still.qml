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
//   tools/qml-shot.sh nexuslink.hud/v5/verify/quests-r6-still.qml /tmp/q6.png 840 700
//
// The strip under the card is a font gate, not decoration. qml-shot.sh has no
// access to a page's font API, so the proof has to be inside the frame: the
// three FontLoaders must report Ready AND a TextMetrics advance in Satoshi must
// differ from the same string in a family that does not exist (an absent family
// resolves to the same default face a missing file would fall back to, so equal
// widths mean the TTF never loaded). `fontOk` selects the wording and the
// colour, and sheet6.py reads that band back out of the PNG: acid and the
// measured numbers means pass, anything red or missing means the still fails
// the render with exit 1.
Item {
    id: root
    width: 840
    height: 700

    readonly property bool fontOk: flRegular.status === FontLoader.Ready
                                   && flMedium.status === FontLoader.Ready
                                   && flBold.status === FontLoader.Ready
                                   && Tokens.fontFamily === "Satoshi"
                                   && Math.abs(tmSatoshi.advanceWidth - tmAbsent.advanceWidth) > 10.0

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

    FontLoader { id: flRegular; source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { id: flMedium; source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { id: flBold; source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

    // The two probes the gate compares. The string is the mixed alphabet on
    // purpose: "HHHHH" is a trap, because Satoshi's H advance is 722/1000 em and
    // so is the default face's, so equal widths would prove nothing either way.
    // At 100 px this string measures 1826.86 in Satoshi and 1805.19 in a family
    // that does not resolve. The gate threshold is 10 px, not 50, because the
    // real margin in Qt is 21.7 px.
    TextMetrics {
        id: tmSatoshi
        font.family: Tokens.fontFamily
        font.pixelSize: 100
        text: "abcdefghijklmnopqrstuvwxyz0123456789"
    }
    TextMetrics {
        id: tmAbsent
        font.family: "__no_such_family_quests_r6__"
        font.pixelSize: 100
        text: "abcdefghijklmnopqrstuvwxyz0123456789"
    }

    // The gate line. Acid and the measured advance when the fonts are real,
    // red and a plain statement when they are not. z: 10 because it is declared
    // above the field Rectangle below it, and an unstacked order paints the
    // background straight over it (the first attempt did exactly that and the
    // gate band came back as one flat colour).
    Text {
        z: 10
        x: 2
        y: 654
        text: root.fontOk
              ? "SATOSHI 400/500/700 READY   ADVANCE " + tmSatoshi.advanceWidth.toFixed(2)
                + " VS " + tmAbsent.advanceWidth.toFixed(2) + " ABSENT"
              : "FONT GATE FAILED: A FACEMETRIC OR A LOADER IS NOT SATOSHI"
        color: root.fontOk ? Tokens.acid : Tokens.red
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightBold
        font.letterSpacing: 16 * 0.08
    }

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
