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
//
// QUESTS-OPS: the quests popup used to clip the pool itself (a maxRows slice
// plus a "+N more open" line) because the list had no scrolling anywhere, so
// every row past the slice was unreachable. The list now wraps its rows in
// one Flickable: `scrollable` + `viewportH` turn that mode on, and off (the
// default) it is the same Repeater over `rows` it always was, so the Crew and
// Agents callers move nothing. While scrollable, `selectedIndex` marks the
// row the keys are on (title in Tokens.white plus a full width rule under it,
// never a dot), `ensureVisible` keeps it inside the viewport, and a 3 px bar
// inside rightPad shows the viewport's share of the content while the content
// does not fit.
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

    // QUESTS-OPS part B1: the row's priority tag. Off by default, so the crew
    // rows and the Agents popup are untouched; the quests popup turns it on
    // and hands rows that carry `pri` (rank 1..4). P3 is the default rank and
    // prints nothing at rest, so a normal list looks exactly like it did.
    property bool showPriority: false

    // QUESTS-OPS part B2: the multi select column. Off by default so the crew
    // and agents callers are byte for byte unchanged; when on, each row gets
    // a square tick at the left edge and the state rail moves right by 18 px
    // so nothing overlaps. The caller owns the id->tick map and gets the
    // toggle back as a signal, exactly like trackToggled.
    property bool showSelect: false
    property var checkedIds: ({})
    // Space the tick column costs on the left, 0 when it is off.
    readonly property real selectW: root.showSelect ? 18 : 0
    function checked(key) {
        var map = root.checkedIds
        if (!map || typeof map !== "object")
            return false
        return map[key] === true
    }
    signal tickToggled(var row)

    // ---- scroll mode (quests; off everywhere else) -----------------------
    // scrollable + viewportH > 0 caps the item at the viewport and lets the
    // Flickable carry the rest; viewportH = 0 follows the rows, which is the
    // old behaviour down to the same implicitHeight.
    property bool scrollable: false
    property int viewportH: 0
    // The row the keys are on. -1 is "no row", also the honest state for the
    // callers that never navigate (crew, agents).
    property int selectedIndex: -1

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

    readonly property int contentH: Math.max(1, root.count) * root.rowHeight
    // The visible window: capped at viewportH when the caller set one, else the
    // full content. The item's own height follows this.
    readonly property int viewH: root.viewportH > 0
        ? Math.min(root.viewportH, root.contentH) : root.contentH
    readonly property real scrollMax: Math.max(0, root.contentH - root.height)
    readonly property bool overflow: root.scrollable && root.scrollMax > 0
    readonly property var selectedRow: (root.selectedIndex >= 0
        && root.selectedIndex < root.count) ? root.rows[root.selectedIndex] : null
    // The moving thumb: as tall as the viewport's share of the content, and at
    // the bottom of the track when the scroll is at the bottom. Same formula
    // the crew popup's 2 px indicator uses, at the 3 px the card asks for.
    readonly property real barH: root.contentH > 0
        ? Math.max(24, root.height * root.height / root.contentH) : 0
    readonly property real barY: root.scrollMax > 0
        ? (root.height - root.barH) * (flick.contentY / root.scrollMax) : 0
    readonly property alias scroller: flick
    readonly property alias scrollBarItem: scrollBar

    implicitWidth: 300
    implicitHeight: root.viewH

    // ---- selection -------------------------------------------------------
    // ensureVisible clamps contentY so the whole selected row sits inside the
    // window; it never scrolls past either end, so the first and last rows are
    // reachable without a peek beyond the content.
    function ensureVisible(index) {
        if (index < 0 || index >= root.count)
            return
        var top = index * root.rowHeight
        var bottom = top + root.rowHeight
        var y = flick.contentY
        if (top < y)
            y = top
        else if (bottom > y + root.height)
            y = bottom - root.height
        flick.contentY = Math.max(0, Math.min(root.scrollMax, y))
    }
    // The one clamp every navigation function routes through: a valid list
    // always lands on 0..count-1 (Up on the first row stays, it does not drop
    // the marker or wrap to the end), and an empty list keeps the honest -1
    // and never produces a jump.
    function setSelection(i) {
        if (root.count === 0) {
            root.selectedIndex = -1
            return
        }
        root.selectedIndex = Math.max(0, Math.min(root.count - 1, i))
        root.ensureVisible(root.selectedIndex)
    }
    function moveSelection(delta) {
        if (root.count === 0)
            return
        root.setSelection(root.selectedIndex < 0
            ? (delta > 0 ? 0 : root.count - 1) : root.selectedIndex + delta)
    }
    function pageSelection(dir) {
        root.moveSelection(dir * Math.max(1, Math.floor(root.height / root.rowHeight)))
    }
    function firstRow() {
        root.setSelection(0)
    }
    function lastRow() {
        root.setSelection(root.count - 1)
    }
    // A pointer or wheel scroll moves contentY without touching the keys;
    // the selection follows the view so the next key continues from the row
    // the user is looking at instead of pulling the view back to a stale
    // marker. A keyed selection is already inside the window (ensureVisible),
    // so this only ever moves the index after a pointer scroll: to the first
    // fully visible row, directly, no animation and no timer.
    function followScroll() {
        if (!root.scrollable || root.count === 0)
            return
        var i = root.selectedIndex
        var top = i * root.rowHeight
        var y = flick.contentY
        if (i >= 0 && top >= y - 0.01
                && top + root.rowHeight <= y + flick.height + 0.01)
            return
        var first = Math.ceil((y - 0.01) / root.rowHeight)
        root.selectedIndex = Math.max(0, Math.min(root.count - 1, first))
    }
    // A shorter list can leave the selection and the scroll offset past the
    // end; pull both back inside. Guarded like CrewExpanded: handlers can fire
    // while the Flickable is still being constructed.
    onCountChanged: {
        if (root.selectedIndex >= root.count)
            root.setSelection(root.count - 1)
        if (flick && flick.contentY > root.scrollMax)
            flick.contentY = Math.max(0, root.scrollMax)
    }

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
    // The rows always paint inside the Flickable: with scrollable off it is
    // interactive:false and exactly the content height, so the delegate sees
    // the same coordinates it had on the bare Item.
    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: root.contentH
        flickableDirection: Flickable.VerticalFlick
        interactive: root.scrollable && root.overflow
        boundsBehavior: Flickable.StopAtBounds
        clip: root.scrollable
        onContentYChanged: root.followScroll()

        Repeater {
            model: root.rows

            delegate: Item {
                id: row
                objectName: "jobRow"
                required property var modelData
                required property int index
                readonly property bool selected: root.selectedIndex === row.index
                // The priority tag: drawn only when the caller opted in and the
                // rank is not the P3 default, so untouched rows print nothing.
                readonly property int pri: Number(row.modelData.pri)
                readonly property bool priTag: root.showPriority && row.pri >= 1
                                               && row.pri !== 3
                width: root.width
                height: root.rowHeight
                y: row.index * root.rowHeight

                // The tick: a 14 px square, acid fill when ticked, a 1 px
                // dim outline when not. No dots, no radius, like the pin.
                // Declared above the row MouseArea so a press toggles and
                // does not open the row.
                Item {
                    visible: root.showSelect && !row.modelData.isSprint
                    x: root.leftPad
                    y: row.height / 2 - 7
                    width: 14
                    height: 14

                    readonly property bool on: root.checked(row.modelData.id)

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
                        onClicked: root.tickToggled(row.modelData)
                    }
                }

                Rectangle {
                    x: root.leftPad + root.selectW
                    y: 9
                    width: root.railWidth
                    height: row.height - 18
                    color: root.stateColours[row.modelData.state] || Tokens.textDim
                    opacity: row.modelData.state === "idle" ? 0.6 : 1
                }

                Text {
                    id: nameText
                    x: root.leftPad + root.selectW + 20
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
                       ? root.leftPad + root.selectW + root.nameWidth + 10
                       : root.leftPad + root.selectW + 20
                    y: 6
                    width: row.width - x - root.rightPad - 64 - root.trackW
                    text: root.str(row.modelData.title)
                    // the marker is the title stepping from ink to white plus the
                    // full width rule below; the state rail never joins in
                    color: row.selected ? Tokens.white : Tokens.ink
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

                // The tag is a text mark at the head of the meta line, not a
                // second bar and never a dot: the left rail stays state only.
                // P1 is acid, P2 is ice, P4 is dim - a temperature ladder, and
                // P3 draws nothing so the row is unchanged.
                Text {
                    id: priTagText
                    x: titleText.x
                    y: 29
                    visible: row.priTag
                    text: "P" + row.pri
                    color: row.pri === 1 ? Tokens.acid
                         : (row.pri === 2 ? Tokens.ice : Tokens.textDim)
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightMedium
                }

                Text {
                    id: metaText
                    x: titleText.x + (row.priTag ? priTagText.width + 8 : 0)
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
                    // every row keeps the 6 percent hairline; the selected row's
                    // rule steps up instead of a dot or a second shape
                    opacity: row.selected ? 0.6 : 0.06
                }
            }
        }
    }

    // ---- the bar ---------------------------------------------------------
    // 3 px, flush on the right edge inside rightPad, as tall as the viewport's
    // share of the content, and only there while the content does not fit.
    Rectangle {
        id: scrollBar
        objectName: "scrollBar"
        x: root.width - width
        y: root.barY
        width: 3
        height: root.barH
        color: Tokens.white
        opacity: 0.35
        visible: root.overflow
    }
}
