import QtCore
import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_quests_transition.qml - the quest seam, the picker and the caret.
// Fake clock only: every case writes `tick` or fires the rotation timer's own
// step function, nothing waits on wall time.
//
// What this suite proves:
//   1. defaults: ScanlineReveal at 900 ms, the eight digital names, every one
//      of them has its baked .qsb pack on disk (a name with no pack would draw
//      nothing at runtime and is the failure this catches)
//   2. the seam's endpoints: progress is exactly 0 on the first frame of the
//      change and exactly 1 on the last, monotone in between, and the seam is
//      hidden at rest. The pixel level half of "0 shows only the old card, 1
//      only the new" is measured outside QML, on the same shader bodies, by
//      hud-candidates/quests-r6/src/frames6.py
//   3. speed: slow 900 ms, normal 700 ms, an unknown value falls back to slow
//   4. the pick persists through the injected saver as JSON, a fresh config
//      loads it back, an unknown name is refused and corrupt text leaves the
//      defaults alone
//   5. cycle and shuffle resolve to a name inside the pick set, deterministically
//      for a given rotation step, so a restart replays the same order
//   6. the picker opens on the settings button, closing it restores the rotation,
//      and a hovered name previews on the card for one second off the deck tick
//   7. reduced motion: no seam at all
//   8. nothing runs at rest: the ONLY timer under the widget is the 45 s
//      rotation one, no animation is running, and an open picker starts nothing
//  10. a real window press reaches the settings button and a picker row (the
//      deck's own click catcher must not sit on top of the controls), and a
//      press on the card body asks the deck for the list instead of advancing
//   9. the caret is a thin line: 2 px wide and 24 px tall by default, tracking
//      the widget's caretPx, and the r4 14 x 32 block is not in the tree
//
// Run:  tools/mac/run-qml-tests.sh tst_quests_transition
TestCase {
    id: test
    name: "QuestsTransition"
    when: windowShown
    width: 520
    height: 240

    property var feed: null
    property var feed3: null

    // The disk half, stubbed: records what QuestsConfig would have written.
    QtObject {
        id: diskStub
        property var writes: []
        function write(text) {
            diskStub.writes = diskStub.writes.concat([String(text)])
        }
    }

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

        QuestsConfig {
            id: conf
            saver: diskStub
        }

        // Two spare models for the persistence cases: a fresh one that must
        // read the document back, and one that must survive corrupt input.
        QuestsConfig { id: freshCfg }
        QuestsConfig { id: junkCfg }

        QuestsWidget {
            id: quests
            x: 40
            y: 40
            tick: 0
            config: conf
        }

        // Parked outside the 520 x 240 window: no pointer can reach it, so a
        // hover here has exactly one possible source.
        QuestsWidget {
            id: spare
            x: 900
            y: 0
            tick: 0
            config: conf
        }
    }

    SignalSpy {
        id: expandSpy
        target: quests
        signalName: "expandRequested"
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
        diskStub.writes = []
        conf.transition = "ScanlineReveal"
        conf.speed = "slow"
        conf.cycle = false
        conf.shuffle = false
        conf.picks = ["ScanlineReveal", "DataColumnWipe", "LuminanceKey"]
        conf.tracked = ({})
        quests.reducedMotion = false
        quests.paused = false
        quests.shown = true
        quests.pickerOpen = false
        quests.previewName = ""
        quests.caretPx = 2
        quests.gearHovered = false
        // A known non-default state, so a rejected document cannot be confused
        // with a reset to defaults.
        junkCfg.transition = "RGBSplitTear"
        junkCfg.speed = "normal"
        junkCfg.picks = ["RGBSplitTear", "HologramFlicker"]
        quests.jobs = feed3
        quests.seq = 0
        quests.stepAt = 0
        quests.transAt = 0
        quests.transArmed = false
        quests.tick = 0
    }

    function at(step, off) {
        quests.stepTo(step)
        quests.tick = quests.stepAt + (off === undefined ? 0 : off)
    }

    // Reachable object graph under the widget, with timers and animations
    // recognised by their properties: String(QML Timer) is "QQmlTimer", so a
    // class-name match on "QQuickTimer" (what r6 shipped) never fired.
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
            if (isTimer || (isAnim && o.running === true))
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

    function runningAnimations(root) {
        var t = timersIn(root)
        var n = 0
        for (var i = 0; i < t.length; i++)
            if (t[i].interval === undefined && t[i].running === true)
                n++
        return n
    }

    // A file under the v5 tree, read through XHR: the same seam the r4 suite
    // used to prove a shader source is present.
    function fileSize(rel) {
        var x = new XMLHttpRequest()
        try {
            x.open("GET", Qt.resolvedUrl(rel), false)
            x.send()
        } catch (e) {
            return -1
        }
        if (x.status !== 0 && x.status !== 200)
            return -1
        return x.responseText.length
    }

    function test_01_defaults_and_every_pack_on_disk() {
        compare(conf.transition, "ScanlineReveal", "Marcel's default pick")
        compare(conf.speed, "slow", "slow by default")
        compare(conf.transitionS, 0.9, "slow is 900 ms")
        compare(conf.names.length, 8, "the eight digital transitions")
        compare(conf.names[0], "ScanlineReveal")
        compare(conf.names[7], "GlitchDisplace", "the set ends on GlitchDisplace")
        compare(conf.names.indexOf("Slide"), -1,
                "Slide is not in the live picker (card QUESTS-LIVE: eight digital)")
        compare(quests.transitionS, 0.9, "the widget reads the config")

        // The DEFAULT pick set, read off an untouched config. A pick naming a
        // transition that is not in `names` resolves to a .frag.qsb that does
        // not exist the moment CYCLE or SHUFFLE walks it.
        for (var pi = 0; pi < freshCfg.picks.length; pi++)
            verify(freshCfg.names.indexOf(freshCfg.picks[pi]) >= 0,
                   "default pick is selectable: " + freshCfg.picks[pi])
        compare(freshCfg.transition, "ScanlineReveal", "the default transition is the pick")

        // The generator's order, minus Slide. This literal is a hand copy of
        // tools/gltr-build.py NAMES (nothing under verify/ can read that file).
        var generatorOrder = ["ScanlineReveal", "DataColumnWipe", "LuminanceKey",
                              "RGBSplitTear", "HologramFlicker", "NoiseDissolve",
                              "Hexagonalize", "GlitchDisplace"]
        compare(conf.names.join(","), generatorOrder.join(","),
                "names equal the generator order recorded in this test")
        for (var i = 0; i < conf.names.length; i++) {
            var n = conf.names[i]
            var rel = "../live/shaders/gltr/" + n + ".frag.qsb"
            var size = fileSize(rel)
            verify(size > 1000, n + " has a .qsb pack (" + size + " bytes): " + rel)
        }
    }

    function test_02_seam_endpoints_and_shader_resolution() {
        at(0, 0)
        var id0 = quests.quest.id
        quests.next()
        compare(quests.transitionActive, true)
        compare(quests.seamVisible, true, "the seam is running")
        compare(quests.seamDrawing, true, "the seam stack is what draws it")
        compare(quests.seamProgress, 0.0, "progress is exactly 0 on the first frame")
        compare(quests.seamName, "ScanlineReveal")
        compare(quests.rotationTransition, "ScanlineReveal", "the config pick drives it")
        verify(quests.quest.id !== id0, "and the new card is on screen")

        var prev = -1
        for (var k = 0; k <= 18; k++) {
            at(1, k * 0.05)
            var p = quests.transitionEased
            verify(p >= prev, "eased progress is monotone: " + prev + " -> " + p)
            verify(p >= 0 && p <= 1, "progress stays in [0, 1]")
            prev = p
        }
        at(1, 0.9 - 1.0 / 240.0)
        verify(quests.transitionEased > 0.999, "reaches 1 at the end of the window")
        at(1, 0.9)
        compare(quests.transitionActive, false, "window closed at 900 ms")
        compare(quests.seamVisible, false, "seam hidden again")
        compare(quests.seamDrawing, false, "and nothing stale is painted over the card")
        compare(quests.transitionEased, 1.0, "at rest progress reads 1 (new card)")
    }

    function test_03_speed_normal_is_700ms_and_validated() {
        conf.setSpeed("normal")
        compare(conf.transitionS, 0.7)
        compare(quests.transitionS, 0.7, "the widget follows")
        at(1, 0.7)
        compare(quests.transitionActive, false, "the seam is over at 700 ms")
        at(1, 0.7 - 0.002)
        compare(quests.transitionActive, true)
        conf.setSpeed("fastest")
        compare(conf.speed, "slow", "an unknown speed falls back to slow")
        compare(conf.transitionS, 0.9)
    }

    function test_04_pick_persists_through_the_saver() {
        compare(conf.setTransition("LuminanceKey"), true)
        compare(conf.transition, "LuminanceKey")
        compare(diskStub.writes.length, 1, "one write per accepted pick")
        var doc = JSON.parse(diskStub.writes[0])
        // QUESTS-OPS part B1: the document is version 2 (quests, sprints,
        // filter sections); a v1 file still loads through migration
        compare(doc.version, 2)
        compare(doc.transition, "LuminanceKey")
        compare(doc.speed, "slow")
        verify(doc.picks.indexOf("LuminanceKey") >= 0, "the pick joins the cycle set")

        compare(freshCfg.loadText(diskStub.writes[0]), true)
        compare(freshCfg.transition, "LuminanceKey")
        compare(freshCfg.speed, "slow")

        compare(conf.setTransition("Crossfade9000"), false, "no such transition")
        compare(conf.transition, "LuminanceKey", "unchanged after a refused pick")

        compare(junkCfg.loadText("{ this is not json"), false)
        compare(junkCfg.transition, "RGBSplitTear", "a broken file changes nothing")
        compare(junkCfg.speed, "normal", "not even the speed")
        compare(junkCfg.picks.length, 2)
        compare(junkCfg.loadText('{"transition":"Nope","speed":"hyper","picks":["Nope"]}'), true)
        compare(junkCfg.transition, "RGBSplitTear", "an unknown name is ignored, not applied")
        compare(junkCfg.speed, "normal", "an unknown speed is ignored")
        compare(junkCfg.picks.length, 2, "an all-unknown pick set is ignored")

        // the track map is validated the same way: only a false is stored, and
        // an unknown shape leaves the map alone
        compare(junkCfg.loadText('{"tracked":{"a":false,"b":true,"c":"no"}}'), true)
        compare(junkCfg.isTracked("a"), false, "a stored false is read back")
        compare(junkCfg.isTracked("b"), true, "a true is dropped, tracked is the default")
        compare(junkCfg.isTracked("c"), true, "a non-boolean is dropped")
    }

    function test_05_cycle_and_shuffle_are_deterministic() {
        conf.transition = "ScanlineReveal"
        conf.picks = ["ScanlineReveal", "DataColumnWipe", "LuminanceKey"]
        conf.cycle = false
        conf.shuffle = false
        compare(conf.nameForStep(0), "ScanlineReveal", "no cycle: the pick")

        conf.cycle = true
        compare(conf.nameForStep(0), "ScanlineReveal")
        compare(conf.nameForStep(1), "DataColumnWipe")
        compare(conf.nameForStep(2), "LuminanceKey")
        compare(conf.nameForStep(3), "ScanlineReveal", "wraps")

        conf.shuffle = true
        var seen = []
        for (var s = 0; s < 12; s++) {
            var n = conf.nameForStep(s)
            verify(conf.picks.indexOf(n) >= 0, "shuffle stays inside the pick set: " + n)
            compare(conf.nameForStep(s), n, "the same step resolves to the same name")
            if (seen.indexOf(n) < 0)
                seen.push(n)
        }
        verify(seen.length > 1, "shuffle is not stuck on one name")
    }

    function test_06_picker_opens_previews_and_closes() {
        compare(quests.pickerOpen, false)
        quests.openPicker()
        compare(quests.pickerOpen, true)
        compare(quests.paused, true, "the rotation holds while picking")
        compare(quests.rotateTimer.running, false, "and the timer stops")

        quests.tick = 90.0
        quests.previewTransition("HologramFlicker")
        compare(quests.previewOn, true)
        compare(quests.seamName, "HologramFlicker", "the preview runs the hovered name")
        compare(quests.seamVisible, true)
        compare(quests.previewLinear, 0)
        quests.tick = 90.5
        var half = quests.previewEased
        verify(half > 0.05 && half < 0.95, "half way through the preview: " + half)

        // moving from one row to the next must restart, not cancel: this is the
        // path that used to emit an empty name right after the new one
        quests.previewTransition("NoiseDissolve")
        compare(quests.previewName, "NoiseDissolve", "row to row keeps a preview running")
        compare(quests.previewOn, true)
        compare(quests.previewLinear, 0, "and restarts the run")
        quests.tick = 91.49
        verify(quests.previewLinear > 0.98, "the run reaches 1 at one second: "
               + quests.previewLinear)

        quests.tick = 91.5
        compare(quests.previewOn, false, "the preview stops after one second")
        compare(quests.previewEased, 0)
        compare(quests.seamName, quests.rotationTransition, "the seam goes back to the pick")

        quests.previewTransition("NoiseDissolve")
        compare(quests.previewOn, true, "re-hovering restarts it")
        quests.previewTransition("")
        compare(quests.previewOn, false)

        conf.setTransition("RGBSplitTear")
        quests.closePicker()
        compare(quests.pickerOpen, false)
        compare(quests.paused, false, "the rotation resumes")
        compare(quests.rotateTimer.running, true, "and the timer is back")
        compare(quests.seamVisible, false)
        at(1, 0)
        compare(quests.rotationTransition, "RGBSplitTear", "the next seam uses the new pick")
    }

    function test_07_reduced_motion_has_no_seam() {
        quests.reducedMotion = true
        at(0, 0)
        var id0 = quests.quest.id
        quests.next()
        verify(quests.quest.id !== id0, "the rotation still advances")
        compare(quests.transitionActive, false)
        compare(quests.transitionEased, 1.0, "instant swap")
        compare(quests.seamVisible, false)
        quests.previewTransition("HologramFlicker")
        quests.pickerOpen = true
        compare(quests.previewOn, false, "no preview under reduced motion")
        compare(quests.seamVisible, false)
        quests.pickerOpen = false
    }

    function test_08_nothing_runs_at_rest() {
        at(0, 3.0)
        var t = timersIn(quests)
        compare(t.length, 1, "exactly one timer under the card, got " + t.length)
        compare(t[0].interval, 45000, "and it is the rotation timer")
        compare(runningAnimations(quests), 0, "no running animation at rest")
        compare(quests.seamDrawing, false, "no stale seam texture drawn at rest")

        for (var i = 1; i <= 300; i++)
            quests.tick = 4.0 + i / 24.0
        compare(timersIn(quests).length, 1, "still one timer after 12.5 s of ticks")
        compare(quests.seq, 0, "ticks alone never step the rotation")

        // an open picker starts nothing either
        quests.openPicker()
        quests.previewTransition("Hexagonalize")
        quests.tick = 400.0
        quests.tick = 401.0
        compare(timersIn(quests).length, 1, "open picker: still the one timer")
        compare(runningAnimations(quests), 0, "and no animation")
        quests.closePicker()
    }

    // The proof a still cannot give and a scripted openPicker() call cannot
    // give either: a real press through the window must land on the settings
    // button and on a picker row. WidgetBase places its full bounds click
    // catcher BELOW the content for exactly this.
    function test_10_mouse_opens_previews_and_picks() {
        at(0, 0)
        var seq0 = quests.seq
        var gear = quests.mapToItem(win.contentItem, 380 + 12, 10)
        mouseClick(win.contentItem, gear.x, gear.y, Qt.LeftButton)
        compare(quests.pickerOpen, true, "a press on the settings button opens the picker")
        compare(quests.seq, seq0, "and the same press did not advance the quest")

        // row index 5: second column, third line. The name is read off the
        // config rather than written here, so the pointer case cannot drift
        // from the shipped order.
        var rowX = 10 + 200 + 20
        var rowY = 34 + 2 * 21 + 8
        var rowName = String(conf.names[5])
        var cell = quests.mapToItem(win.contentItem, rowX, rowY)
        mouseMove(win.contentItem, cell.x, cell.y)
        compare(quests.previewName, rowName, "hover previews the row under the pointer")
        compare(quests.previewOn, true, "and the preview is running on the card")

        mouseClick(win.contentItem, cell.x, cell.y, Qt.LeftButton)
        compare(conf.transition, rowName, "a press on a row picks it")
        compare(quests.pickerOpen, false, "and closes the panel")

        // a press on the card body asks the deck for the shared list. The
        // picker's Loader unloads on the same frame the pick lands, so the
        // press waits for the panel to be gone: otherwise the pointer is still
        // over the dying picker's row area.
        wait(80)
        expandSpy.clear()
        var body = quests.mapToItem(win.contentItem, 200, 90)
        mouseClick(win.contentItem, body.x, body.y, Qt.LeftButton)
        compare(expandSpy.count, 1, "a press on the card body opens the list, once")
        compare(quests.seq, seq0, "and does not advance the rotation")
    }

    // The gear is an in-card control, so the deck's own hover cannot see the
    // pointer over it. Without this the card resumes its clock while the pointer
    // sits on the button.
    function test_10b_gear_holds_the_hover() {
        spare.jobs = feed3
        spare.tick = 200.0
        spare.gearHovered = false
        compare(spare.hovered, false, "no pointer can reach the parked card")
        compare(spare.pointerInside, false)
        compare(spare.effPaused, false)
        compare(spare.rotateTimer.running, true)
        spare.gearHovered = true
        compare(spare.pointerInside, true, "the gear reports the pointer")
        compare(spare.effPaused, true, "and the card holds while it does")
        compare(spare.rotateTimer.running, false, "the rotation timer stops too")
        spare.gearHovered = false
        compare(spare.effPaused, false)
        compare(spare.rotateTimer.running, true)
    }

    function test_09_caret_is_a_thin_line() {
        compare(quests.caretPx, 2, "2 px is the default")
        compare(quests.caretHeightPx, 24, "as tall as the title")
        at(1, 0)
        var len = quests.titleLen
        at(1, len * 0.038 + 0.5)
        var caret = quests.caretItem
        verify(caret !== null && caret !== undefined, "the caret item exists on the face")
        compare(caret.width, 2, "drawn 2 px wide")
        compare(caret.height, 24, "drawn 24 px tall")
        compare(caret.visible, true, "steady after typing")

        quests.caretPx = 3
        compare(caret.width, 3, "the width follows the setting")
        quests.caretPx = 2

        // the r4 block was 15 x 26 (14 x 32 in the mockup): nothing that shape is left
        var block = findShape(quests, 15, 26)
        compare(block, "", "no 15 x 26 block cursor in the tree")
    }

    // Any item in the tree drawn at exactly w x h. Used to prove the old block
    // is gone rather than trusting that the file was edited.
    function findShape(root, w, h) {
        var hit = ""
        var stack = [root]
        var seen = []
        while (stack.length > 0) {
            var o = stack.pop()
            if (!o || typeof o !== "object" || seen.indexOf(o) >= 0)
                continue
            seen.push(o)
            if (o.width === w && o.height === h)
                hit = String(o.width) + "x" + String(o.height)
            var lists = [o.data, o.children, o.resources]
            for (var li = 0; li < lists.length; li++) {
                var l = lists[li]
                if (l && l.length !== undefined)
                    for (var i = 0; i < l.length; i++)
                        stack.push(l[i])
            }
        }
        return hit
    }
}
