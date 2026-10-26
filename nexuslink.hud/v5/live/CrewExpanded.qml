pragma ComponentBehavior: Bound

import QtQuick
import "../kit"
import "CrewRoles.js" as Roles

// CrewExpanded.qml - the crew view and the job popup as ONE component.
//
// Shape (card POPUP-POLISH, 2026-10-26): a compact, navigable view instead of
// one long list of all 30 bots. A left rail of the four roles with their counts,
// the selected role's rows to the right, running first, at most 8 rows on show
// and the rest one scroll away. Sources, read only:
//   hud-candidates/crew-v3/crew-v3-expanded.jpg   the row language: full name,
//       one line of task, age, a solid 3 px state rail
//   hud-candidates/crew-v3/agents-popup.jpg       the same row component
//   hud-candidates/jobdetail/*.jpg                the detail column
//
// Three states, one component, one width (860 px, Marcel's ruling):
//   rest    the crew widget on the deck (not this file)
//   list    this panel: header, role rail, rows, timeline, footer legend
//   detail  the same panel morphed into JobDetail for one row
// The morph is a height change plus a cross fade at 600 ms on
// Easing.BezierSpline [0.65, 0, 0.35, 1]. A symmetric ease, so opening and
// closing read as the same gesture; a spring here read as yanked open.
//
// Keys: Up/Down move the selection inside the visible rows (and scroll it into
// view), Enter opens the selected row in JobDetail, Escape goes back one level
// and then closes the panel. Wheel scrolls the list. Clicking a row still opens
// it at once, which is what the deck has always done.
//
// Height: the panel is listTop + viewport + timeline + footer, and the viewport
// is at most 8 rows, so 30 bots fit in 546 px. It never grows past 560 px.
//
// Data arrives as properties and is never read here:
//   crew  the crew feed { generated, bots: [{ name, state, last_active,
//         current_title, role, blocked, host, events, tokens_24h }], totals }
//         An array of session rows is still accepted so older stills render.
//   jobs  the jobs feed { fetchedAt, host, jobs: [job] } (feeds/jobs.sh --host
//         both). A bot row merges with the board card that names it as
//         assignee, else the card whose title matches its current_title. With no
//         match the row still opens, with the bot's own facts and honest blanks.
//
// Cost: no Timer, no animation at rest, and no dependency on the deck tick: the
// ages come from the wall clock, so the layout model rebuilds only when the feed
// itself changes (a new snapshot, a state flip, a title).
Item {
    id: root

    property var crew: ({})
    property var jobs: ({})
    property real tick: 0
    // the shell seam, owned by DeckV5: function(argv, cb)
    property var runner: null
    property string packCommand: "job-pack"

    // ---- the one size ----------------------------------------------------
    readonly property int panelW: 860
    readonly property int gut: 24
    // One line per row: name, task and age share it at 16 px, so 34 px holds
    // them with air above and below. The old two-line row was 52 px and 30 bots
    // could not fit on the screen.
    readonly property int rowH: 34
    readonly property int idleH: 26
    readonly property int listTop: 138
    readonly property int listX: 190
    readonly property int railW: 150
    readonly property int railRowH: 30
    // at most 8 rows visible; the rest scroll, and the panel never grows past
    // 138 + 272 + 92 + 44 = 546 px
    readonly property int maxVisibleRows: 8
    readonly property int timelineH: 92
    readonly property int footerH: 44
    readonly property int detailH: 720

    implicitWidth: root.panelW
    width: root.panelW
    // The panel is exactly as tall as its state, and the Behavior below turns
    // every change of state into the 600 ms morph. Stills and the frame strip
    // freeze a point inside the morph with morphProgress.
    readonly property real listPanelH: root.listHeight + root.listTop + root.timelineH + root.footerH
    property real morphProgress: -1
    property real panelH: root.morphProgress >= 0
        ? root.listPanelH + (root.detailH - root.listPanelH) * Math.max(0, Math.min(1, root.morphProgress))
        : (root.detailOpen ? root.detailH : root.listPanelH)
    implicitHeight: root.panelH
    height: root.panelH

    // ---- motion contract (read by tst_crew_list) -------------------------
    readonly property int transformMillis: 600
    readonly property var transformCurve: [0.65, 0, 0.35, 1, 1, 1]

    signal closeRequested()

    // ---- state -----------------------------------------------------------
    // The rail selection. Default: the first role in Roles.ORDER, so the panel
    // opens on planners the way the approved still does.
    property string selectedRole: Roles.ORDER[0]
    property var expandedRoles: []
    property bool detailOpen: false
    property var selectedJob: ({})
    // The live cross fade value. A frozen morph reads morphProgress instead, so
    // a still cannot be argued with by an animation that is still in flight.
    property real detailFade: root.detailOpen ? 1 : 0
    // Index into listModel of the row the keyboard is on. -1 is "no row".
    property int sel: 0
    // Scroll offset in px inside the list viewport.
    property real contentY: 0

    // ---- adapter ---------------------------------------------------------
    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    function num(v, d) {
        var n = Number(v)
        return isFinite(n) ? n : d
    }
    // Wall clock, never the deck tick: tick is a monotonic uptime counter
    // (DeckView.qml), and adding it to the feed's `generated` made every age
    // wrong by the deck's age. Reading Date.now() inside a binding also keeps
    // the tick out of the layout chain: the list no longer rebuilds 24 times a
    // second while the panel is open.
    readonly property real nowS: {
        // Reading the snapshot stamp is the point: it is the dependency that
        // re-evaluates this binding when a new crew.json arrives. The value
        // returned is the wall clock, so ages are true at every render and the
        // deck tick (an uptime counter) never enters the chain.
        var stamp = (root.crew && typeof root.crew === "object" && !Array.isArray(root.crew))
                  ? root.num(root.crew.generated, 0) : 0
        return stamp >= 0 ? Date.now() / 1000 : Date.now() / 1000
    }
    // Hosts are words, never letters: "Mac", "Linux".
    function hostWord(v) {
        var s = root.str(v).toLowerCase()
        if (s === "mac" || s === "macos" || s === "darwin" || s === "m")
            return "Mac"
        if (s === "linux" || s === "l")
            return "Linux"
        return root.str(v) !== "" ? root.str(v) : "Linux"
    }
    readonly property string ownHost: root.hostWord(
        (root.crew && typeof root.crew === "object" && !Array.isArray(root.crew)
         && root.crew.host !== undefined) ? root.crew.host : "linux")

    // One bot, one state. Blocked wins over running: a blocked bot that still
    // holds a session is blocked, and that is the fact he has to act on.
    function botState(b) {
        var last = root.num(b.last_active, 0)
        var idle = last > 0 ? Math.max(0, root.nowS - last) : -1
        if (b.blocked === true)
            return "blocked"
        if (root.str(b.state).toLowerCase() === "active" && idle >= 0 && idle <= 120)
            return "running"
        if (root.str(b.current_title) !== "")
            return "waiting"
        return "idle"
    }
    function botAge(b) {
        var last = root.num(b.last_active, 0)
        return last <= 0 ? -1 : Math.max(0, root.nowS - last)
    }
    function ageWords(s) {
        if (!(s >= 0))
            return ""
        if (s < 60)
            return "just now"
        if (s < 3600)
            return Math.floor(s / 60) + "m"
        if (s < 86400)
            return Math.floor(s / 3600) + "h"
        return Math.floor(s / 86400) + "d"
    }

    // ---- the board card behind a bot -------------------------------------
    function jobList() {
        var j = root.jobs
        if (Array.isArray(j))
            return j
        if (j && typeof j === "object" && Array.isArray(j.jobs))
            return j.jobs
        return []
    }
    function jobFor(b, name) {
        var list = root.jobList()
        var i
        for (i = 0; i < list.length; i++) {
            var c = list[i]
            if (c && typeof c === "object"
                    && root.str(c.assignee).toLowerCase() === root.str(name).toLowerCase()
                    && root.str(c.state) !== "waiting")
                return c
        }
        var title = root.str(b ? b.current_title : "")
        if (title !== "") {
            for (i = 0; i < list.length; i++) {
                var d = list[i]
                if (d && typeof d === "object" && root.str(d.title) === title)
                    return d
            }
        }
        return null
    }
    // The object the popup receives: bot facts first, board facts on top.
    function jobForBot(b) {
        var name = root.str(b.name)
        var board = root.jobFor(b, name)
        var state = root.botState(b)
        var age = root.botAge(b)
        var job = {
            "id": name,
            "name": name,
            "title": root.str(b.current_title) !== "" ? root.str(b.current_title) : name,
            "state": state,
            "host": root.hostWord(b.host !== undefined ? b.host : root.ownHost),
            "age_s": age,
            "sub": state === "blocked" ? "blocked, no reason on the board"
                 : (state === "running" ? "started " + root.ageWords(age) + " ago"
                                        : "assigned, not started"),
            "next": "",
            "workspace": "",
            "branch": "",
            "events": [],
            "commits": [],
            "acceptance": "",
            "files": [],
            "jobPath": ""
        }
        if (board) {
            job.id = root.str(board.id) !== "" ? root.str(board.id) : job.id
            job.title = root.str(board.title) !== "" ? root.str(board.title) : job.title
            job.state = root.str(board.state) !== "" ? board.state : job.state
            job.host = root.str(board.host) !== "" ? root.hostWord(board.host) : job.host
            job.age_s = root.num(board.age_s, job.age_s)
            job.sub = root.str(board.sub) !== "" ? board.sub : job.sub
            job.next = root.str(board.next)
            job.workspace = root.str(board.workspace)
            job.branch = root.str(board.branch)
            job.events = Array.isArray(board.events) ? board.events : []
            job.commits = Array.isArray(board.commits) ? board.commits : []
            job.acceptance = root.str(board.acceptance)
            job.files = Array.isArray(board.files) ? board.files : []
            job.jobPath = root.str(board.jobPath)
        }
        return job
    }

    // ---- the roster ------------------------------------------------------
    function rawMembers() {
        var raw = root.crew
        var list = []
        if (Array.isArray(raw))
            list = raw
        else if (raw && typeof raw === "object" && Array.isArray(raw.bots))
            list = raw.bots
        else if (raw && typeof raw === "object" && Array.isArray(raw.sessions))
            list = raw.sessions
        var out = []
        for (var i = 0; i < list.length; i++) {
            var b = list[i]
            if (!b || typeof b !== "object" || root.str(b.name) === "")
                continue
            out.push(b)
        }
        return out
    }
    readonly property var members: {
        var src = root.rawMembers()
        var out = []
        for (var i = 0; i < src.length; i++) {
            var b = src[i]
            out.push({
                "name": root.str(b.name),
                "role": root.str(b.role) !== "" ? root.str(b.role) : Roles.roleOf(root.str(b.name)),
                "state": root.botState(b),
                "title": root.str(b.current_title),
                "host": root.hostWord(b.host !== undefined ? b.host : root.ownHost),
                "age_s": root.botAge(b),
                "age": root.ageWords(root.botAge(b)),
                "tokens": root.num(b.tokens_24h, 0),
                "bot": b
            })
        }
        return out
    }
    readonly property int memberCount: root.members.length
    function countState(s) {
        var n = 0
        for (var i = 0; i < root.members.length; i++)
            if (root.members[i].state === s)
                n++
        return n
    }
    readonly property int runningCount: root.countState("running")
    readonly property int blockedCount: root.countState("blocked")
    readonly property int idleCount: root.countState("idle")
    readonly property string hostsLine: {
        var mac = 0
        var lin = 0
        for (var i = 0; i < root.members.length; i++) {
            if (root.members[i].host === "Mac")
                mac++
            else
                lin++
        }
        if (mac > 0 && lin > 0)
            return root.memberCount + " bots on Mac and Linux"
        if (mac > 0)
            return root.memberCount + " bots on Mac"
        return root.memberCount + " bots on Linux"
    }

    // ---- lanes: one per role, running first inside it --------------------
    readonly property var lanes: {
        var order = { "running": 0, "blocked": 1, "waiting": 2, "idle": 3 }
        var out = []
        for (var r = 0; r < Roles.ORDER.length; r++) {
            var role = Roles.ORDER[r]
            var rows = []
            for (var i = 0; i < root.members.length; i++)
                if (root.members[i].role === role)
                    rows.push(root.members[i])
            rows.sort(function (a, b) {
                if (order[a.state] !== order[b.state])
                    return order[a.state] - order[b.state]
                if (a.state === "running" && a.age_s !== b.age_s)
                    return b.age_s - a.age_s
                if (a.tokens !== b.tokens)
                    return b.tokens - a.tokens
                return a.name < b.name ? -1 : 1
            })
            var active = []
            var idle = []
            for (i = 0; i < rows.length; i++) {
                if (rows[i].state === "idle")
                    idle.push(rows[i])
                else
                    active.push(rows[i])
            }
            out.push({
                "role": role,
                "label": Roles.LABEL[role],
                "count": rows.length,
                "running": (function () {
                    var n = 0
                    for (var k = 0; k < rows.length; k++)
                        if (rows[k].state === "running")
                            n++
                    return n
                })(),
                "countLabel": rows.length + (rows.length === 1 ? " bot" : " bots"),
                "active": active,
                "idle": idle,
                "idleOpen": root.roleExpanded(role)
            })
        }
        return out
    }
    function laneOf(role) {
        for (var i = 0; i < root.lanes.length; i++)
            if (root.lanes[i].role === role)
                return root.lanes[i]
        return null
    }
    // The rail: four entries, the count the role carries, and how many of them
    // are running right now.
    readonly property var rail: {
        var out = []
        for (var i = 0; i < root.lanes.length; i++) {
            var lane = root.lanes[i]
            out.push({
                "role": lane.role,
                "label": lane.label,
                "count": lane.count,
                "countText": String(lane.count),
                "running": lane.running,
                "open": lane.role === root.selectedRole,
                "y": i * root.railRowH
            })
        }
        return out
    }
    readonly property var activeLane: root.laneOf(root.selectedRole)
    function roleExpanded(role) {
        var e = root.expandedRoles || []
        for (var i = 0; i < e.length; i++)
            if (e[i] === role)
                return true
        return false
    }
    function toggleRole(role) {
        var e = (root.expandedRoles || []).slice(0)
        for (var i = 0; i < e.length; i++) {
            if (e[i] === role) {
                e.splice(i, 1)
                root.expandedRoles = e
                return false
            }
        }
        e.push(role)
        root.expandedRoles = e
        return true
    }
    function selectRole(role) {
        if (Roles.ORDER.indexOf(role) < 0)
            return
        root.selectedRole = role
        root.sel = root.listModel.length > 0 ? 0 : -1
        root.contentY = 0
    }

    // ---- the flat drawing model ------------------------------------------
    // One array the panel paints in order for the SELECTED role only, each
    // entry carrying its own y, so the layout can be asserted without a window
    // (tst_crew_list reads this).
    readonly property var listModel: {
        var out = []
        var lane = root.activeLane
        if (!lane)
            return out
        var y = 0
        for (var a = 0; a < lane.active.length; a++) {
            out.push({ "kind": "row", "role": lane.role, "member": lane.active[a], "y": y })
            y += root.rowH
        }
        if (lane.idle.length > 0) {
            out.push({ "kind": "idle", "role": lane.role, "y": y,
                       "count": lane.idle.length, "open": lane.idleOpen,
                       "label": lane.idle.length + " idle, tap to open" })
            y += root.idleH
            if (lane.idleOpen) {
                for (var i = 0; i < lane.idle.length; i++) {
                    out.push({ "kind": "row", "role": lane.role, "member": lane.idle[i], "y": y })
                    y += root.rowH
                }
            }
        }
        return out
    }
    readonly property int contentHeight: {
        var m = root.listModel
        if (m.length === 0)
            return 0
        var last = m[m.length - 1]
        return last.y + (last.kind === "row" ? root.rowH : root.idleH)
    }
    // The viewport: as tall as the content, never taller than 8 rows.
    readonly property int listHeight: Math.max(root.rowH,
        Math.min(root.contentHeight, root.maxVisibleRows * root.rowH))
    readonly property int scrollMax: Math.max(0, root.contentHeight - root.listHeight)
    readonly property bool scrollable: root.scrollMax > 0
    readonly property int rowsShown: {
        var n = 0
        for (var i = 0; i < root.listModel.length; i++)
            if (root.listModel[i].kind === "row")
                n++
        return n
    }
    // A 2 px indicator, as tall as the viewport share of the list and one step
    // from the top at 0.
    readonly property real indicatorH: root.contentHeight > 0
        ? Math.max(24, root.listHeight * root.listHeight / root.contentHeight) : 0
    readonly property real indicatorY: root.scrollMax > 0
        ? (root.listHeight - root.indicatorH) * (root.contentY / root.scrollMax) : 0

    // ---- keyboard --------------------------------------------------------
    function entryHeight(e) {
        return e && e.kind === "row" ? root.rowH : root.idleH
    }
    function scrollToSel() {
        if (root.sel < 0 || root.sel >= root.listModel.length) {
            root.contentY = 0
            return
        }
        var e = root.listModel[root.sel]
        var top = e.y
        var bottom = e.y + root.entryHeight(e)
        var y = root.contentY
        if (top < y)
            y = top
        else if (bottom > y + root.listHeight)
            y = bottom - root.listHeight
        root.contentY = Math.max(0, Math.min(root.scrollMax, y))
    }
    function moveSel(step) {
        var n = root.listModel.length
        if (n === 0)
            return
        var i = root.sel < 0 ? (step > 0 ? 0 : n - 1) : root.sel + step
        root.sel = Math.max(0, Math.min(n - 1, i))
        root.scrollToSel()
    }
    function activateSel() {
        if (root.sel < 0 || root.sel >= root.listModel.length)
            return false
        var e = root.listModel[root.sel]
        if (e.kind === "row") {
            root.openJob(e.member)
            return true
        }
        root.toggleRole(e.role)
        return true
    }
    function wheel(dy) {
        if (!root.scrollable)
            return
        root.contentY = Math.max(0, Math.min(root.scrollMax, root.contentY - dy * 0.6))
    }
    // During construction these handlers can fire before the model is built, so
    // they read it defensively: a TypeError here aborted the whole component on
    // the live deck (measured 2026-10-26: the popup Loader came up empty).
    function modelLength() {
        return root.listModel ? root.listModel.length : 0
    }
    onSelectedRoleChanged: {
        root.sel = root.modelLength() > 0 ? 0 : -1
        root.contentY = 0
    }
    // A new snapshot can move rows under the selection; keep it inside.
    onContentHeightChanged: {
        var n = root.modelLength()
        if (root.sel >= n)
            root.sel = n - 1
        root.contentY = Math.max(0, Math.min(Math.max(0, root.scrollMax), root.contentY))
    }

    // ---- timeline: the three newest starts -------------------------------
    readonly property real windowS: 7200
    readonly property var timelineTicks: {
        var starts = []
        for (var i = 0; i < root.members.length; i++) {
            var m = root.members[i]
            if (m.state === "running" || m.state === "blocked")
                starts.push({ "name": m.name, "age": m.age, "age_s": m.age_s })
        }
        starts.sort(function (a, b) { return a.age_s - b.age_s })
        starts = starts.slice(0, 3)
        // A tick only carries its label when the label clears the previous one
        // by a label width. Three card starts inside the same minute land on the
        // same x, and the band has room for two rows of 16 px text, so those
        // labels used to overprint at the right end. The tick itself is always
        // drawn; only redundant text is dropped.
        var span = Math.max(1, root.width - 2 * root.gut)
        var out = []
        var lastX = -1e12
        for (var k = 0; k < starts.length; k++) {
            var frac = Math.max(0, Math.min(1, 1 - root.num(starts[k].age_s, 0) / root.windowS))
            var x = span * frac
            var show = (x - lastX) >= 110
            starts[k].label = show
            if (show)
                lastX = x
            out.push(starts[k])
        }
        return out
    }
    readonly property string startsLine: (root.runningCount + root.blockedCount) + " card starts"

    // ---- morph -----------------------------------------------------------
    function openJob(member) {
        if (!member)
            return
        root.selectedJob = root.jobForBot(member.bot !== undefined ? member.bot : member)
        root.detailOpen = true
    }
    function back() {
        if (root.detailOpen) {
            root.detailOpen = false
            return
        }
        root.closeRequested()
    }
    Behavior on panelH {
        NumberAnimation {
            duration: root.transformMillis
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transformCurve
        }
    }

    Behavior on detailFade {
        NumberAnimation {
            duration: root.transformMillis
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transformCurve
        }
    }

    focus: true
    Keys.onEscapePressed: root.back()
    Keys.onUpPressed: root.moveSel(-1)
    Keys.onDownPressed: root.moveSel(1)
    Keys.onReturnPressed: root.activateSel()
    Keys.onEnterPressed: root.activateSel()

    // ---- the sheet -------------------------------------------------------
    // The panel paints its own base. Without it the panel is a cut-out: the
    // deck behind it showed through every row, and the popup had no backdrop
    // of its own, so the list read through it. Contrast is measured against
    // Tokens.field, which is only true when this rect is actually there.
    Rectangle {
        objectName: "panelFill"
        z: -1
        anchors.fill: parent
        color: Tokens.field
    }

    // ---- header ----------------------------------------------------------
    Text {
        id: backText
        x: root.gut
        y: 12
        visible: !root.detailOpen
        text: "< CREW"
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
        y: 28
        visible: !root.detailOpen
        text: String(root.runningCount)
        color: Tokens.white
        font.family: Tokens.fontFamily
        font.pixelSize: 68
        font.weight: Tokens.weightRegular
        font.letterSpacing: -Tokens.trackClock * 68
    }

    Text {
        id: runningWord
        x: hero.x + hero.width + 20
        y: 66
        visible: !root.detailOpen
        text: "RUNNING NOW"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightMedium
        font.letterSpacing: 16 * Tokens.trackLabel
    }

    Text {
        id: hostsText
        x: root.width - root.gut - width
        y: 44
        visible: !root.detailOpen
        text: root.hostsLine
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightRegular
    }

    Rectangle {
        x: root.gut
        y: 124
        width: root.width - 2 * root.gut
        height: 1
        color: Tokens.white
        opacity: 0.12
        visible: !root.detailOpen
    }

    // ---- role rail -------------------------------------------------------
    // Four lines, one per role, each with its count. The open role is ink and
    // carries a 2 px acid bar; the others step back to dim. Chorded, not
    // colour alone: the bar plus the position say which one is open.
    Item {
        id: railBlock
        objectName: "roleRail"
        x: root.gut
        y: root.listTop
        width: root.railW
        height: root.listHeight
        visible: !root.detailOpen

        Repeater {
            model: root.rail

            delegate: Item {
                id: railItem
                required property var modelData
                y: railItem.modelData.y
                width: railBlock.width
                height: root.railRowH

                Rectangle {
                    x: 0
                    y: 4
                    width: 2
                    height: railItem.height - 10
                    color: Tokens.acid
                    visible: railItem.modelData.open
                }

                Text {
                    id: railLabel
                    x: 12
                    y: 3
                    text: railItem.modelData.label
                    color: railItem.modelData.open ? Tokens.ink : Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightBold
                    font.letterSpacing: 16 * Tokens.trackLabel
                }

                Text {
                    x: railItem.width - width
                    y: 3
                    text: railItem.modelData.countText
                    color: railItem.modelData.open ? Tokens.ink : Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightRegular
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.selectRole(railItem.modelData.role)
                }
            }
        }
    }

    // ---- the list --------------------------------------------------------
    Item {
        id: listBlock
        x: root.listX
        y: root.listTop
        width: root.width - root.listX - root.gut
        height: root.listHeight
        clip: true
        // cross fade, not a cut: the list steps back exactly as fast as the
        // detail fades in, on the same curve
        opacity: Math.max(0, 1 - root.detailFade)
        visible: opacity > 0.01

        Repeater {
            model: root.listModel

            delegate: Item {
                id: line
                objectName: line.modelData.kind === "row" ? "crewRow" : "crewIdle"
                required property var modelData
                required property int index
                y: line.modelData.y - root.contentY
                width: listBlock.width
                height: root.entryHeight(line.modelData)
                visible: y + height > 0 && y < listBlock.height

                // selection: a 2 px acid underline under the row the keys are on
                Rectangle {
                    x: 0
                    y: line.height - 2
                    width: line.width
                    height: 2
                    color: Tokens.acid
                    visible: root.sel === line.index
                }

                // state rail, 3 px, solid
                Rectangle {
                    x: 0
                    y: 8
                    width: 3
                    height: line.height - 16
                    color: line.modelData.kind !== "row" ? Tokens.textDim
                         : (line.modelData.member.state === "running" ? Tokens.acid
                         : (line.modelData.member.state === "blocked" ? Tokens.amber
                         : Tokens.white))
                    opacity: line.modelData.kind === "row" ? 1 : 0.6
                }

                // one line: full name, task, age
                Row {
                    x: 12
                    y: 5
                    visible: line.modelData.kind === "row"
                    spacing: 14

                    Text {
                        id: nameText
                        text: line.modelData.kind === "row" ? line.modelData.member.name : ""
                        // 190 px holds the longest bot name in the roster; a
                        // longer one is cut here instead of pushing the task
                        // text under the age column. No elide: the panel rule is
                        // no dot or ellipsis character anywhere (card POPUP-POLISH).
                        width: Math.min(implicitWidth, 190)
                        clip: true
                        elide: Text.ElideNone
                        color: Tokens.ink
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        font.weight: Tokens.weightMedium
                    }
                    Text {
                        // the task, cut at a word boundary if the row runs out:
                        // 12 px left pad + name + 14 px gap, and 72 px reserved
                        // for the age word ("just now" is the widest)
                        text: line.modelData.kind === "row"
                              ? (line.modelData.member.title !== ""
                                 ? line.modelData.member.title : "no task on the board")
                              : ""
                        width: Math.max(60, line.width - 12 - nameText.width - 14 - 72)
                        // cut, not elided: a live board title runs 60 to 145
                        // characters and an ellipsis would be a dot character
                        clip: true
                        elide: Text.ElideNone
                        color: Tokens.textCaption
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        font.weight: Tokens.weightRegular
                    }
                }

                Text {
                    x: line.width - width
                    y: 5
                    visible: line.modelData.kind === "row"
                    text: line.modelData.kind === "row" ? line.modelData.member.age : ""
                    color: Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightRegular
                }

                // Idle line: a count and the words, no chevron graphic.
                Text {
                    x: 12
                    y: 2
                    visible: line.modelData.kind === "idle"
                    text: line.modelData.kind === "idle" ? line.modelData.label : ""
                    color: Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightRegular
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.sel = line.index
                        if (line.modelData.kind === "row")
                            root.openJob(line.modelData.member)
                        else
                            root.toggleRole(line.modelData.role)
                    }
                    onWheel: wheel => root.wheel(wheel.angleDelta.y)
                }
            }
        }

        Text {
            x: 12
            y: 4
            visible: root.activeLane !== null && root.listModel.length === 0
            text: root.activeLane !== null && root.activeLane.count === 0
                  ? "no " + root.activeLane.label + " on this deck"
                  : "every " + root.selectedRole + " bot is idle"
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }

        // ---- thin scroll indicator: 2 px, only while the list overflows ----
        Rectangle {
            objectName: "scrollIndicator"
            x: listBlock.width - 2
            y: root.indicatorY
            width: 2
            height: root.indicatorH
            color: Tokens.white
            opacity: 0.35
            visible: root.scrollable
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            onWheel: wheel => root.wheel(wheel.angleDelta.y)
        }
    }

    // ---- timeline --------------------------------------------------------
    Item {
        id: timeline
        objectName: "timeline"
        y: root.listTop + root.listHeight
        width: root.width
        height: root.timelineH
        visible: !root.detailOpen

        Rectangle {
            x: root.gut
            y: 8
            width: root.width - 2 * root.gut
            height: 1
            color: Tokens.white
            opacity: 0.12
        }
        Text {
            x: root.gut
            y: 20
            text: "LAST 2H"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
        }
        Text {
            x: root.width - root.gut - width
            y: 20
            text: root.startsLine
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }
        Rectangle {
            id: rule
            x: root.gut
            y: 56
            width: root.width - 2 * root.gut
            height: 2
            color: Tokens.white
            opacity: 0.18
        }
        Repeater {
            model: root.timelineTicks

            delegate: Item {
                id: tick
                required property var modelData
                required property int index
                // newer is further right; a card older than the window pins to 0
                readonly property real frac: Math.max(0, Math.min(1,
                    1 - root.num(tick.modelData.age_s, 0) / root.windowS))
                x: rule.x + rule.width * tick.frac
                y: rule.y - 6
                width: 2
                height: 34

                Rectangle {
                    x: 0
                    y: 0
                    width: 2
                    height: 16
                    color: tick.index === 0 ? Tokens.acid : Tokens.white
                }
                Text {
                    // two rows of labels: three ticks inside two hours sit close
                    // together, and one row of names overprinted at the right end
                    // (the model now drops a label that would collide)
                    visible: tick.modelData.label !== false
                    y: tick.index === 0 ? 18 : 6
                    x: Math.min(tick.index === 0 ? 0 : -12,
                                root.width - root.gut - tick.x - width)
                    text: tick.modelData.name + " " + tick.modelData.age
                    color: Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightRegular
                }
            }
        }
    }

    // ---- footer legend ---------------------------------------------------
    // Below the timeline band, not on top of it: the band is drawn at
    // listTop + listHeight and is timelineH tall, and the footer legend once sat
    // at the band's own top, overprinting "LAST 2H" and the tick labels by 91x14.
    Item {
        id: footer
        objectName: "footer"
        y: root.listTop + root.listHeight + root.timelineH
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
            text: root.memberCount + " bots here: " + root.runningCount + " running, "
                  + root.blockedCount + " blocked"
                  + (root.scrollable ? "   up/down to move, enter to open" : "")
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }
    }

    // ---- the detail state ------------------------------------------------
    // Same panel, same width, same left edge: the popup is the list one level
    // deeper, not a second surface. Hidden when closed, so it never eats a click
    // meant for a row.
    JobDetail {
        id: detail
        objectName: "jobDetail"
        width: root.width
        height: root.detailH
        // stays mapped until the fade finishes, so a close is a fade and not a cut
        visible: root.detailOpen || root.detailFade > 0.01
        // The live fade lives on detailFade, so a frozen morph (stills, the
        // frame strip) can read morphProgress directly and an animation still
        // running in the background cannot overwrite the frozen value.
        opacity: root.morphProgress >= 0
                 ? Math.max(0, Math.min(1, root.morphProgress))
                 : root.detailFade
        job: root.selectedJob
        runner: root.runner
        packCommand: root.packCommand
        onCloseRequested: root.back()
    }

    // The bezier this file animates with, sampled the same way by the strip
    // tool, so the frames and the code cannot drift apart.
    function bezierAt(t) {
        var x = Math.max(0, Math.min(1, Number(t)))
        var c = root.transformCurve
        if (!c || c.length < 4)
            return x
        var x1 = Number(c[0])
        var y1 = Number(c[1])
        var x2 = Number(c[2])
        var y2 = Number(c[3])
        var lo = 0.0, hi = 1.0, u = x
        for (var i = 0; i < 24; i++) {
            u = (lo + hi) / 2
            var bx = 3 * (1 - u) * (1 - u) * u * x1 + 3 * (1 - u) * u * u * x2 + u * u * u
            if (bx < x)
                lo = u
            else
                hi = u
        }
        return 3 * (1 - u) * (1 - u) * u * y1 + 3 * (1 - u) * u * u * y2 + u * u * u
    }
}
