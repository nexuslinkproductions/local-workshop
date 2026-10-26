pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// CrewWidget.qml - v5 rest form: CREW label, big session count, one line of
// state, and a strip of thin bars, one per session, tallest for the busiest.
// Marcel's rule: dots belong to the knot only. The s10 diamond lattice (about
// 450 round dots) is gone: a rest view that is a dot matrix reads as a second
// knot, and the count plus the bars already say how busy the crew is.
//
// Input: `crew` is the raw v4 crew object (~/.local/state/nexuslink/crew.json):
//   { generated, bots: [{ name, model, provider, state, last_active,
//     sessions_24h, calls_24h, tokens_24h, current_title,
//     events: [[start, end|null, title], ...] }], totals }
// It also accepts a plain array of session rows (the Mac fleet cleaned shape,
// v5/fixtures/sessions.json) or an object with a `sessions` array (the tokens
// feed shape). Everything else (undefined, null, {}, junk entries) yields an
// honest empty state: count 0, strip dim, the word idle.
//
// Freshness: crew.json carries `generated` (tokens/crew.py writes it every 60 s).
//   fresh: age <= staleAfterS, or no timestamp in the input: count bright.
//   stale: age > staleAfterS: count dim, strip dim, age text "stale 10m".
//   error: crew.error is a non-empty value: no number, amber "error: <reason>".
//
// live is decided as: the activity string says streaming/receiving/starting a
// turn, OR the session was active within the last 60 s. Raw bot events have no
// activity string, so an open event (end === null) whose idle is <= 60 s is
// live; a closed event never is.
//
// Tokens for bot-derived rows: crew.json only carries a per-bot 24 h total, so
// that total is divided evenly across that bot's listed events (documented
// estimate; it only sets node size, never a printed number).
WidgetBase {
    id: root

    property var crew: ({})
    // click opens the crew focus view (DeckView onExpandRequested); WidgetBase
    // only forwards the click when expandable is set.
    expandable: true
    readonly property int count: sessions.length

    // ---- s10 geometry (deck px, 2560 x 1440 space) -----------------------
    // Crew box in s10-spacing.json: l 184.4, t 248, r 592, b 552. DeckView
    // places this widget at (184.2, 223.4); `stage` shifts deck px back into
    // widget px, so the drawn shape lands on its s10 box at rest. Tokens has no
    // crew or bar entries, so these s10 constants live here.
    readonly property real originX: 184.2
    readonly property real originY: 223.4
    readonly property real centreX: 440        // s10 GL, crew centre
    readonly property real centreY: 400
    readonly property real textRight: 250      // s10 TXL, text column edge
    readonly property real staleAfterS: 180    // three crew.json cycles
    readonly property real barStep: 14         // one bar pitch
    readonly property real barBase: 20         // bars sit this far below centreY

    // ---- adapter ---------------------------------------------------------
    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    function num(v, d) {
        var n = Number(v)
        return isFinite(n) ? n : d
    }
    function isStreaming(a) {
        var s = str(a).toLowerCase()
        return s.indexOf("stream") >= 0 || s.indexOf("receiv") >= 0
            || s.indexOf("starting new turn") >= 0 || s.indexOf("running") >= 0
            || s.indexOf("delegat") >= 0
    }
    function nowSec(raw) {
        var g = (raw && typeof raw === "object") ? num(raw.generated, 0) : 0
        return g > 0 ? g : Date.now() / 1000
    }
    function norm(s, i, now, fallbackModel, fallbackTokens) {
        if (!s || typeof s !== "object")
            return null
        var last = num(s.last_activity_at, 0)
        var idle = (s.idle_s !== undefined && s.idle_s !== null)
                 ? num(s.idle_s, -1)
                 : (last > 0 ? Math.max(0, now - last) : -1)
        var toks = num(s.tokens, -1)
        if (toks < 0)
            toks = num(s.in, 0) + num(s.out, 0)
        if (toks <= 0 && fallbackTokens > 0)
            toks = fallbackTokens
        var act = str(s.activity)
        var id = str(s.id) || str(s.full) || ("s" + i)
        return {
            "id": id,
            "parent": str(s.parent),
            "model": str(s.model) || fallbackModel,
            "tokens": Math.max(0, toks),
            "idle_s": idle,
            "title": str(s.title),
            "activity": act,
            "live": isStreaming(act) || (idle >= 0 && idle <= 60)
        }
    }
    function fromBots(bots, now) {
        var out = []
        for (var i = 0; i < bots.length; i++) {
            var b = bots[i]
            if (!b || typeof b !== "object")
                continue
            var ev = Array.isArray(b.events) ? b.events : []
            var share = ev.length > 0 ? num(b.tokens_24h, 0) / ev.length : 0
            var model = str(b.model)
            if (ev.length === 0) {
                var la = num(b.last_active, 0)
                out.push({
                    "id": str(b.name) || ("bot" + i),
                    "parent": "",
                    "model": model,
                    "tokens": Math.max(0, num(b.tokens_24h, 0)),
                    "idle_s": la > 0 ? Math.max(0, now - la) : -1,
                    "title": str(b.current_title),
                    "activity": str(b.state),
                    "live": b.state === "active" && la > 0 && (now - la) <= 60
                })
                continue
            }
            for (var j = 0; j < ev.length; j++) {
                var e = ev[j]
                if (!Array.isArray(e) || e.length < 1)
                    continue
                var start = num(e[0], 0)
                var end = (e[1] === null || e[1] === undefined) ? -1 : num(e[1], -1)
                var anchor = end > 0 ? end : num(b.last_active, 0)
                var idle = anchor > 0 ? Math.max(0, now - anchor) : -1
                out.push({
                    "id": (str(b.name) || "bot") + "#" + start.toFixed(0) + "-" + j,
                    "parent": "",
                    "model": model,
                    "tokens": Math.round(share),
                    "idle_s": idle,
                    "title": str(e[2]),
                    "activity": str(b.state),
                    "live": end < 0 && idle >= 0 && idle <= 60
                })
            }
        }
        return out
    }
    function adapt(raw) {
        var now = nowSec(raw)
        var list = []
        var i
        if (Array.isArray(raw)) {
            list = raw
        } else if (raw && typeof raw === "object") {
            if (Array.isArray(raw.sessions))
                list = raw.sessions
            else if (Array.isArray(raw.bots))
                return fromBots(raw.bots, now)
            else
                return []
        } else {
            return []
        }
        var out = []
        for (i = 0; i < list.length; i++) {
            var r = norm(list[i], i, now, "", 0)
            if (r !== null)
                out.push(r)
        }
        return out
    }
    readonly property var sessions: root.adapt(root.crew)

    // ---- freshness and error ---------------------------------------------
    // Age of the snapshot in seconds, -1 when the input carries no timestamp.
    // tick is passed in so the binding re-reads the wall clock every tick.
    function ageAt(t) {
        var g = (root.crew && typeof root.crew === "object" && !Array.isArray(root.crew))
              ? Number(root.crew.generated) : NaN
        if (!isFinite(g) || g <= 0)
            return -1
        return Math.max(0, Date.now() / 1000 - g)
    }
    readonly property real ageS: root.ageAt(root.tick)
    readonly property bool stale: root.ageS > root.staleAfterS
    readonly property string ageLabel: {
        var s = Math.floor(root.ageS)
        if (s < 60) return s + "s"
        if (s < 3600) return Math.floor(s / 60) + "m"
        if (s < 86400) return Math.floor(s / 3600) + "h"
        return Math.floor(s / 86400) + "d"
    }
    readonly property string errorText: {
        var e = (root.crew && typeof root.crew === "object" && !Array.isArray(root.crew))
              ? root.crew.error : undefined
        return (e === undefined || e === null) ? "" : String(e).trim()
    }
    readonly property bool errored: root.errorText !== ""

    // ---- stable hash and node cells --------------------------------------
    function hashId(s) {
        var h = 2166136261
        for (var i = 0; i < s.length; i++) {
            h ^= s.charCodeAt(i)
            h = (h * 16777619) >>> 0
        }
        return h >>> 0
    }

    // At most 10 bars: live first, then by tokens (the count stays the real
    // session count). A bar only needs its height and its colour.
    readonly property var nodes: {
        var all = root.sessions
        var mx = 0
        for (var i = 0; i < all.length; i++)
            mx = Math.max(mx, all[i].tokens)
        var src = all.slice(0)
        src.sort(function (x, y) {
            if (x.live !== y.live) return x.live ? -1 : 1
            if (x.tokens !== y.tokens) return y.tokens - x.tokens
            return x.id < y.id ? -1 : 1
        })
        var picked = src.slice(0, 10)
        picked.sort(function (x, y) {
            if (x.tokens !== y.tokens) return y.tokens - x.tokens
            return x.id < y.id ? -1 : 1
        })
        var out = []
        for (var j = 0; j < picked.length; j++) {
            var s = picked[j]
            var h = mx > 0 ? 30 + 28 * Math.sqrt(s.tokens / mx) : 30
            out.push({ "h": h, "live": s.live })
        }
        return out
    }

    // ---- bars: the whole strip in one list --------------------------------
    // One 3 px bar per session, right of the text column, on a shared baseline.
    // A live session is acid, the rest white at 0.72; the tallest bar is the
    // busiest bot. Nothing here is round.
    readonly property var bars: {
        var list = root.nodes
        var n = list.length
        var out = []
        for (var i = 0; i < n; i++) {
            var nd = list[i]
            out.push({
                "x": root.centreX + (i - (n - 1) / 2) * root.barStep - 1.5,
                "y": root.centreY + root.barBase - nd.h,
                "w": 3,
                "h": nd.h,
                "c": nd.live ? Tokens.acid : Tokens.white,
                "o": nd.live ? 1 : 0.72
            })
        }
        return out
    }
    // the baseline the strip sits on: one hairline, the width of the strip
    readonly property real stripW: Math.max(0, root.nodes.length) * root.barStep


    // ---- rest layout (deck px inside `stage`, see originX/originY) -------
    Item {
        id: stage
        x: -root.originX
        y: -root.originY
        width: 0
        height: 0

        Item {
            id: barBox
            x: 0
            y: 0
            opacity: root.errored ? 0.45 : (root.stale ? 0.5
                   : (root.count === 0 ? 0.7 : 1))

            Rectangle {
                x: root.centreX - root.stripW / 2 - 6
                y: root.centreY + root.barBase
                width: root.stripW + 12
                height: 1
                color: Tokens.white
                opacity: 0.14
            }

            Repeater {
                model: root.bars
                Rectangle {
                    required property var modelData
                    x: modelData.x
                    y: modelData.y
                    width: modelData.w
                    height: modelData.h
                    color: modelData.c
                    opacity: modelData.o
                }
            }
        }

        Text {
            id: label
            x: 0
            y: 338
            width: root.textRight
            horizontalAlignment: Text.AlignRight
            text: qsTr("CREW")
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightBold
            font.pixelSize: Tokens.sizeCaption
            font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
            renderType: Text.NativeRendering
        }

        Text {
            id: bigCount
            x: 0
            y: 363
            width: root.textRight
            height: 68
            visible: !root.errored
            horizontalAlignment: Text.AlignRight
            verticalAlignment: Text.AlignTop
            lineHeight: 68
            lineHeightMode: Text.FixedHeight
            text: String(root.count)
            color: root.stale ? Tokens.textDim : Tokens.white
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightMedium
            font.pixelSize: Tokens.sizeHero
            font.letterSpacing: -Tokens.trackClock * Tokens.sizeHero
            renderType: Text.NativeRendering
        }

        // One line under the count: error (amber, no number), stale age, or idle.
        Text {
            id: stateLine
            x: 0
            y: 440
            width: root.textRight
            visible: root.errored || root.stale || root.count === 0
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            text: root.errored ? ("error: " + root.errorText)
                : (root.stale ? ("stale " + root.ageLabel) : qsTr("idle"))
            color: root.errored ? Tokens.amber : Tokens.textDim
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightRegular
            font.pixelSize: Tokens.sizeCaption
            renderType: Text.NativeRendering
        }
    }
}
