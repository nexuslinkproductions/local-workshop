pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// AgentsExpanded.qml - the AGENTS popup, and the job detail behind it, as ONE
// component. Source of truth, read only: hud-candidates/crew-v3/agents-popup.jpg
//
// Numbers come from the same agents object the deck widget draws (both boards,
// summed); the rows come from the jobs feed for both boards too. The numeral
// follows the open tab, so the number and the list can never disagree.
//
// Shape: label AGENTS, the hero numeral for the open tab, the word for that tab,
// then a tab row (BLOCKED, RUNNING, WAITING; the open one underlined in acid),
// then the shared JobList rows, then a "+N more" line when the list is cut. The
// numeral follows the open tab, so the number and the list can never disagree.
//
// A row click opens JobDetail in place: same width, height morph at 600 ms on
// Easing.BezierSpline [0.65, 0, 0.35, 1]. Nothing here builds a pack or starts a
// process; `runner` is the shell seam DeckV5 wires to ONE Quickshell Process.
//
// Data: `jobs` is the jobs feed (feeds/jobs.sh). Per host counts come from the
// rows themselves, so a dead board shows what it has and says nothing it does
// not know. No Timer, no animation at rest.
Item {
    id: root

    property var jobs: ({})
    // The same object the Agents widget on the deck draws (AgentsFeed.agents:
    // both boards, summed). The popup's numeral and its tab counts come from
    // HERE, not from the row list, so the box and the popup can never disagree
    // again (measured 2026-10-26: the popup read the deck's own idle board and
    // said "0 blocked, 0 running, 0 waiting" over a widget saying 9/15/17).
    property var agents: ({})
    property var runner: null
    property string packCommand: "job-pack"
    property real tick: 0

    readonly property int panelW: 860
    readonly property int gut: 24
    // Same row metric as the crew panel: two lines, 18 px over 16 px, 52 px.
    readonly property int rowH: 52
    readonly property int listTop: 190
    readonly property int footerH: 44
    readonly property int detailH: 720
    readonly property int maxRows: 9

    implicitWidth: root.panelW
    width: root.panelW
    property real panelH: root.listTop + root.listHeight + root.footerH
    implicitHeight: root.panelH
    height: root.panelH

    readonly property int transformMillis: 600
    readonly property var transformCurve: [0.65, 0, 0.35, 1, 1, 1]

    signal closeRequested()

    property string tab: "blocked"
    property bool detailOpen: false
    property var selectedJob: ({})

    // ---- adapter ---------------------------------------------------------
    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    function list() {
        var j = root.jobs
        if (Array.isArray(j))
            return j
        if (j && typeof j === "object" && Array.isArray(j.jobs))
            return j.jobs
        return []
    }
    function stateOf(raw) {
        var s = root.str(raw).toLowerCase()
        if (s === "running" || s === "active")
            return "running"
        if (s === "blocked")
            return "blocked"
        return "waiting"
    }
    readonly property var buckets: {
        var out = { "running": [], "blocked": [], "waiting": [] }
        var src = root.list()
        for (var i = 0; i < src.length; i++) {
            var j = src[i]
            if (!j || typeof j !== "object")
                continue
            out[root.stateOf(j.state)].push(j)
        }
        return out
    }
    readonly property var rowsAll: root.buckets[root.tab] !== undefined ? root.buckets[root.tab] : []
    readonly property int total: root.rowsAll.length
    // The count the widget shows, for the tab that is open. Falls back to the
    // rows when no agents object is wired (a still, or a popup opened before the
    // first count read), so the popup always says something it can back up.
    function feedCount(tab) {
        var a = root.agents
        if (a && typeof a === "object" && a.status !== undefined) {
            var n = Number(a[tab])
            if (isFinite(n) && n >= 0)
                return Math.floor(n)
        }
        return root.buckets[tab] !== undefined ? root.buckets[tab].length : 0
    }
    readonly property int heroCount: root.feedCount(root.tab)
    // Same face as the widget (AgentsWidget.isError): with every host down the
    // widget's numeral is "--", so the popup must not answer 0 for the same
    // feed. Rows still fall back to whatever the jobs list has.
    readonly property bool feedError: {
        var b = root.agents ? root.agents.byHost : null
        if (b && typeof b === "object") {
            for (var k in b) {
                var o = b[k]
                if (o && (String(o.state) === "fresh" || String(o.state) === "stale"))
                    return false
            }
            return true
        }
        var st = root.agents ? String(root.agents.status || "") : ""
        return st !== "fresh" && st !== "stale"
    }
    function countText(n) {
        return root.feedError ? "--" : String(n)
    }
    readonly property var rows: {
        var out = []
        for (var i = 0; i < Math.min(root.total, root.maxRows); i++) {
            var j = root.rowsAll[i]
            // host word first, then who holds it, then the one thing to do next
            // (the blocked reason, else the state line)
            var meta = (root.str(j.host) !== "" ? root.str(j.host) : "")
                       + (root.str(j.assignee) !== "" ? "  " + root.str(j.assignee) : "")
            var next = root.str(j.next) !== "" ? root.str(j.next) : root.str(j.sub)
            if (next !== "")
                meta += "  " + next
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
    function ageWords(s) {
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
    readonly property int listHeight: Math.max(1, root.rows.length) * root.rowH
    readonly property string moreLine: root.total > root.rows.length
        ? "+" + (root.total - root.rows.length) + " more " + root.tab : ""

    function pick(t) {
        if (t !== "running" && t !== "blocked" && t !== "waiting")
            return
        root.tab = t
        root.detailOpen = false
    }
    function openJob(row) {
        if (!row || !row.job)
            return
        root.selectedJob = row.job
        root.detailOpen = true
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
    Component.onCompleted: root.settleHeight()

    Behavior on panelH {
        NumberAnimation {
            duration: root.transformMillis
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transformCurve
        }
    }

    focus: true
    Keys.onEscapePressed: root.back()

    // The sheet: opaque base under every child, same contract as the crew
    // panel. Without it the deck behind the popup showed through the rows.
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
        text: "< AGENTS"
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
        text: root.countText(root.heroCount)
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
        text: root.tab
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 18
        font.weight: Tokens.weightRegular
    }

    Text {
        x: root.width - root.gut - width
        y: 44
        visible: !root.detailOpen
        text: "tap a state to open this list"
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

    // ---- tabs ------------------------------------------------------------
    Row {
        id: tabs
        x: root.gut
        y: 140
        spacing: 44
        visible: !root.detailOpen

        Repeater {
            model: ["blocked", "running", "waiting"]

            delegate: Item {
                id: tabItem
                required property string modelData
                readonly property bool open: root.tab === tabItem.modelData
                width: tabLabel.width
                height: 40

                Text {
                    id: tabLabel
                    text: String(tabItem.modelData).toUpperCase() + " "
                          + root.countText(root.feedCount(tabItem.modelData))
                    color: tabItem.open ? Tokens.ink : Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 18
                    font.weight: Tokens.weightMedium
                    font.letterSpacing: 18 * 0.12
                }
                Rectangle {
                    y: 30
                    width: tabItem.width
                    height: 2
                    color: Tokens.acid
                    opacity: tabItem.open ? 1 : 0
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pick(tabItem.modelData)
                }
            }
        }
    }

    Rectangle {
        x: root.gut
        y: 182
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
        emptyText: "nothing " + root.tab
        rows: root.rows
        onRowActivated: r => root.openJob(r)
    }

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
            text: root.moreLine !== "" ? root.moreLine
                                       : (root.countText(root.heroCount) + " " + root.tab)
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
            NumberAnimation {
                duration: root.transformMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.transformCurve
            }
        }
    }
}
