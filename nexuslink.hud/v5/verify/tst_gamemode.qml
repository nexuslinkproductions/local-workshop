import QtQuick
import QtTest
import "../kit"

// tst_gamemode.qml - the game mode pause (kit/GameMode.qml, live/DeckView.qml,
// live/LauncherArc.qml, live/Environment.qml).
//
// The Linux detector writes ~/.local/state/nexuslink/game_mode.json; DeckV5 is
// the one reader and hands the text to GameMode.apply(). This suite drives
// GameMode directly, exactly like that reader does, so no Quickshell, no socket
// and no live HUD file are involved. Gate items:
//
//   1. the flag contract: pause_heavy true and fresh pauses; false, missing,
//      malformed, unstamped or older than 300 s does not (fail open)
//   2. paused deck: the tick stops, the knot stops, the widgets hide
//   3. paused deck: FocusDim and its MultiEffect switch off even with a focus
//      view open, and the launcher's 8 ms pointer follow stops
//   4. resume: everything comes back and the tick runs again
//   5. Environment: the shader stops drawing (the HudV4 binding is mirrored here)
//
// Run (offscreen, software, low priority):
//   env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic \
//     nice -n 19 /opt/homebrew/opt/qt/bin/qmltestrunner -input tst_gamemode.qml
TestCase {
    id: test
    name: "GameMode"
    when: windowShown
    width: 2560
    height: 1440

    // one flag, one shape: what the detector writes while a game is fullscreen
    readonly property string flagOn: JSON.stringify({
        "gaming": true,
        "pause_heavy": true,
        "since": "2026-10-24T00:00:00Z",
        "updated_at": "2026-10-24T00:00:00Z",
        "class": "ArcRaiders"
    })
    readonly property string flagOff: JSON.stringify({
        "gaming": false,
        "pause_heavy": false,
        "since": null,
        "updated_at": "2026-10-24T00:00:00Z",
        "class": ""
    })
    // a clock the flag is fresh against: the suite never depends on wall time
    readonly property real t0: 1792800000000    // 2026-10-24T00:00:00Z in ms

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true

        Rectangle { anchors.fill: parent; color: "#06080a" }

        Loader {
            id: envHost
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/Environment.qml")
            onLoaded: {
                // the HudV4 line this cards adds, mirrored so the pause path is
                // proven without a Wayland host
                item.running = Qt.binding(function () { return !GameMode.paused })
            }
        }

        Loader {
            id: deckLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.autoTick = true
                item.shown = true
                item.crew = ({})
            }
        }
    }

    readonly property var deck: deckLoader.item

    function init() {
        GameMode.reset()
        if (deck) {
            deck.view = ""
            deck.findOpen = false
            deck.shown = true
        }
        wait(60)
    }

    // ---- 1. the flag contract --------------------------------------------
    function test_01_flag_contract() {
        compare(GameMode.apply("", test.t0), false, "no file is not paused")
        compare(GameMode.apply("[]", test.t0), false, "a non-object is not paused")
        compare(GameMode.apply("{oops", test.t0), false, "malformed json is not paused")
        compare(GameMode.apply(test.flagOff, test.t0), false, "pause_heavy false is not paused")
        compare(GameMode.apply(test.flagOn, test.t0), true, "fresh pause_heavy true pauses")
        compare(GameMode.className, "ArcRaiders", "class passes through")
        compare(GameMode.since, "2026-10-24T00:00:00Z", "since passes through")
        // the contract's 300 s window: the reader must fail open, not stay dark
        compare(GameMode.apply(test.flagOn, test.t0 + 299000), true, "still fresh at 299 s")
        compare(GameMode.apply(test.flagOn, test.t0 + 301000), false, "stale at 301 s fails open")
        console.log("GAMEMODE flag contract ok")
    }

    function test_02_unstamped_flag_fails_open() {
        var noStamp = JSON.stringify({"pause_heavy": true, "class": "ArcRaiders"})
        compare(GameMode.apply(noStamp, test.t0), false, "no updated_at is not paused")
        var badStamp = JSON.stringify({"pause_heavy": true, "updated_at": "soon"})
        compare(GameMode.apply(badStamp, test.t0), false, "unparsable updated_at is not paused")
        // refresh() must reach the same verdict on the text it already holds
        GameMode.apply(test.flagOn, test.t0)
        compare(GameMode.refresh(test.t0 + 1000), true, "refresh keeps a fresh flag")
        compare(GameMode.refresh(test.t0 + 400000), false, "refresh fails open when stale")
        console.log("GAMEMODE fail-open ok")
    }

    // ---- 2. the paused deck ----------------------------------------------
    function test_03_deck_stops() {
        verify(deck !== null, "deck loaded")
        compare(deck.live, true, "live while no game runs")
        wait(200)
        var before = deck.tick
        verify(before > 0, "the tick runs while live, tick=" + before)
        verify(deck.ticking, "ticker running while live")
        verify(deck.knotSwarmItem.running, "knot running while live")
        verify(deck.crewWidget.shown, "widgets shown while live")
        verify(envHost.item.running, "shader running while live")

        GameMode.apply(test.flagOn, test.t0)
        wait(120)
        compare(deck.live, false, "live false while paused")
        compare(deck.ticking, false, "ticker stopped")
        compare(deck.knotSwarmItem.running, false, "knot stopped")
        compare(deck.crewWidget.shown, false, "widgets hidden")
        compare(deck.cornerControls.shown, false, "corner controls hidden")
        compare(envHost.item.running, false, "shader paused")

        var frozen = deck.tick
        wait(300)
        compare(deck.tick, frozen, "the tick is frozen while paused")
        console.log("GAMEMODE pause stops the deck at tick " + frozen)
    }

    // ---- 3. focus view and the 8 ms launcher follow ----------------------
    function test_04_focus_and_launcher_stop() {
        deck.view = "crew"
        wait(120)
        compare(deck.focusDimActive, true, "FocusDim active with Crew open")
        deck.launcherBand.trackPointer(100)
        wait(60)
        verify(deck.launcherBand.pointerFollowRunning, "pointer follow runs when moved")

        GameMode.apply(test.flagOn, test.t0)
        wait(120)
        compare(deck.focusDimActive, false, "FocusDim off while paused with Crew open")
        compare(deck.launcherBand.pointerFollowRunning, false, "8 ms pointer follow stopped")

        GameMode.apply(test.flagOff, test.t0)
        wait(120)
        compare(deck.focusDimActive, true, "FocusDim back after resume")
        deck.view = ""
        console.log("GAMEMODE focus dim and launcher follow ok")
    }

    // ---- 4. resume --------------------------------------------------------
    function test_05_resume_restores() {
        deck.shown = true
        GameMode.apply(test.flagOn, test.t0)
        wait(120)
        GameMode.apply(test.flagOff, test.t0)
        wait(60)
        compare(deck.live, true, "live again after resume")
        compare(deck.ticking, true, "ticker running again")
        compare(deck.knotSwarmItem.running, true, "knot running again")
        compare(deck.crewWidget.shown, true, "widgets shown again")
        compare(deck.cornerControls.shown, true, "corner controls back")
        compare(envHost.item.running, true, "shader back")
        var before = deck.tick
        wait(250)
        verify(deck.tick > before, "the tick advances after resume, "
               + before + " -> " + deck.tick)
        console.log("GAMEMODE resume restores within a frame")
    }

    // ---- 5. the shader itself does not draw while paused -----------------
    function test_06_environment_shader_hidden() {
        var shader = null
        var kids = envHost.item.children
        for (var i = 0; i < kids.length; i++) {
            if (kids[i].objectName === "envShader")
                shader = kids[i]
        }
        verify(shader !== null, "Environment exposes its ShaderEffect")
        GameMode.apply(test.flagOff, test.t0)
        wait(60)
        compare(shader.visible, true, "shader visible while live")
        GameMode.apply(test.flagOn, test.t0)
        wait(60)
        compare(shader.visible, false, "shader not drawn while paused")
        GameMode.apply(test.flagOff, test.t0)
        wait(60)
        compare(shader.visible, true, "shader drawn again after resume")
        console.log("GAMEMODE environment shader ok")
    }
}
