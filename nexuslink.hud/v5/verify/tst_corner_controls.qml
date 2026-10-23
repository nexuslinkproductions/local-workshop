import QtQuick
import QtTest

// tst_corner_controls.qml - the s10 bottom corner clusters (live/CornerControls.qml
// inside the composed DeckView).
//
// Gate items:
//   1. the five glyphs sit on the s10 spec boxes (+/- 2 px at 2560 x 1440)
//   2. hover reaches the control within one frame (state, not the eased look)
//   3. press dips, release springs back
//   4. power is destructive: a plain click never fires, a 600 ms hold does
//   5. every wired control calls the injected runner with its argv
//   6. chief, with no shell toggle, only emits
//
// Real synthetic pointer events into the composed deck. Timing (2, 3) needs the
// GPU backend: QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=metal (macOS) or
// QSG_RHI_BACKEND=opengl DISPLAY=:0 (Linux) under the render lock. Software
// frames make the animation assertions fail for rendering reasons only.
//
// macOS seam: the offscreen platform has no vsync source, so Qt's basic render
// loop ticks animations at 55 to 90 ms here against 16.7 ms on Linux. "within
// one frame" is therefore counted in frames through waitFrames(), never in
// wall clock, so the same assertions hold on both.
TestCase {
    id: test
    name: "CornerControls"
    when: windowShown
    width: 2560
    height: 1440

    property var calls: []
    property int frameTicks: 0

    FrameAnimation {
        running: true
        onTriggered: test.frameTicks++
    }

    // Wait for n rendered frames (bounded: 2 s, so a stalled loop cannot hang).
    function waitFrames(n) {
        var target = frameTicks + n
        var guard = Date.now() + 2000
        while (frameTicks < target && Date.now() < guard)
            wait(5)
        return frameTicks >= target
    }

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true

        Rectangle { anchors.fill: parent; color: "#06080a" }

        Loader {
            id: deckLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.autoTick = false
                item.tick = 1.5
                item.shown = true
                item.cornerRun = function (argv) { test.calls = test.calls.concat([argv]) }
            }
        }
    }

    readonly property var deck: deckLoader.item
    readonly property var cc: deck ? deck.cornerControls : null

    function init() {
        test.calls = []
    }

    // ---- 1. geometry ------------------------------------------------------
    function test_positions() {
        verify(cc !== null)
        var spec = [
            ["chiefControl", 96, 1290],
            ["appsControl", 172, 1290],
            ["captureControl", 2268, 1288],
            ["ocrControl", 2344, 1288],
            ["powerControl", 2420, 1288]
        ]
        for (var i = 0; i < spec.length; i++) {
            var ctl = cc[spec[i][0]]
            verify(ctl !== undefined)
            compare(Math.abs(ctl.x - spec[i][1]) <= 2, true, spec[i][0] + " x " + ctl.x + " vs " + spec[i][1])
            compare(Math.abs(ctl.y - spec[i][2]) <= 2, true, spec[i][0] + " y " + ctl.y + " vs " + spec[i][2])
            compare(ctl.width, 44)
            compare(ctl.height, 44)
        }
        console.log("CORNERS positions ok (5 glyphs, 44 px)")
    }

    // ---- 2. hover arrives within one frame --------------------------------
    function test_hover_microanimation() {
        var ctl = cc.appsControl
        compare(ctl.glyphOpacity.toFixed(3), "0.800")
        mouseMove(ctl, 22, 22)
        compare(ctl.hovered, true, "hover state set on the event")
        compare(waitFrames(1), true, "a frame arrived")
        compare(ctl.glyphOpacity > 0.80, true, "opacity rising after one frame: " + ctl.glyphOpacity)
        tryCompare(ctl, "glyphOpacity", 1.0, 400)
        // leave: out curve 420 ms
        mouseMove(win, 10, 10)
        wait(60)
        waitFrames(1)
        compare(ctl.glyphOpacity < 0.999, true, "leaving fades out")
        tryCompare(ctl, "glyphOpacity", 0.8, 700)
        console.log("CORNERS hover ok, in 240 ms, out 420 ms")
    }

    // ---- 3. press dip and spring back -------------------------------------
    function test_press_dip() {
        var ctl = cc.ocrControl
        mousePress(ctl, 22, 22)
        wait(110)
        compare(ctl.scale < 0.99, true, "dipped to " + ctl.scale)
        mouseRelease(ctl, 22, 22)
        wait(600)
        compare(Math.abs(ctl.scale - 1) < 0.01, true, "back to " + ctl.scale)
        console.log("CORNERS press dip ok")
    }

    // ---- 4 and 5. actions through the injected runner ---------------------
    function test_wired_actions() {
        mouseClick(cc.appsControl, 22, 22)
        wait(60)
        mouseClick(cc.captureControl, 22, 22)
        wait(60)
        mouseClick(cc.ocrControl, 22, 22)
        wait(120)
        compare(test.calls.length, 3, "calls: " + JSON.stringify(test.calls))
        compare(test.calls[0].join(" "), "omarchy-menu toggle apps")
        compare(test.calls[1].join(" "), "omarchy-capture-screenshot")
        compare(test.calls[2].join(" "), "omarchy-capture-text")
        console.log("CORNERS wired actions ok: " + JSON.stringify(test.calls))
    }

    function test_power_needs_hold() {
        // a plain click must not fire
        mouseClick(cc.powerControl, 22, 22)
        wait(800)
        compare(test.calls.length, 0, "one click fired: " + JSON.stringify(test.calls))

        // a short 200 ms press must not fire either
        mousePress(cc.powerControl, 22, 22)
        wait(200)
        compare(cc.powerControl.holdP > 0.05, true, "ring started")
        mouseRelease(cc.powerControl, 22, 22)
        wait(800)
        compare(test.calls.length, 0, "short hold fired: " + JSON.stringify(test.calls))
        compare(cc.powerControl.holdP < 0.01, true, "ring drained on release")

        // 700 ms hold fires once
        mousePress(cc.powerControl, 22, 22)
        wait(700)
        compare(test.calls.length, 1, "hold did not fire: " + JSON.stringify(test.calls))
        compare(test.calls[0].join(" "), "omarchy-menu toggle system")
        compare(cc.powerControl.holdP > 0.99, true, "ring filled")
        mouseRelease(cc.powerControl, 22, 22)
        wait(300)
        console.log("CORNERS destructive gate ok, hold 600 ms only")
    }

    function test_chief_emits_only() {
        var fired = 0
        cc.chiefRequested.connect(function () { fired++ })
        mouseClick(cc.chiefControl, 22, 22)
        wait(120)
        compare(fired, 1, "chief emitted " + fired)
        compare(test.calls.length, 0, "chief must not spawn anything")
        console.log("CORNERS chief seam ok")
    }
}
