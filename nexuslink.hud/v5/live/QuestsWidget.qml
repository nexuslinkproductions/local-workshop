pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import "../kit"

// QuestsWidget.qml - the TODAY slot, now the rotating view of the open quests.
//
// r6 built the seam (a pickable shader: the eight digital transitions, baked by
// tools/gltr-build.py). This card makes it live: the pool is the open board
// rows from both hosts (feeds/jobs.sh --host both, the same feed behind the
// Crew list and the Agents popup), the track map is in
// ~/.config/nexuslink/quests.json, and a tap opens the shared job list.
//
// The clock (card QUESTS-LIVE item 3):
//   rotation  ONE Timer, 45 s, running only while the card rotates and the
//             deck is live and unpaused. Nothing else schedules frames.
//   seam      700 to 1000 ms on Motion.curveInOut, [0.65, 0, 0.35, 1], read
//             off the deck tick while it runs. At rest the ShaderEffect is
//             hidden and the plain card draws itself, so idle shader cost is
//             zero.
//   typing    38 ms per character, thin 2 px caret, then a solid caret. No
//             fade: the character count is the animation.
//
// No dots (Marcel 2026-10-26: dots are for the knot only). The r6 status pip
// trio and its 24 dot clock line are gone:
//   state  a 3 px coloured bar on the card's left edge: acid running, amber
//          blocked, ice waiting, grey idle
//   pager  the text "1/3" plus a thin segmented bar, one segment per quest
//
// Words at rest: label, host, age, pager (4) plus up to 3 title words and up to
// 3 next-step words, and never more than 9 in total. Lines are cut at a word
// boundary, never with an ellipsis.
//
// The picker (gear, top right) is QuestsPicker.qml: the eight names, SLOW or
// NORMAL, CYCLE, SHUFFLE. Pausing the card stops the rotation timer and opens
// no second clock.
//
// Data in by property only: `jobs` (feeds/JobsFeed.qml output) and `config`
// (QuestsConfig.qml, nullable: without it the card still rotates the pool, it
// just cannot remember a track or a transition).
WidgetBase {
    id: root

    implicitWidth: 420
    implicitHeight: 154
    width: 420
    height: 154

    // ---- in ---------------------------------------------------------------
    property var jobs: ({})
    property var config: null
    property QuestsConfig fallback: QuestsConfig { }
    readonly property var cfg: root.config !== null && root.config !== undefined
                               ? root.config : root.fallback
    // One seed per run: the pixel shuffle is reproducible for a given value.
    property real seed: 7
    property bool reducedMotion: false
    // A tap on the card opens the shared job list (Crew and Agents draw the
    // same rows). The deck turns this into view "quests". WidgetBase would
    // also emit expandRequested for `expandable`, so this card leaves that
    // false and emits once, itself: a tap while the picker is open has to
    // close the picker, not open the list behind it.

    // ---- numbers ----------------------------------------------------------
    readonly property real rotateS: 45.0
    readonly property real transitionS: root.cfg.transitionS
    property real caretPx: 2
    readonly property real caretHeightPx: 24
    readonly property real typeS: 0.038
    readonly property real cursorHoldS: 0.4
    readonly property real cursorBlinkS: 0.5
    // The pixel dissolve pack stays on disk and its geometry still feeds the
    // uniforms, so the declarations stay as the union the r4 pack needed.
    readonly property real cellScatter: 0.75
    readonly property int cellCols: 52
    readonly property int cellRows: 19
    readonly property int cellTotal: cellCols * cellRows

    // ---- the pool ---------------------------------------------------------
    // One row per open card. Untracked cards stay out of the rotation but stay
    // in the list, so the popup can put them back.
    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    function stateOf(raw) {
        var s = root.str(raw).toLowerCase()
        if (s === "running" || s === "active")
            return "active"
        if (s === "blocked")
            return "blocked"
        if (s === "waiting" || s === "ready" || s === "todo"
                || s === "scheduled" || s === "triage")
            return "waiting"
        return "idle"
    }
    function jobList() {
        var j = root.jobs
        if (Array.isArray(j))
            return j
        if (j && typeof j === "object" && Array.isArray(j.jobs))
            return j.jobs
        return []
    }
    // Every feed refresh stamps liveness on the stored quest entries, so a
    // 30 day prune can never drop a card that is still on the board. The
    // stamp is memory only: the document moves on explicit user saves.
    function noteLive() {
        if (!root.cfg || !root.cfg.noteLive)
            return
        var src = root.jobList()
        var ids = []
        for (var i = 0; i < src.length; i++)
            ids.push(root.str(src[i] && src[i].id))
        root.cfg.noteLive(ids)
    }
    onJobsChanged: root.noteLive()
    Component.onCompleted: root.noteLive()
    function ageH(seconds) {
        var n = Number(seconds)
        if (!isFinite(n) || n < 0)
            return 0
        return n / 3600.0
    }
    readonly property var pool: {
        var out = []
        var src = root.jobList()
        for (var i = 0; i < src.length; i++) {
            var j = src[i]
            if (!j || typeof j !== "object")
                continue
            var id = root.str(j.id)
            var title = root.str(j.title)
            if (id === "" || title === "")
                continue
            // a bundled quest rotates through its sprint, never as a card of
            // its own, so the pool drops the member here
            if (root.cfg && root.cfg.sprintOf && root.cfg.sprintOf(id) !== "")
                continue
            out.push({
                "id": id,
                "title": title,
                "short": title,
                "state": root.stateOf(j.state),
                "host": root.str(j.host),
                "last_h": root.ageH(j.age_s),
                "age_s": j.age_s,
                "reason": root.str(j.sub),
                "next": root.str(j.next),
                "jobPath": root.str(j.jobPath),
                "job": j,
                "tracked": root.cfg.isTracked(id)
            })
        }
        // one pool entry per sprint, newest first: the card face reads
        // `SPRINT n quests` with the sprint name as its next line, so the 45 s
        // rotation shows a bundle as one card and no new timer exists
        if (root.cfg && root.cfg.sprints) {
            var ids = []
            for (var k in root.cfg.sprints)
                ids.push(k)
            ids.sort(function (a, b) {
                return Number(root.cfg.sprints[b].created)
                     - Number(root.cfg.sprints[a].created)
            })
            for (var s = ids.length - 1; s >= 0; s--) {
                var sp = root.cfg.sprints[ids[s]]
                var qn = sp.quests instanceof Array ? sp.quests.length : 0
                out.unshift({
                    "id": "sprint:" + ids[s],
                    "sprintId": ids[s],
                    "title": "SPRINT " + qn + " quests",
                    "short": "SPRINT " + qn + " quests",
                    "state": "idle",
                    "host": root.str(sp.target),
                    "last_h": 0,
                    "age_s": Math.max(0, Date.now() / 1000 - Number(sp.created)),
                    "reason": "",
                    "next": root.str(sp.name),
                    "jobPath": "",
                    "job": null,
                    "tracked": true
                })
            }
        }
        return out
    }
    // QUESTS-OPS part B1: the rotation walks the ops order - priority rank,
    // then blocked/running/waiting, then the longest wait first - so the
    // first face drawn is the top priority card. `pool` keeps the feed order
    // for the readers that expect it; `quests` is the sorted rotation.
    readonly property var quests: {
        var out = []
        var p = root.pool || []
        for (var i = 0; i < p.length; i++)
            if (p[i] && p[i].tracked !== false)
                out.push(p[i])
        return root.cfg.sortRows ? root.cfg.sortRows(out) : out
    }
    readonly property int count: root.quests.length
    readonly property string mode: root.count === 0 ? "empty"
                                  : (root.count === 1 ? "held" : "rotate")

    // ---- the one timer ----------------------------------------------------
    // effPaused is the pointer (or the picker) holding the card. shown is the
    // deck's live gate: hidden, or a fullscreen game owns the output. Neither
    // runs the timer, and no other part of this widget starts one.
    property bool paused: false
    property bool pauseOnHover: true
    property bool gearHovered: false
    readonly property bool pointerInside: root.hovered || root.gearHovered
    readonly property bool effPaused: !root.shown || root.paused
                                      || (root.pauseOnHover && root.pointerInside && root.interactive)
    readonly property bool rotating: root.mode === "rotate" && !root.effPaused
    property var rotateTimer: rotationTimer

    Timer {
        id: rotationTimer
        interval: Math.round(root.rotateS * 1000)
        repeat: true
        running: root.rotating
        onTriggered: root.next()
    }

    // One step of the rotation: arm the seam, then move the index. The step
    // time is read from the deck tick, so the seam and the typing keep their
    // own sub-second resolution without a second timer.
    property int seq: 0
    property real stepAt: 0
    property real transAt: 0
    property bool transArmed: false

    function next() {
        if (root.mode !== "rotate")
            return
        root.transAt = root.tick
        root.transArmed = true
        root.seq = root.seq + 1
        root.stepAt = root.tick
    }
    // Test and still seam: land on a given step without waiting 45 s.
    function stepTo(n) {
        root.seq = Math.max(0, Math.floor(n))
        root.stepAt = root.tick
        root.transAt = root.tick
        root.transArmed = root.seq >= 1
    }

    // ---- rotation ---------------------------------------------------------
    readonly property real slotT: Math.max(0, root.tick - root.stepAt)
    readonly property int rotStep: root.seq
    readonly property int questIndex: root.count ? root.rotStep % root.count : 0
    readonly property int prevIndex: root.count ? ((root.rotStep - 1) % root.count + root.count) % root.count : 0
    readonly property var quest: root.count ? root.quests[root.questIndex] : null
    readonly property var prevQuest: root.count ? root.quests[root.prevIndex] : null

    // ---- the seam ---------------------------------------------------------
    readonly property bool hasPrev: root.mode === "rotate" && root.rotStep >= 1
    readonly property bool transitionOn: root.shown && root.hasPrev && root.transArmed
                                         && !root.reducedMotion
                                         && (root.tick - root.transAt) < root.transitionS
    readonly property real transitionLinear: root.transitionOn
                                             ? Math.min(1, (root.tick - root.transAt) / root.transitionS)
                                             : 1.0
    readonly property real transitionEased: root.transitionOn ? root.bezierY(root.transitionLinear) : 1.0
    readonly property string rotationTransition: root.cfg.nameForStep(root.rotStep - 1)

    // ---- the picker -------------------------------------------------------
    property bool pickerOpen: false
    property string previewName: ""
    property real previewAt: 0
    readonly property real previewElapsed: root.previewName === "" ? 0
                                           : Math.max(0, root.tick - root.previewAt)
    readonly property bool previewOn: root.shown && root.pickerOpen && root.previewName !== ""
                                      && !root.reducedMotion && root.previewElapsed < 1.0
    readonly property real previewLinear: root.previewOn
                                          ? Math.min(1, root.previewElapsed / 1.0) : 0
    readonly property real previewEased: root.previewOn ? root.bezierY(root.previewLinear) : 0

    function openPicker() {
        root.pickerOpen = true
        root.paused = true
    }
    function closePicker() {
        root.pickerOpen = false
        root.previewName = ""
        root.paused = false
    }
    function previewTransition(name) {
        if (name === "") {
            root.previewName = ""
            return
        }
        if (name === root.previewName && root.previewElapsed < 1.0)
            return
        root.previewName = name
        root.previewAt = root.tick
    }
    onClicked: root.pickerOpen ? root.closePicker() : root.expandRequested()

    readonly property bool seamRunning: root.transitionOn || root.previewOn
    readonly property real seamProgress: root.transitionOn ? root.transitionEased
                                        : (root.previewOn ? root.previewEased : 1.0)
    readonly property string seamName: root.previewOn ? root.previewName : root.rotationTransition

    // Aliases the tests read: at rest the ShaderEffect is hidden, idle cost zero.
    readonly property bool transitionActive: root.transitionOn
    readonly property bool seamVisible: seam.running
    readonly property bool seamDrawing: seam.drawing
    readonly property Item stateBarItem: faceNew.stateBar
    // The live face alone. The old face is a transition texture (hideSource),
    // so a word or dot scan of the widget has to start here, not at the root.
    readonly property Item faceItem: faceNew
    readonly property Item caretItem: faceNew.caretItem
    readonly property Item pickerItem: pickerLoader.item

    // Dissolve geometry: the layers overlap, both stay inside the card for the
    // whole sweep, so the mask is what picks each cell's layer. The old card
    // drifts 0.17 * 420 = 71.4 px left on r3's quest.sideswipe curve over the
    // r3 edge window (0.72 of the transition; r3's edge index runs -30 -> 450
    // on it), so the drift moves at edge speed. The new card's +80 px entry
    // offset closes to 0 on r3's quest.parallax lag curve over the full 900
    // ms. The two bezier constants live here, not in kit-owned Motion.qml;
    // they are hud-candidates/quests-r3/src/glyphs.py BEZ['quest.sideswipe']
    // and BEZ['quest.parallax'] verbatim.
    readonly property var curveSideswipe: [0.22, 0.61, 0.36, 1.0]
    readonly property var curveParallax: [0.28, 0.5, 0.3, 1.0]
    readonly property real edgeEased: root.bezierYOn(Math.min(1.0, root.transitionLinear / 0.72), root.curveSideswipe)
    readonly property real lagEased: root.bezierYOn(root.transitionLinear, root.curveParallax)
    readonly property real slideOldPx: -71.4 * root.edgeEased
    readonly property real slideNewPx: 80.0 * (1.0 - root.lagEased)

    // cubic bezier y(x): solves x(s) = x for s by bisection and returns y(s),
    // the same evaluation hud-candidates/quests-r3/src/glyphs.py bez_y uses.
    function bezierYOn(x, c) {
        var lo = 0.0, hi = 1.0, u = x
        for (var i = 0; i < 40; i++) {
            u = (lo + hi) / 2
            var bx = 3 * (1 - u) * (1 - u) * u * c[0] + 3 * (1 - u) * u * u * c[2] + u * u * u
            if (bx < x) lo = u; else hi = u
        }
        return 3 * (1 - u) * (1 - u) * u * c[1] + 3 * (1 - u) * u * u * c[3] + u * u * u
    }
    function bezierY(t) {
        return root.bezierYOn(t, Motion.curveInOut)
    }

    // The cell decision, mirrored 1:1 in shaders/quests-pixels.frag. A cell is
    // old or new, never a blend. The threshold field is the mockup's scattered
    // one: a quarter column order, three quarters seeded hash over the full
    // range, so the front reads as a pixel edge, not a straight column.
    function cellThreshold(cx, cy) {
        var h = (cx * 7 + cy * 13 + root.seed * 31) * 0.618034
        h = h - Math.floor(h)
        return (1 - root.cellScatter) * (cx / root.cellCols) + root.cellScatter * h
    }
    function cellIsNew(cx, cy) {
        return root.transitionEased >= root.cellThreshold(cx, cy)
    }
    function cellTuv(cx, cy, layer) {
        var px = (cx + 0.5) * (root.width / root.cellCols)
        var py = (cy + 0.5) * (root.height / root.cellRows)
        var sx = layer === "new" ? root.slideNewPx : root.slideOldPx
        return Qt.vector2d((px - sx) / root.width, py / root.height)
    }
    function cellIn01(t) {
        return t.x >= 0.0 && t.x <= 1.0 && t.y >= 0.0 && t.y <= 1.0
    }
    function cellSourceMask(cx, cy, n) {
        if (root.cellIn01(root.cellTuv(cx, cy, n ? "new" : "old")))
            return n ? "new" : "old"
        if (root.cellIn01(root.cellTuv(cx, cy, n ? "old" : "new")))
            return n ? "old" : "new"
        return "none"
    }
    function cellSource(cx, cy) {
        return root.cellSourceMask(cx, cy, root.cellIsNew(cx, cy))
    }
    function cellSampleCell(cx, cy) {
        var n = root.cellIsNew(cx, cy)
        var own = root.cellTuv(cx, cy, n ? "new" : "old")
        if (root.cellIn01(own))
            return own
        var alt = root.cellTuv(cx, cy, n ? "old" : "new")
        return root.cellIn01(alt) ? alt : own
    }
    function cellCovered(cx, cy) {
        return root.cellSource(cx, cy) !== "none"
    }

    // ---- the words --------------------------------------------------------
    // Card QUESTS-LIVE item 5: the whole deck stays under 40 words at rest, and
    // this card may draw label, host, age and pager (4) plus a title and one
    // next-step line, 9 words in total. Lines are cut at a word boundary: a
    // truncated line never ends in an ellipsis, and a title that does not fit
    // on one line wraps to a second one instead of being cut mid-word.
    readonly property int wordBudget: 9
    // Counted from the strings actually drawn, not assumed: a multi-word host
    // word or pager would otherwise push the card to ten words with every test
    // still green. QUESTS is one token today, and so are the pager, the host
    // word and the age, which is where the 4 in the notes comes from.
    readonly property int fixedWords: root.wordCountOf("QUESTS")
                                      + (root.mode === "empty" ? 0
                                         : root.wordCountOf(root.pageText)
                                           + root.wordCountOf(root.hostText)
                                           + root.wordCountOf(root.ageText))
    readonly property int titleWordCap: 3
    // The title and the next line both draw inside 372 px (x 16 to 388), so the
    // word cut is measured against the same width the Text item gets.
    readonly property real textWidth: 372
    readonly property int titleCap: Math.max(1, Math.min(root.titleWordCap,
                                                         root.wordBudget - root.fixedWords))
    readonly property string titleFull: root.quest
            ? root.str(root.quest.short !== "" ? root.quest.short : root.quest.title)
            : (root.mode === "empty" ? "no open cards" : "")
    readonly property string titleFit: root.clipWords(root.titleFull, root.titleCap, fm26, root.textWidth)
    readonly property int titleWords: root.wordCountOf(root.titleFit)
    readonly property int nextCap: Math.max(0, Math.min(3, root.wordBudget - root.fixedWords - root.titleWords))
    readonly property string nextFull: root.quest ? root.str(root.quest.next) : ""
    readonly property string nextFit: root.clipWords(root.nextFull, root.nextCap, fm17, root.textWidth)
    readonly property int wordCount: root.mode === "empty"
                                     ? root.fixedWords + root.titleWords
                                     : root.fixedWords + root.titleWords + root.wordCountOf(root.nextFit)

    function wordCountOf(text) {
        var t = String(text || "").replace(/^\s+|\s+$/g, "")
        return t === "" ? 0 : t.split(/\s+/).length
    }
    // Longest prefix of `text` inside `cap` words that fits `maxWidth` in the
    // metrics it is given. Empty when not even the first word fits.
    function clipWords(text, cap, fm, maxWidth) {
        if (cap <= 0)
            return ""
        var words = String(text || "").replace(/^\s+|\s+$/g, "").split(/\s+/)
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
        id: fm26
        font.family: Tokens.fontFamily
        font.pixelSize: 26
        font.weight: Tokens.weightMedium
    }
    FontMetrics {
        id: fm17
        font.family: Tokens.fontFamily
        font.pixelSize: 17
        font.weight: Tokens.weightMedium
    }

    // ---- the typed title --------------------------------------------------
    readonly property int titleLen: root.titleFit.length
    readonly property int typedCount: Math.min(root.titleLen,
                                               Math.floor((root.slotT + 0.000001) / root.typeS))
    readonly property bool cursorBlinking: root.slotT < root.titleLen * root.typeS + root.cursorHoldS
    readonly property bool cursorOn: !root.cursorBlinking
                                     || Math.floor(root.tick / root.cursorBlinkS) % 2 === 0

    // ---- host, age, pager -------------------------------------------------
    function ageWordFor(h) {
        if (!(h >= 0))
            return ""
        if (h < 1)
            return Math.round(h * 60) + "m"
        if (h < 48)
            return Math.round(h) + "h"
        return Math.round(h / 24) + "d"
    }
    function stateColourFor(st) {
        return st === "active" ? Tokens.acid
             : st === "blocked" ? Tokens.amber
             : st === "waiting" ? Tokens.ice
             : Tokens.textDim
    }
    readonly property string hostText: root.quest ? root.str(root.quest.host).toUpperCase() : ""
    readonly property real lastH: root.quest ? Number(root.quest.last_h) : 0
    readonly property string ageText: root.quest ? root.ageWordFor(root.lastH) : ""
    readonly property string pageText: root.mode === "empty" ? "" : (root.questIndex + 1) + "/" + root.count

    // The previous card, drawn exactly as it stood a moment before the seam:
    // same word cut, same host, same age, same pager. Only the seam's texture
    // uses these.
    readonly property string prevTitleFull: root.prevQuest
            ? root.str(root.prevQuest.short !== "" ? root.prevQuest.short : root.prevQuest.title) : ""
    readonly property string prevTitleFit: root.clipWords(root.prevTitleFull, root.titleCap,
                                                          fm26, root.textWidth)
    readonly property string prevHostText: root.prevQuest ? root.str(root.prevQuest.host).toUpperCase() : ""
    readonly property string prevAgeText: root.prevQuest
            ? root.ageWordFor(Number(root.prevQuest.last_h)) : ""
    readonly property string prevPageText: root.count ? (root.prevIndex + 1) + "/" + root.count : ""
    readonly property color prevStateColour: root.prevQuest
            ? root.stateColourFor(root.str(root.prevQuest.state)) : Tokens.textDim
    // One segment per quest, capped at eight: the bar is a pager, not a chart.
    readonly property int segCount: Math.min(Math.max(root.count, 1), 8)
    readonly property int segIndex: root.count <= 8 ? root.questIndex
                                    : Math.min(root.segCount - 1,
                                               Math.floor(root.questIndex * root.segCount / root.count))
    readonly property color stateColour: root.stateColourFor(root.quest ? root.str(root.quest.state) : "idle")

    // ---- faces ------------------------------------------------------------
    Item {
        id: slot
        anchors.fill: parent
        visible: root.shown

        QuestFace {
            id: faceNew
            anchors.fill: parent
            mode: root.mode
            titleText: root.titleFit
            nextText: root.nextFit
            hostText: root.hostText
            ageText: root.ageText
            pageText: root.pageText
            stateColour: root.stateColour
            segCount: root.segCount
            segIndex: root.segIndex
            typedChars: root.typedCount
            cursorOn: root.cursorOn
            caretPx: root.caretPx
            caretHeightPx: root.caretHeightPx
        }

        // The old card exists only as the seam's texture. It is NOT drawn at
        // rest: an always visible under-layer showed the previous quest's text
        // through the live card (the faces have no fill), and the text audit
        // counted both faces. hideSource on the seam's source hides it while
        // the stack draws; this keeps it off screen the rest of the time.
        //
        // It carries the previous card exactly as it was drawn while it was
        // current: same word cut, same age, same pager. Feeding it the raw
        // title instead made the old card re-wrap into two lines on the first
        // frame of every seam, which read as a jump rather than a transition.
        QuestFace {
            id: faceOld
            anchors.fill: parent
            visible: root.shown && root.seamRunning
            mode: "held"
            titleText: root.prevTitleFit
            nextText: ""
            hostText: root.prevHostText
            ageText: root.prevAgeText
            pageText: root.prevPageText
            stateColour: root.prevStateColour
            segCount: 0
            segIndex: 0
            typedChars: 1000
            cursorOn: false
            caretPx: root.caretPx
            caretHeightPx: root.caretHeightPx
        }

        QuestsTransition {
            id: seam
            anchors.fill: parent
            oldItem: faceOld
            newItem: faceNew
            transition: root.seamName
            progress: root.seamProgress
            running: root.seamRunning
            seed: root.seed
            slideOld: root.slideOldPx
            slideNew: root.slideNewPx
        }

        Loader {
            id: pickerLoader
            anchors.fill: parent
            active: root.pickerOpen
            opacity: root.previewOn ? 0.10 : 1.0
            sourceComponent: pickerComponent
        }
        Component {
            id: pickerComponent
            QuestsPicker {
                config: root.cfg
                tick: root.tick
                onPreviewRequested: function (name) { root.previewTransition(name) }
                onPicked: root.closePicker()
            }
        }

        // The settings button: two hairlines with offset square knobs, no round
        // shapes. Hidden while the picker is open; a tap anywhere the picker
        // does not use closes the panel instead, via the deck's click catcher.
        Item {
            id: settingsButton
            x: 380
            y: 0
            width: 24
            height: 20
            visible: !root.pickerOpen
            opacity: root.pointerInside ? 0.95 : 0.62

            Rectangle { x: 2; y: 5; width: 20; height: 1.4; color: Tokens.ice }
            Rectangle { x: 2; y: 12; width: 20; height: 1.4; color: Tokens.ice }
            Rectangle {
                x: settingsButton.width / 2 - 8
                y: 2.5
                width: 4
                height: 6.5
                color: root.pickerOpen ? Tokens.acid : Tokens.ice
            }
            Rectangle {
                x: settingsButton.width / 2 + 3
                y: 9.5
                width: 4
                height: 6.5
                color: root.pickerOpen ? Tokens.acid : Tokens.ice
            }
            MouseArea {
                id: gearArea
                anchors.fill: parent
                hoverEnabled: true
                onContainsMouseChanged: root.gearHovered = containsMouse
                onClicked: root.pickerOpen ? root.closePicker() : root.openPicker()
            }
        }
    }


    // ------------------------------------------------------------------ the face
    // One quest card: label line (label, pager, host, age), the typed title, one
    // next-step line, and the segmented pager rule at the foot. No dots
    // anywhere: the state is the left bar, the clock is the segments.
    component QuestFace: Item {
        id: face

        property string mode: "rotate"      // rotate | held | empty
        property string titleText: ""
        property string nextText: ""
        property string hostText: ""
        property string ageText: ""
        property string pageText: ""
        property color stateColour: Tokens.ice
        property int segCount: 0
        property int segIndex: 0
        property int typedChars: 0
        property bool cursorOn: true
        property real caretPx: 2
        property real caretHeightPx: 24

        readonly property color cLabel: "#dcebf0"
        readonly property color cDim: "#bcd6e0"
        readonly property color cWh: "#f7fbfd"
        readonly property bool empty: face.mode === "empty"
        readonly property Item stateBar: bar
        // The caret item itself, so a test can assert its weight and height
        // instead of trusting a number in a comment.
        readonly property Item caretItem: caret
        readonly property real segWidth: face.segCount > 0
                                         ? (388 - (face.segCount - 1) * 6) / face.segCount : 0

        // ---- the state bar: the card's left edge, 3 px -----------------------
        Rectangle {
            id: bar
            x: 0
            y: 0
            width: 3
            height: face.height
            color: face.stateColour
            opacity: face.empty ? 0.35 : 0.95
        }

        // ---- label line: QUESTS, then the pager, the host and the age --------
        Text {
            x: 16
            y: 0
            text: "QUESTS"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightBold
            font.letterSpacing: 16 * 0.26
        }

        Row {
            id: metaRow
            anchors.right: parent.right
            anchors.rightMargin: 54
            y: 2
            spacing: 12

            Text {
                visible: !face.empty && face.pageText !== ""
                text: face.pageText
                color: face.cDim
                opacity: 0.62
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightMedium
                font.letterSpacing: 0.32
            }
            Text {
                visible: face.hostText !== ""
                text: face.hostText
                color: Tokens.textLabel
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightBold
                font.letterSpacing: 16 * 0.18
            }
            Text {
                visible: face.ageText !== ""
                text: face.ageText
                color: face.cDim
                opacity: 0.66
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightMedium
            }
        }

        // ---- the name does not fade: it types, then the caret stops blinking ---
        Text {
            id: titleText
            x: 16
            y: 30
            width: 372
            height: 62
            visible: !face.empty
            text: face.titleText.substring(0, face.typedChars)
            color: face.cWh
            clip: true
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            maximumLineCount: 2
            lineHeight: 0.98
            font.family: Tokens.fontFamily
            font.pixelSize: 26
            font.weight: Tokens.weightMedium
            font.letterSpacing: 0.3
        }

        // The caret rides the end of the typed text: the advance of the
        // characters drawn so far, capped at the title's box, and on the first
        // line. (QQuickText has no positionToRectangle on this Qt build; a
        // TextMetrics advance is what is actually available, and the title is
        // word-cut to fit one line, so the two agree.)
        Rectangle {
            id: caret
            readonly property real typedPx: Math.min(titleText.width,
                                                     fmTyped.advanceWidth(titleText.text))
            x: titleText.x + typedPx
            y: titleText.y + (32 - face.caretHeightPx) / 2
            visible: !face.empty && face.titleText.length > 0 && face.cursorOn
            width: face.caretPx
            height: face.caretHeightPx
            radius: 0
            color: Tokens.ice
            opacity: 0.9

            FontMetrics {
                id: fmTyped
                font.family: Tokens.fontFamily
                font.pixelSize: 26
                font.weight: Tokens.weightMedium
                font.letterSpacing: 0.3
            }
        }

        // ---- empty: one short line, no invented data --------------------------
        Text {
            visible: face.empty
            x: 16
            y: 30
            width: 372
            text: face.titleText
            color: face.cWh
            font.family: Tokens.fontFamily
            font.pixelSize: 26
            font.weight: Tokens.weightMedium
        }

        // ---- the next step: one line, cut at a word boundary -------------------
        Text {
            x: 16
            y: 104
            visible: !face.empty && face.nextText !== ""
            width: 372
            text: face.nextText
            color: face.cLabel
            opacity: 0.84
            font.family: Tokens.fontFamily
            font.pixelSize: 17
            font.weight: Tokens.weightMedium
        }

        // ---- the pager rule: one thin segment per quest, the current one lit ---
        Row {
            x: 16
            y: 138
            spacing: 6
            visible: !face.empty && face.segCount > 0

            Repeater {
                model: face.segCount
                delegate: Rectangle {
                    required property int index
                    width: face.segWidth
                    height: 2
                    radius: 0
                    color: index === face.segIndex ? face.stateColour : Tokens.ice
                    opacity: index === face.segIndex ? 0.9 : 0.22
                }
            }
        }
    }
}
