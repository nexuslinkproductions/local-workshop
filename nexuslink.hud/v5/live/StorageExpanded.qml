pragma ComponentBehavior: Bound
import QtQuick
import "../kit"

// StorageExpanded.qml - v5 expanded storage panel (card t_9a46cf68).
//
// 1100 x 760: back chevron (5 squared dots), breadcrumb (HOME, LOCAL, STORAGE),
// then two columns:
//   left   disks as thin bars with numbers: label, used/total, percent used.
//   right  RAM: available is the big number, used/total under it, zram beside
//          it; then the top 5 memory processes (name + MB). ANALYZE flips that
//          block to the 8 biggest directories under ~.
// Bottom: six text buttons. Five of them change files, so each needs a 600 ms
// hold: a short press does nothing, a held press fills the rule and fires on the
// tick. Each one shows what it would free before it runs (plan) and what it freed
// after (run). ANALYZE is read only and fires on a click.
//
// Honesty: Linux page cache is reclaimable, so there is no "clear RAM" button.
// Available is shown instead, and the footer says so in one line.
//
// Commands (the deck owns the Processes; tests substitute a fake script): one
// command property per action, every argv is exactly [script, verb, action].
//   status -> {disks:[{mount,usedB,totalB}], mem:{totalB,usedB,availB,zramB},
//              top:[{name,rssB}]}
//   plan <action> -> {action,freeB,paths[]}
//   run <action>  -> {action,freedB,ok,error}
//   big           -> {dirs:[{path,sizeB}]}
// Disks on screen come from the deck's StorageFeed (df, has fs and percent); the
// status call carries them too but that copy has no free bytes, so it is not used.
Item {
    id: root

    // Array of { label, fs, mount, usedPct, sizeBytes, usedBytes, freeBytes }.
    property var disks: []
    // {totalB, usedB, availB, zramB} from storage-utils status.
    property var mem: null
    // [{name, rssB}] from the same call, top 5 by RSS. Not named `top`: Item
    // already declares that name as FINAL and QML refuses the override.
    property var procs: []
    // [{path, sizeB}] from storage-utils big, 8 entries.
    property var bigDirs: []
    // function(argv, cb): the deck owns the Process. Null in tests.
    property var runner: null
    property string util: "storage-utils"
    property int pollMs: 2000
    property int holdMs: 600
    signal closeRequested()

    width: 1100
    height: 760
    focus: true

    Keys.onEscapePressed: root.closeRequested()

    // ---- commands: one property per action ---------------------------------
    property var statusCommand: [root.util, "status"]
    property var planCommand: [root.util, "plan"]
    property var bigCommand: [root.util, "big"]
    property var cachesCommand: [root.util, "run", "caches"]
    property var trashCommand: [root.util, "run", "trash"]
    property var journalCommand: [root.util, "run", "journal"]
    property var uvCommand: [root.util, "run", "uv"]
    property var scratchCommand: [root.util, "run", "scratch24h"]

    readonly property var actions: [
        { "id": "caches", "label": "CLEAN CACHES", "cmd": root.cachesCommand },
        { "id": "trash", "label": "EMPTY TRASH", "cmd": root.trashCommand },
        { "id": "journal", "label": "TRIM JOURNAL", "cmd": root.journalCommand },
        { "id": "uv", "label": "PRUNE UV", "cmd": root.uvCommand },
        { "id": "scratch24h", "label": "SCRATCH 24H", "cmd": root.scratchCommand }
    ]

    function commandFor(action) {
        for (var i = 0; i < root.actions.length; i++)
            if (root.actions[i].id === action)
                return root.actions[i].cmd
        return []
    }

    // ---- live poll: one Process per tick, only while on screen -------------
    property int polls: 0
    readonly property bool polling: root.visible && root.runner !== null
    readonly property alias pollRunning: pollTimer.running
    // action -> {action, freeB, paths}
    property var plans: ({})
    // last run result: {action, freedB, ok, error}
    property var lastRun: null
    // one line of feedback under the buttons, amber when it is a refusal
    property string notice: ""
    property bool noticeBad: false
    property bool showBig: false

    function parseJson(text) {
        if (!text)
            return null
        try {
            return JSON.parse(String(text).trim())
        } catch (e) {
            return null
        }
    }

    function poll() {
        if (!root.polling)
            return
        root.polls++
        root.runner(root.statusCommand, function (code, text) {
            var o = root.parseJson(text)
            if (code !== 0 || !o)
                return
            if (o.mem && o.mem.totalB > 0)
                root.mem = o.mem
            // the script's key is `top` (card interface); the property is procs
            if (o.top && o.top.length !== undefined)
                root.procs = o.top
        })
    }

    // plans arrive one at a time: plan is a filesystem walk, five at once is a
    // stampede on the same disks the panel is reporting.
    property var planQueue: []
    function requestPlans() {
        if (root.runner === null)
            return
        var q = []
        for (var i = 0; i < root.actions.length; i++)
            q.push(root.actions[i].id)
        root.planQueue = q
        root.nextPlan()
    }

    function nextPlan() {
        if (root.planQueue.length === 0)
            return
        var action = root.planQueue.shift()
        root.runner(root.planCommand.concat([action]), function (code, text) {
            var o = root.parseJson(text)
            if (code === 0 && o && o.action) {
                var p = ({})
                for (var k in root.plans)
                    p[k] = root.plans[k]
                p[o.action] = o
                root.plans = p
            }
            root.nextPlan()
        })
    }

    function figureFor(action) {
        var p = root.plans[action]
        if (!p || !(Number(p.freeB) > 0))
            return ""
        return "FREE " + root.human(Number(p.freeB))
    }

    function resultFor(action) {
        if (!root.lastRun || root.lastRun.action !== action)
            return ""
        if (root.lastRun.ok === false)
            return "FAILED"
        return "FREED " + root.human(Number(root.lastRun.freedB))
    }

    function fire(action) {
        if (root.runner === null) {
            root.notice = "no command runner wired in this build"
            root.noticeBad = true
            return
        }
        var argv = root.commandFor(action)
        if (argv.length === 0) {
            root.notice = "no command for " + action
            root.noticeBad = true
            return
        }
        root.notice = ""
        root.noticeBad = false
        root.runner(argv, function (code, text) {
            var o = root.parseJson(text)
            if (code !== 0 || !o) {
                root.notice = action + ": no answer from " + root.util
                root.noticeBad = true
                return
            }
            root.lastRun = o
            root.notice = o.ok === false
                ? String(o.error || action + " failed") : o.action + " done"
            root.noticeBad = o.ok === false
            root.poll()             // the disks and RAM just changed
        })
    }

    function analyze() {
        if (root.runner === null) {
            root.notice = "no command runner wired in this build"
            root.noticeBad = true
            return
        }
        root.runner(root.bigCommand, function (code, text) {
            var o = root.parseJson(text)
            if (code !== 0 || !o || !o.dirs) {
                root.notice = "big: no answer from " + root.util
                root.noticeBad = true
                return
            }
            root.bigDirs = o.dirs.slice(0, 8)
            root.showBig = true
        })
    }

    onVisibleChanged: if (root.visible && root.runner !== null) root.requestPlans()
    Component.onCompleted: if (root.visible && root.runner !== null) root.requestPlans()

    Timer {
        id: pollTimer
        interval: root.pollMs
        repeat: true
        running: root.polling
        triggeredOnStart: true
        onTriggered: root.poll()
    }

    // ---- rows and units ----------------------------------------------------
    readonly property var rows: root.rowsFrom(root.disks)

    function rowsFrom(d) {
        var out = []
        if (!d || typeof d.length !== "number")
            return out
        for (var i = 0; i < d.length && out.length < 4; i++) {
            var x = d[i]
            if (!x || typeof x !== "object")
                continue
            var p = Number(x.usedPct)
            if (!isFinite(p))
                p = 0
            p = Math.max(0, Math.min(100, p))
            out.push({
                "label": x.label ? String(x.label) : (x.mount ? String(x.mount) : "DISK"),
                "fs": x.fs ? String(x.fs) : "",
                "mount": x.mount ? String(x.mount) : "",
                "pct": p,
                "sizeBytes": Number(x.sizeBytes) || 0,
                "usedBytes": Number(x.usedBytes) || 0,
                "freeBytes": Number(x.freeBytes) || 0
            })
        }
        return out
    }

    // Load average style compact sizes, decimal (base 1000). One decimal under
    // 100, whole numbers above it, so a bar label never jumps in width.
    function human(n) {
        if (!(n > 0))
            return "--"
        if (n >= 1e12)
            return (n / 1e12).toFixed(1) + " TB"
        if (n >= 1e11)
            return Math.round(n / 1e9) + " GB"
        if (n >= 1e9)
            return (n / 1e9).toFixed(1) + " GB"
        if (n >= 1e6)
            return Math.round(n / 1e6) + " MB"
        return Math.round(n / 1e3) + " KB"
    }

    function mountBase(m) {
        if (!m)
            return ""
        var s = String(m)
        if (s === "/")
            return "/"
        var parts = s.split("/")
        var last = parts[parts.length - 1]
        return last.length > 0 ? last : s
    }

    function pctText(p) {
        if (p >= 1)
            return Math.round(p) + "%"
        if (p > 0)
            return p.toFixed(1) + "%"
        return "0%"
    }

    // ---- back chevron: five squared dots, click closes -------------------
    Item {
        id: chevron
        x: 26
        y: 28
        width: 34
        height: 40

        readonly property var pts: [[22, 2], [14, 11], [6, 20], [14, 29], [22, 38]]

        Repeater {
            model: 5

            delegate: Rectangle {
                required property int index

                x: chevron.pts[index][0]
                y: chevron.pts[index][1]
                width: 7
                height: 7
                radius: 1
                color: hot.containsMouse ? Tokens.white : Tokens.textCaption
            }
        }

        MouseArea {
            id: hot
            anchors.fill: parent
            anchors.margins: -12
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.closeRequested()
        }
    }

    // ---- breadcrumb ------------------------------------------------------
    Row {
        id: crumbs
        x: 96
        y: 34
        spacing: 34

        Repeater {
            model: ["HOME", "LOCAL", "STORAGE"]

            delegate: Item {
                id: crumb

                required property int index
                required property string modelData

                readonly property bool current: index === 2
                readonly property real dotSize: current ? 16 : 10

                width: dotSize + 10 + label.implicitWidth
                height: 30

                Rectangle {
                    x: 0
                    y: (crumb.height - height) / 2
                    width: crumb.dotSize
                    height: width
                    radius: 1.5
                    color: crumb.current ? Tokens.white : Tokens.ice
                    opacity: crumb.current ? 1.0 : 0.55
                }

                Text {
                    id: label
                    x: crumb.dotSize + 10
                    y: (crumb.height - height) / 2
                    text: crumb.modelData
                    color: crumb.current ? Tokens.white : Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: crumb.current ? Tokens.weightMedium : Tokens.weightRegular
                    font.letterSpacing: 16 * Tokens.trackLabel * 0.4
                }
            }
        }
    }

    Text {
        x: 50
        y: 104
        text: "DISKS"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }

    // ---- disks: thin bars, one row each ----------------------------------
    Repeater {
        model: root.rows.length

        delegate: Item {
            id: diskRow
            required property int index
            readonly property var d: root.rows[diskRow.index]
            readonly property color tone: d.pct >= 80 ? Tokens.amber : Tokens.ice
            x: 50
            y: 140 + diskRow.index * 96
            width: 470
            height: 84

            Text {
                x: 0
                y: 0
                text: diskRow.d.label
                color: Tokens.white
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.sizeBody
                font.weight: Tokens.weightMedium
                font.letterSpacing: Tokens.sizeBody * Tokens.trackName * 0.5
                renderType: Text.NativeRendering
            }
            Text {
                x: diskRow.width - implicitWidth
                y: 4
                text: root.human(diskRow.d.usedBytes) + " / " + root.human(diskRow.d.sizeBytes)
                color: Tokens.textCaption
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.sizeLabel
                font.weight: Tokens.weightRegular
                renderType: Text.NativeRendering
            }
            Rectangle {
                x: 0
                y: 44
                width: diskRow.width
                height: 8
                radius: 1
                color: Tokens.ice
                opacity: 0.14
            }
            Rectangle {
                objectName: "diskFill"
                x: 0
                y: 44
                width: diskRow.width * Math.min(1, Math.max(0, diskRow.d.pct / 100))
                height: 8
                radius: 1
                color: diskRow.tone
            }
            Text {
                x: 0
                y: 60
                text: root.pctText(diskRow.d.pct) + " USED  "
                    + root.human(diskRow.d.freeBytes) + " FREE  " + diskRow.d.fs
                color: Tokens.textDim
                elide: Text.ElideRight
                width: diskRow.width
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.sizeCaption
                font.weight: Tokens.weightRegular
                renderType: Text.NativeRendering
            }
        }
    }

    Text {
        x: 50
        y: 140
        visible: root.rows.length === 0
        text: "no disks"
        color: Tokens.textDim
        opacity: 0.7
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.sizeCaption
        font.weight: Tokens.weightRegular
        renderType: Text.NativeRendering
    }

    // ---- memory -----------------------------------------------------------
    readonly property real memTotalB: (root.mem && Number(root.mem.totalB) > 0)
        ? Number(root.mem.totalB) : 0
    readonly property real memUsedB: (root.mem && Number(root.mem.usedB) >= 0)
        ? Number(root.mem.usedB) : 0
    readonly property real memAvailB: (root.mem && Number(root.mem.availB) >= 0)
        ? Number(root.mem.availB) : 0
    readonly property real memZramB: (root.mem && Number(root.mem.zramB) > 0)
        ? Number(root.mem.zramB) : 0
    readonly property real memFrac: root.memTotalB > 0
        ? Math.min(1, Math.max(0, root.memUsedB / root.memTotalB)) : 0
    readonly property string availText: root.memTotalB > 0 ? root.human(root.memAvailB) : "NO READ"

    Text {
        x: 560
        y: 104
        text: "MEMORY"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Text {
        x: 560
        y: 128
        text: "AVAILABLE"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Text {
        x: 560
        y: 148
        text: root.availText
        color: root.memTotalB > 0 ? Tokens.cyan : Tokens.amber
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: 60
        renderType: Text.NativeRendering
    }
    Rectangle {
        x: 560
        y: 226
        width: 490
        height: 8
        radius: 1
        color: Tokens.ice
        opacity: 0.14
    }
    Rectangle {
        objectName: "memFill"
        x: 560
        y: 226
        width: 490 * root.memFrac
        height: 8
        radius: 1
        color: root.memFrac >= 0.85 ? Tokens.amber : Tokens.ice
    }
    Text {
        x: 560
        y: 242
        text: root.memTotalB > 0
            ? root.human(root.memUsedB) + " USED OF " + root.human(root.memTotalB)
                + "   ZRAM " + root.human(root.memZramB) : ""
        color: Tokens.textCaption
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.sizeCaption
        font.weight: Tokens.weightRegular
        renderType: Text.NativeRendering
    }

    // ---- top processes, or the 8 biggest dirs after ANALYZE ---------------
    Text {
        x: 560
        y: 288
        text: root.showBig ? "BIGGEST UNDER HOME" : "TOP MEMORY"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Repeater {
        model: root.showBig ? root.bigDirs.length : Math.min(5, root.procs.length)

        delegate: Item {
            id: procRow
            required property int index
            readonly property var t: root.procs[procRow.index]
            readonly property var b: root.bigDirs[procRow.index]
            objectName: root.showBig ? "dirRow" : "procRow"
            x: 560
            y: 306 + procRow.index * 24
            width: 490
            height: 22

            Text {
                x: 0
                width: procRow.width - 100
                elide: Text.ElideMiddle
                text: root.showBig ? String(procRow.b.path) : String(procRow.t.name)
                color: Tokens.textCaption
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.sizeCaption
                font.weight: Tokens.weightRegular
                renderType: Text.NativeRendering
            }
            Text {
                x: procRow.width - implicitWidth
                text: root.showBig ? root.human(Number(procRow.b.sizeB))
                    : root.human(Number(procRow.t.rssB))
                color: Tokens.textDim
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.sizeCaption
                font.weight: Tokens.weightRegular
                renderType: Text.NativeRendering
            }
        }
    }
    Text {
        x: 560
        y: 306
        visible: root.showBig ? root.bigDirs.length === 0
            : root.procs.length === 0
        text: "NO READ"
        color: Tokens.amber
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.sizeCaption
        font.weight: Tokens.weightRegular
        renderType: Text.NativeRendering
    }

    // ---- quick actions ----------------------------------------------------
    Text {
        x: 50
        y: 504
        text: "QUICK ACTIONS"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightMedium
        font.pixelSize: Tokens.sizeCaption
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
    Text {
        x: 50 + 470
        y: 504
        width: 580
        horizontalAlignment: Text.AlignRight
        text: "HOLD " + (root.holdMs / 1000).toFixed(1) + " S TO RUN"
        color: Tokens.textDim
        opacity: 0.8
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: Tokens.sizeCaption
        renderType: Text.NativeRendering
    }

    component ActionButton: Item {
        id: btn

        required property string action
        required property string text
        property bool destructive: true
        readonly property string figure: root.figureFor(btn.action)
        readonly property string result: root.resultFor(btn.action)
        property real hold: 0

        width: 156
        height: 58

        signal fire(string action)
        // shown when there is neither a plan figure nor a result (ANALYZE)
        property string note: ""

        function press() {
            if (!btn.destructive) {
                btn.fire(btn.action)
                return
            }
            btn.hold = 0
            fillAnim.restart()
            holdTimer.restart()
        }
        function release() {
            holdTimer.stop()
            fillAnim.stop()
            btn.hold = 0
        }
        function complete() {
            holdTimer.stop()
            fillAnim.stop()
            btn.hold = 1
            btn.fire(btn.action)
            btn.hold = 0
        }

        Text {
            id: btnLabel
            objectName: "actionLabel"
            x: 0
            y: 0
            width: btn.width
            elide: Text.ElideRight
            text: btn.text
            color: hotArea.containsMouse ? Tokens.white : Tokens.ink
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightMedium
            font.pixelSize: Tokens.sizeCaption
            // tighter than the panel's label tracking: six buttons on one row,
            // "SCRATCH 24H" has to fit without touching its neighbour
            font.letterSpacing: Tokens.sizeCaption * 0.1
            renderType: Text.NativeRendering
        }
        Text {
            x: 0
            y: 22
            width: btn.width
            elide: Text.ElideRight
            text: btn.result !== "" ? btn.result
                : (btn.figure !== "" ? btn.figure : btn.note)
            color: btn.result !== "" ? Tokens.cyan : Tokens.textDim
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightRegular
            font.pixelSize: Tokens.sizeCaption
            renderType: Text.NativeRendering
        }
        Rectangle {
            x: 0
            y: 44
            width: btn.width
            height: 2
            color: Tokens.ice
            opacity: 0.18
        }
        Rectangle {
            objectName: "holdFill"
            x: 0
            y: 44
            width: btn.width * btn.hold
            height: 2
            color: Tokens.amber
        }

        NumberAnimation {
            id: fillAnim
            target: btn
            property: "hold"
            from: 0
            to: 1
            duration: root.holdMs
        }
        Timer {
            id: holdTimer
            interval: root.holdMs
            repeat: false
            onTriggered: btn.complete()
        }

        MouseArea {
            id: hotArea
            anchors.fill: parent
            anchors.margins: -6
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPressed: btn.press()
            onReleased: btn.release()
            onCanceled: btn.release()
        }
    }

    Repeater {
        id: actionRepeater
        model: root.actions

        delegate: ActionButton {
            required property var modelData
            required property int index
            x: 50 + index * 166
            y: 532
            action: modelData.id
            text: modelData.label
            onFire: function (action) { root.fire(action) }
        }
    }

    // Button handles for the tests and the render harness: the popup drives the
    // same press()/release() a mouse does, so a hold is testable without pixels.
    readonly property alias analyzeButtonRef: analyzeButton
    readonly property int buttonCount: actionRepeater.count
    function buttonAt(i) { return actionRepeater.itemAt(i) }
    function buttonFor(action) {
        for (var i = 0; i < actionRepeater.count; i++) {
            var b = actionRepeater.itemAt(i)
            if (b && b.action === action)
                return b
        }
        return null
    }

    ActionButton {
        id: analyzeButton
        x: 50 + 5 * 166
        y: 532
        action: "big"
        text: "ANALYZE"
        note: "TOP 8 DIRS"
        destructive: false
        onFire: root.analyze()
    }

    Text {
        x: 50
        y: 610
        width: 1030
        elide: Text.ElideRight
        text: root.notice
        color: root.noticeBad ? Tokens.amber : Tokens.textLabel
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: Tokens.sizeCaption
        renderType: Text.NativeRendering
    }

    // ---- honesty line -----------------------------------------------------
    Text {
        x: 50
        y: 716
        width: 1030
        elide: Text.ElideRight
        text: "PAGE CACHE IS RECLAIMABLE: THE KERNEL DROPS IT UNDER PRESSURE, SO THERE IS NO CLEAR RAM BUTTON"
        color: Tokens.textDim
        opacity: 0.8
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightRegular
        font.pixelSize: Tokens.sizeCaption
        renderType: Text.NativeRendering
    }
}
