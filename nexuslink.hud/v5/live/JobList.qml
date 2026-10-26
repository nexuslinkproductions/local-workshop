pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// JobList.qml - the ONE job row list. Crew rows, the Agents popup and (later)
// Quests draw from this file, so a row looks the same everywhere and a click
// always carries the same object to JobDetail.
//
// Source of truth for the look: hud-candidates/crew-v3/agents-popup.jpg (title
// 18 px, meta 16 px, age 16 px right aligned, one solid 3 px rail per state, no
// dots outside the knot, no ellipsis glyph) and crew-v3-expanded.jpg (a fixed
// name column when rows are bots).
//
// A row is:
//   name   bot name, "" when the row is a card. Fixed column when set.
//   title  18 px ink, elided at a word boundary from the right.
//   meta   16 px dim: host, assignee and the one clause that says why.
//   age    in words, right aligned on the title line.
//   state  running | blocked | waiting | idle: picks the rail colour only.
//   job    the job object handed to JobDetail on activation (may be {}).
//
// The list owns no animation and no timer. Rows are laid out from
// `rows` alone; the caller decides the height (implicitHeight follows the row
// count). Nothing here reads the wall clock, so a stale feed cannot make the
// list redraw by itself.
Item {
    id: root

    property var rows: []
    // Two lines, 18 px over 16 px: measured 23 px + 20 px boxes, so 52 px holds
    // them with 3 px under the host word and no overlap. 46 px did not.
    property int rowHeight: 52
    property int nameWidth: 168        // bot name column, crew rows only
    property int railWidth: 3
    property real leftPad: 0
    property real rightPad: 0
    property string emptyText: "no jobs"
    // Card QUESTS-LIVE: the quests popup pins a row in or out of the rotation.
    // Off by default, so the Crew rows and the Agents popup are unchanged; when
    // on, each row gets a small square at the right edge and a press on it
    // toggles instead of opening the row.
    property bool showTrack: false
    // id -> tracked. The list never reads the config itself: the caller owns it.
    property var trackedIds: ({})

    signal rowActivated(var row)
    signal trackToggled(var row)

    readonly property int count: root.rows ? root.rows.length : 0
    readonly property bool isBotList: root.hasName()
    // Width the track square takes off the right edge, 0 when it is off.
    readonly property real trackW: root.showTrack ? 24 : 0
    function tracked(key) {
        var map = root.trackedIds
        if (!map || typeof map !== "object")
            return true
        return map[key] !== false
    }

    implicitWidth: 300
    implicitHeight: Math.max(1, root.count) * root.rowHeight

    // ---- adapter ---------------------------------------------------------
    // One place that knows both feed shapes. Pure: same input, same output, no
    // clock, so a test can assert it without a window.
    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    readonly property var stateColours: ({
        "running": Tokens.acid,
        "blocked": Tokens.amber,
        "waiting": Tokens.white,
        "idle": Tokens.textDim
    })
    function states(raw) {
        var s = str(raw).toLowerCase()
        if (s === "running" || s === "active" || s === "streaming")
            return "running"
        if (s === "blocked" || s === "error" || s === "failed")
            return "blocked"
        if (s === "waiting" || s === "ready" || s === "todo" || s === "scheduled"
                || s === "triage" || s === "idle")
            return "waiting"
        return "idle"
    }
    function ageText(s) {
        var n = Number(s)
        if (!isFinite(n) || n < 0)
            return ""
        if (n < 60)
            return "just now"
        if (n < 3600)
            return Math.floor(n / 60) + "m"
        if (n < 86400)
            return Math.floor(n / 3600) + "h"
        return Math.floor(n / 86400) + "d"
    }
    function norm(r, i) {
        if (!r || typeof r !== "object")
            return null
        var title = str(r.title)
        var name = str(r.name)
        if (title === "" && name === "")
            return null
        // a card with no meta still says where it runs
        var meta = str(r.meta)
        if (meta === "" && str(r.host) !== "") {
            meta = str(r.host)
            if (str(r.sub) !== "")
                meta += "  " + str(r.sub)
        }
        return {
            "key": str(r.id) !== "" ? str(r.id) : (name + "#" + i),
            "name": name,
            "title": title !== "" ? title : name,
            "meta": meta,
            "age": str(r.age) !== "" ? str(r.age) : root.ageText(r.age_s),
            "state": root.states(r.state),
            "job": (r.job && typeof r.job === "object") ? r.job : r
        }
    }
    function adapt(raw) {
        var out = []
        var list = []
        if (Array.isArray(raw))
            list = raw
        else if (raw && typeof raw === "object" && Array.isArray(raw.jobs))
            list = raw.jobs
        for (var i = 0; i < list.length; i++) {
            var n = root.norm(list[i], i)
            if (n !== null)
                out.push(n)
        }
        return out
    }
    function hasName() {
        var r = root.rows || []
        for (var i = 0; i < r.length; i++)
            if (r[i] && str(r[i].name) !== "")
                return true
        return false
    }

    // ---- empty face ------------------------------------------------------
    Text {
        x: root.leftPad
        y: 8
        visible: root.count === 0
        text: root.emptyText
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightRegular
    }

    // ---- rows ------------------------------------------------------------
    Repeater {
        model: root.rows

        delegate: Item {
            id: row
            required property var modelData
            required property int index
            width: root.width
            height: root.rowHeight
            y: row.index * root.rowHeight

            Rectangle {
                x: root.leftPad
                y: 9
                width: root.railWidth
                height: row.height - 18
                color: root.stateColours[row.modelData.state] || Tokens.textDim
                opacity: row.modelData.state === "idle" ? 0.6 : 1
            }

            Text {
                id: nameText
                x: root.leftPad + 20
                y: 6
                visible: root.isBotList && row.modelData.name !== ""
                width: root.nameWidth - 20
                text: root.str(row.modelData.name)
                color: Tokens.ink
                elide: Text.ElideRight
                font.family: Tokens.fontFamily
                font.pixelSize: 18
                font.weight: Tokens.weightMedium
            }

            Text {
                id: titleText
                x: root.isBotList && row.modelData.name !== ""
                   ? root.leftPad + root.nameWidth + 10 : root.leftPad + 20
                y: 6
                width: row.width - x - root.rightPad - 64 - root.trackW
                text: root.str(row.modelData.title)
                color: Tokens.ink
                elide: Text.ElideRight
                font.family: Tokens.fontFamily
                font.pixelSize: 18
                font.weight: Tokens.weightRegular
            }

            Text {
                id: ageText
                y: 7
                x: row.width - root.rightPad - width - root.trackW
                text: root.str(row.modelData.age)
                color: Tokens.textDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightRegular
            }

            Text {
                id: metaText
                x: titleText.x
                y: 29
                visible: row.modelData.meta !== ""
                width: Math.max(0, row.width - x - root.rightPad - 8)
                text: root.str(row.modelData.meta)
                color: row.modelData.state === "blocked" ? Tokens.amber : Tokens.textDim
                elide: Text.ElideRight
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightRegular
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.rowActivated(row.modelData)
            }

            // The pin: a small square, filled when the card is in the rotation,
            // an outline when it is not. Declared above the row's own MouseArea
            // in paint order, so a press here toggles and does not open the row.
            Item {
                visible: root.showTrack
                x: row.width - root.rightPad - 14
                y: row.height / 2 - 7
                width: 14
                height: 14

                readonly property bool on: root.tracked(row.modelData.key)

                Rectangle {
                    anchors.fill: parent
                    radius: 0
                    color: parent.on ? Tokens.acid : "transparent"
                    border.color: parent.on ? Tokens.acid : Tokens.textDim
                    border.width: 1
                    opacity: parent.on ? 0.9 : 0.55
                }
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -6
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.trackToggled(row.modelData)
                }
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: Tokens.white
                opacity: 0.06
            }
        }
    }
}
