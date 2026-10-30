import QtCore
import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_quests_rotate.qml - the live quest card: rotation, typing, the pixel
// seam and its coverage, fake clock only.
//
// Card QUESTS-LIVE replaced the r6 deck clock with ONE 45 s rotation Timer, so
// the cases that used to write `tick = 45.0` now fire the timer's own step
// function (stepTo) and then place the tick inside the slot. Nothing here waits
// on wall time for behaviour. Proves:
//   1. rotation: A, B, C in the ops order (QUESTS-OPS part B1: priority rank,
//      then blocked/running/waiting, then the longest wait first - the three
//      fixture rows are all running, so the oldest leads), one step per
//      timer fire, wrap at the end of the pool, and the timer's interval is
//      45 s
//   2. the name types: 0 characters at the open, monotone growth at 38 ms per
//      character, complete by title.length * 0.038 s
//   3. the pixel transition: eased progress 0 at the change frame, monotone, 1
//      at 900 ms, crossing the middle inside 0.35..0.65 of the eased span, and
//      every cell decision binary (old xor new, never a blend)
//   4. reduced motion: instant swap at the change frame, rotation still steps
//   5. nothing runs at rest: the only timer is the rotation one, it is not
//      running while the card is paused or the deck is not live, and the seam
//      stays hidden
//   6. seam coverage: the layers overlap, so every cell resolves to a real
//      layer sample at every eased step (none asserted 0)
//   7. the state bar: acid running, amber blocked, ice waiting, grey idle, and
//      no round item anywhere in the card
//
// Measurements printed for the report: per transition cost over N runs and the
// cell count.
//
// Run:  tools/mac/run-qml-tests.sh tst_quests_rotate
TestCase {
    id: test
    name: "QuestsRotate"
    when: windowShown
    width: 520
    height: 240

    property var feed: null
    property var feed3: null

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

    function init() {
        if (feed === null) {
            var x = new XMLHttpRequest()
            x.open("GET", Qt.resolvedUrl("fixtures/jobs.json"), false)
            x.send()
            feed = JSON.parse(x.responseText)
            feed3 = { "fetchedAt": feed.fetchedAt, "host": feed.host,
                      "jobs": feed.jobs.slice(0, 3) }
        }
        quests.reducedMotion = false
        quests.paused = false
        quests.shown = true
        quests.pickerOpen = false
        quests.previewName = ""
        quests.jobs = feed3
        quests.seq = 0
        quests.stepAt = 0
        quests.transAt = 0
        quests.transArmed = false
        quests.tick = 0
    }

    // Fire the rotation the way the timer does, then place the clock inside
    // the slot: off seconds after the step opened.
    function at(step, off) {
        quests.stepTo(step)
        quests.tick = quests.stepAt + (off === undefined ? 0 : off)
    }

    // Reachable object graph under the widget: children, resources and the
    // ShaderEffect sources (ShaderEffectSource items sit in the same lists).
    // Timers and animations are recognised by their properties, not by the
    // class name: String(QML Timer) is "QQmlTimer", and the r6 scan matched on
    // "QQuickTimer", so its "no timer at rest" case could never have failed.
    function timersIn(root) {
        var out = []
        var seen = []
        var stack = [root]
        while (stack.length > 0) {
            var o = stack.pop()
            if (!o || typeof o !== "object" || seen.indexOf(o) >= 0)
                continue
            seen.push(o)
            var isTimer = typeof o.interval === "number" && typeof o.repeat === "boolean"
            var isAnim = typeof o.duration === "number" && o.running !== undefined
            if (isTimer && o.running === true)
                out.push(o)
            else if (isAnim && o.running === true)
                out.push(o)
            else if (isTimer)
                out.push(o)
            var lists = [o.data, o.children, o.resources]
            for (var li = 0; li < lists.length; li++) {
                var l = lists[li]
                if (l && l.length !== undefined)
                    for (var i = 0; i < l.length; i++)
                        stack.push(l[i])
            }
        }
        return out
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
        compare(quests.rotateTimer.interval, 45000, "one timer, 45 s")
        // QUESTS-OPS part B1: the rotation pool is ops-sorted. All three are
        // running P3 cards, so the order is age_s descending: jobs[2] (3765),
        // jobs[1] (1597), jobs[0] (933).
        var ids = [String(feed3.jobs[2].id), String(feed3.jobs[1].id),
                   String(feed3.jobs[0].id)]

        at(0, 0)
        compare(quests.questIndex, 0)
        compare(quests.quest.id, ids[0])
        at(0, 12.4)
        compare(quests.questIndex, 0, "still A mid slot: only the timer steps")
        quests.next()
        compare(quests.questIndex, 1, "one fire, one step")
        compare(quests.quest.id, ids[1])
        quests.next()
        compare(quests.questIndex, 2)
        compare(quests.quest.id, ids[2])
        quests.next()
        compare(quests.questIndex, 0, "wraps to A")
        compare(quests.quest.id, ids[0])
    }

    function test_02_title_types_at_38ms() {
        at(1, 0)
        compare(quests.typedCount, 0, "0 characters when the quest opens")

        var len = quests.titleLen
        verify(len > 3, "a real title: " + quests.titleFit)

        var prev = 0
        for (var s = 0; s <= 30; s++) {
            at(1, s * 0.012)
            var c = quests.typedCount
            verify(c >= prev, "character count is monotone: " + prev + " -> " + c)
            verify(c <= len, "never past the title length")
            prev = c
        }

        at(1, 0.038)
        compare(quests.typedCount, 1)
        at(1, 3 * 0.038)
        compare(quests.typedCount, 3)
        at(1, len * 0.038)
        compare(quests.typedCount, len, "complete at title.length * 0.038 s")
        at(1, len * 0.038 + 1.0 / 24.0)
        compare(quests.typedCount, len)

        at(1, len * 0.038 + 0.2)
        compare(quests.cursorBlinking, true, "still blinking inside the 400 ms tail")
        at(1, len * 0.038 + 0.45)
        compare(quests.cursorBlinking, false, "blinking stopped 400 ms after the last char")
        compare(quests.cursorOn, true, "cursor stays solid")
    }

    function test_03_pixel_transition_binary_cells() {
        at(1, 0)
        compare(quests.transitionActive, true)
        verify(quests.transitionLinear < 0.001, "progress is 0 at the change frame")
        verify(quests.transitionEased < 0.01)
        compare(quests.seamVisible, true)
        compare(newCells(), 0, "every cell old at progress 0")

        var prev = -1
        var cross = -1
        for (var s = 0; s <= 30; s++) {
            var off = s * 0.03
            at(1, off)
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

        at(1, 0.9)
        compare(quests.transitionLinear, 1.0, "progress is 1 at 900 ms")
        verify(quests.transitionEased > 0.999)
        compare(quests.transitionActive, false, "seam hidden again at rest")
        compare(quests.seamVisible, false)
        compare(newCells(), quests.cellTotal, "every cell new at progress 1")

        var prevCount = -1
        var bools = true
        var counts = []
        for (var f = 0; f <= 10; f++) {
            at(1, f * 0.09)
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
        at(0, 0)
        compare(quests.questIndex, 0)
        quests.next()
        compare(quests.questIndex, 1, "rotation still advances")
        compare(quests.transitionActive, false, "no pixel dissolve")
        compare(quests.transitionEased, 1.0, "swap is instant at the change frame")
        compare(quests.seamVisible, false)
        quests.next()
        compare(quests.questIndex, 2)
        compare(quests.transitionActive, false)
        quests.reducedMotion = false
    }

    function test_05_closed_freezes_and_the_timer_stops() {
        at(1, 0.4)
        verify(quests.transitionLinear < 1.0)
        quests.shown = false
        var lin = quests.transitionLinear
        var eased = quests.transitionEased
        var chars = quests.typedCount
        var seq = quests.seq
        var idx = quests.questIndex

        for (var i = 0; i < 60; i++)
            quests.tick = 1.0 + i * 0.25
        compare(quests.transitionActive, false, "hidden widget runs no seam")
        compare(quests.seamVisible, false, "and draws no stale texture")
        compare(quests.seq, seq, "no step while hidden: the timer is stopped")
        compare(quests.questIndex, idx)
        compare(quests.rotateTimer.running, false, "no rotation timer when not live")
        compare(eased > 0, true, "the frozen seam had started: " + eased)

        // paused: the pointer or the picker holds the card, the timer stops too
        quests.shown = true
        quests.paused = true
        compare(quests.rotateTimer.running, false, "no rotation timer while paused")
        quests.paused = false
        compare(quests.rotateTimer.running, true)

        var bad = timersIn(quests)
        compare(bad.length, 1, "exactly one timer under the card: " + bad.length)
    }

    function test_06_transition_cost_measurement() {
        var N = 40
        var t0 = Date.now()
        for (var run = 0; run < N; run++) {
            for (var s = 0; s <= 22; s++) {
                at(1, s * (0.9 / 22))
                var e = quests.transitionEased
                var n = newCells()
            }
        }
        var ms = (Date.now() - t0) / N
        console.log("QUESTS transition cost: " + ms.toFixed(2)
                    + " ms per transition over " + N + " runs (23 frames x "
                    + quests.cellTotal + " cell decisions)")
        compare(quests.cellTotal, 988)
        at(1, 0.95)
        compare(quests.transitionActive, false)
    }

    function test_07_idle_writes_nothing() {
        at(0, 4.0)
        compare(quests.transitionActive, false)
        compare(quests.seamVisible, false)
        var e0 = quests.transitionEased
        var c0 = quests.typedCount
        var s0 = quests.seq
        for (var i = 0; i < 300; i++) {
            quests.tick += 1.0 / 24.0
            verify(quests.transitionEased === e0, "progress frozen at rest")
            verify(quests.typedCount === c0, "character count frozen at rest")
            verify(quests.seq === s0, "no step without a timer fire")
        }
        var bad = timersIn(quests)
        compare(bad.length, 1, "still one timer, and it is the rotation one")
        compare(bad[0].interval, 45000)
        console.log("QUESTS idle: 300 ticks, eased=" + e0 + " chars=" + c0
                    + " frozen, timers 1 (rotation, 45000 ms)")
    }

    function test_08_state_bar_per_state() {
        // The state is a 3 px bar on the left edge. One tracked card per state,
        // then the drawn bar's colour, so a dead binding lands here.
        var base = { "id": "t_state", "title": "State card", "host": "Mac",
                     "age_s": 3600, "sub": "started 1h ago", "next": "" }
        var expect = { "running": Tokens.acid, "blocked": Tokens.amber,
                       "waiting": Tokens.ice, "done": Tokens.textDim }
        for (var st in expect) {
            var j = {}
            for (var k in base)
                j[k] = base[k]
            j.state = st
            quests.jobs = { "jobs": [j] }
            compare(quests.count, 1)
            var bar = quests.stateBarItem
            verify(bar !== null, "the state bar is exposed")
            compare(bar.width, 3, "3 px wide")
            compare(bar.height, 154, "the card's full height")
            compare(String(bar.color), String(expect[st]), "state " + st + " colour")
        }
        quests.jobs = feed3
    }

    function test_09_no_dot_in_the_card() {
        at(0, 0)
        var found = 0
        var seen = []
        var stack = [quests]
        while (stack.length > 0) {
            var o = stack.pop()
            if (!o || typeof o !== "object" || seen.indexOf(o) >= 0)
                continue
            seen.push(o)
            if (o.visible === true && o.width === o.height && o.width >= 3
                    && o.width <= 24)
                found++
            var lists = [o.data, o.children, o.resources]
            for (var li = 0; li < lists.length; li++) {
                var l = lists[li]
                if (l && l.length !== undefined)
                    for (var i = 0; i < l.length; i++)
                        stack.push(l[i])
            }
        }
        compare(found, 0, "no square item between 3 and 24 px: the pager is segments")
    }

    function test_10_seam_coverage() {
        var nones = []
        var fbs = []
        var maxFb = 0
        for (var s = 0; s <= 20; s++) {
            at(1, s * (0.9 / 20))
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
    }

    function test_12_mask_decides() {
        var targets = [0.05, 0.25, 0.5, 0.75, 0.95]
        for (var k = 0; k < targets.length; k++) {
            var lo = 0, hi = 1
            for (var i = 0; i < 40; i++) {
                var mid = (lo + hi) / 2
                if (quests.bezierY(mid) < targets[k]) lo = mid; else hi = mid
            }
            at(1, ((lo + hi) / 2) * 0.9)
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
        var worst = 0
        var prevE = 0
        for (var f = 1; f <= 22; f++) {
            at(1, f / 24.0)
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
    }

    function test_13_shader_matches_mirror() {
        // This host draws no ShaderEffect (software backend, grabToImage
        // returns nothing under rhi), so the shader gate is a source
        // assertion - and it reads the CODE, not the file: every // comment
        // is stripped before matching, so a mutant that deletes code but
        // keeps the prose still fails.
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
}
