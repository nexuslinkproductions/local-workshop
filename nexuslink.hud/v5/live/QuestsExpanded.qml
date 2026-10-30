pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// QuestsExpanded.qml - the quests popup: the shared job list, opened by a tap
// on the Quests card.
//
// Card QUESTS-LIVE item 2: "Expand (click) = the shared job list popup (same
// component as Crew and Agents) and the row click opens JobDetail". So this
// file adds no row rendering of its own: the rows are JobList.qml, the detail
// is JobDetail.qml, and the header is the only thing that is quest specific.
//
// It also owns the one control the other two lists do not have: the pin. A
// press on a row's square puts that card in or out of the rotation, and the
// answer is written to ~/.config/nexuslink/quests.json through QuestsConfig
// (the deck injects the object; this file never touches the disk).
//
// QUESTS-OPS (Marcel, live af5b9b2): "i cant scroll through the quests". The
// list used to be clipped to maxRows 9 with the remainder only counted in a
// "+N more open" line, and there was no Flickable anywhere, so rows past the
// ninth were unreachable. Now every row goes to JobList, the list scrolls
// inside a 7-row viewport, and the LIST state of the panel is capped at the
// same 560 px ceiling the crew popup holds: 150 + 7 * 52 + 44 = 558. Up/Down,
// PageUp/PageDown, Home/End and Enter drive the selection through navKey;
// Space stays unbound for the part B multi select.
//
// Data: `jobs` is the jobs feed (feeds/jobs.sh --host both). Order is the
// feed's: running, then blocked, then waiting, newest first inside a group.
// No Timer, no animation at rest.
Item {
    id: root

    property var jobs: ({})
    property var config: null
    property var runner: null
    property string packCommand: "job-pack"
    property real tick: 0
    // Stills and tests: take the target values instead of animating to them.
    // The deck's own instantFocus flag exists for the same reason (a grabbed
    // frame three frames in never sees an animation's end value, so the detail
    // used to render at opacity 0 over a sheet that never grew).
    property bool instant: false

    readonly property int panelW: 860
    readonly property int gut: 24
    readonly property int rowH: 52
    readonly property int listTop: 150
    readonly property int footerH: 44
    readonly property int detailH: 720
    // the crew popup's ceiling for the LIST state; the viewport is the whole
    // rows that fit inside it, floor((560 - 150 - 44) / 52) = 7 rows = 364 px
    readonly property int maxPanelH: 560
    readonly property int viewH: Math.floor(
        (root.maxPanelH - root.listTop - root.footerH) / root.rowH) * root.rowH

    implicitWidth: root.panelW
    width: root.panelW
    property real panelH: root.listTop + root.listHeight + root.footerH
    implicitHeight: root.panelH
    height: root.panelH

    readonly property int transformMillis: 600
    readonly property var transformCurve: [0.65, 0, 0.35, 1, 1, 1]

    signal closeRequested()

    property bool detailOpen: false
    property var selectedJob: ({})

    // ---- adapter ---------------------------------------------------------
    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    function stateOf(raw) {
        var s = root.str(raw).toLowerCase()
        if (s === "running" || s === "active")
            return "running"
        if (s === "blocked")
            return "blocked"
        return "waiting"
    }
    function list() {
        var j = root.jobs
        if (Array.isArray(j))
            return j
        if (j && typeof j === "object" && Array.isArray(j.jobs))
            return j.jobs
        return []
    }
    function ageWords(s) {
        var n = Number(s)
        if (!isFinite(n) || n < 0)
            return ""
        if (n < 60)
            return "now"
        if (n < 3600)
            return Math.floor(n / 60) + "m"
        if (n < 86400)
            return Math.floor(n / 3600) + "h"
        return Math.floor(n / 86400) + "d"
    }
    readonly property var rowsAll: {
        var out = []
        var src = root.list()
        for (var i = 0; i < src.length; i++) {
            var j = src[i]
            if (!j || typeof j !== "object" || root.str(j.title) === "")
                continue
            // host first, then the one clause that says why, exactly like the
            // Agents popup builds it, so the same card reads the same in both
            var meta = root.str(j.host)
            var next = root.str(j.next) !== "" ? root.str(j.next) : root.str(j.sub)
            if (next !== "")
                meta += (meta !== "" ? "  " : "") + next
            out.push({
                "id": root.str(j.id),
                "title": root.str(j.title),
                "meta": meta,
                "age": root.ageWords(j.age_s),
                "age_s": j.age_s,
                "state": root.stateOf(j.state),
                "job": j
            })
        }
        return out
    }
    readonly property int total: root.rowsAll.length
    // every row, in the caller's order; the viewport and the scroll carry the
    // rest, so nothing is cut here any more
    readonly property var rows: root.rowsAll
    readonly property int contentH: Math.max(1, root.rows.length) * root.rowH
    readonly property int listHeight: Math.min(root.viewH, root.contentH)
    readonly property string countLine: root.total + " open"
    readonly property int trackedCount: {
        var n = 0
        for (var i = 0; i < root.rowsAll.length; i++)
            if (!root.config || root.config.isTracked(root.rowsAll[i].id))
                n++
        return n
    }
    readonly property var trackedIds: root.config ? root.config.tracked : ({})

    function toggleTrack(row) {
        if (!root.config || !row || root.str(row.id) === "")
            return
        root.config.setTracked(row.id, !root.config.isTracked(row.id))
    }
    function openJob(row) {
        if (!row || !row.job)
            return
        root.selectedJob = row.job
        root.detailOpen = true
        // opening a row resets the keys to the top of the list
        list.setSelection(0)
    }
    function back() {
        if (root.detailOpen) {
            root.detailOpen = false
            return
        }
        root.closeRequested()
    }
    function settleHeight() {
        root.panelH = root.detailOpen
            ? root.detailH
            : root.listTop + root.listHeight + root.footerH
    }
    onDetailOpenChanged: root.settleHeight()
    onListHeightChanged: {
        if (!root.detailOpen)
            root.settleHeight()
    }
    Component.onCompleted: {
        root.settleHeight()
        // the popup opens with the keys already on the first row
        list.setSelection(0)
    }

    Behavior on panelH {
        enabled: !root.instant
        NumberAnimation {
            duration: root.transformMillis
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transformCurve
        }
    }

    focus: true
    Keys.onEscapePressed: root.back()
    // One dispatch for every nav key; the suite drives the same function
    // because the offscreen platform never grants active focus (the panel is
    // what owns focus on the live deck, so the keys land here). Space is not
    // bound: it belongs to the part B multi select.
    function navKey(k) {
        switch (k) {
        case Qt.Key_Up:
            list.moveSelection(-1)
            return true
        case Qt.Key_Down:
            list.moveSelection(1)
            return true
        case Qt.Key_PageUp:
            list.pageSelection(-1)
            return true
        case Qt.Key_PageDown:
            list.pageSelection(1)
            return true
        case Qt.Key_Home:
            list.firstRow()
            return true
        case Qt.Key_End:
            list.lastRow()
            return true
        case Qt.Key_Return:
        case Qt.Key_Enter:
            root.openJob(list.selectedRow)
            return true
        }
        return false
    }
    Keys.onPressed: event => {
        if (root.navKey(event.key))
            event.accepted = true
    }

    // The sheet: opaque base under every child, same contract as the crew and
    // agents panels. Without it the deck behind the popup shows through.
    Rectangle {
        objectName: "panelFill"
        z: -1
        anchors.fill: parent
        color: Tokens.field
    }

    // ---- header ----------------------------------------------------------
    Text {
        x: root.gut
        y: 12
        visible: !root.detailOpen
        text: "< QUESTS"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightMedium
        font.letterSpacing: 16 * Tokens.trackLabel

        MouseArea {
            anchors.fill: parent
            anchors.margins: -8
            cursorShape: Qt.PointingHandCursor
            onClicked: root.back()
        }
    }

    Text {
        id: hero
        x: root.gut
        y: 30
        visible: !root.detailOpen
        text: String(root.trackedCount)
        color: Tokens.white
        font.family: Tokens.fontFamily
        font.pixelSize: 68
        font.weight: Tokens.weightRegular
        font.letterSpacing: -Tokens.trackClock * 68
    }

    Text {
        x: hero.x + hero.width + 20
        y: 68
        visible: !root.detailOpen
        text: "in the rotation"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 18
        font.weight: Tokens.weightRegular
    }

    Text {
        x: root.width - root.gut - width
        y: 44
        visible: !root.detailOpen
        text: "press a square to pin a card"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightRegular
    }

    Rectangle {
        x: root.gut
        y: 126
        width: root.width - 2 * root.gut
        height: 1
        color: Tokens.white
        opacity: 0.12
        visible: !root.detailOpen
    }

    // ---- rows ------------------------------------------------------------
    JobList {
        id: list
        y: root.listTop
        width: root.width
        leftPad: root.gut
        rightPad: root.gut
        rowHeight: root.rowH
        visible: !root.detailOpen
        emptyText: "no open cards"
        showTrack: true
        trackedIds: root.trackedIds
        rows: root.rows
        scrollable: true
        viewportH: root.viewH
        onRowActivated: r => root.openJob(r)
        onTrackToggled: r => root.toggleTrack(r)
    }
    // the suite reads the list through the panel
    readonly property alias jobList: list

    // ---- footer ----------------------------------------------------------
    Item {
        y: root.listTop + root.listHeight
        width: root.width
        height: root.footerH
        visible: !root.detailOpen

        Rectangle {
            x: root.gut
            y: 0
            width: root.width - 2 * root.gut
            height: 1
            color: Tokens.white
            opacity: 0.12
        }
        Text {
            x: root.gut
            y: 14
            text: root.countLine
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }
    }

    // ---- the detail state ------------------------------------------------
    JobDetail {
        width: root.width
        height: root.detailH
        visible: root.detailOpen
        opacity: root.detailOpen ? 1 : 0
        job: root.selectedJob
        runner: root.runner
        packCommand: root.packCommand
        onCloseRequested: root.back()

        Behavior on opacity {
            enabled: !root.instant
            NumberAnimation {
                duration: root.transformMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.transformCurve
            }
        }
    }
}
