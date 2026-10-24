pragma ComponentBehavior: Bound

import QtQuick
import "../kit"
import "CrewRoles.js" as Roles

// CrewExpanded.qml - v5 crew focus view, s12 "Crew v2" at 70 percent size.
//
// Shape language (hud-candidates/comp-r1/s12/README.md, crew section)
//   lane    one row per role: PLANNERS, BUILDERS, VERIFIERS, UTILITY. The role
//           comes from CrewRoles.js; a name the map does not know is utility.
//   token   the bot's initial (Satoshi 20 px) over a 2 px status bar, with the
//           model lane tag letter at 16 px: C Claude, O OpenCode, L local.
//           State colours: acid running, ice idle, amber blocked, ice at 60
//           percent stale. A running token also gets a 12 bar per minute strip
//           for the last 12 minutes of feed events.
//   task    ONE truncated task line per lane, under the token row, for the
//           running or hovered token only. One line per lane instead of one per
//           token: two adjacent running tokens cannot overlap their text.
//   hero    running now numeral, a 3 segment capacity dot bar (running, ready,
//           blocked) and the board counts as three numerals with icons.
//   ribbon  thin 2 h axis, one row per running member, real time ticks.
//
// Size: 70 percent of the s12 920 x 620 footprint, so 644 x 434 at 2560x1440.
// No scale transform on the root: the layout is laid out at the reduced size so
// no text drops under 16 px. Spacing and padding carry the reduction.
//
// Cost: the drawn model is rebuilt only when the feed signature changes (a new
// `generated`, a state flip, a new event minute), not on every 1 Hz
// reassignment. The only animation at rest is the 12 bar breathe on running
// tokens, and it is off while the panel is not visible.
//
// Adapter: `crew` is the live crew feed ({ generated, totals, bots:[...] }).
// An array of session rows is also accepted so the older fixture scenes render.
Item {
    id: root

    property var crew: ({})
    signal closeRequested()

    // ---- size ------------------------------------------------------------
    // s12 footprint 920 x 620 scaled by panelScale. 0.70 gives 644 x 434.
    property real panelScale: 0.70
    readonly property int panelBaseW: 920
    readonly property int panelBaseH: 620
    implicitWidth: Math.round(root.panelBaseW * root.panelScale)
    implicitHeight: Math.round(root.panelBaseH * root.panelScale)
    width: root.implicitWidth
    height: root.implicitHeight
    focus: true
    Keys.onEscapePressed: root.closeRequested()

    // ---- motion ----------------------------------------------------------
    // BezierSpline is the only cubic-bezier name Qt has. The short names
    // without "Spline" do not exist and fail silently (LAUNCHER3).
    property int panelInMillis: 320
    property int panelOutMillis: 460
    property var inCurve: [0.22, 1, 0.36, 1, 1, 1]
    property var outCurve: [0.4, 0, 0.2, 1, 1, 1]
    property real openProgress: 0.0
    property int tokenStaggerMillis: 18
    property int tipMillis: 160
    property int stripBreathMillis: 3200

    // y for x = t on the first cubic of inCurve, De Casteljau, clamped 0..1.
    // Used by the panel-in animation and by the test as the sampled curve.
    function bezierAt(t) {
        var x = Math.max(0, Math.min(1, Number(t)))
        var c = root.inCurve
        if (!c || c.length < 4)
            return x
        var x1 = Number(c[0]), y1 = Number(c[1]), x2 = Number(c[2]), y2 = Number(c[3])
        // solve Bx(u) = x by bisection, 24 steps is under 1e-6 on this range
        var lo = 0.0, hi = 1.0, u = x, i
        for (i = 0; i < 24; i++) {
            u = (lo + hi) / 2
            var bx = 3 * (1 - u) * (1 - u) * u * x1 + 3 * (1 - u) * u * u * x2 + u * u * u
            if (bx < x)
                lo = u
            else
                hi = u
        }
        var by = 3 * (1 - u) * (1 - u) * u * y1 + 3 * (1 - u) * u * u * y2 + u * u * u
        return Math.max(0, Math.min(1, by))
    }

    // Overshoot on expand only: the deck's expand animation runs 0.96 -> peak
    // -> 1.0 in two bezier steps of 200 + 120 ms, so the peak is 4.5 percent.
    readonly property real panelInPeak: 1.045
    readonly property int panelInRiseMillis: 200
    readonly property int panelInSettleMillis: 120

    NumberAnimation {
        id: panelIn
        objectName: "crewPanelIn"
        target: root
        property: "openProgress"
        from: 0.0
        to: 1.0
        duration: root.panelInMillis
        easing.type: Easing.BezierSpline
        easing.bezierCurve: root.inCurve
        running: root.visible
    }

    // ---- geometry --------------------------------------------------------
    readonly property int padX: 24
    readonly property int laneLabelW: 92
    readonly property int tokenPitch: 41
    readonly property int tokenW: 30
    readonly property int tokensX: 132
    readonly property int laneH: 66
    readonly property int lanesY: 82
    readonly property int stripBars: 12
    readonly property int stripSpanS: 720
    readonly property int ribbonBins: 60
    readonly property int ribbonSpanS: 7200
    readonly property int ribbonY: 358
    readonly property int ribbonX: 60
    readonly property int ribbonW: 560
    readonly property int maxRibbonRows: 2

    // ---- freshness -------------------------------------------------------
    readonly property int liveWindowS: 60
    readonly property int staleAfterS: 180

    readonly property real nowSec: {
        var g = (root.crew && typeof root.crew === "object" && !Array.isArray(root.crew))
                ? Number(root.crew.generated) : 0
        return (isFinite(g) && g > 0) ? g : Date.now() / 1000
    }
    readonly property real snapAgeS: Math.max(0, Date.now() / 1000 - root.nowSec)
    readonly property bool stale: root.snapAgeS > root.staleAfterS

    // ---- hover -----------------------------------------------------------
    property string hoverId: ""
    readonly property var hoverToken: root.tokenById(root.hoverId)

    // ---- model -----------------------------------------------------------
    readonly property var members: root.readMembers()
    readonly property int memberCount: root.members.length
    readonly property int runningCount: root.countState("running")
    readonly property int readyCount: root.countState("idle")
    readonly property int staleCount: root.countState("stale")

    // Board counts. Never invented: absent means the row stays at zero.
    readonly property var board: {
        var k = (root.crew && typeof root.crew === "object" && !Array.isArray(root.crew))
                ? root.crew.kanban : null
        return (k && typeof k === "object" && k.mac && typeof k.mac === "object") ? k.mac : null
    }
    readonly property int boardRunning: root.board ? Math.round(Number(root.board.running) || 0) : 0
    readonly property int boardBlocked: root.board ? Math.round(Number(root.board.blocked) || 0) : 0
    readonly property int boardDone: root.board ? Math.round(Number(root.board.done) || 0) : 0
    readonly property bool hasBoard: root.board !== null

    // Blocked bots: only when the feed carries the flag. Board blocked cards
    // are a different scope, so they only colour the capacity bar.
    readonly property int capBlocked: Math.min(root.boardBlocked, Math.max(0, root.memberCount - root.runningCount))

    readonly property string sig: {
        var s = String(root.stale) + "/" + root.nowSec.toFixed(0)
        for (var i = 0; i < root.members.length; i++) {
            var m = root.members[i]
            s += "|" + m.name + m.state + m.strip.join("")
        }
        return s
    }

    readonly property var lanes: root.buildLanes(root.sig)
    readonly property var tokens: root.buildTokens(root.sig)
    readonly property var capacity: root.buildCapacity(root.sig)
    readonly property var ribbon: root.buildRibbon(root.sig)

    // ---- helpers ---------------------------------------------------------
    function tagOf(p) {
        var v = String(p === undefined || p === null ? "" : p).toLowerCase()
        if (v === "anthropic")
            return "C"
        if (v === "opencode-go")
            return "O"
        return "L"
    }
    function initialOf(name) {
        var s = String(name === undefined || name === null ? "" : name).trim()
        return s.length > 0 ? s.charAt(0).toUpperCase() : "?"
    }
    function clip(t, n) {
        var s = String(t === undefined || t === null ? "" : t)
        if (s.length <= n)
            return s
        return s.substring(0, n).replace(/\s+$/, "") + "\u2026"
    }
    function stripOf(events) {
        // 12 bars, one per minute, ending at `nowSec`
        var out = []
        var i
        for (i = 0; i < root.stripBars; i++)
            out.push(false)
        if (!Array.isArray(events))
            return out
        var step = root.stripSpanS / root.stripBars
        var t0 = root.nowSec - root.stripSpanS
        for (i = 0; i < events.length; i++) {
            var e = events[i]
            if (!Array.isArray(e) || e.length < 1)
                continue
            var st = Number(e[0])
            if (!isFinite(st))
                continue
            var en = (e.length > 1 && e[1] !== null && e[1] !== undefined) ? Number(e[1]) : root.nowSec
            if (!isFinite(en) || en < st)
                en = root.nowSec
            if (en < t0 || st > root.nowSec)
                continue
            var b0 = Math.floor((Math.max(st, t0) - t0) / step)
            var b1 = Math.floor((Math.min(en, root.nowSec) - t0) / step)
            for (var b = b0; b <= b1; b++)
                if (b >= 0 && b < root.stripBars)
                    out[b] = true
        }
        return out
    }
    function mkBot(b, i) {
        var name = String(b.name === undefined || b.name === null ? ("bot" + i) : b.name)
        var la = Number(b.last_active)
        if (!isFinite(la))
            la = 0
        var st = String(b.state === undefined || b.state === null ? "" : b.state).toLowerCase()
        var age = la > 0 ? Math.max(0, root.nowSec - la) : -1
        var state = "idle"
        if (b.blocked === true || st === "blocked")
            state = "blocked"
        else if (st === "active" && age >= 0 && age <= root.liveWindowS)
            state = "running"
        else if (st === "dormant" || st === "")
            state = "stale"
        return {
            "name": name,
            "initial": root.initialOf(name),
            "role": Roles.roleOf(name),
            "tag": root.tagOf(b.provider),
            "state": state,
            "task": root.clip(b.current_title, 46),
            "short": root.clip(b.current_title, 26),
            "age": age,
            "strip": root.stripOf(b.events)
        }
    }
    function mkRow(s, i) {
        var act = String(s.activity === undefined || s.activity === null ? "" : s.activity).toLowerCase()
        var live = s.live === true || act.indexOf("stream") >= 0 || act.indexOf("running") >= 0
        var idle = Number(s.idle_s)
        if (!isFinite(idle))
            idle = -1
        var name = String(s.id === undefined || s.id === null ? ("row" + i) : s.id)
        return {
            "name": name,
            "initial": root.initialOf(name),
            "role": Roles.roleOf(name),
            "tag": "L",
            "state": live ? "running" : (idle > 900 ? "stale" : "idle"),
            "task": root.clip(s.title, 46),
            "short": root.clip(s.title, 26),
            "age": idle,
            "strip": root.stripOf([])
        }
    }
    function readMembers() {
        var raw = root.crew
        var out = []
        if (!raw)
            return out
        var isFeed = (typeof raw === "object" && !Array.isArray(raw) && Array.isArray(raw.bots))
        var list = null
        if (Array.isArray(raw))
            list = raw
        else if (isFeed)
            list = raw.bots
        else if (typeof raw === "object" && Array.isArray(raw.sessions))
            list = raw.sessions
        if (list === null)
            return out
        for (var i = 0; i < list.length; i++) {
            var b = list[i]
            if (!b || typeof b !== "object")
                continue
            out.push(isFeed ? root.mkBot(b, i) : root.mkRow(b, i))
        }
        return out
    }
    function countState(s) {
        var n = 0
        for (var i = 0; i < root.members.length; i++)
            if (root.members[i].state === s)
                n++
        return n
    }
    function tokenById(id) {
        var ts = root.tokens
        for (var i = 0; i < ts.length; i++)
            if (ts[i].id === id)
                return ts[i]
        return null
    }
    // 18 ms stagger per lane, derived from openProgress so no extra animation
    // runs: elapsed = openProgress * panelInMillis, each lane starts its fade
    // `lane * tokenStaggerMillis` later and finishes with the panel.
    function laneFade(lane) {
        var total = root.panelInMillis
        var delay = Math.max(0, lane) * root.tokenStaggerMillis
        if (delay >= total)
            return Math.min(1, root.openProgress)
        var elapsed = root.openProgress * total
        var f = (elapsed - delay) / (total - delay)
        return Math.max(0, Math.min(1, f))
    }
    function tokenColor(state) {
        if (state === "running")
            return Tokens.acid
        if (state === "blocked")
            return Tokens.amber
        return Tokens.ice
    }
    function tokenAlpha(state) {
        if (state === "stale")
            return 0.6
        return 1.0
    }

    // One token per member, laid out in its role lane. No collapsing: a bot
    // token IS the member, and 30 of them fit at 70 percent.
    function buildTokens(s) {
        var out = []
        var perRole = ({})
        // a lane wider than the panel shrinks its own pitch (floor 22 px, the
        // initial is 20), never clips
        var pitchOf = ({})
        for (var q = 0; q < Roles.ORDER.length; q++) {
            perRole[Roles.ORDER[q]] = 0
            pitchOf[Roles.ORDER[q]] = root.tokenPitch
        }
        for (q = 0; q < root.members.length; q++) {
            var rq = Roles.ORDER.indexOf(root.members[q].role)
            if (rq < 0)
                rq = 3
            perRole[Roles.ORDER[rq]] = perRole[Roles.ORDER[rq]] + 1
        }
        for (q = 0; q < Roles.ORDER.length; q++) {
            var room = root.width - root.padX - root.tokensX - root.tokenW
            var n = perRole[Roles.ORDER[q]]
            if (n > 1 && (n - 1) * root.tokenPitch > room)
                pitchOf[Roles.ORDER[q]] = Math.max(22, Math.floor(room / (n - 1)))
        }
        for (q = 0; q < Roles.ORDER.length; q++)
            perRole[Roles.ORDER[q]] = 0
        for (var i = 0; i < root.members.length; i++) {
            var m = root.members[i]
            var r = Roles.ORDER.indexOf(m.role)
            if (r < 0)
                r = 3
            var slot = perRole[Roles.ORDER[r]]
            perRole[Roles.ORDER[r]] = slot + 1
            var x = root.tokensX + slot * pitchOf[Roles.ORDER[r]]
            var y = root.lanesY + r * root.laneH
            out.push({
                "id": m.name, "name": m.name, "initial": m.initial, "tag": m.tag,
                "role": m.role, "state": m.state, "task": m.task, "short": m.short,
                "strip": m.strip,
                "x": x, "y": y, "w": root.tokenW,
                "color": root.tokenColor(m.state), "alpha": root.tokenAlpha(m.state),
                "lane": r, "delay": r * root.tokenStaggerMillis
            })
        }
        return out
    }
    function buildLanes(s) {
        var out = []
        for (var k = 0; k < Roles.ORDER.length; k++) {
            var role = Roles.ORDER[k]
            var taskText = ""
            var taskName = ""
            var n = 0
            for (var i = 0; i < root.members.length; i++) {
                var m = root.members[i]
                if (m.role !== role)
                    continue
                n++
                if (m.state === "running" && taskText === "") {
                    taskText = m.task
                    taskName = m.name
                }
                if (m.name === root.hoverId) {
                    // the tooltip carries the task for the hovered token
                    taskText = ""
                    taskName = m.name
                }
            }
            out.push({
                "role": role, "label": Roles.LABEL[role], "count": n, "lane": k,
                "y": root.lanesY + k * root.laneH,
                "task": taskText, "taskName": taskName
            })
        }
        return out
    }
    // 3 segment capacity bar: running acid, ready ice, blocked amber. Blocked
    // dots come from the board count only, drawn as the last ready dots.
    function buildCapacity(s) {
        var out = []
        var running = root.runningCount
        var blocked = root.capBlocked
        var i
        for (i = 0; i < running; i++)
            out.push({ "i": out.length, "seg": "running", "color": Tokens.acid, "alpha": 1.0 })
        for (i = 0; i < blocked; i++)
            out.push({ "i": out.length, "seg": "blocked", "color": Tokens.amber, "alpha": 0.95 })
        // ready and rest fill whatever the member count leaves. Blocked dots are
        // board cards, so they take seats from the tail, never from a bot.
        var left = Math.max(0, root.memberCount - out.length)
        var ready = Math.min(root.readyCount, left)
        for (i = 0; i < ready; i++)
            out.push({ "i": out.length, "seg": "ready", "color": Tokens.ice, "alpha": 0.85 })
        for (i = 0; i < left - ready; i++)
            out.push({ "i": out.length, "seg": "rest", "color": Tokens.ice, "alpha": 0.22 })
        return out
    }
    // 2 h ribbon, running members only.
    function buildRibbon(s) {
        var out = []
        var t0 = root.nowSec - root.ribbonSpanS
        var step = root.ribbonSpanS / root.ribbonBins
        var i, j
        for (i = 0; i < root.members.length; i++) {
            var m = root.members[i]
            if (m.state !== "running")
                continue
            var set = ({})
            var newest = -1
            var raw = null
            // the strip covers 12 min; the ribbon needs the raw events, which
            // mkBot already reduced. Re-read from the feed for this member.
            if (root.crew && Array.isArray(root.crew.bots))
                for (j = 0; j < root.crew.bots.length; j++)
                    if (String(root.crew.bots[j].name) === m.name)
                        raw = root.crew.bots[j].events
            if (Array.isArray(raw))
                for (j = 0; j < raw.length; j++) {
                    var e = raw[j]
                    if (!Array.isArray(e) || e.length < 1)
                        continue
                    var st = Number(e[0])
                    if (!isFinite(st))
                        continue
                    var en = (e.length > 1 && e[1] !== null && e[1] !== undefined) ? Number(e[1]) : root.nowSec
                    if (!isFinite(en) || en < st)
                        en = root.nowSec
                    if (en < t0 || st > root.nowSec)
                        continue
                    var b0 = Math.floor((Math.max(st, t0) - t0) / step)
                    var b1 = Math.floor((Math.min(en, root.nowSec) - t0) / step)
                    for (var b = b0; b <= b1; b++)
                        if (b >= 0 && b < root.ribbonBins) {
                            set[b] = true
                            if (b > newest)
                                newest = b
                        }
                }
            var bins = []
            for (var k in set)
                bins.push(Number(k))
            bins.sort(function (x, y) { return x - y })
            out.push({
                "name": m.name, "bins": bins, "newest": newest,
                "y": root.ribbonY + 8 + out.length * 12
            })
            if (out.length >= root.maxRibbonRows)
                break
        }
        return out
    }

    // ---- header ----------------------------------------------------------
    Item {
        id: back
        x: root.padX
        y: 6
        width: 32
        height: 10

        Repeater {
            model: [0, 1, 2, 3, 4]
            Rectangle {
                required property int modelData
                x: modelData * 7
                y: modelData === 0 || modelData === 4 ? 4 : (modelData === 1 || modelData === 3 ? 2 : 0)
                width: 5
                height: 5
                radius: 2.5
                color: Tokens.ice
                opacity: 0.85
            }
        }
        MouseArea {
            anchors.fill: parent
            anchors.margins: -12
            cursorShape: Qt.PointingHandCursor
            onClicked: root.closeRequested()
        }
    }
    Text {
        id: title
        x: root.padX + 44
        y: 1
        text: qsTr("CREW")
        color: Tokens.textLabel
        opacity: 0.98
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }

    // ---- hero ------------------------------------------------------------
    Text {
        id: hero
        objectName: "crewHero"
        x: root.padX
        y: 24
        visible: !root.stale
        text: String(root.runningCount)
        color: Tokens.ink
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeTitle
        renderType: Text.NativeRendering
    }
    Text {
        id: heroLabel
        x: hero.x + hero.contentWidth + 14
        y: 42
        visible: !root.stale
        text: qsTr("RUNNING NOW")
        color: Tokens.textLabel
        opacity: 0.98
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Text {
        id: heroStale
        objectName: "crewStale"
        x: root.padX
        y: 30
        visible: root.stale
        text: qsTr("STALE ") + Math.round(root.snapAgeS / 60) + qsTr("M")
        color: Tokens.amber
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: 28
        font.letterSpacing: Tokens.trackLabel * 28 * 0.3
        renderType: Text.NativeRendering
    }

    // capacity dots: one per member, 5 px, 8 px pitch
    Row {
        id: capRow
        objectName: "crewCapacity"
        x: 236
        y: 34
        spacing: 4

        Repeater {
            model: root.capacity
            Rectangle {
                required property var modelData
                width: 5
                height: 5
                radius: 2.5
                color: modelData.color
                opacity: modelData.alpha
            }
        }
    }

    // board counts: three numerals with a mark each
    Row {
        id: kanbanRow
        objectName: "crewKanban"
        visible: root.hasBoard
        x: root.width - root.padX - width
        y: 32
        spacing: 12

        Repeater {
            model: root.hasBoard ? [
                { "mark": "run", "v": root.boardRunning },
                { "mark": "blk", "v": root.boardBlocked },
                { "mark": "done", "v": root.boardDone }
            ] : []

            Row {
                required property var modelData
                spacing: 4
                Rectangle {
                    y: 5
                    width: 7
                    height: 7
                    radius: modelData.mark === "run" ? 3.5 : 0
                    color: modelData.mark === "blk" ? Tokens.amber : Tokens.ice
                    opacity: modelData.mark === "done" ? 0.55 : 1.0
                }
                Text {
                    text: String(modelData.v)
                    color: Tokens.textLabel
                    opacity: 0.98
                    font.family: Tokens.fontFamily
                    font.weight: Tokens.weightBold
                    font.pixelSize: Tokens.sizeCaption
                    renderType: Text.NativeRendering
                }
            }
        }
    }

    Rectangle {
        x: root.padX
        y: 76
        width: root.width - root.padX * 2
        height: 1
        color: Tokens.ice
        opacity: 0.28
    }

    // ---- lanes -----------------------------------------------------------
    Repeater {
        model: root.lanes
        Item {
            id: laneItem
            required property var modelData
            x: 0
            y: laneItem.modelData.y
            width: root.width
            height: root.laneH

            Text {
                x: root.padX
                y: 2
                text: laneItem.modelData.label
                color: Tokens.textLabel
                opacity: (root.stale ? 0.6 : 1) * root.laneFade(laneItem.modelData.lane)
                font.family: Tokens.fontFamily
                font.weight: Tokens.weightBold
                font.pixelSize: Tokens.sizeCaption
                font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption * 0.6
                renderType: Text.NativeRendering
            }
            Text {
                x: root.padX
                y: 22
                text: String(laneItem.modelData.count)
                color: Tokens.textDim
                opacity: 0.9 * root.openProgress
                font.family: Tokens.fontFamily
                font.weight: Tokens.weightRegular
                font.pixelSize: Tokens.sizeCaption
                renderType: Text.NativeRendering
            }
            // ONE task line per lane, for the running or hovered token
            Text {
                x: root.tokensX
                y: 44
                width: root.width - root.tokensX - root.padX
                text: laneItem.modelData.task
                visible: laneItem.modelData.task !== "" && !root.stale
                color: Tokens.textDim
                opacity: 0.95 * root.openProgress
                elide: Text.ElideRight
                font.family: Tokens.fontFamily
                font.weight: Tokens.weightRegular
                font.pixelSize: Tokens.sizeCaption
                renderType: Text.NativeRendering
            }
        }
    }

    // ---- tokens ----------------------------------------------------------
    Repeater {
        model: root.tokens
        Item {
            id: tok
            required property var modelData
            x: tok.modelData.x
            y: tok.modelData.y
            width: tok.modelData.w
            height: 30
            opacity: tok.modelData.alpha * root.laneFade(tok.modelData.lane)

            Text {
                x: 0
                y: 0
                text: tok.modelData.initial
                color: tok.modelData.state === "stale" ? Tokens.ice : Tokens.ink
                font.family: Tokens.fontFamily
                font.weight: Tokens.weightMedium
                font.pixelSize: Tokens.sizeLabel
                renderType: Text.NativeRendering
            }
            Text {
                x: 16
                y: 6
                text: tok.modelData.tag
                color: tok.modelData.color
                opacity: 0.85
                font.family: Tokens.fontFamily
                font.weight: Tokens.weightBold
                font.pixelSize: Tokens.sizeCaption
                renderType: Text.NativeRendering
            }
            Rectangle {
                x: 0
                y: 26
                width: tok.modelData.w
                height: 2
                radius: 1
                color: tok.modelData.color
                opacity: tok.modelData.state === "stale" ? 0.45 : 1.0
            }
            // 12 bar per minute strip, running tokens only
            Row {
                x: 0
                y: 30
                spacing: 0
                visible: tok.modelData.state === "running"
                Repeater {
                    model: tok.modelData.state === "running" ? tok.modelData.strip : []
                    Rectangle {
                        required property var modelData
                        width: 2
                        height: modelData ? 7 : 2
                        y: modelData ? 0 : 5
                        color: Tokens.acid
                        opacity: modelData ? 0.9 : 0.25
                        SequentialAnimation on opacity {
                            running: tok.visible && tok.modelData.state === "running"
                            loops: Animation.Infinite
                            NumberAnimation { from: 0.62; to: 0.95; duration: 1600; easing.type: Easing.InOutSine }
                            NumberAnimation { from: 0.95; to: 0.62; duration: 1600; easing.type: Easing.InOutSine }
                        }
                    }
                }
            }
            MouseArea {
                anchors.fill: parent
                anchors.margins: -4
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onContainsMouseChanged: {
                    if (containsMouse)
                        root.hoverId = tok.modelData.id
                    else if (root.hoverId === tok.modelData.id)
                        root.hoverId = ""
                }
            }
        }
    }

    // ---- tooltip ---------------------------------------------------------
    Loader {
        id: tip
        objectName: "crewTip"
        active: root.hoverToken !== null
        x: {
            var t = root.hoverToken
            if (t === null)
                return 0
            var px = t.x
            if (px + width > root.width - root.padX)
                px = root.width - root.padX - width
            return Math.max(root.padX, px)
        }
        y: {
            var t = root.hoverToken
            if (t === null)
                return 0
            return t.y + 34
        }
        sourceComponent: Component {
            Rectangle {
                width: tipRow.width + 12
                height: 22
                radius: 3
                color: "#0b1014"
                opacity: 0.94
                Row {
                    id: tipRow
                    x: 6
                    y: 3
                    spacing: 8
                    Text {
                        text: root.hoverToken === null ? "" : root.hoverToken.name
                        color: Tokens.ink
                        font.family: Tokens.fontFamily
                        font.weight: Tokens.weightBold
                        font.pixelSize: Tokens.sizeCaption
                        renderType: Text.NativeRendering
                    }
                    Text {
                        visible: root.hoverToken !== null && root.hoverToken.short !== ""
                        text: root.hoverToken === null ? "" : root.hoverToken.short
                        color: Tokens.textDim
                        font.family: Tokens.fontFamily
                        font.weight: Tokens.weightRegular
                        font.pixelSize: Tokens.sizeCaption
                        renderType: Text.NativeRendering
                    }
                }
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: root.tipMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.inCurve
            }
        }
        opacity: active ? 1 : 0
    }

    // ---- ribbon ----------------------------------------------------------
    Rectangle {
        x: root.padX
        y: root.ribbonY - 12
        width: root.width - root.padX * 2
        height: 1
        color: Tokens.ice
        opacity: 0.28
    }
    Text {
        x: root.padX
        y: root.ribbonY
        text: qsTr("2H")
        color: Tokens.textLabel
        opacity: (root.stale ? 0.6 : 0.98) * root.openProgress
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Repeater {
        model: root.ribbon
        Item {
            id: rib
            required property var modelData
            x: 0
            y: rib.modelData.y
            width: root.width
            height: 10
            Rectangle {
                x: root.ribbonX
                y: 4
                width: root.ribbonW
                height: 1
                color: Tokens.ice
                opacity: 0.12
            }
            Repeater {
                model: rib.modelData.bins
                Rectangle {
                    required property var modelData
                    x: root.ribbonX + (modelData + 0.5) * (root.ribbonW / root.ribbonBins)
                    y: 1
                    width: 2
                    height: 7
                    radius: 1
                    color: Tokens.acid
                    opacity: 0.85
                }
            }
        }
    }
    Text {
        x: root.ribbonX + root.ribbonW / 2 - width / 2
        y: root.ribbonY + 12
        text: qsTr("1H")
        color: Tokens.textLabel
        opacity: (root.stale ? 0.6 : 0.8) * root.openProgress
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Text {
        x: root.ribbonX + root.ribbonW - width
        y: root.ribbonY + 12
        text: qsTr("NOW")
        color: Tokens.textLabel
        opacity: (root.stale ? 0.6 : 0.98) * root.openProgress
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
}
