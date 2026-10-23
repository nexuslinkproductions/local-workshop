pragma ComponentBehavior: Bound

import QtQuick
import "../kit"
import "CrewRoles.js" as Roles

// CrewExpanded.qml - v5 crew focus view, rebuilt to the approved s11 mockup
// (hud-candidates/comp-r1/s11/crew/README.md). One hero number, four diamond
// lattice fields, one 2 h activity ribbon, no stacked session text.
//
// Shape language
//   node    one diamond lattice: 1 centre dot and 4 arm dots, 44 px pitch.
//           A role is a hex field of those nodes, nearest member at the centre.
//   colour  model family: ice Claude, azure OpenCode, white local, amber blocked.
//   state   lit acid centre = running now (active within 60 s of the snapshot),
//           mid = idle or warm, dim = dormant. Hollow rings = stale.
//   dormant members are NOT drawn one by one: each role gets ONE dim cluster
//   plus a count dot row, so 21 dormant bots cost 4 nodes, not 21.
//   ribbon  60 bins of 2 min from the feed `events`. One row per member active
//           in the window (max 6, most recent first), then one collapsed idle
//           row with a NOW marker. Empty bins are a hairline, not 60 dots.
//
// Cost: every dot is a flat entry in ONE Repeater model (about 190 items at
// rest, about 240 stale). Nothing is per frame: no Timer, no Canvas, no
// animation while idle. The model is rebuilt only when the feed signature
// changes (a new `generated`, a state flip, a new event bin), not on every
// 1 Hz reassignment of the crew object.
//
// Adapter: `crew` is the live crew feed ({ generated, totals, bots:[...] }).
// An array of session rows is also accepted so the older fixture scenes still
// render; each row becomes one member named after its id.
Item {
    id: root

    property var crew: ({})
    signal closeRequested()

    width: 1100
    height: 760
    focus: true
    Keys.onEscapePressed: root.closeRequested()

    // ---- geometry --------------------------------------------------------
    readonly property int padX: 44
    readonly property int fieldW: 253
    readonly property int pitch: 44
    readonly property real fieldCy: 246
    readonly property int armPx: 8
    readonly property int bins: 60
    readonly property real binSpanS: 7200
    readonly property int ribbonX: 84
    readonly property int ribbonW: 972
    readonly property int ribbonY: 392
    readonly property int ribbonPitch: 26
    readonly property int maxRibbonRows: 6

    // ---- freshness -------------------------------------------------------
    readonly property int liveWindowS: 60       // running: active within 60 s
    readonly property int staleAfterS: 180      // panel stale: snapshot older
    readonly property int hollowAfterS: 900     // single member stale

    readonly property real nowSec: {
        var g = (root.crew && typeof root.crew === "object" && !Array.isArray(root.crew))
                ? Number(root.crew.generated) : 0
        return (isFinite(g) && g > 0) ? g : Date.now() / 1000
    }
    readonly property real snapAgeS: Math.max(0, Date.now() / 1000 - root.nowSec)
    readonly property bool stale: root.snapAgeS > root.staleAfterS

    // ---- hover -----------------------------------------------------------
    property string hoverId: ""
    readonly property var hoverNode: root.nodeById(root.hoverId)

    // ---- model -----------------------------------------------------------
    readonly property var members: root.readMembers()
    readonly property int nodeCount: root.members.length
    readonly property var runningMembers: root.byState("running")
    readonly property var dormantMembers: root.byState("dormant")
    readonly property int runningCount: root.runningMembers.length

    // Rebuild key. Everything the drawn model depends on, nothing else, so a
    // 1 Hz reassignment with identical content does not recreate any item.
    readonly property string sig: {
        var s = String(root.stale) + "/" + root.nowSec.toFixed(0)
        for (var i = 0; i < root.members.length; i++) {
            var m = root.members[i]
            s += "|" + m.name + m.state
        }
        return s
    }

    readonly property var dots: root.buildDots(root.sig)
    readonly property var hits: root.buildHits(root.sig)
    readonly property var rows: root.buildRows(root.sig)
    readonly property var nodes: root.buildNodes(root.sig)

    // ---- helpers ---------------------------------------------------------
    function familyOf(p) {
        var v = String(p === undefined || p === null ? "" : p).toLowerCase()
        if (v === "anthropic")
            return "claude"
        if (v === "opencode-go")
            return "opencode"
        return "local"
    }
    function familyColor(f) {
        if (f === "claude")
            return Tokens.ice
        if (f === "opencode")
            return Tokens.azure
        return Tokens.white
    }
    function task3(t) {
        var w = String(t === undefined || t === null ? "" : t).split(/\s+/)
        var out = []
        for (var i = 0; i < w.length && out.length < 3; i++)
            if (w[i] !== "")
                out.push(w[i])
        return out.length > 0 ? out.join(" ") : "no task"
    }
    function mkBot(b, i) {
        var name = String(b.name === undefined || b.name === null ? ("bot" + i) : b.name)
        var la = Number(b.last_active)
        if (!isFinite(la))
            la = 0
        var st = String(b.state === undefined || b.state === null ? "" : b.state).toLowerCase()
        var age = la > 0 ? Math.max(0, root.nowSec - la) : -1
        var blocked = b.blocked === true || st === "blocked"
        var state = "idle"
        if (blocked)
            state = "blocked"
        else if (st === "active" && age >= 0 && age <= root.liveWindowS)
            state = "running"
        else if (st === "dormant" || st === "")
            state = "dormant"
        return {
            "name": name,
            "role": Roles.roleOf(name),
            "family": root.familyOf(b.provider),
            "state": state,
            "task": root.task3(b.current_title),
            "age": age,
            "events": Array.isArray(b.events) ? b.events : []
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
            "role": Roles.roleOf(name),
            "family": "local",
            "state": live ? "running" : (idle > root.hollowAfterS ? "dormant" : "idle"),
            "task": root.task3(s.title),
            "age": idle,
            "events": []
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
    function byState(s) {
        var out = []
        for (var i = 0; i < root.members.length; i++)
            if (root.members[i].state === s)
                out.push(root.members[i])
        return out
    }
    function nodeById(id) {
        var ns = root.nodes
        for (var i = 0; i < ns.length; i++)
            if (ns[i].id === id)
                return ns[i]
        return null
    }
    function fieldX(k) {
        return root.padX + root.fieldW * k + root.fieldW / 2
    }
    // hex ring order: centre first, then distance 1, then distance 2
    readonly property var cells: [
        [0, 0], [-1, 0], [1, 0], [0, -1], [0, 1], [-1, 1], [1, -1],
        [-1, -1], [1, 1], [0, -2], [0, 2], [-2, 0], [2, 0]
    ]
    function cellX(k, i) {
        var c = root.cells[i % root.cells.length]
        return root.fieldX(k) + root.pitch * (c[0] + c[1] * 0.5)
    }
    function cellY(k, i) {
        var c = root.cells[i % root.cells.length]
        return root.fieldCy + root.pitch * 0.866 * c[1]
    }

    // Node list: every non dormant member placed in its role field, plus one
    // dormant cluster per role that has dormant members.
    function buildNodes(s) {
        var out = []
        var perRole = ({})
        for (var k = 0; k < Roles.ORDER.length; k++)
            perRole[Roles.ORDER[k]] = 0
        var i
        for (i = 0; i < root.members.length; i++) {
            var m = root.members[i]
            if (m.state === "dormant")
                continue
            var k2 = Roles.ORDER.indexOf(m.role)
            if (k2 < 0)
                k2 = 3
            var slot = perRole[m.role]
            perRole[m.role] = slot + 1
            out.push({
                "id": m.name, "name": m.name, "task": m.task, "role": m.role,
                "family": m.family, "state": m.state, "dormant": false, "count": 0,
                "cx": root.cellX(k2, slot), "cy": root.cellY(k2, slot),
                "hollow": m.state !== "running" && m.age > root.hollowAfterS
            })
        }
        for (k = 0; k < Roles.ORDER.length; k++) {
            var role = Roles.ORDER[k]
            var n = 0
            for (i = 0; i < root.members.length; i++)
                if (root.members[i].state === "dormant" && root.members[i].role === role)
                    n++
            if (n === 0)
                continue
            out.push({
                "id": "dormant-" + role, "name": n + " dormant", "task": "",
                "role": role, "family": "local", "state": "dormant", "dormant": true,
                "count": n,
                "cx": root.fieldX(k) + 52, "cy": root.fieldCy + root.pitch * 0.866 * 2 + 34,
                "hollow": root.stale
            })
        }
        return out
    }

    function pushDot(a, x, y, r, c, o, hollow) {
        a.push({ "x": x - r, "y": y - r, "s": r * 2, "c": c, "o": o, "hollow": hollow === true })
    }
    function buildDots(s) {
        var a = []
        var ns = root.nodes
        var panelStale = root.stale
        for (var i = 0; i < ns.length; i++) {
            var n = ns[i]
            var col = n.state === "blocked" ? Tokens.amber : root.familyColor(n.family)
            var hollow = panelStale || n.hollow
            var armC = col, armR = 2.9, armO = 1.0
            var cenC = col, cenR = 4.6, cenO = 1.0
            if (n.state === "dormant") {
                armR = 2.1
                armO = 0.24
                cenR = 3.0
                cenO = 0.34
            } else if (n.state === "idle") {
                armR = 2.5
                armO = 0.66
                cenR = 4.2
                cenO = 0.84
            } else if (n.state === "running") {
                cenC = Tokens.acid
            }
            if (hollow) {
                armR = 2.4
                cenR = 3.4
                armO = n.state === "dormant" ? 0.20 : 0.55
                cenO = n.state === "dormant" ? 0.28 : 0.85
            }
            root.pushDot(a, n.cx, n.cy, cenR, cenC, cenO, hollow)
            root.pushDot(a, n.cx + root.armPx, n.cy, armR, armC, armO, hollow)
            root.pushDot(a, n.cx - root.armPx, n.cy, armR, armC, armO, hollow)
            root.pushDot(a, n.cx, n.cy + root.armPx, armR, armC, armO, hollow)
            root.pushDot(a, n.cx, n.cy - root.armPx, armR, armC, armO, hollow)
            if (n.dormant)
                for (var q = 0; q < n.count; q++)
                    root.pushDot(a, n.cx - ((n.count - 1) * 8) / 2 + q * 8, n.cy + 20,
                                 1.9, col, 0.30, false)
        }
        // ribbon: one dot per active 2 min bin (the row line is a separate item)
        var rs = root.rows
        for (var r = 0; r < rs.length; r++) {
            var row = rs[r]
            for (var b = 0; b < row.bins.length; b++) {
                var bin = row.bins[b]
                var c2 = (bin === root.bins - 1 && row.live) ? Tokens.acid : root.familyColor(row.family)
                root.pushDot(a, root.ribbonX + (bin + 0.5) * (root.ribbonW / root.bins),
                         row.y, 2.7, c2, 0.82, false)
            }
        }
        return a
    }
    function buildHits(s) {
        var a = []
        var ns = root.nodes
        for (var i = 0; i < ns.length; i++)
            a.push({ "id": ns[i].id, "cx": ns[i].cx, "cy": ns[i].cy,
                     "r": ns[i].dormant ? 18 : 20 })
        return a
    }
    // 2 h rows. A bin is lit when any event covers it. Rows are the members
    // with events in the window, most recent first; the rest collapse to one
    // idle row (no dots, one hairline).
    function buildRows(s) {
        var out = []
        var t0 = root.nowSec - root.binSpanS
        var step = root.binSpanS / root.bins
        var cand = []
        var i
        for (i = 0; i < root.members.length; i++) {
            var m = root.members[i]
            var ev = m.events
            if (!ev || ev.length === 0)
                continue
            var set = ({})
            var newest = -1
            for (var j = 0; j < ev.length; j++) {
                var e = ev[j]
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
                    if (b >= 0 && b < root.bins) {
                        set[b] = true
                        if (b > newest)
                            newest = b
                    }
            }
            var bins = []
            for (var k in set)
                bins.push(Number(k))
            bins.sort(function (x, y) { return x - y })
            if (bins.length === 0)
                continue
            cand.push({ "name": m.name, "family": m.family, "live": m.state === "running",
                        "bins": bins, "newest": newest })
        }
        cand.sort(function (x, y) { return y.newest - x.newest })
        for (i = 0; i < cand.length && i < root.maxRibbonRows; i++)
            out.push({ "name": cand[i].name, "family": cand[i].family, "live": cand[i].live,
                       "bins": cand[i].bins,
                       "y": root.ribbonY + 8 + i * root.ribbonPitch })
        out.push({ "name": "idle", "family": "local", "live": false, "bins": [],
                   "y": root.ribbonY + 8 + out.length * root.ribbonPitch })
        return out
    }

    readonly property real tokenTotal: {
        var raw = root.crew
        var bots = (raw && typeof raw === "object" && Array.isArray(raw.bots)) ? raw.bots : []
        var t = 0
        for (var i = 0; i < bots.length; i++) {
            var v = Number(bots[i].tokens_24h)
            if (isFinite(v))
                t += v
        }
        return t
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
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }

    // one hero number, one label
    Text {
        id: hero
        objectName: "crewHero"
        x: root.padX
        y: 18
        visible: !root.stale
        text: String(root.runningCount)
        color: Tokens.ink
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeHero
        renderType: Text.NativeRendering
    }
    Text {
        id: heroLabel
        x: hero.x + hero.contentWidth + 14
        y: 62
        visible: !root.stale
        text: qsTr("RUNNING NOW")
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    // stale replaces the number with the age, in amber
    Text {
        id: heroStale
        objectName: "crewStale"
        x: root.padX
        y: 44
        visible: root.stale
        text: qsTr("STALE ") + Math.round(root.snapAgeS / 60) + qsTr("M")
        color: Tokens.amber
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: 40
        font.letterSpacing: Tokens.trackLabel * 40 * 0.3
        renderType: Text.NativeRendering
    }

    Rectangle {
        x: root.padX
        y: 128
        width: root.width - root.padX * 2
        height: 1
        color: Tokens.ice
        opacity: 0.28
    }

    // ---- role field labels -----------------------------------------------
    Repeater {
        model: Roles.ORDER.length
        Text {
            required property int index
            x: root.fieldX(index) - width / 2
            y: 146
            text: Roles.LABEL[Roles.ORDER[index]]
            color: Tokens.textLabel
            opacity: root.stale ? 0.6 : 1
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightBold
            font.pixelSize: Tokens.sizeCaption
            font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
            renderType: Text.NativeRendering
        }
    }

    // ---- dots: one flat Repeater, no item per node ------------------------
    Repeater {
        model: root.dots
        Rectangle {
            required property var modelData
            x: modelData.x
            y: modelData.y
            width: modelData.s
            height: modelData.s
            radius: modelData.s / 2
            color: modelData.hollow ? "transparent" : modelData.c
            border.width: modelData.hollow ? 1.1 : 0
            border.color: modelData.hollow ? modelData.c : "transparent"
            opacity: modelData.o
        }
    }

    // ---- hover hit targets -----------------------------------------------
    Repeater {
        model: root.hits
        Item {
            id: hitItem
            required property var modelData
            x: hitItem.modelData.cx - hitItem.modelData.r
            y: hitItem.modelData.cy - hitItem.modelData.r
            width: hitItem.modelData.r * 2
            height: hitItem.modelData.r * 2

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onContainsMouseChanged: {
                    if (containsMouse)
                        root.hoverId = hitItem.modelData.id
                    else if (root.hoverId === hitItem.modelData.id)
                        root.hoverId = ""
                }
            }
        }
    }

    // ---- tooltip: name plus one line of task, 16 px, never clipped -------
    Loader {
        id: tip
        objectName: "crewTip"
        active: root.hoverNode !== null
        x: {
            var n = root.hoverNode
            if (n === null)
                return 0
            var w = tip.width
            var px = n.cx + 16
            if (px + w > root.width - root.padX)
                px = n.cx - 16 - w
            return Math.max(root.padX, px)
        }
        y: {
            var n = root.hoverNode
            if (n === null)
                return 0
            return n.cy < 40 ? n.cy + 24 : n.cy - 34
        }
        sourceComponent: Component {
            Row {
                id: tipRow
                spacing: 10
                Text {
                    text: root.hoverNode === null ? "" : root.hoverNode.name
                    color: Tokens.ink
                    font.family: Tokens.fontFamily
                    font.weight: Tokens.weightBold
                    font.pixelSize: Tokens.sizeCaption
                    style: Text.Outline
                    styleColor: "#05070a"
                    renderType: Text.NativeRendering
                }
                Text {
                    visible: root.hoverNode !== null && root.hoverNode.task !== ""
                    text: root.hoverNode === null ? "" : root.hoverNode.task
                    color: Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.weight: Tokens.weightRegular
                    font.pixelSize: Tokens.sizeCaption
                    style: Text.Outline
                    styleColor: "#05070a"
                    renderType: Text.NativeRendering
                }
            }
        }
    }

    // ---- ribbon ----------------------------------------------------------
    Text {
        x: root.padX
        y: root.ribbonY - 12
        text: qsTr("2H")
        color: Tokens.textLabel
        opacity: root.stale ? 0.6 : 1
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Repeater {
        model: root.rows
        Rectangle {
            required property var modelData
            x: root.ribbonX + root.ribbonW / root.bins / 2
            y: modelData.y - 1
            width: root.ribbonW - root.ribbonW / root.bins
            height: 1
            color: Tokens.ice
            opacity: root.stale ? 0.07 : (modelData.bins.length > 0 ? 0.13 : 0.11)
        }
    }
    Rectangle {
        x: root.ribbonX + root.ribbonW
        y: root.ribbonY
        width: 1
        height: 8 + root.rows.length * root.ribbonPitch
        color: Tokens.white
        opacity: root.stale ? 0.55 : 0.85
    }
    Text {
        x: root.ribbonX + root.ribbonW - width
        y: root.ribbonY - 12
        text: qsTr("NOW")
        color: Tokens.textLabel
        opacity: root.stale ? 0.6 : 1
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightBold
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }

    // ---- footer ----------------------------------------------------------
    Rectangle {
        x: root.padX
        y: 606
        width: root.width - root.padX * 2
        height: 1
        color: Tokens.ice
        opacity: 0.28
    }
    Text {
        x: root.padX
        y: 630
        text: {
            var t = (root.crew && typeof root.crew === "object" && root.crew.totals) ? root.crew.totals : null
            var s = t ? Number(t.sessions_24h) : 0
            return (isFinite(s) ? Math.round(s) : 0) + qsTr(" SESSIONS")
        }
        color: Tokens.textDim
        opacity: root.stale ? 0.7 : 1
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Text {
        x: root.padX + 150
        y: 630
        text: Math.round(root.tokenTotal / 1000000) + qsTr("M TOKENS")
        color: Tokens.textDim
        opacity: root.stale ? 0.7 : 1
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
}
