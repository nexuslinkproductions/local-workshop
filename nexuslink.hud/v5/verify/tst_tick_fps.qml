import QtQuick
import QtQuick.Window
import QtTest
import "../live"
import "../kit"

// tst_tick_fps.qml - the ambient clock must be 24 Hz, and the deck must not
// render at the output's refresh rate.
//
// Contract under test:
//   tick on   -> Tokens.ambientHz writes per second (18 to 30), and at most two
//                presented frames per tick (the knot's non-live capture costs
//                one frame to refresh the texture and one to draw it)
//   tick off  -> 0 to 3 fps (the 1 Hz feed redraws only)
//   paused    -> 0 to 3 fps
// A deck that renders at the display rate (144 Hz on DP-2) fails both the tick
// band and the 50 fps frame ceiling, which is the regression of 2026-10-24:
// every display frame re-uploaded the knot's 216280 mesh vertices.
//
// Run headless under the shared render lock:
//   DISPLAY=:0 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl \
//     /usr/lib/qt6/bin/qmltestrunner -input tst_tick_fps.qml
TestCase {
    id: test
    name: "TickFps"
    when: windowShown
    width: 2560
    height: 1440

    property int frames: 0

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true
        color: "#06080a"

        onFrameSwapped: test.frames++

        Environment {
            anchors.fill: parent
            objectName: "probe"
        }

        Loader {
            id: dl
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.shown = true
                item.autoTick = true
                item.apps = [{ id: "a", name: "A", glyph: "hermes", launches: 0, running: false }]
            }
        }
    }

    // frames presented in `ms` of wall clock
    function framesOver(ms) {
        var f0 = test.frames
        var t0 = Date.now()
        while (Date.now() - t0 < ms)
            wait(50)
        return test.frames - f0
    }

    // how often the deck's single clock moves, in Hz
    function tickRateOver(ms) {
        var last = dl.item.tick
        var n = 0
        var t0 = Date.now()
        while (Date.now() - t0 < ms) {
            wait(10)
            if (dl.item.tick !== last) {
                n++
                last = dl.item.tick
            }
        }
        return n / (ms / 1000)
    }

    function test_tick_rate() {
        wait(1500)                       // fonts, shaders, first layout
        verify(dl.item !== null, "deck did not load")

        var hz = tickRateOver(4000)
        console.log("PROBE ambient tick: " + hz.toFixed(1) + " Hz")
        verify(hz >= 18.0, "ambient tick below the 24 Hz band: " + hz.toFixed(1) + " Hz")
        verify(hz <= 30.0, "ambient tick above the 30 Hz band: " + hz.toFixed(1) + " Hz")

        var on = framesOver(6000) / 6.0
        console.log("PROBE tick on: " + on.toFixed(1) + " fps")
        verify(on <= 50.0, "deck renders above two frames per tick: " + on.toFixed(1) + " fps")
        verify(on >= 18.0, "deck renders below the tick rate: " + on.toFixed(1) + " fps")

        dl.item.autoTick = false
        var off = framesOver(4000) / 4.0
        console.log("PROBE tick off: " + off.toFixed(1) + " fps")
        verify(off <= 3.0, "deck keeps rendering with the tick off: " + off.toFixed(1) + " fps")

        GameMode.paused = true
        dl.item.autoTick = true
        var paused = framesOver(4000) / 4.0
        console.log("PROBE paused: " + paused.toFixed(1) + " fps")
        verify(paused <= 3.0, "deck keeps rendering while paused: " + paused.toFixed(1) + " fps")
        GameMode.paused = false
    }
}
