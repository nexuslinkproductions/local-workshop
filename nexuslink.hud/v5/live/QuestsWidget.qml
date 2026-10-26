pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import "../kit"

// QuestsWidget.qml - rotating view of the quest pool.
//
// The seam (r5) is a pickable shader: eight transitions ported from
// gl-transitions (MIT) by tools/gltr-build.py, plus r4's square dissolve kept
// as one selectable option. Two card textures in, one progress float out
// (QuestsTransition.qml). Marcel's default is the eased push, 900 ms, cubic
// bezier [0.65, 0, 0.35, 1]; the picker on the card changes it and the choice
// is stored in ~/.config/nexuslink/quests.json.
//
// Marcel's defaults, each reversible (see QUESTS-NOTES.md):
//   transition DirectionalEased (a push), slow 900 ms, bezier [0.65, 0, 0.35, 1]
//   caret 2 px wide, 24 px tall, no block (r4's 14 x 32 block is gone)
//   typing 38 ms per character, 1 Hz blink, holds solid 400 ms after the last
//     character
//   reduced motion: instant swap, no seam
//
// Kept from r3 (hud-candidates/quests-r3/SPEC.md "The rotating view", src/glyphs.py):
//   QUEST_ROTATE_S = 45, the 24 dot clock line under the card, pool order,
//   pip shape is the state, age token, host chip, two open icons, tap advances
//   one quest and resets the clock, a resting cursor pauses the line, the empty
//   pool shows the hollow pin, one tracked quest shows HELD instead of the line.
//   No commit dots anywhere: `ahead` stays a data field, nothing draws it.
//
// One clock: `tick` from the deck (WidgetBase, 24 Hz). Rotation index, eased
// transition progress, typed characters and the picker's one second preview are
// all functions of it. No Timer, no Canvas, no per frame JS geometry, no file
// reads. shown == false freezes the clock in place and nothing runs; at rest the
// seam is hidden and only the plain card item is drawn, so idle shader cost is
// zero.
//
// Data in by property only: `pool` (r2 model, verify/fixtures/quests-pool.json)
// and `config` (QuestsConfig.qml, nullable).
WidgetBase {
    id: root

    implicitWidth: 420
    implicitHeight: 154
    width: 420
    height: 154

    // ---- in ---------------------------------------------------------------
    property var pool: []
    property bool reducedMotion: false
    // One seed per run: the pixel shuffle is reproducible for a given value.
    property real seed: 7
    // The settings object (QuestsConfig.qml), injected by the integrator with a
    // disk shell behind it. Left null, the widget still gets a full picker and
    // the shipped defaults from `cfg` below; only persistence is missing.
    property var config: null
    property QuestsConfig fallback: QuestsConfig { }
    readonly property var cfg: root.config !== null && root.config !== undefined
                               ? root.config : root.fallback

    // ---- r3 numbers --------------------------------------------------------
    readonly property real rotateS: 45.0
    readonly property int dotCount: 24

    // ---- r4 numbers (the Pixels option only, now) --------------------------
    readonly property real cellPx: 8
    readonly property real cellScatter: 0.75
    // ---- r5 numbers --------------------------------------------------------
    // 900 ms slow (Marcel's default), 520 ms normal, chosen in the picker and
    // stored in ~/.config/nexuslink/quests.json. With no config object the
    // widget keeps the slow default, which is what the strip reviews.
    readonly property real idleTransitionS: 0.9
    readonly property real transitionS: root.cfg.transitionS
    // The caret is a thin line now: 2 px wide (the default), as tall as the
    // text. The r4 14 x 32 block is gone; 1 and 3 px are in the review sheet.
    property real caretPx: 2
    readonly property real caretHeightPx: 24
    readonly property real typeS: 0.038
    readonly property real cursorHoldS: 0.4
    readonly property real cursorBlinkS: 0.5
    // 420 x 154 on 52 x 19 equal cells: each cell 8.077 x 8.105 px, square to
    // within 0.35 percent. Cells index by floor(uv * vec2(cols, rows)) in the
    // shader and the mirror alike, so no column or row is stretched or partial.
    readonly property int cellCols: 52
    readonly property int cellRows: 19
    readonly property int cellTotal: cellCols * cellRows

    // The tracked subset of pool, in pool order.
    readonly property var quests: {
        var out = []
        var p = root.pool || []
        for (var i = 0; i < p.length; i++)
            if (p[i] && p[i].tracked !== false)
                out.push(p[i])
        return out
    }
    readonly property int count: root.quests.length
    readonly property string mode: root.count === 0 ? "empty"
                                  : (root.count === 1 ? "held" : "rotate")

    // ---- the one clock ------------------------------------------------------
    // rotT is tick minus every pause. Entering a pause latches the running value
    // into _rotAt; leaving it re-bases so the line comes back where it left.
    property bool paused: false
    property bool pauseOnHover: true
    // The deck's own hover only covers plain card content: an in-card control takes
    // the pointer, so it reports its own hover and the pause and the grow follow
    // whichever one is true.
    property bool gearHovered: false
    readonly property bool pointerInside: root.hovered || root.gearHovered
    readonly property bool effPaused: !root.shown || root.paused
                                      || (root.pauseOnHover && root.pointerInside && root.interactive)
    property real _rotAt: 0
    property real _rotBase: 0
    readonly property real rotT: root.effPaused ? root._rotAt
                                                : root._rotAt + (root.tick - root._rotBase)
    onEffPausedChanged: {
        if (root.effPaused)
            root._rotAt = root._rotAt + (root.tick - root._rotBase)
        else
            root._rotBase = root.tick
    }

    // Tap advances one quest and resets the clock (r3). Works while paused too:
    // the line holds on the next quest.
    function advance() {
        var rt = root.effPaused ? root._rotAt : root._rotAt + (root.tick - root._rotBase)
        root._rotAt = (Math.floor(rt / root.rotateS) + 1) * root.rotateS
        root._rotBase = root.tick
    }
    function back() {
        var rt = root.effPaused ? root._rotAt : root._rotAt + (root.tick - root._rotBase)
        root._rotAt = Math.max(0, (Math.floor(rt / root.rotateS) - 1) * root.rotateS)
        root._rotBase = root.tick
    }
    onClicked: root.pickerOpen ? root.closePicker() : root.advance()

    // ---- rotation -----------------------------------------------------------
    readonly property int rotStep: Math.max(0, Math.floor(root.rotT / root.rotateS))
    readonly property int questIndex: root.count ? root.rotStep % root.count : 0
    readonly property int prevIndex: root.count ? ((root.rotStep - 1) % root.count + root.count) % root.count : 0
    readonly property var quest: root.count ? root.quests[root.questIndex] : null
    readonly property var prevQuest: root.count ? root.quests[root.prevIndex] : null
    readonly property real slotT: Math.max(0, root.rotT - root.rotStep * root.rotateS)
    readonly property real lineP: Math.min(1, root.slotT / root.rotateS)

    // ---- the seam ------------------------------------------------------------
    // The window is [boundary, boundary + transitionS). Compare rotT against
    // the window end, not slotT against 0: 45.9 - 45 rounds to 0.8999999999999986,
    // which would hold the seam open one frame too long at the exact boundary.
    readonly property bool hasPrev: root.mode === "rotate" && root.rotStep >= 1
    readonly property real transEnd: root.rotStep * root.rotateS + root.transitionS
    readonly property bool transitionOn: root.shown && root.hasPrev && !root.reducedMotion
                                         && root.rotT < root.transEnd
    readonly property real transitionLinear: root.transitionOn
                                             ? Math.min(1, root.slotT / root.transitionS) : 1.0
    readonly property real transitionEased: root.transitionOn ? root.bezierY(root.transitionLinear) : 1.0

    // Which transition this seam runs. The config owns the pick, the cycle set
    // and the shuffle; the step index is the rotation step that just closed, so
    // a cycle walks one entry per quest and a restart replays the same order.
    readonly property string rotationTransition: root.cfg.nameForStep(root.rotStep - 1)

    // ---- the picker ----------------------------------------------------------
    // A small settings button on the card opens it. No window, no timer: the
    // one-second preview of a hovered name is a function of the deck tick, and
    // the picker dims to 0.10 while it runs so the motion shows on the card.
    property bool pickerOpen: false
    property string previewName: ""
    property real previewAt: 0
    // One second, then it ends by itself: the preview is a run, not a state, so
    // pointing at a row cannot leave the panel stuck at 0.10 opacity and a row
    // to row move simply starts the next run.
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
        // Re-hovering the same row restarts it once the previous run finished.
        if (name === root.previewName && root.previewElapsed < 1.0)
            return
        root.previewName = name
        root.previewAt = root.tick
    }

    // The seam runs for a rotation change or for a picker preview, and reads
    // the transition of whichever is driving it.
    readonly property bool seamRunning: root.transitionOn || root.previewOn
    readonly property real seamProgress: root.transitionOn ? root.transitionEased
                                        : (root.previewOn ? root.previewEased : 1.0)
    readonly property string seamName: root.previewOn ? root.previewName : root.rotationTransition

    // Aliases the test reads: at rest the ShaderEffect is hidden, idle cost zero.
    readonly property bool transitionActive: root.transitionOn
    readonly property bool seamVisible: seam.running
    // True only while the seam stack draws. At rest this must be false: a
    // ShaderEffectSource left visible paints a stale texture over the card.
    readonly property bool seamDrawing: seam.drawing
    readonly property Item pipItem: faceNew.pipItem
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
    // Which layer the shader resolves the cell to: "old" | "new" | "none",
    // the same three-way decision as main() in quests-pixels.frag. The picked
    // layer's texcoord wins when it stays inside [0, 1]; when it leaves range
    // the other layer is sampled; with overlapping layers "none" is
    // unreachable - kept as the fallback order's last branch. Coverage is
    // judged at the cell centre, the same arithmetic the shader applies per
    // cell: c = (floor(uv * vec2(cols, rows)) + 0.5) / vec2(cols, rows).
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
    // The texcoord the shader samples for this cell: the picked layer's when
    // it covers, else the other layer's. For a "none" cell it returns the
    // picked layer's failed candidate (outside [0, 1]); nothing is read there.
    function cellSampleCell(cx, cy) {
        var n = root.cellIsNew(cx, cy)
        var own = root.cellTuv(cx, cy, n ? "new" : "old")
        if (root.cellIn01(own))
            return own
        var alt = root.cellTuv(cx, cy, n ? "old" : "new")
        return root.cellIn01(alt) ? alt : own
    }
    // True when either layer covers the cell - cellSource resolved to a real
    // sample. With overlapping layers this is every cell at every step.
    function cellCovered(cx, cy) {
        return root.cellSource(cx, cy) !== "none"
    }

    // ---- the typed name --------------------------------------------------------
    // Character count is a function of the slot clock: 0 when the quest opens,
    // one more every 38 ms, complete at title.length * 0.038 s.
    readonly property string title: root.quest ? String(root.quest.short || root.quest.title || "") : ""
    readonly property int titleLen: root.title.length
    readonly property int typedCount: Math.min(root.titleLen,
                                               Math.floor((root.slotT + 0.000001) / root.typeS))
    // The block cursor blinks at 1 Hz (cursorBlinkS 0.5 s half period) while
    // typing and for 400 ms after the last character, then stays solid.
    readonly property bool cursorBlinking: root.slotT < root.titleLen * root.typeS + root.cursorHoldS
    readonly property bool cursorOn: !root.cursorBlinking || Math.floor(root.rotT / root.cursorBlinkS) % 2 === 0

    // ---- pip breath -------------------------------------------------------------
    // Same 5.5 s breath as the knot mark (r3), a gentle scale on the pip only.
    readonly property real pipBreath: 1.0 + 0.05 * Math.sin(root.rotT * 2 * Math.PI / 5.5)

    // ---- faces -------------------------------------------------------------------
    // faceNew is the live card at rest (seam hidden, zero cost). faceOld only
    // exists for the transition texture: hideSource keeps it off screen always.
    Item {
        id: slot
        anchors.fill: parent
        visible: root.shown

        QuestFace {
            id: faceNew
            anchors.fill: parent
            mode: root.mode
            quest: root.quest
            tag: root.mode === "rotate" ? (root.questIndex + 1) + "/" + root.count
                 : (root.mode === "held" ? "1/1" : "")
            typedChars: root.typedCount
            cursorOn: root.cursorOn
            caretPx: root.caretPx
            caretHeightPx: root.caretHeightPx
            lineP: root.lineP
            paused: root.effPaused && root.shown
            breath: root.pipBreath
            iconsLit: root.pointerInside
        }

        QuestFace {
            id: faceOld
            anchors.fill: parent
            mode: "rotate"
            quest: root.prevQuest
            tag: (root.prevIndex + 1) + "/" + root.count
            typedChars: 1000
            cursorOn: false
            caretPx: root.caretPx
            caretHeightPx: root.caretHeightPx
            lineP: root.lineP
            paused: false
            breath: 1.0
            iconsLit: false
        }

        // The seam: two card textures in, one ShaderEffect out. It owns its own
        // ShaderEffectSources (the old grab frozen, the new one live) so the
        // widget only says which card is old and which is new.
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

        // The picker covers the card, and steps down to 0.10 while a name is
        // previewed so the seam runs in plain sight. Loaded on demand: a closed
        // panel creates no items, so the closed card costs exactly what r4 did.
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
        // shapes. Hidden while the picker is open (its right hand third would
        // land inside the SHUFFLE chip); a tap anywhere the picker does not use
        // closes the panel instead, via the deck's own click catcher below.
        Item {
            id: settingsButton
            x: 368
            y: 0
            width: 22
            height: 20
            visible: !root.pickerOpen
            opacity: root.pointerInside ? 0.95 : 0.62

            Rectangle { x: 2; y: 5; width: 18; height: 1.4; color: Tokens.ice }
            Rectangle { x: 2; y: 12; width: 18; height: 1.4; color: Tokens.ice }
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
    // One quest card: label line, pip, typed title, reason, next step, age
    // token, host chip, the two open icons, the 24 dot clock line. Every
    // coordinate is glyphs.py's compact slot (C_TITLE..C_DOTS), so the rotating
    // view keeps the r3 look.
    component QuestFace: Item {
        id: face

        property var quest: null
        property string mode: "rotate"      // rotate | held | empty
        property string tag: ""
        property int typedChars: 0
        property bool cursorOn: true
        // The caret: a thin line, same height as the text. Set by the widget so
        // the review sheet and the live card come from one number.
        property real caretPx: 2
        property real caretHeightPx: 24
        property real lineP: 0
        property bool paused: false
        property real breath: 1.0
        property bool iconsLit: false

        // r3 palette names (src/glyphs.py): LABEL, DIM, WH over the ICE/ACID/AMB tokens.
        readonly property color cLabel: "#dcebf0"
        readonly property color cDim: "#bcd6e0"
        readonly property color cWh: "#f7fbfd"
        readonly property string st: face.quest ? String(face.quest.state || "parked") : "parked"
        readonly property color pipCol: face.st === "active" ? Tokens.acid
                                       : face.st === "blocked" ? Tokens.amber
                                       : face.st === "done" ? face.cWh : Tokens.ice
        readonly property string titleText: face.quest
                ? String(face.quest.short || face.quest.title || "") : ""
        readonly property int lastH: face.quest && face.quest.last_h !== undefined
                ? Number(face.quest.last_h) : 0
        readonly property string ageText: face.lastH < 48
                ? Math.round(face.lastH) + "h" : Math.round(face.lastH / 24) + "d"
        // r3 age bands: monotone cooling, thresholds in hours.
        readonly property color ageCol: face.lastH <= 6 ? Tokens.ice
                                       : face.lastH <= 48 ? Tokens.ice
                                       : face.lastH <= 168 ? "#9ec6d2" : face.cDim
        readonly property real ageOp: face.lastH <= 6 ? 0.95
                                     : face.lastH <= 48 ? 0.62
                                     : face.lastH <= 168 ? 0.42 : 0.28
        readonly property Item pipItem: pip
        // The caret item itself, so the test can assert its weight and height
        // instead of trusting a number in a comment.
        readonly property Item caretItem: caret

        FontMetrics { id: fm30; font.family: Tokens.fontFamily; font.pixelSize: 30; font.weight: Tokens.weightMedium }
        FontMetrics { id: fm18; font.family: Tokens.fontFamily; font.pixelSize: 18; font.weight: Tokens.weightMedium }
        FontMetrics { id: fm17; font.family: Tokens.fontFamily; font.pixelSize: 17; font.weight: Tokens.weightMedium }
        FontMetrics { id: fm16; font.family: Tokens.fontFamily; font.pixelSize: 16; font.weight: Tokens.weightBold }

        // ---- label line ---------------------------------------------------------
        Text {
            x: 0
            y: 0
            text: "QUESTS" + (face.tag !== "" ? "  " + face.tag : "")
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightBold
            font.letterSpacing: 16 * 0.26
        }

        // Mode toggle glyph: a ring and a core is the rotation (r3 toggle_icon).
        Item {
            x: 400
            y: 2
            width: 16
            height: 16
            opacity: 0.62
            Rectangle {
                anchors.centerIn: parent
                width: 10.8
                height: 10.8
                radius: 5.4
                color: "transparent"
                border.color: Tokens.ice
                border.width: 1.3
            }
            Rectangle {
                anchors.centerIn: parent
                width: 4
                height: 4
                radius: 2
                color: Tokens.ice
            }
        }

        // ---- empty: the hollow pin and two short lines ------------------------------
        Shape {
            visible: face.mode === "empty"
            x: 15
            y: 26
            width: 18
            height: 27
            ShapePath {
                strokeColor: Tokens.ice
                strokeWidth: 1.4
                fillColor: "transparent"
                PathSvg {
                    path: "M9 27C5.94 20.16 0 15.84 0 9A9 9 0 1 1 18 9C18 15.84 12.06 20.16 9 27Z"
                }
            }
        }
        Text {
            visible: face.mode === "empty"
            x: 56
            y: 52 - fm30.ascent
            text: "nothing tracked"
            color: face.cWh
            font.family: Tokens.fontFamily
            font.pixelSize: 30
            font.weight: Tokens.weightMedium
            font.letterSpacing: 0.3
        }
        Text {
            visible: face.mode === "empty"
            x: 56
            y: 78 - fm17.ascent
            text: "pin a quest from the list to start the rotation"
            color: face.cLabel
            opacity: 0.84
            font.family: Tokens.fontFamily
            font.pixelSize: 17
            font.weight: Tokens.weightMedium
        }

        // ---- pip: the SHAPE is the state, colour only supports it ---------------------
        // r3 pip() at (24, 40) scale 1.7. The breath is the knot's 5.5 s.
        Item {
            id: pip
            x: 24
            y: 40
            visible: face.mode !== "empty"
            transform: Scale {
                origin.x: 0
                origin.y: 0
                xScale: face.breath
                yScale: face.breath
            }

            // active: core and a trail falling away (the comet)
            Rectangle { visible: face.st === "active"; width: 15.6; height: 15.6; radius: 7.8; x: -7.8; y: -7.8; color: face.pipCol }
            Rectangle { visible: face.st === "active"; width: 10.2; height: 10.2; radius: 5.1; x: 17 - 5.1; y: -5.1; opacity: 0.62; color: face.pipCol }
            Rectangle { visible: face.st === "active"; width: 7.14; height: 7.14; radius: 3.57; x: 30.6 - 3.57; y: -3.57; opacity: 0.38; color: face.pipCol }

            // blocked: core plus a stop pair set off the axis
            Rectangle { visible: face.st === "blocked"; width: 15; height: 15; radius: 7.5; x: -7.5; y: -7.5; color: face.pipCol }
            Rectangle { visible: face.st === "blocked"; width: 7.8; height: 7.8; radius: 3.9; x: 20.4 - 3.9; y: -10.2 - 3.9; opacity: 0.85; color: face.pipCol }
            Rectangle { visible: face.st === "blocked"; width: 7.8; height: 7.8; radius: 3.9; x: 20.4 - 3.9; y: 10.2 - 3.9; opacity: 0.85; color: face.pipCol }
            Rectangle { visible: face.st === "blocked"; width: 6.1; height: 6.1; radius: 3.05; x: 35.7 - 3.05; y: -3.05; opacity: 0.30; color: face.pipCol }

            // stalled: core with a hole, the trail given up
            Rectangle { visible: face.st === "stalled"; width: 12.6; height: 12.6; radius: 6.3; x: -6.3; y: -6.3; color: "transparent"; border.color: face.pipCol; border.width: 1.7; opacity: 0.85 }
            Rectangle { visible: face.st === "stalled"; width: 7.14; height: 7.14; radius: 3.57; x: 28.9 - 3.57; y: -3.57; opacity: 0.32; color: face.pipCol }

            // parked: two flat dots, no core
            Rectangle { visible: face.st === "parked"; width: 8.84; height: 8.84; radius: 4.42; x: -4.42; y: -4.42; opacity: 0.55; color: face.pipCol }
            Rectangle { visible: face.st === "parked"; width: 8.84; height: 8.84; radius: 4.42; x: 15.3 - 4.42; y: -4.42; opacity: 0.30; color: face.pipCol }

            // done: the comet at rest
            Rectangle { visible: face.st === "done"; width: 13.6; height: 13.6; radius: 6.8; x: -6.8; y: -6.8; opacity: 0.85; color: face.pipCol }
            Rectangle { visible: face.st === "done"; width: 8.84; height: 8.84; radius: 4.42; x: 15.3 - 4.42; y: -4.42; opacity: 0.55; color: face.pipCol }
            Rectangle { visible: face.st === "done"; width: 7.48; height: 7.48; radius: 3.74; x: 28.9 - 3.74; y: -3.74; opacity: 0.40; color: face.pipCol }
        }

        // ---- the name does not fade: it types, then the block cursor stops blinking ----
        Row {
            x: 56
            y: 52 - fm30.ascent
            visible: face.mode !== "empty"
            spacing: 2
            Text {
                text: face.titleText.substring(0, face.typedChars)
                color: face.cWh
                font.family: Tokens.fontFamily
                font.pixelSize: 30
                font.weight: Tokens.weightMedium
                font.letterSpacing: 0.3
            }
            // The caret: a thin line, as tall as the type, steady after the last
            // character. 2 px is the default; the r4 14 x 32 block is gone.
            Rectangle {
                id: caret
                visible: face.mode !== "empty" && face.titleText.length > 0 && face.cursorOn
                width: face.caretPx
                height: face.caretHeightPx
                radius: 0
                color: Tokens.ice
                opacity: 0.9
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        // ---- age token: 1h 11h 4d 6d, quiet, right aligned, cooling --------------------
        Text {
            visible: face.mode !== "empty"
            anchors.right: parent.right
            anchors.rightMargin: 8
            y: 52 - fm18.ascent
            text: face.ageText
            color: face.ageCol
            opacity: face.ageOp
            font.family: Tokens.fontFamily
            font.pixelSize: 18
            font.weight: Tokens.weightMedium
            font.letterSpacing: 0.36
            horizontalAlignment: Text.AlignRight
        }

        // ---- the state reason in plain words ------------------------------------------
        Text {
            visible: face.mode !== "empty"
            x: 56
            y: 78 - fm17.ascent
            width: 305
            elide: Text.ElideRight
            text: face.quest ? String(face.quest.reason || "") : ""
            color: face.cLabel
            opacity: 0.84
            font.family: Tokens.fontFamily
            font.pixelSize: 17
            font.weight: Tokens.weightMedium
        }

        // ---- the next step -------------------------------------------------------------
        Text {
            visible: face.mode !== "empty"
            x: 56
            y: 106 - fm16.ascent
            text: "NEXT"
            color: face.cDim
            opacity: 0.72
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightBold
            font.letterSpacing: 16 * 0.20
        }
        Text {
            visible: face.mode !== "empty"
            x: 113
            y: 106 - fm17.ascent
            width: 236
            elide: Text.ElideRight
            text: face.quest ? String(face.quest.next || "") : ""
            color: face.cLabel
            opacity: 0.86
            font.family: Tokens.fontFamily
            font.pixelSize: 17
            font.weight: Tokens.weightMedium
        }

        // ---- host chip: a small ice dot and the uppercased host -------------------------
        Row {
            visible: face.mode !== "empty"
            anchors.right: parent.right
            anchors.rightMargin: 8
            y: 78 - fm16.ascent - 2
            spacing: 7
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 6
                height: 6
                radius: 3
                color: Tokens.ice
                opacity: 0.8
            }
            Text {
                text: face.quest ? String(face.quest.host || "").toUpperCase() : ""
                color: face.cLabel
                opacity: 0.9
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightBold
                font.letterSpacing: 16 * 0.18
            }
        }

        // ---- the two open icons: devin and hermes pack glyphs, lit on their own hover ---
        Item {
            visible: face.mode !== "empty"
            x: 356
            y: 114
            width: 46
            height: 20
            opacity: 0.5 + 0.5 * (face.iconsLit ? 1 : 0)

            // devin: the D with its cut, one path on OddEven fill
            Item {
                width: 20
                height: 20
                scale: 20.0 / 24.0
                transformOrigin: Item.TopLeft
                Shape {
                    anchors.fill: parent
                    ShapePath {
                        fillColor: Tokens.ice
                        strokeColor: "transparent"
                        fillRule: ShapePath.OddEvenFill
                        PathSvg {
                            path: "M4.2 4.4h6.6a7.6 7.6 0 0 1 0 15.2H4.2zM8.2 8.2v7.6h2.6a3.8 3.8 0 0 0 0-7.6z"
                        }
                    }
                }
            }

            // hermes: two upright bars and the diagonal stroke
            Item {
                x: 26
                width: 20
                height: 20
                scale: 20.0 / 24.0
                transformOrigin: Item.TopLeft
                Rectangle { x: 3.8; y: 3.2; width: 4.2; height: 17.6; radius: 2.1; color: Tokens.ice }
                Rectangle { x: 16; y: 3.2; width: 4.2; height: 17.6; radius: 2.1; color: Tokens.ice }
                Shape {
                    anchors.fill: parent
                    ShapePath {
                        strokeColor: Tokens.ice
                        strokeWidth: 1
                        fillColor: "transparent"
                        PathSvg { path: "M7 14.6L17 8.6V12.6L7 18.6z" }
                    }
                }
            }
        }

        // ---- the 24 dot line: the 45 s clock. One dot is 1.875 s. ------------------------
        Item {
            id: dotline
            visible: face.mode === "rotate"
            y: 136
            opacity: face.paused ? 0.34 : 1.0

            Repeater {
                model: 24
                delegate: Item {
                    required property int index
                    readonly property real lit: face.lineP * 23
                    // spent dot, the ringed one under the clock, or a dot still to come
                    readonly property int kind: index <= Math.floor(lit) ? 2
                                                : (index - 1 < lit ? 1 : 0)
                    x: 24 + index * (372.0 / 23.0) - 6
                    width: 12
                    height: 12
                    Rectangle {
                        visible: parent.kind === 1
                        anchors.centerIn: parent
                        width: 10
                        height: 10
                        radius: 5
                        color: "transparent"
                        border.color: Tokens.ice
                        border.width: 1
                        opacity: 0.40
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.kind === 1 ? 5.2 : (parent.kind === 2 ? 4.8 : 3.6)
                        height: width
                        radius: width / 2
                        color: Tokens.ice
                        opacity: parent.kind === 1 ? 0.95 : (parent.kind === 2 ? 0.85 : 0.18)
                    }
                }
            }
        }

        // PAUSED or HELD sits where the line would be, so nothing moves to make room.
        Text {
            visible: face.mode === "rotate" && face.paused
            anchors.right: parent.right
            anchors.rightMargin: 24
            y: 128 - fm16.ascent
            text: "PAUSED"
            color: face.cDim
            opacity: 0.5
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightBold
            font.letterSpacing: 16 * 0.20
        }
        Text {
            visible: face.mode === "held"
            anchors.right: parent.right
            anchors.rightMargin: 24
            y: 128 - fm16.ascent
            text: "HELD"
            color: Tokens.textLabel
            opacity: 0.8
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightBold
            font.letterSpacing: 16 * 0.20
        }
    }
}
