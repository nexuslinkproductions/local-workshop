import QtQuick
import QtTest
import "../kit"

// probe_gamemode.qml - what one fullscreen game costs the deck, measured on the
// same process and the same scene: 6 s live, then 6 s paused by the game mode
// flag, then 6 s live again.
//
// Run through tools/mac/probe-gamemode.sh (it samples this process's CPU in
// parallel) or by hand:
//   env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=metal \
//     QML_XHR_ALLOW_FILE_READ=1 qmltestrunner -input probe_gamemode.qml
//
// stdout, one PHASE line per phase (epoch ms, so an outside sampler can bucket):
//   PHASE epoch=<ms> name=live frames=<n> secs=<s> fps=<n> tick=<s>
// `tick` is the deck's own clock: it must advance in the live phases and freeze
// in the paused one, which is the same number tst_gamemode.qml asserts on.
TestCase {
    id: test
    name: "GameModePerf"
    when: windowShown
    width: 2560
    height: 1440

    // the detector's flag shape (see tst_gamemode.qml)
    readonly property string flagOn: JSON.stringify({
        "gaming": true, "pause_heavy": true,
        "since": "2026-10-24T00:00:00Z", "updated_at": "2026-10-24T00:00:00Z",
        "class": "ArcRaiders"
    })
    readonly property string flagOff: JSON.stringify({
        "gaming": false, "pause_heavy": false, "since": null,
        "updated_at": "2026-10-24T00:00:00Z", "class": ""
    })
    readonly property real t0: 1792800000000
    property int frames: 0
    property int renders: 0
    property var apps: [
        { id: "hermes", name: "Hermes", glyph: "hermes", launches: 3, running: true },
        { id: "devin", name: "Devin", glyph: "devin", launches: 8, running: false },
        { id: "haze", name: "Haze", glyph: "haze", launches: 5, running: false },
        { id: "chrome", name: "Chrome", glyph: "chrome", launches: 2, running: false },
        { id: "code", name: "Code", glyph: "code", launches: 1, running: false }
    ]

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true
        Rectangle { anchors.fill: parent; color: "#06080a" }
        onFrameSwapped: test.frames = test.frames + 1
        onAfterRendering: test.renders = test.renders + 1

        Loader {
            id: deckLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.autoTick = true
                item.shown = true
                item.apps = test.apps
            }
        }
    }

    function phase(name, ms) {
        var start = Date.now()
        var f0 = test.frames
        var r0 = test.renders
        wait(ms)
        var secs = (Date.now() - start) / 1000
        var n = test.frames - f0
        var rn = test.renders - r0
        console.log("PHASE epoch=" + start + " name=" + name + " frames=" + n
                    + " renders=" + rn
                    + " secs=" + secs.toFixed(2) + " fps=" + (n / secs).toFixed(1)
                    + " tick=" + deckLoader.item.tick.toFixed(2))
    }

    function test_phases() {
        // settle: one warmup second pays for first-frame shader compiles
        GameMode.apply(test.flagOff, test.t0)
        wait(1000)
        phase("live1", 6000)

        GameMode.apply(test.flagOn, test.t0)
        wait(100)
        phase("paused", 6000)

        GameMode.apply(test.flagOff, test.t0)
        wait(100)
        phase("live2", 6000)

        console.log("PHASE summary deck=" + (deckLoader.item ? "loaded" : "missing")
                    + " paused=" + GameMode.paused)
    }
}
