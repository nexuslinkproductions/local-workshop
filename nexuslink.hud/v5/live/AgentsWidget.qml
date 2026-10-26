pragma ComponentBehavior: Bound
import QtQuick
import "../kit"

// AgentsWidget.qml - v5 rest form for the board's running work (s10 LOCAL box).
//
// Left column: the word AGENTS, the running count (host sum). The word
// "running" under the numeral is a named cut (card AGENTS-BRIEF): the three
// lines with their state bars and the popup's tab row carry it.
//
// Right column: up to three job lines from the SAME jobs feed object the
// popup draws (DeckView wires jobs: root.jobs), running rows first, then
// blocked. One line is a thin 2 x 16 state bar (acid running, amber blocked),
// the title cut at a word boundary to at most two words, the host word and
// the age. A fourth line carries "+N more" when the pool is longer, or
// "nothing running" on a live feed with no running and no blocked rows.
//
// Freshness is per host (agents.byHost.<host>.state): the whole box takes the
// error face ("--", "source error", 45 percent, no job lines) only when no host
// is live at all. One dead board never greys out the live one: the rows come
// from the boards that answered. The host split and its stale token live in the
// popup now (card AGENTS-BRIEF item 2).
WidgetBase {
    id: root

    // Object from AgentsFeed.agents, or the fixture in fixtures/agents.json.
    property var agents: ({ "status": "error", "running": 0, "blocked": 0, "waiting": 0, "ageS": -1 })
    // The jobs feed object (feeds/jobs.sh), the same one the popup draws.
    property var jobs: ({})

    expandable: false

    // Layout guides inside the 346 x 129 box (s10 agents box).
    readonly property real leftX: 19
    readonly property real countRightX: 95
    readonly property real rightX: 173
    readonly property real rightGutter: 342
    readonly property int maxLines: 3
    readonly property int lineTop: 20
    readonly property int linePitch: 26

    readonly property string freshness: root.agents && root.agents.status ? String(root.agents.status) : "error"

    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    function count(v) {
        var n = Number(v)
        return (isFinite(n) && n >= 0) ? Math.floor(n) : 0
    }
    readonly property int running: root.count(root.agents ? root.agents.running : 0)
    readonly property int blocked: root.count(root.agents ? root.agents.blocked : 0)
    readonly property int waiting: root.count(root.agents ? root.agents.waiting : 0)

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

    function hostState(h) {
        var o = root.host(h)
        return (o && o.state) ? String(o.state) : "error"
    }
    function hostLive(h) {
        var s = root.hostState(h)
        return s === "fresh" || s === "stale"
    }
    // One host down: the rows of the live board still draw and the sums stay.
    // Both down: the box steps back and the numeral becomes "--". A feed with no
    // host at all (the old single board shape, or a broken read) keeps the plain
    // error face.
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

    // ---- the job lines -----------------------------------------------------
    // Running rows first, then blocked rows, feed order kept inside each
    // state. Waiting rows are never listed: the popup owns the full board.
    function rowState(o) {
        var s = root.str(o && o.state).toLowerCase()
        if (s === "running" || s === "active" || s === "streaming")
            return "running"
        if (s === "blocked" || s === "error" || s === "failed")
            return "blocked"
        return "waiting"
    }
    function jobRows() {
        var j = root.jobs
        var list = Array.isArray(j) ? j
                 : (j && typeof j === "object" && Array.isArray(j.jobs) ? j.jobs : [])
        var run = []
        var blk = []
        for (var i = 0; i < list.length; i++) {
            var o = list[i]
            if (!o || typeof o !== "object")
                continue
            if (root.str(o.title) === "")
                continue
            var s = root.rowState(o)
            if (s === "running")
                run.push(o)
            else if (s === "blocked")
                blk.push(o)
        }
        return run.concat(blk)
    }
    readonly property var boardRows: root.jobRows()
    readonly property int extraRows: Math.max(0, root.boardRows.length - root.maxLines)

    // The drawn rows: title clipped to two words at a word boundary inside the
    // pixels left once the "host age" tail is paid for. Never an ellipsis.
    readonly property var briefRows: {
        var out = []
        var all = root.boardRows
        var lineW = root.rightGutter - root.rightX
        for (var i = 0; i < Math.min(all.length, root.maxLines); i++) {
            var o = all[i]
            var host = root.str(o.host)
            var a = (o.age_s !== undefined) ? Number(o.age_s) : -1
            var age = (isFinite(a) && a >= 0) ? root.agoText(a) : ""
            var meta = host + (age !== "" ? (host !== "" ? " " : "") + age : "")
            var titleW = lineW - 8 - (meta !== "" ? fm16.advanceWidth(meta) + 8 : 0)
            out.push({
                "title": root.clipWords(root.str(o.title), 2, fm16, Math.max(0, titleW)),
                "titleFull": root.str(o.title),
                "meta": meta,
                "state": root.rowState(o)
            })
        }
        return out
    }
    readonly property string numeralText: root.isError ? "--" : String(root.running)
    // "nothing running" is a claim about the board, so it is only made once the
    // jobs feed has answered (fetchedAt > 0). Before the first read, or after a
    // failed one, the box says nothing rather than a line it cannot back up.
    readonly property bool jobsRead: !!(root.jobs && Number(root.jobs.fetchedAt) > 0)
    readonly property string footerText: root.isError ? ""
        : (root.boardRows.length === 0
           ? (root.jobsRead ? "nothing running" : "")
           : (root.extraRows > 0 ? "+" + root.extraRows + " more" : ""))

    // Words of the strings this face actually draws, like QuestsWidget's:
    // label + numeral + per line (title + meta) + the footer line.
    readonly property int wordCount: {
        if (root.isError)
            return root.wordCountOf("AGENTS") + root.wordCountOf(root.numeralText)
                   + root.wordCountOf("source error")
        var n = root.wordCountOf("AGENTS") + root.wordCountOf(root.numeralText)
        for (var i = 0; i < root.briefRows.length; i++)
            n += root.wordCountOf(root.briefRows[i].title)
               + root.wordCountOf(root.briefRows[i].meta)
        return n + root.wordCountOf(root.footerText)
    }
    function wordCountOf(text) {
        var t = root.str(text).replace(/^\s+|\s+$/g, "")
        return t === "" ? 0 : t.split(/\s+/).length
    }
    // Longest prefix of `text` inside `cap` words that fits `maxWidth` in the
    // metrics it is given. Empty when not even the first word fits.
    function clipWords(text, cap, fm, maxWidth) {
        if (cap <= 0)
            return ""
        var words = root.str(text).replace(/^\s+|\s+$/g, "").split(/\s+/)
        var cur = ""
        for (var i = 0; i < words.length && i < cap; i++) {
            if (words[i] === "")
                continue
            var cand = cur === "" ? words[i] : cur + " " + words[i]
            if (fm.advanceWidth(cand) > maxWidth)
                break
            cur = cand
        }
        return cur
    }

    FontMetrics {
        id: fm16
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightRegular
    }

    // ---- left column ------------------------------------------------------
    // The s10 LOCAL slot this widget now sits in (470.2 x 222.2) is larger than
    // the 346 x 129 box the composition was measured in. The block keeps its own
    // geometry and scales to fit instead of stretching its columns.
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
            text: root.numeralText
            color: root.isError ? Tokens.amber : Tokens.ink
            opacity: root.dimmed
            font.family: Tokens.fontFamily
            font.pixelSize: 60
            font.weight: Tokens.weightRegular
        }

        // ---- right column: one line per job, running then blocked ------------
        Repeater {
            model: root.briefRows

            delegate: Item {
                id: line
                objectName: "briefLine"
                required property var modelData
                required property int index
                x: root.rightX
                y: root.lineTop + line.index * root.linePitch
                width: root.rightGutter - root.rightX
                height: 22
                visible: !root.isError

                Rectangle {
                    x: 0
                    y: 2
                    width: 2
                    height: 16
                    radius: 0
                    color: line.modelData.state === "blocked" ? Tokens.amber : Tokens.acid
                    opacity: root.dimmed
                }
                Text {
                    objectName: "briefTitle"
                    x: 8
                    y: 0
                    width: Math.max(0, meta.x - 8 - 8)
                    clip: true
                    text: line.modelData.title
                    color: Tokens.ink
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightRegular
                    opacity: root.dimmed
                }
                Text {
                    id: meta
                    objectName: "briefMeta"
                    anchors.right: parent.right
                    y: 0
                    text: line.modelData.meta
                    color: Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightRegular
                    opacity: root.dimmed
                }
            }
        }

        // "+N more" or "nothing running", under the lines; hidden on error.
        Text {
            id: footLine
            objectName: "briefFooter"
            x: root.rightX + 8
            y: root.lineTop + root.briefRows.length * root.linePitch + 2
            visible: root.footerText !== ""
            text: root.footerText
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
            opacity: root.dimmed
        }

        // ---- error face ------------------------------------------------------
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
    }
}
