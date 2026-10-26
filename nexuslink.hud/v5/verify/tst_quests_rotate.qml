import QtCore
import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_quests_rotate.qml - the v5 rotating quest view, fake clock only.
//
// Drives QuestsWidget by writing `tick` by hand; nothing here waits on wall
// time for behaviour. Proves:
//   1. rotation: A at 0, still A at 44.9, B at 45.0, C at 90.0, wraps to A at
//      135.0 on a 3 quest pool (QUEST_ROTATE_S = 45, pool order)
//   2. the name types: 0 characters at the open, monotone growth at 38 ms per
//      character, complete by title.length * 0.038 s plus a frame
//   3. the pixel transition: eased progress 0 at the change frame, monotone, 1
//      at 900 ms, crossing the middle inside 0.35..0.65 of the eased span, and
//      every cell decision binary (old xor new, never a blend)
//   4. reduced motion: instant swap at the change frame, rotation still steps
//   5. nothing runs at rest: the closed view freezes progress and character
//      count, and no QQuickTimer or running animation is under the widget
//   6. seam coverage: the layers overlap, so every cell resolves to a real
//      layer sample at every eased step - picked layer, else the other
//      layer, else none (none asserted 0); the fallback is still exercised
//      by the fringe where one side has left
//
// Measurements printed for the report: per transition cost over N runs and the
// cell count, and the idle numbers over 300 ticks.
//
// Run:  tools/mac/run-qml-tests.sh tst_quests_rotate
TestCase {
    id: test
    name: "QuestsRotate"
    when: windowShown
    width: 520
    height: 240

    property var fixture: null
    property var pool3: null
    property var pool4: null

    Window {
        id: win
        width: 520
        height: 240
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        Rectangle { anchors.fill: parent; color: Tokens.field }

        QuestsWidget {
            id: quests
            x: 40
            y: 40
            tick: 0
        }
    }

    function trackedList(n) {
        var out = []
        for (var i = 0; i < fixture.quests.length; i++)
            if (fixture.quests[i].tracked !== false)
                out.push(fixture.quests[i])
        return out.slice(0, n)
    }

    function init() {
        if (fixture === null) {
            var x = new XMLHttpRequest()
            x.open("GET", Qt.resolvedUrl("fixtures/quests-pool.json"), false)
            x.send()
            fixture = JSON.parse(x.responseText)
            pool3 = trackedList(3)
            pool4 = trackedList(4)
        }
        quests.reducedMotion = false
        quests.paused = false
        quests.shown = true
        quests.pool = pool3
        quests.tick = 0
    }

    // Reachable object graph under the widget: children, resources and the
    // ShaderEffect sources (ShaderEffectSource items sit in the same lists).
    function scanIdle(root) {
        var bad = []
        var seen = []
        var stack = [root]
        while (stack.length > 0) {
            var o = stack.pop()
            if (!o || typeof o !== "object" || seen.indexOf(o) >= 0)
                continue
            seen.push(o)
            var s = ""
            try { s = String(o) } catch (e) { s = "" }
            if (s.indexOf("QQuickTimer") === 0)
                bad.push("timer: " + s)
            if (o.running === true && (s.indexOf("Animation") >= 0 || s.indexOf("Timer") >= 0))
                bad.push("running: " + s)
            var lists = [o.data, o.children, o.resources]
            for (var li = 0; li < lists.length; li++) {
                var l = lists[li]
                if (l && l.length !== undefined)
                    for (var i = 0; i < l.length; i++)
                        stack.push(l[i])
            }
        }
        return bad
    }

    function newCells() {
        var n = 0
        for (var c = 0; c < quests.cellCols; c++)
            for (var r = 0; r < quests.cellRows; r++)
                if (quests.cellIsNew(c, r))
                    n++
        return n
    }

    function test_01_rotation_45s_pool_order() {
        compare(quests.count, 3)
        compare(quests.mode, "rotate")
        quests.tick = 0
        compare(quests.questIndex, 0)
        compare(quests.quest.id, "hud-knot-m1")
        quests.tick = 44.9
        compare(quests.questIndex, 0, "still A one frame before the boundary")
        quests.tick = 45.0
        compare(quests.questIndex, 1)
        compare(quests.quest.id, "crew-v2")
        quests.tick = 90.0
        compare(quests.questIndex, 2)
        compare(quests.quest.id, "vari8-verify")
        quests.tick = 135.0
        compare(quests.questIndex, 0)
        compare(quests.quest.id, "hud-knot-m1", "wraps to A")
    }

    function test_02_title_types_at_38ms() {
        quests.tick = 45.0
        compare(quests.quest.id, "crew-v2")
        compare(quests.typedCount, 0, "0 characters when the quest opens")

        var len = quests.titleLen            // "Crew v2" = 7
        compare(len, 7)

        // monotone growth, one more character every 38 ms of the slot clock
        var prev = 0
        for (var s = 0; s <= 30; s++) {
            quests.tick = 45.0 + s * 0.012
            var c = quests.typedCount
            verify(c >= prev, "character count is monotone: " + prev + " -> " + c)
            verify(c <= len, "never past the title length")
            prev = c
        }

        // exactly one character per 38 ms step, final character included
        quests.tick = 45.0 + 0.038
        compare(quests.typedCount, 1)
        quests.tick = 45.0 + 3 * 0.038
        compare(quests.typedCount, 3)
        quests.tick = 45.0 + len * 0.038
        compare(quests.typedCount, len, "complete at title.length * 0.038 s")

        // and still complete one frame (1/24 s) later
        quests.tick = 45.0 + len * 0.038 + 1.0 / 24.0
        compare(quests.typedCount, len)

        // the block cursor blinks through the type and the 400 ms tail, then
        // stops (and stays solid, so cursorOn is true while blinking is false)
        quests.tick = 45.0 + len * 0.038 + 0.2
        compare(quests.cursorBlinking, true, "still blinking inside the 400 ms tail")
        quests.tick = 45.0 + len * 0.038 + 0.45
        compare(quests.cursorBlinking, false, "blinking stopped 400 ms after the last char")
        compare(quests.cursorOn, true, "cursor stays solid")
    }

    function test_03_pixel_transition_binary_cells() {
        quests.tick = 45.0
        compare(quests.transitionActive, true)
        verify(quests.transitionLinear < 0.001, "progress is 0 at the change frame")
        verify(quests.transitionEased < 0.01)
        compare(quests.seamVisible, true)
        compare(newCells(), 0, "every cell old at progress 0")

        // eased progress is monotone over the 900 ms window and crosses the
        // middle inside 0.35..0.65 of the linear span (the bezier is symmetric,
        // the linear midpoint is not)
        var prev = -1
        var cross = -1
        for (var s = 0; s <= 30; s++) {
            var off = s * 0.03
            quests.tick = 45.0 + off
            var e = quests.transitionEased
            verify(e >= prev - 0.000001, "eased progress monotone: " + prev + " -> " + e)
            verify(e >= 0 && e <= 1)
            if (cross < 0 && e >= 0.5)
                cross = off
            prev = e
        }
        verify(cross >= 0, "eased progress crosses the middle")
        verify(cross / 0.9 >= 0.35 && cross / 0.9 <= 0.65,
               "cross at linear " + cross + " s, span fraction " + (cross / 0.9))

        quests.tick = 45.0 + 0.9
        compare(quests.transitionLinear, 1.0, "progress is 1 at 900 ms")
        verify(quests.transitionEased > 0.999)
        compare(quests.transitionActive, false, "seam hidden again at rest")
        compare(quests.seamVisible, false)
        compare(newCells(), quests.cellTotal, "every cell new at progress 1")

        // every cell decision is binary and the new set only grows with progress
        var prevCount = -1
        var bools = true
        var counts = []
        for (var f = 0; f <= 10; f++) {
            quests.tick = 45.0 + f * 0.09
            var n = 0
            for (var c = 0; c < quests.cellCols; c++) {
                for (var r = 0; r < quests.cellRows; r++) {
                    var v = quests.cellIsNew(c, r)
                    if (v !== true && v !== false)
                        bools = false
                    if (v)
                        n++
                }
            }
            verify(n >= prevCount, "new cell count monotone: " + prevCount + " -> " + n)
            prevCount = n
            counts.push(n)
        }
        verify(bools, "every cell decision is strictly boolean")
        console.log("QUESTS cells: " + quests.cellCols + " x " + quests.cellRows
                    + " = " + quests.cellTotal + ", new counts over 11 frames: "
                    + counts.join(" "))
    }

    function test_04_reduced_motion_instant_swap() {
        quests.reducedMotion = true
        quests.tick = 44.9
        compare(quests.questIndex, 0)
        quests.tick = 45.0
        compare(quests.questIndex, 1, "rotation still advances")
        compare(quests.transitionActive, false, "no pixel dissolve")
        compare(quests.transitionEased, 1.0, "swap is instant at the change frame")
        compare(quests.seamVisible, false)
        quests.tick = 90.0
        compare(quests.questIndex, 2)
        compare(quests.transitionActive, false)
        quests.reducedMotion = false
    }

    function test_05_closed_freezes_clock_and_nothing_runs() {
        // mid transition and mid typing, then close the view
        quests.tick = 45.4
        verify(quests.transitionLinear < 1.0)
        quests.shown = false
        var lin = quests.transitionLinear
        var eased = quests.transitionEased
        var chars = quests.typedCount
        var rt = quests.rotT
        var idx = quests.questIndex

        // advancing nothing keeps everything frozen; tick writes cannot move it
        for (var i = 0; i < 60; i++)
            quests.tick = 45.4 + i * 0.25
        compare(quests.transitionLinear, lin, "transition progress frozen")
        compare(quests.transitionEased, eased)
        compare(quests.typedCount, chars, "character count frozen")
        compare(quests.rotT, rt, "the rotation clock itself is frozen")
        compare(quests.questIndex, idx)
        compare(quests.transitionActive, false, "hidden widget runs no seam")

        var bad = scanIdle(quests)
        compare(bad.length, 0, "no QQuickTimer, no running animation: " + bad.join(", "))

        // reopen: the clock comes back where it left, not at wall time
        quests.shown = true
        compare(quests.rotT, rt, "rotation resumes from the frozen value")
        quests.tick += 1.0
        verify(Math.abs(quests.rotT - (rt + 1.0)) < 0.000001,
               "then keeps ticking from there: " + quests.rotT)
    }

    function test_06_transition_cost_measurement() {
        // Cost of one transition's cell work: 23 frames of eased progress and a
        // full 52 x 19 binary cell scan each frame. The shader does the same
        // decision on the GPU; this measures the model side the test drives.
        var N = 40
        var t0 = Date.now()
        for (var run = 0; run < N; run++) {
            for (var s = 0; s <= 22; s++) {
                quests.tick = 45.0 + s * (0.9 / 22)
                var e = quests.transitionEased
                var n = newCells()
            }
        }
        var ms = (Date.now() - t0) / N
        console.log("QUESTS transition cost: " + ms.toFixed(2)
                    + " ms per transition over " + N + " runs (23 frames x "
                    + quests.cellTotal + " cell decisions)")
        compare(quests.cellTotal, 988)
        quests.tick = 45.95
        compare(quests.transitionActive, false)
    }

    function test_07_idle_300_ticks() {
        // at rest: typing done, seam hidden. 300 ticks must not move progress
        // or the character count, and no animation may be running.
        quests.tick = 47.0
        compare(quests.transitionActive, false)
        compare(quests.seamVisible, false)
        var e0 = quests.transitionEased
        var c0 = quests.typedCount
        var rt0 = quests.rotT
        for (var i = 0; i < 300; i++) {
            quests.tick += 1.0 / 24.0
            verify(quests.transitionEased === e0, "progress frozen at rest")
            verify(quests.typedCount === c0, "character count frozen at rest")
        }
        var bad = scanIdle(quests)
        compare(bad.length, 0, "no running animation over 300 ticks: " + bad.join(", "))
        console.log("QUESTS idle: 300 ticks, eased=" + e0 + " chars=" + c0
                    + " frozen, running animations 0, rotT advanced "
                    + (quests.rotT - rt0).toFixed(2) + " s on the deck clock")
    }

    function test_10_seam_coverage() {
        // The seam's coverage rule, mirrored 1:1 from the shader: the picked
        // layer's texcoord wins when it stays inside [0, 1], else the OTHER
        // layer is sampled, else vec4(0.0) - unreachable now that the layers
        // overlap, kept as the fallback order's last branch. Sweeps eased
        // 0..1 in 21 steps over all 52 x 19 cells:
        //   - "none" is 0 at every eased step, both ends and everywhere
        //     between: both layers cover the whole card for the whole sweep
        //   - the other-layer fallback still resolves the thin fringe where
        //     one side has left: a 0 there means the seam stopped falling
        //     back (or the layers stopped overlapping)
        // rotT is tick minus the paused time the earlier cases left behind,
        // so aim at the rotation window through the offset, not at tick.
        var off = quests.tick - quests.rotT
        var nones = []
        var fbs = []
        var maxFb = 0
        for (var s = 0; s <= 20; s++) {
            quests.tick = off + 45.0 + s * (0.9 / 20)
            var none = 0
            var fb = 0
            for (var c = 0; c < quests.cellCols; c++) {
                for (var r = 0; r < quests.cellRows; r++) {
                    var src = quests.cellSource(c, r)
                    if (src === "none")
                        none++
                    else if (src !== (quests.cellIsNew(c, r) ? "new" : "old"))
                        fb++
                }
            }
            nones.push(none)
            fbs.push(fb)
            if (fb > maxFb)
                maxFb = fb
            compare(none, 0, "no cell resolves to none at eased step " + s)
        }
        console.log("QUESTS coverage: none cells per step (" + quests.cellTotal
                    + " cells): " + nones.join(" "))
        console.log("QUESTS coverage: fallback cells per step: " + fbs.join(" "))
        verify(maxFb > 0, "the fallback resolves cells during the sweep (peak "
               + maxFb + ")")
        quests.tick = off
    }

    function test_12_mask_decides() {
        // With overlapping layers the mask decides each cell: inverting it
        // must change the resolved source of most of the grid at every
        // sampled eased value. The shipped geometry failed this at 0 of
        // 64680 px - coverage picked the layer, the mask was decoration.
        // The delta here is cells whose resolved source flips under an
        // inverted mask; the fringe keeps its one valid layer either way.
        // Also reports the worst per-column flip count per 24 Hz tick, the
        // scattered field's reason to exist (was 19 of 19 whole columns).
        var off = quests.tick - quests.rotT
        var targets = [0.05, 0.25, 0.5, 0.75, 0.95]
        for (var k = 0; k < targets.length; k++) {
            var lo = 0, hi = 1
            for (var i = 0; i < 40; i++) {
                var mid = (lo + hi) / 2
                if (quests.bezierY(mid) < targets[k]) lo = mid; else hi = mid
            }
            quests.tick = off + 45.0 + ((lo + hi) / 2) * 0.9
            var nMask = 0, oMask = 0, none = 0, delta = 0
            for (var c = 0; c < quests.cellCols; c++) {
                for (var r = 0; r < quests.cellRows; r++) {
                    var n = quests.cellIsNew(c, r)
                    var src = quests.cellSourceMask(c, r, n)
                    var inv = quests.cellSourceMask(c, r, !n)
                    if (n)
                        nMask++
                    else
                        oMask++
                    if (src === "none")
                        none++
                    if (src !== inv)
                        delta++
                }
            }
            console.log("QUESTS mask e=" + targets[k].toFixed(2)
                        + " new=" + nMask + " old=" + oMask + " none=" + none
                        + " invDelta=" + delta + "/" + quests.cellTotal)
            compare(none, 0, "no cell resolves to none at e=" + targets[k])
            verify(delta > quests.cellTotal / 2,
                   "inverting the mask changes most of the grid at e=" + targets[k])
        }
        // worst per-column flips between consecutive 24 Hz ticks over the
        // sweep: a cell flips in a tick when its threshold lands inside the
        // tick's eased interval
        var worst = 0
        var prevE = 0
        for (var f = 1; f <= 22; f++) {
            quests.tick = off + 45.0 + f / 24.0
            var e = quests.transitionEased
            var perCol = []
            for (var c2 = 0; c2 < quests.cellCols; c2++)
                perCol.push(0)
            for (c2 = 0; c2 < quests.cellCols; c2++) {
                for (var r2 = 0; r2 < quests.cellRows; r2++) {
                    var th = quests.cellThreshold(c2, r2)
                    if (prevE < th && th <= e)
                        perCol[c2]++
                }
            }
            for (c2 = 0; c2 < quests.cellCols; c2++)
                if (perCol[c2] > worst)
                    worst = perCol[c2]
            prevE = e
        }
        console.log("QUESTS mask worst column flips per tick: " + worst
                    + " of " + quests.cellRows + " (was 19 of 19 before the scatter)")
        verify(worst <= 10, "no whole-column flip at 24 Hz: worst " + worst)
        quests.tick = off
    }

    function test_13_shader_matches_mirror() {
        // This host draws no ShaderEffect (software backend, grabToImage
        // returns nothing under rhi), so the shader gate is a source
        // assertion - and it reads the CODE, not the file: every // comment
        // is stripped before matching, so a mutant that deletes code but
        // keeps the prose still fails. The cell index and centre, the
        // vec4(0.0) wall, the own-then-other sample order and the scattered
        // threshold field must all be present as code lines, and the scatter
        // is 0.75 on both sides so the shader and the mirror cannot drift.
        // It is honest about being a source read, not a render check.
        //
        // Test seam, not shipped behaviour: when the file
        // <temp>/quests-pixels-frag-src exists it names the frag to check,
        // so a scratch harness can point this test at a mutated copy outside
        // the repo. Absent or empty, the committed shader is checked. (QML
        // exposes no env read on Qt 6.12, so the seam is a redirect file,
        // not an environment variable - QT_QUESTS_FRAG in spirit.)
        var frag = Qt.resolvedUrl("../live/shaders/quests-pixels.frag")
        var rx = new XMLHttpRequest()
        rx.open("GET", StandardPaths.standardLocations(StandardPaths.TempLocation)[0]
                + "/quests-pixels-frag-src", false)
        rx.send()
        if (rx.status === 200 && rx.responseText.trim().length > 0) {
            frag = rx.responseText.trim()
            if (frag.indexOf("file://") !== 0)
                frag = "file://" + frag
        }
        var x = new XMLHttpRequest()
        x.open("GET", frag, false)
        x.send()
        verify(x.responseText.length > 0, "shader source readable: " + frag)

        // Comments are not code: cut // to end of line on every line,
        // collapse whitespace, drop blanks - then match whole code lines.
        function codeLines(text) {
            var out = []
            var rows = text.split("\n")
            for (var i = 0; i < rows.length; i++) {
                var cut = rows[i].indexOf("//")
                var l = cut >= 0 ? rows[i].substr(0, cut) : rows[i]
                l = l.replace(/\s+/g, " ").replace(/^ | $/g, "")
                if (l.length > 0)
                    out.push(l)
            }
            return out
        }

        var code = codeLines(x.responseText)
        var body = "\n" + code.join("\n") + "\n"
        verify(body.indexOf("\nvec2 cell = floor(uv * vec2(cols, rows));\n") >= 0,
               "cells index by uv * vec2(cols, rows) in code")
        verify(body.indexOf(
                   "\nvec2 c = (floor(uv * vec2(cols, rows)) + 0.5) / vec2(cols, rows);\n") >= 0,
               "decisions evaluate at the cell centre in code")
        verify(body.indexOf("\nvec2 tNew = vec2(c.x - slide.y / size.x, c.y);\n") >= 0
               && body.indexOf("\nvec2 tOld = vec2(c.x - slide.x / size.x, c.y);\n") >= 0,
               "both layer texcoords derive from the cell centre")
        verify(body.indexOf("\nvec4 col = vec4(0.0);\n") >= 0,
               "the vec4(0.0) wall exists in code")
        verify(body.indexOf(
                   "\nif (in01(tNew))\ncol = texture(srcNew, tNew);\n"
                   + "else if (in01(tOld))\ncol = texture(srcOld, tOld);\n") >= 0,
               "new cells sample own layer, then the old layer, in code")
        verify(body.indexOf(
                   "\nif (in01(tOld))\ncol = texture(srcOld, tOld);\n"
                   + "else if (in01(tNew))\ncol = texture(srcNew, tNew);\n") >= 0,
               "old cells sample own layer, then the new layer, in code")
        verify(body.indexOf("clamp(") < 0, "no texcoord clamp in the shader")
        // the threshold field, term for term: same expression in the shader
        // source and in the QML mirror's cellThreshold
        verify(body.indexOf(
                   "\nfloat th = (1.0 - 0.75) * (cell.x / cols) + 0.75 * h;\n") >= 0,
               "shader threshold is the scattered field, literal 0.75")
        verify(body.indexOf(
                   "\nfloat h = fract((cell.x * 7.0 + cell.y * 13.0 + seed * 31.0) * 0.618034);\n")
               >= 0,
               "shader hash matches the mirror hash")
        verify(body.indexOf("\nbool isNew = p >= th;\n") >= 0,
               "the cell decision is p >= th in code")

        compare(quests.cellScatter, 0.75, "QML cellScatter property is 0.75")
        var qx = new XMLHttpRequest()
        qx.open("GET", Qt.resolvedUrl("../live/QuestsWidget.qml"), false)
        qx.send()
        var qcode = codeLines(qx.responseText).join("\n")
        verify(qcode.indexOf("readonly property real cellScatter: 0.75") >= 0,
               "QML declares cellScatter: 0.75")
        verify(qcode.indexOf(
                   "return (1 - root.cellScatter) * (cx / root.cellCols) + root.cellScatter * h")
               >= 0,
               "QML cellThreshold holds the same scattered field")
        verify(qcode.indexOf("progress: root.seamProgress") >= 0,
               "the seam is fed the eased progress")
        var tc = new XMLHttpRequest()
        tc.open("GET", Qt.resolvedUrl("../live/QuestsTransition.qml"), false)
        tc.send()
        var tcode = codeLines(tc.responseText).join("\n")
        verify(tcode.indexOf("property real progress: root.progress") >= 0,
               "the shader's progress uniform is fed the seam's progress")
        verify(tcode.indexOf('readonly property string shaderName: "gltr/" + root.transition') >= 0,
               "every selectable name resolves into the gltr set, no legacy alias")
        var h = (5 * 7 + 3 * 13 + quests.seed * 31) * 0.618034
        h = h - Math.floor(h)
        var thQml = (1 - quests.cellScatter) * (5 / quests.cellCols) + quests.cellScatter * h
        verify(Math.abs(thQml - quests.cellThreshold(5, 3)) < 1e-9,
               "cellThreshold evaluates the field term for term")
    }

    function test_11_pip_shape_per_state() {
        // The shape IS the state (hud-candidates/quests-r3/SPEC.md): core plus
        // a falling trail is active, core plus a stop pair off the axis is
        // blocked, the core drawn as a ring is stalled, two flat dots is
        // parked, and the comet at rest is done. One tracked quest per state
        // on the pool, then count the pip's visible children -- the shapes
        // themselves, so a dead binding lands here, not in a screenshot.
        var expect = { "active": 3, "blocked": 4, "stalled": 2, "parked": 2,
                       "done": 3, "queued": 0 }
        var base = fixture.quests[0]
        for (var st in expect) {
            var q = {}
            for (var k in base)
                q[k] = base[k]
            q.state = st
            quests.pool = [q]
            compare(quests.count, 1)
            var pip = quests.pipItem
            verify(pip !== null, "pip item is exposed")
            var n = 0
            for (var i = 0; i < pip.children.length; i++)
                if (pip.children[i].visible)
                    n++
            compare(n, expect[st],
                    "state " + st + " draws " + expect[st] + " shapes, got " + n)
        }
    }
}
