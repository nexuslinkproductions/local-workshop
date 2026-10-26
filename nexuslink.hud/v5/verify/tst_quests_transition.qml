import QtCore
import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_quests_transition.qml - the v5 quest seam, the picker and the caret.
// Fake clock only: every case writes `tick`, nothing waits on wall time.
//
// What this suite proves:
//   1. defaults: ScanlineReveal at 900 ms, nine selectable names, every one
//      of them has its baked .qsb pack on disk (a name with no pack would draw
//      nothing at runtime and is the failure this catches)
//   2. the seam's endpoints: progress is exactly 0 on the first frame of the
//      change and exactly 1 on the last, monotone in between, and the seam is
//      hidden at rest. The pixel level half of "0 shows only the old card, 1
//      only the new" is measured outside QML, on the same shader bodies, by
//      hud-candidates/quests-r6/src/frames6.py (it renders each body at p = 0
//      and p = 1 and asserts the frame equals the layer bit for bit); this host
//      cannot grab a ShaderEffect, so neither half can stand in for the other
//   3. speed: slow 900 ms, normal 700 ms, an unknown value falls back to slow
//   4. the pick persists through the injected saver as JSON, a fresh config
//      loads it back, an unknown name is refused and corrupt text leaves the
//      defaults alone
//   5. cycle and shuffle resolve to a name inside the pick set, deterministically
//      for a given rotation step, so a restart replays the same order
//   6. the picker opens on the settings button, closing it restores the rotation,
//      and a hovered name previews on the card for one second off the deck tick
//   7. reduced motion: no seam at all
//   8. nothing runs at rest: no QQuickTimer and no running animation under the
//      widget, open picker included
//  10. a real window press reaches the settings button and a picker row (the
//      deck's own click catcher must not sit on top of the controls)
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

    property var fixture: null
    property var pool3: null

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
        }
        diskStub.writes = []
        conf.transition = "ScanlineReveal"
        conf.speed = "slow"
        conf.cycle = false
        conf.shuffle = false
        conf.picks = ["ScanlineReveal", "DataColumnWipe", "LuminanceKey"]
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
        quests.pool = pool3
        // A clean clock base per case: the pause latch keeps its own origin, so
        // a case that stepped the tick while the picker held it would otherwise
        // hand the next case a negative rotation time.
        quests.tick = 0
        quests._rotAt = 0
        quests._rotBase = 0
    }

    // Reachable object graph under the widget: children, resources and the
    // ShaderEffect sources (they sit in the same lists).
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
        compare(conf.names.length, 9, "eight digital transitions plus Slide")
        compare(conf.names[0], "ScanlineReveal")
        compare(conf.names[8], "Slide", "push/slide survives only as the last picker entry")
        compare(quests.transitionS, 0.9, "the widget reads the config")

        // The DEFAULT pick set, read off an untouched config (freshCfg is only
        // loaded in a later case). A pick naming a transition that is not in
        // `names` resolves to a .frag.qsb that does not exist the moment CYCLE
        // or SHUFFLE walks it, and nothing else in the tree would notice, so
        // this is the guard for that class of defect.
        for (var pi = 0; pi < freshCfg.picks.length; pi++)
            verify(freshCfg.names.indexOf(freshCfg.picks[pi]) >= 0,
                   "default pick is selectable: " + freshCfg.picks[pi])
        compare(freshCfg.transition, "ScanlineReveal", "the default transition is the pick")

        // The picker order must equal the generator's order. This literal is a
        // hand copy of tools/gltr-build.py NAMES (nothing under verify/ can read
        // that file), so it is only as good as the person who added a shader:
        // length and the two ends were not enough, a name renamed in the middle
        // passed those three checks and left the picker offering a transition
        // with no pack (or hiding one that ships).
        var generatorOrder = ["ScanlineReveal", "DataColumnWipe", "LuminanceKey",
                              "RGBSplitTear", "HologramFlicker", "NoiseDissolve",
                              "Hexagonalize", "GlitchDisplace", "Slide"]
        compare(conf.names.join(","), generatorOrder.join(","),
                "names equal the generator order recorded in this test")
        // every selectable name resolves to a baked pack of a believable size
        for (var i = 0; i < conf.names.length; i++) {
            var n = conf.names[i]
            var rel = "../live/shaders/gltr/" + n + ".frag.qsb"
            var size = fileSize(rel)
            verify(size > 1000, n + " has a .qsb pack (" + size + " bytes): " + rel)
        }
    }

    function test_02_seam_endpoints_and_shader_resolution() {
        quests.tick = 45.0
        compare(quests.quest.id, "crew-v2", "B is on screen at the change frame")
        compare(quests.transitionActive, true)
        compare(quests.seamVisible, true, "the seam is running")
        compare(quests.seamDrawing, true, "the seam stack is what draws it")
        compare(quests.seamProgress, 0.0, "progress is exactly 0 on the first frame")
        compare(quests.seamName, "ScanlineReveal")
        compare(quests.rotationTransition, "ScanlineReveal", "the config pick drives it")

        // monotone, then exactly 1 at the last frame of the window
        var prev = -1
        for (var k = 0; k <= 18; k++) {
            quests.tick = 45.0 + k * 0.05
            var p = quests.transitionEased
            verify(p >= prev, "eased progress is monotone: " + prev + " -> " + p)
            verify(p >= 0 && p <= 1, "progress stays in [0, 1]")
            prev = p
        }
        quests.tick = 45.0 + 0.9 - 1.0 / 240.0
        verify(quests.transitionEased > 0.999, "reaches 1 at the end of the window")
        quests.tick = 45.0 + 0.9
        compare(quests.transitionActive, false, "window closed at 900 ms")
        compare(quests.seamVisible, false, "seam hidden again")
        compare(quests.seamDrawing, false, "and nothing stale is painted over the card")
        compare(quests.transitionEased, 1.0, "at rest progress reads 1 (new card)")
    }

    function test_03_speed_normal_is_700ms_and_validated() {
        conf.setSpeed("normal")
        compare(conf.transitionS, 0.7)
        compare(quests.transitionS, 0.7, "the widget follows")
        quests.tick = 45.0 + 0.7
        compare(quests.transitionActive, false, "the seam is over at 700 ms")
        // one frame before the end of the normal window it still runs
        quests.tick = 45.0 + 0.7 - 0.002
        compare(quests.transitionActive, true)
        // garbage falls back to slow, it never leaves the seam with no duration
        conf.setSpeed("fastest")
        compare(conf.speed, "slow", "an unknown speed falls back to slow")
        compare(conf.transitionS, 0.9)
    }

    function test_04_pick_persists_through_the_saver() {
        compare(conf.setTransition("LuminanceKey"), true)
        compare(conf.transition, "LuminanceKey")
        compare(diskStub.writes.length, 1, "one write per accepted pick")
        var doc = JSON.parse(diskStub.writes[0])
        compare(doc.version, 1)
        compare(doc.transition, "LuminanceKey")
        compare(doc.speed, "slow")
        verify(doc.picks.indexOf("LuminanceKey") >= 0, "the pick joins the cycle set")

        // a fresh object reads it back
        compare(freshCfg.loadText(diskStub.writes[0]), true)
        compare(freshCfg.transition, "LuminanceKey")
        compare(freshCfg.speed, "slow")

        // an unknown name is refused, not stored
        compare(conf.setTransition("Crossfade9000"), false, "no such transition")
        compare(conf.transition, "LuminanceKey", "unchanged after a refused pick")

        // corrupt input leaves the object exactly as it was (junkCfg starts on a
        // known non-default state, so "untouched" cannot be mistaken for a reset)
        compare(junkCfg.loadText("{ this is not json"), false)
        compare(junkCfg.transition, "RGBSplitTear", "a broken file changes nothing")
        compare(junkCfg.speed, "normal", "not even the speed")
        compare(junkCfg.picks.length, 2)
        compare(junkCfg.loadText('{"transition":"Nope","speed":"hyper","picks":["Nope"]}'), true)
        compare(junkCfg.transition, "RGBSplitTear", "an unknown name is ignored, not applied")
        compare(junkCfg.speed, "normal", "an unknown speed is ignored")
        compare(junkCfg.picks.length, 2, "an all-unknown pick set is ignored")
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
        compare(quests.paused, true, "the rotation clock holds while picking")

        // a hovered name previews on the card, off the deck tick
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

        // then it ends on its own, so the panel cannot stay dimmed
        quests.tick = 91.5
        compare(quests.previewOn, false, "the preview stops after one second")
        compare(quests.previewEased, 0)
        compare(quests.seamName, quests.rotationTransition, "the seam goes back to the pick")

        // hovering the same row again starts a fresh run
        quests.previewTransition("NoiseDissolve")
        compare(quests.previewOn, true, "re-hovering restarts it")
        quests.previewTransition("")
        compare(quests.previewOn, false)

        // picking a name stores it and closes the panel
        conf.setTransition("RGBSplitTear")
        quests.closePicker()
        compare(quests.pickerOpen, false)
        compare(quests.paused, false, "the rotation resumes")
        compare(quests.seamVisible, false)
        quests.tick = 135.0
        compare(quests.rotationTransition, "RGBSplitTear", "the next seam uses the new pick")
    }

    function test_07_reduced_motion_has_no_seam() {
        quests.reducedMotion = true
        quests.tick = 45.0
        compare(quests.quest.id, "crew-v2", "the rotation still advances")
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
        // rest, then a long slide of the fake clock: no timer, no animation
        quests.tick = 0
        compare(scanIdle(quests).length, 0, "clean tree at rest: " + scanIdle(quests).join(", "))
        compare(quests.seamDrawing, false, "no stale seam texture drawn at rest")
        for (var i = 1; i <= 300; i++)
            quests.tick = i / 24.0
        compare(scanIdle(quests).length, 0, "still clean after 12.5 s of ticks")
        compare(quests.rotT > 12.0, true, "the clock advanced")

        // an open picker starts nothing either
        quests.openPicker()
        quests.previewTransition("Hexagonalize")
        quests.tick = 400.0
        quests.tick = 401.0
        compare(scanIdle(quests).length, 0, "open picker with a preview running: "
                + scanIdle(quests).join(", "))
        quests.closePicker()
    }

    // The proof a still cannot give and a scripted openPicker() call cannot
    // give either: a real press through the window must land on the settings
    // button and on a picker row. WidgetBase places its full bounds click
    // catcher BELOW the content for exactly this, and this case is what stops
    // that from regressing into decoration that looks wired.
    function test_10_mouse_opens_previews_and_picks() {
        var before = quests.rotT
        var gear = quests.mapToItem(win.contentItem, 368 + 11, 10)
        mouseClick(win.contentItem, gear.x, gear.y, Qt.LeftButton)
        compare(quests.pickerOpen, true, "a press on the settings button opens the picker")
        compare(quests.rotT, before, "and the same press did not advance the quest")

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

        // the deck tap still works over the card body
        quests.tick = quests.tick + 0.5
        var body = quests.mapToItem(win.contentItem, 200, 90)
        var rotBefore = quests.rotT
        mouseClick(win.contentItem, body.x, body.y, Qt.LeftButton)
        verify(quests.rotT > rotBefore, "a press on the card body still advances the rotation")
    }

    // The gear is an in-card control, so the deck's own hover cannot see the
    // pointer over it. Without this the card resumes its clock while the pointer
    // sits on the button and the button dims under the pointer.
    function test_10b_gear_holds_the_hover() {
        // `spare` is parked outside the window, so its deck area can never hold
        // hover: anything that pauses it comes from the gear.
        spare.pool = pool3
        spare.tick = 200.0
        spare.gearHovered = false
        compare(spare.hovered, false, "no pointer can reach the parked card")
        compare(spare.pointerInside, false)
        compare(spare.effPaused, false)
        var p1 = spare.rotT
        spare.gearHovered = true
        compare(spare.pointerInside, true, "the gear reports the pointer")
        compare(spare.effPaused, true, "and the clock holds while it does")
        spare.tick = 230.0
        compare(spare.rotT, p1, "30 s of ticks under the pointer move nothing")
        spare.gearHovered = false
        compare(spare.effPaused, false)
        spare.tick = 231.0
        verify(spare.rotT > p1, "and the clock resumes off the gear: " + spare.rotT)
    }

    function test_09_caret_is_a_thin_line() {
        compare(quests.caretPx, 2, "2 px is the default")
        compare(quests.caretHeightPx, 24, "as tall as the title")
        quests.tick = 45.0
        var title = quests.title
        quests.tick = 45.0 + title.length * 0.038 + 0.5
        var caret = quests.pipItem.parent.caretItem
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