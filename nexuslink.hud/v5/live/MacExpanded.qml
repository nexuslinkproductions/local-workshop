pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// MacExpanded.qml - v5 MAC focus view, opened by a click on the MAC widget.
// Rebuilt for MACLINK-STORAGE (card t_9a46cf68): the dot plot is gone, the
// numbers carry the panel.
//
// Content, top to bottom:
//   link: one big RTT numeral in ms over a thin continuous line of the last 60
//         samples, with the 100 ms limit band shaded. No dots anywhere.
//   meters: three thin bars with numbers - RAM used/total (live), Mac root disk
//         used/total, one minute load.
//   battery and thermal: one readable line each.
//   queue: running / ready / blocked from the Mac Kanban board, three numerals.
//   footer: how RAM used is computed. This popup is read only: it frees nothing.
//
// Live memory: maclink.sh mem runs the SAME single ssh as the widget (vm_stat,
// hw.memsize, df -k /) and prints {ts, mem, disk}. The popup asks for it every
// pollMs (2000) and only while it is on screen: with no runner or no command
// property the timer never runs, so a closed popup polls nothing.
// used = total - (free + inactive + speculative) pages, computed once in
// maclink.sh; this file only prints it.
//
// Freshness (link, same contract as MacWidget): fresh bright; stale dim with the
// age in seconds or minutes; error amber with no number (line drawn as an amber
// baseline, hero empty). Battery, thermal, queue and load say NO READ in amber
// when the collector could not read that value. Memory and disk come from their
// own poll, so they keep working while the link read is stale.
Item {
    id: root

    property var link: null
    // {totalB, usedB, freeB, pageBytes} from maclink.sh mem. Fixture in tests.
    property var mem: null
    // {mount, totalB, usedB, freeB} from the same call.
    property var disk: null
    // function(argv, cb): the deck owns the Process (JobPackShell). Null in tests.
    property var runner: null
    // Path to maclink.sh. Empty = no polling at all.
    property string memCommand: ""
    property int pollMs: 2000
    // Seconds, from the deck's single tick. Keeps the stale age text moving.
    property real tick: 0
    signal closeRequested()

    width: 1100
    height: 760
    focus: true
    Keys.onEscapePressed: root.closeRequested()

    // ---- link freshness --------------------------------------------------
    readonly property real staleAfterS: 24
    readonly property real nowS: { root.tick; return Date.now() / 1000 }
    readonly property var rtt: (root.link && root.link.rtt_ms) ? root.link.rtt_ms : null
    readonly property var mac: (root.link && root.link.mac) ? root.link.mac : null
    readonly property bool tunnelUp: root.link !== null && root.link !== undefined
        && root.link.tunnel === "active"
    readonly property bool hasRtt: root.rtt !== null && typeof root.rtt.last === "number"
    readonly property real ageS: (root.link && typeof root.link.ts === "number")
        ? root.nowS - root.link.ts : -1
    readonly property string linkState: (!root.tunnelUp || !root.hasRtt) ? "error"
        : (root.ageS > root.staleAfterS ? "stale" : "fresh")
    readonly property string ageText: {
        var s = Math.round(root.ageS)
        return s < 120 ? "STALE " + s + " S" : "STALE " + Math.round(s / 60) + " MIN"
    }
    readonly property real linkAlpha: root.linkState === "stale" ? 0.45 : 1.0

    // ---- live memory and disk: one ssh per poll, only while on screen ----
    property int polls: 0
    readonly property bool polling: root.visible && root.runner !== null
        && root.memCommand.length > 0
    readonly property alias pollRunning: pollTimer.running

    function poll() {
        if (!root.polling)
            return
        root.polls++
        root.runner([root.memCommand, "mem"], function (code, text) {
            if (code !== 0 || !text)
                return
            var o = null
            try {
                o = JSON.parse(String(text).trim())
            } catch (e) {
                return          // keep the last good sample
            }
            if (o && o.mem && o.mem.totalB > 0)
                root.mem = o.mem
            if (o && o.disk && o.disk.totalB > 0)
                root.disk = o.disk
        })
    }

    Timer {
        id: pollTimer
        interval: root.pollMs
        repeat: true
        running: root.polling
        triggeredOnStart: true
        onTriggered: root.poll()
    }

    // First paint: the widget's own mac sample already carries mem and disk from
    // the same ssh, so seed from it instead of showing NO READ for one poll.
    function seedFromLink() {
        if (root.mem === null && root.mac && root.mac.mem && root.mac.mem.totalB > 0)
            root.mem = root.mac.mem
        if (root.disk === null && root.mac && root.mac.disk && root.mac.disk.totalB > 0)
            root.disk = root.mac.disk
    }
    Component.onCompleted: root.seedFromLink()
    onMacChanged: root.seedFromLink()

    // ---- latency line ------------------------------------------------------
    readonly property int slotCount: 60
    readonly property var samples: (root.rtt && root.rtt.samples) ? root.rtt.samples : []
    readonly property int shownSamples: Math.min(root.slotCount, root.samples.length)
    readonly property real chartW: 928
    readonly property real chartH: 148
    readonly property real chartX: 112
    readonly property real chartY: 282
    // 120 ms fills the plot; anything slower pins to the top edge.
    readonly property real chartCeilMs: 120
    readonly property real chartLimitMs: 100
    readonly property color lineColor: root.linkState === "error" ? Tokens.amber : Tokens.ice

    // Slot i of 0 to 59, newest at the right. Null when there is no sample.
    function sampleAt(i) {
        var k = root.samples.length - root.slotCount + i
        if (k < 0)
            return null
        var v = Number(root.samples[k])
        return isFinite(v) ? v : null
    }

    // Canvas coordinates for the line, one entry per slot; null breaks the line.
    function points() {
        var out = []
        var n = root.slotCount
        for (var i = 0; i < n; i++) {
            var v = root.sampleAt(i)
            if (v === null) {
                out.push(null)
                continue
            }
            out.push({
                "x": i * root.chartW / (n - 1),
                "y": root.chartH - Math.min(1, Math.max(0, v / root.chartCeilMs)) * root.chartH
            })
        }
        return out
    }

    function pointCount() {
        var p = root.points()
        var n = 0
        for (var i = 0; i < p.length; i++)
            if (p[i] !== null)
                n++
        return n
    }

    Canvas {
        id: chart
        objectName: "rttLine"
        x: root.chartX
        y: root.chartY
        width: root.chartW
        height: root.chartH
        renderStrategy: Canvas.Immediate
        onPaint: root.paintChart()

        Connections {
            target: root
            function onSamplesChanged() { chart.requestPaint() }
            function onLinkStateChanged() { chart.requestPaint() }
        }
    }

    function paintChart() {
        var ctx = chart.getContext("2d")
        if (!ctx)
            return
        var w = chart.width
        var h = chart.height
        ctx.reset()
        ctx.clearRect(0, 0, w, h)

        // limit band: everything slower than 100 ms, shaded, not decorated
        var yLimit = h - Math.min(1, root.chartLimitMs / root.chartCeilMs) * h
        ctx.fillStyle = "rgba(255, 180, 84, 0.10)"
        ctx.fillRect(0, 0, w, yLimit)

        ctx.strokeStyle = "rgba(255, 180, 84, 0.40)"
        ctx.lineWidth = 1
        ctx.beginPath()
        ctx.moveTo(0, yLimit + 0.5)
        ctx.lineTo(w, yLimit + 0.5)
        ctx.stroke()
        ctx.strokeStyle = "rgba(143, 216, 232, 0.20)"
        ctx.beginPath()
        ctx.moveTo(0, h - 0.5)
        ctx.lineTo(w, h - 0.5)
        ctx.stroke()

        // the line: one stroke, gaps where samples are missing
        var pts = root.points()
        ctx.strokeStyle = String(root.lineColor)
        ctx.lineWidth = 2
        ctx.beginPath()
        var drawing = false
        for (var i = 0; i < pts.length; i++) {
            if (pts[i] === null) {
                drawing = false
                continue
            }
            if (!drawing) {
                ctx.moveTo(pts[i].x, pts[i].y)
                drawing = true
            } else {
                ctx.lineTo(pts[i].x, pts[i].y)
            }
        }
        ctx.stroke()
    }

    // ---- memory and disk numbers -------------------------------------------
    readonly property real memTotalB: (root.mem && Number(root.mem.totalB) > 0)
        ? Number(root.mem.totalB) : 0
    readonly property real memUsedB: (root.mem && Number(root.mem.usedB) >= 0)
        ? Number(root.mem.usedB) : 0
    readonly property real memFrac: root.memTotalB > 0
        ? Math.min(1, Math.max(0, root.memUsedB / root.memTotalB)) : 0
    // RAM in GiB (what the machine is sold as, 16 not 17.2), disk in decimal GB
    // (what df and every disk vendor means). Two units, two functions.
    function gib(b) { return (b / 1073741824).toFixed(1) }
    function gb(b) {
        var n = b / 1e9
        return n >= 100 ? String(Math.round(n)) : n.toFixed(1)
    }
    readonly property string memText: root.memTotalB > 0
        ? root.gib(root.memUsedB) + " / " + root.gib(root.memTotalB) + " GB" : "NO READ"
    readonly property string memPctText: root.memTotalB > 0
        ? Math.round(100 * root.memFrac) + "%" : ""
    readonly property real diskUsedB: (root.disk && Number(root.disk.usedB) >= 0)
        ? Number(root.disk.usedB) : 0
    readonly property real diskFreeB: (root.disk && Number(root.disk.freeB) >= 0)
        ? Number(root.disk.freeB) : 0
    // APFS reports the container's capacity in df's total column, so a 12 GB
    // system volume next to 400 GB free would read as "1 percent used" and mean
    // nothing. Total is what the volume can actually reach: used + available.
    readonly property real diskTotalB: root.diskUsedB + root.diskFreeB
    readonly property real diskFrac: root.diskTotalB > 0
        ? Math.min(1, Math.max(0, root.diskUsedB / root.diskTotalB)) : 0
    readonly property string diskText: root.diskTotalB > 0
        ? root.gb(root.diskUsedB) + " / " + root.gb(root.diskTotalB) + " GB" : "NO READ"
    readonly property string diskPctText: root.diskTotalB > 0
        ? Math.round(100 * root.diskFrac) + "%" : ""

    // ---- battery ------------------------------------------------------------
    readonly property var batt: (root.mac && typeof root.mac.batt === "number") ? root.mac.batt : null
    readonly property string battState: (root.mac && root.mac.state)
        ? String(root.mac.state).toLowerCase() : ""
    readonly property string battText: root.batt === null ? "NO READ"
        : Math.round(root.batt) + " %" + (root.battState !== "" ? " " + root.battState : "")

    // ---- thermal ------------------------------------------------------------
    readonly property string thermal: (root.mac && root.mac.thermal) ? String(root.mac.thermal) : ""
    readonly property string thermalText: root.thermal === "" ? "NO READ" : root.thermal
    readonly property bool thermalWarn: root.thermal === "throttled"

    // ---- queue (Mac Kanban) -------------------------------------------------
    readonly property var kan: (root.mac && root.mac.kanban) ? root.mac.kanban : null
    readonly property string kanbanState: root.kan === null ? "error" : "ok"
    readonly property var queueRows: [
        { key: "running", label: "RUNNING", color: Tokens.cyan },
        { key: "ready", label: "READY", color: Tokens.ice },
        { key: "blocked", label: "BLOCKED", color: Tokens.amber }
    ]
    function queueN(key) {
        return (root.kan && typeof root.kan[key] === "number") ? root.kan[key] : null
    }
    function queueText(row) {
        var n = root.queueN(row.key)
        return n === null ? row.label + " NO READ" : row.label + " " + n
    }

    // ---- load ---------------------------------------------------------------
    readonly property var load1: (root.mac && root.mac.load && root.mac.load.length > 0
        && typeof root.mac.load[0] === "number") ? root.mac.load[0] : null
    readonly property real loadFrac: root.load1 === null ? 0
        : Math.min(1, Math.max(0, root.load1 / 12))
    readonly property string loadText: root.load1 === null ? "NO READ" : root.load1.toFixed(1)

    // ---- labels (also the word budget) ---------------------------------------
    readonly property string routeText: (root.link && root.link.route)
        ? String(root.link.route).toUpperCase() : ""
    readonly property string subText: root.linkState === "fresh" ? "LINK UP " + root.routeText
        : (root.linkState === "stale" ? root.ageText : "NO LINK")
    readonly property string heroText: root.linkState === "error" ? ""
        : String(Math.round(root.rtt.last))
    readonly property string captionText: "RTT, " + root.shownSamples + " SAMPLES, LIMIT "
        + root.chartLimitMs + " MS"
    readonly property var labelList: [
        "MAC", root.subText, root.heroText, root.heroText === "" ? "" : "ms",
        root.captionText, "RAM", root.memText, root.memPctText,
        "DISK", root.diskText, root.diskPctText, "LOAD", root.loadText,
        "BATTERY", root.battText, "THERMAL", root.thermalText,
        root.queueText(root.queueRows[0]), root.queueText(root.queueRows[1]),
        root.queueText(root.queueRows[2]),
        "RAM USED = TOTAL - (FREE + INACTIVE + SPECULATIVE) PAGES, "
            + (root.pollMs / 1000) + " S TICK"
    ]
    readonly property int wordCount: root.labelList.join(" ").split(/\s+/)
        .filter(function (w) { return w.length > 0 }).length

    // ---- header -------------------------------------------------------------
    // Five squared dots, same back affordance as StorageExpanded. No circles
    // anywhere in this popup: dots belong to the knot only.
    Item {
        id: back
        x: 44
        y: 40
        width: 44
        height: 44
        Repeater {
            model: [
                { "x": 12, "y": 0 }, { "x": 6, "y": 8 },
                { "x": 0, "y": 16 }, { "x": 6, "y": 24 },
                { "x": 12, "y": 32 }
            ]
            Rectangle {
                required property var modelData
                x: modelData.x
                y: modelData.y
                width: 5
                height: 5
                radius: 1
                color: Tokens.ice
                opacity: 0.85
            }
        }
        MouseArea {
            anchors.fill: parent
            anchors.margins: -8
            cursorShape: Qt.PointingHandCursor
            onClicked: root.closeRequested()
        }
    }

    Text {
        x: 112
        y: 30
        text: "MAC"
        color: Tokens.ink
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: 44
        font.letterSpacing: Tokens.trackLabel * 44 * 0.4
        renderType: Text.NativeRendering
    }

    Text {
        x: 114
        y: 84
        text: root.subText
        color: root.linkState === "error" ? Tokens.amber : Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    // ---- hero: newest RTT ----------------------------------------------------
    Text {
        id: heroT
        x: 112
        y: 116
        visible: root.heroText !== ""
        text: root.heroText
        color: root.linkState === "stale" ? Tokens.textDim : Tokens.white
        opacity: root.linkAlpha
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeReadout
        renderType: Text.NativeRendering
    }
    Text {
        x: heroT.x + heroT.implicitWidth + 10
        y: heroT.y + 58
        visible: root.heroText !== ""
        text: "ms"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeBody
        renderType: Text.NativeRendering
    }

    Text {
        x: root.chartX
        y: root.chartY - 26
        text: root.captionText
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }

    Text {
        x: root.chartX + root.chartW - implicitWidth
        y: root.chartY - 26
        text: String(root.chartLimitMs)
        color: Tokens.amber
        opacity: 0.8
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: Tokens.sizeCaption
        renderType: Text.NativeRendering
    }

    // ---- meter: label, value, thin bar ---------------------------------------
    component Meter: Item {
        id: meter
        property string label: ""
        property string value: ""
        property string sub: ""
        property real frac: 0
        property color tone: Tokens.ice
        property bool noRead: false
        width: 470
        height: 62

        Text {
            x: 0
            y: 0
            text: meter.label
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightMedium
            font.pixelSize: Tokens.sizeCaption
            font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
            renderType: Text.NativeRendering
        }
        Text {
            x: meter.width - implicitWidth
            y: -2
            text: meter.value
            color: meter.noRead ? Tokens.amber : Tokens.white
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightMedium
            font.pixelSize: Tokens.sizeLabel
            renderType: Text.NativeRendering
        }
        Rectangle {
            x: 0
            y: 30
            width: meter.width
            height: 8
            radius: 1
            color: Tokens.ice
            opacity: 0.14
        }
        Rectangle {
            objectName: "meterFill"
            x: 0
            y: 30
            width: meter.width * Math.min(1, Math.max(0, meter.frac))
            height: 8
            radius: 1
            color: meter.tone
            opacity: meter.noRead ? 0.25 : 1.0
            Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
        }
        Text {
            x: 0
            y: 44
            visible: meter.sub !== ""
            text: meter.sub
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightRegular
            font.pixelSize: Tokens.sizeCaption
            renderType: Text.NativeRendering
        }
    }

    Meter {
        x: 112
        y: 466
        label: "RAM"
        value: root.memText
        sub: root.memPctText !== "" ? root.memPctText + " USED" : ""
        frac: root.memFrac
        tone: root.memFrac >= 0.9 ? Tokens.amber : Tokens.cyan
        noRead: root.memTotalB === 0
    }

    Meter {
        x: 112
        y: 548
        label: "DISK"
        value: root.diskText
        sub: root.diskPctText !== "" ? root.diskPctText + " USED ON /" : ""
        frac: root.diskFrac
        tone: root.diskFrac >= 0.8 ? Tokens.amber : Tokens.ice
        noRead: root.diskTotalB === 0
    }

    Meter {
        x: 112
        y: 630
        label: "LOAD"
        value: root.loadText
        sub: "1 MIN"
        frac: root.loadFrac
        tone: Tokens.acid
        noRead: root.load1 === null
    }

    // ---- battery and thermal: one line each ----------------------------------
    Text {
        x: 620
        y: 466
        text: "BATTERY"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Text {
        x: 620
        y: 492
        text: root.battText
        color: root.batt === null ? Tokens.amber : Tokens.white
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeBody
        renderType: Text.NativeRendering
    }

    Text {
        x: 620
        y: 538
        text: "THERMAL"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Text {
        x: 620
        y: 564
        text: root.thermalText
        color: (root.thermal === "" || root.thermalWarn) ? Tokens.amber : Tokens.white
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeBody
        renderType: Text.NativeRendering
    }

    // ---- queue: three numerals -----------------------------------------------
    Repeater {
        model: root.queueRows
        delegate: Item {
            id: qcol
            required property var modelData
            required property int index
            x: 620 + qcol.index * 142
            y: 616
            width: 132
            height: 76

            Text {
                x: 0
                y: 0
                text: qcol.modelData.label
                color: Tokens.textLabel
                font.family: Tokens.fontFamily
                font.weight: Tokens.weightMedium
                font.pixelSize: Tokens.sizeCaption
                font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
                renderType: Text.NativeRendering
            }
            Text {
                x: 0
                y: 22
                text: root.queueN(qcol.modelData.key) === null ? "--"
                    : String(root.queueN(qcol.modelData.key))
                color: root.queueN(qcol.modelData.key) === null ? Tokens.amber
                    : qcol.modelData.color
                font.family: Tokens.fontFamily
                font.weight: Tokens.weightMedium
                font.pixelSize: Tokens.sizeTitle
                renderType: Text.NativeRendering
            }
        }
    }

    // ---- footer: how the RAM number is produced ------------------------------
    Text {
        x: 112
        y: 714
        width: 928
        elide: Text.ElideRight
        text: "RAM USED = TOTAL - (FREE + INACTIVE + SPECULATIVE) PAGES, READ OVER THE LINK EVERY "
            + (root.pollMs / 1000) + " S"
        color: Tokens.textDim
        opacity: 0.75
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
}
