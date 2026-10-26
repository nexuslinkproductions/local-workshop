pragma ComponentBehavior: Bound
import QtQuick
import "../kit"

// AgentsWidget.qml - v5 rest form for Kanban agent counts (s10 AGENTS box).
// Two boards feed it now: this box and the Mac.
//
// Left column: the word AGENTS, the running count (host sum), the word running.
// Right column: one cyan dot per running task (12 at most; the count says the
// rest), the status line "N blocked, M waiting" (host sums), and under it the
// per host split: a 6 px dot plus L or M and that host's running count.
//
// The blocked number obeys the feed's window: a blocked card counts only when
// it was touched in the last 7 days (feed AGENTS_BLOCKED_DAYS, echoed as
// agents.blockedWindowDays). Old blocked cards do not own the number.
//
// Freshness is per host (agents.byHost.<host>.state):
//   fresh  its dot keeps the cyan, its mark full strength
//   stale  the board went quiet: amber dot, mark at 45 percent, age token
//   error  the host did not answer: amber dot, mark at 45 percent, and the age
//          since that host's last good sample
// One age token only, for the worst host that is not fresh: "M stale 2h".
// A failing host never greys out the other one: while any host is live the
// numeral, the dots and the status line stay at full strength and only the dead
// host's own mark steps back. The whole box goes to the error face ("--",
// "source error", 45 percent) only when no host is live at all.
WidgetBase {
    id: root

    // Object from AgentsFeed.agents, or the fixture in fixtures/agents.json.
    property var agents: ({ "status": "error", "running": 0, "blocked": 0, "waiting": 0, "ageS": -1 })

    expandable: false

    // Layout guides inside the 346 x 129 box (s10 agents box).
    readonly property real leftX: 19
    readonly property real countRightX: 95
    readonly property real rightX: 173
    readonly property int maxDots: 12

    readonly property string freshness: root.agents && root.agents.status ? String(root.agents.status) : "error"

    function count(v) {
        var n = Number(v)
        return (isFinite(n) && n >= 0) ? Math.floor(n) : 0
    }
    readonly property int running: root.count(root.agents ? root.agents.running : 0)
    readonly property int blocked: root.count(root.agents ? root.agents.blocked : 0)
    readonly property int waiting: root.count(root.agents ? root.agents.waiting : 0)
    readonly property int dotCount: root.isError ? 0 : Math.min(root.running, root.maxDots)

    // ---- per host ----------------------------------------------------------
    function hostKeys() {
        var b = root.agents ? root.agents.byHost : null
        if (!b || typeof b !== "object")
            return []
        var out = []
        for (var k in b)
            if (b[k] && typeof b[k] === "object")
                out.push(String(k))
        return out
    }
    readonly property var hosts: root.hostKeys()

    function host(h) {
        var b = root.agents ? root.agents.byHost : null
        return (b && b[h]) ? b[h] : null
    }
    function letter(h) {
        return h === "mac" ? "M" : "L"
    }
    function hostRunning(h) {
        var o = root.host(h)
        return root.count(o ? o.running : 0)
    }

    function hostState(h) {
        var o = root.host(h)
        return (o && o.state) ? String(o.state) : "error"
    }
    function hostLive(h) {
        var s = root.hostState(h)
        return s === "fresh" || s === "stale"
    }
    // 45 percent for a host that is not fresh, full for one that answered and
    // whose board moved. Only that host's mark steps back.
    function hostOpacity(h) {
        return root.hostState(h) === "fresh" ? 1.0 : 0.45
    }
    function hostColor(h, okColor) {
        return root.hostState(h) === "fresh" ? okColor : Tokens.amber
    }
    // One host down: the marks say it, the sums stay. Both down: the box steps
    // back and the numeral becomes "--". A feed with no host at all (the old
    // single board shape, or a broken read) keeps the plain error face.
    readonly property bool anyHost: root.hosts.length > 0
    readonly property bool anyLive: {
        for (var i = 0; i < root.hosts.length; i++)
            if (root.hostLive(root.hosts[i]))
                return true
        return false
    }
    readonly property bool isError: root.anyHost
        ? !root.anyLive
        : (root.freshness !== "fresh" && root.freshness !== "stale")
    readonly property real dimmed: root.isError ? 0.45 : 1.0

    function agoText(s) {
        if (!(s >= 0))
            return "no data"
        if (s < 60)
            return Math.floor(s) + "s"
        if (s < 3600)
            return Math.floor(s / 60) + "m"
        if (s < 86400)
            return Math.floor(s / 3600) + "h"
        return Math.floor(s / 86400) + "d"
    }
    // One age token, for the worst host that is not fresh: "M stale 2h".
    readonly property string staleNote: {
        var worst = ""
        var worstAge = -2
        for (var i = 0; i < root.hosts.length; i++) {
            var h = root.hosts[i]
            if (root.hostState(h) === "fresh")
                continue
            var o = root.host(h)
            var a = o && o.ageS !== undefined ? Number(o.ageS) : -1
            if (a > worstAge) {
                worstAge = a
                worst = h
            }
        }
        if (worst === "")
            return ""
        // no age to give (the host never answered) reads as a bare "M stale"
        return root.letter(worst) + " stale" + (worstAge >= 0 ? " " + root.agoText(worstAge) : "")
    }

    // ---- left column ------------------------------------------------------
    // The s10 LOCAL slot this widget now sits in (470.2 x 222.2) is larger than
    // the 346 x 129 box the composition was measured in. The block keeps its own
    // geometry and scales to fit instead of stretching its columns: one number,
    // no re-tuned spacing, and the word budget is unchanged.
    readonly property real designW: 346
    readonly property real designH: 129
    readonly property real fit: Math.min(root.width / root.designW,
                                         root.height / root.designH)

    Item {
        id: block
        width: root.designW
        height: root.designH
        scale: root.fit
        transformOrigin: Item.Center
        x: (root.width - root.designW) / 2
        y: (root.height - root.designH) / 2

        Text {
            id: label
            x: root.leftX
            y: 14
            text: "AGENTS"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
        }

        Text {
            id: numeral
            x: root.countRightX - width
            y: 22
            text: root.isError ? "--" : String(root.running)
            color: root.isError ? Tokens.amber : Tokens.ink
            opacity: root.dimmed
            font.family: Tokens.fontFamily
            font.pixelSize: 60
            font.weight: Tokens.weightRegular
        }

        Text {
            id: runningWord
            x: root.countRightX - width
            y: 96
            text: "running"
            color: root.isError ? Tokens.amber : Tokens.textCaption
            opacity: root.dimmed
            font.family: Tokens.fontFamily
            font.pixelSize: 18
            font.weight: Tokens.weightRegular
        }

        // ---- right column: one dot per running task ----------------------------
        Repeater {
            model: root.dotCount

            delegate: Rectangle {
                required property int index
                x: root.rightX + index * 13
                y: 53
                width: 8
                height: 8
                radius: 4
                color: Tokens.cyan
                opacity: root.dimmed
            }
        }

        // ---- status line: host sums -------------------------------------------
        // The line starts at rightX like the dots above it, and slides left only as
        // far as it must to stay inside the box (x is clamped at width - 4). With
        // the real board sums ("15 blocked, 12 waiting", 176 px) it sits at 166 and
        // ends at 342; with single digit sums it stays put at 173. Three digit sums
        // would slide further and, past about 320 px of text, still run over: that
        // geometry is inherited from d7c2727, and the 7 day blocked window is what
        // keeps the counts out of that range.
        Text {
            id: errorLine
            x: root.rightX
            y: 83
            visible: root.isError
            text: "source error"
            color: Tokens.amber
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }

        Row {
            id: statusLine
            x: Math.min(root.rightX, root.width - 4 - width)
            y: 83
            spacing: 3
            visible: !root.isError
            opacity: root.dimmed

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 6
                height: 6
                radius: 3
                color: Tokens.amber
            }
            Text {
                text: root.blocked + " blocked,"
                color: Tokens.ink
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightRegular
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 6
                height: 6
                radius: 3
                color: Tokens.white
            }
            Text {
                text: root.waiting + " waiting"
                color: Tokens.ink
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightRegular
            }
        }

        // ---- per host split: dot + letter + running count ----------------------
        Row {
            id: hostRow
            x: root.rightX
            y: 104
            spacing: 12
            visible: root.hosts.length > 0

            Repeater {
                model: root.hosts

                delegate: Row {
                    id: mark
                    required property string modelData
                    readonly property string host: mark.modelData
                    spacing: 4

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6
                        height: 6
                        radius: 3
                        color: root.hostColor(mark.host, Tokens.cyan)
                        opacity: root.hostOpacity(mark.host)
                    }
                    Text {
                        text: root.letter(mark.host) + " " + root.hostRunning(mark.host)
                        color: root.hostState(mark.host) === "fresh" ? Tokens.ink : Tokens.amber
                        opacity: root.hostOpacity(mark.host)
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        font.weight: Tokens.weightRegular
                    }
                }
            }

            Text {
                id: staleText
                visible: root.staleNote !== ""
                text: root.staleNote
                color: Tokens.amber
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightRegular
            }
        }
    }
}
