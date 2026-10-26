import QtQuick
import QtTest
import "../kit"

// tst_knot_remap.qml - the knot must come back after the surface is unmapped.
//
// Why this exists (live, 2026-10-26): DP-2 was covered by a maximised window,
// the occlusion pause unmapped the HUD surface, and when the output was clear
// again every widget was lit and animating while the knot box held 0 lit
// pixels. The knot is drawn through two non-live ShaderEffectSource captures
// (live/DeckView.qml knotCache, live/KnotSwarm.qml pointTexture). The top one
// is re-grabbed by the 24 Hz tick, so it heals with the next frame. The point
// texture was grabbed exactly once at load and nothing ever re-rendered it, so
// a texture lost while unmapped stays blank: knot.vert reads every dot's radius
// and luma from that asset, so a blank asset draws nothing at all.
//
// Gates:
//   1. a remap (hostVisible false -> true) re-grabs BOTH captures
//   2. a resume (shown false -> true) does the same
//   3. the tick stops while the surface is unmapped and runs again after
//   4. the shader time is wrapped to 330 s (the common period of the 5.5 s
//      breath and the 30 s sweep), so a float32 uniform never drifts
//
// The pixel half of the gate is tools/linux/measure/knot-remap.sh: it renders
// the deck at t0, after a remap and at t = 6 h through the GL harness and
// requires the knot box luma within 3 percent of t0. qmltestrunner here runs on
// the software scene backend, which draws no ShaderEffect, so it can only
// assert the state machine (a still on that backend grades nothing).
//
// Run (offscreen, software, low priority):
//   env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic \
//     nice -n 19 /usr/lib/qt6/bin/qmltestrunner -input tst_knot_remap.qml
TestCase {
    id: test
    name: "KnotRemap"
    when: windowShown
    width: 2560
    height: 1440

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
                item.autoTick = true
                item.shown = true
                item.hostVisible = true
            }
        }
    }

    readonly property var deck: deckLoader.item
    readonly property var knot: deck ? deck.knotSwarmItem : null

    function init() {
        GameMode.reset()
        if (deck) {
            deck.view = ""
            deck.findOpen = false
            deck.shown = true
            deck.hostVisible = true
            deck.tick = 0
        }
        wait(80)
    }

    // ---- 1. remap re-grabs both captures ---------------------------------
    function test_01_remap_regrabs_the_knot() {
        verify(deck !== null && knot !== null, "deck and knot loaded")
        var before = deck.knotRefreshes
        var pointsBefore = knot.pointsGrabs

        deck.hostVisible = false
        compare(deck.knotRefreshes, before, "an unmap alone does not re-grab")

        deck.hostVisible = true
        compare(deck.knotRefreshes, before + 1, "the remap re-grabs the knot cache")
        compare(knot.pointsGrabs, pointsBefore + 1, "the remap re-grabs the point texture")
        console.log("KNOTREMAP remap regrab ok")
    }

    // ---- 2. a resume does the same ---------------------------------------
    function test_02_resume_regrabs_the_knot() {
        var before = deck.knotRefreshes
        var pointsBefore = knot.pointsGrabs

        deck.shown = false
        tryCompare(deck, "live", false)
        deck.shown = true
        tryCompare(deck, "live", true)
        compare(deck.knotRefreshes, before + 1, "the resume re-grabs the knot cache")
        compare(knot.pointsGrabs, pointsBefore + 1, "the resume re-grabs the point texture")
        console.log("KNOTREMAP resume regrab ok")
    }

    // ---- 3. the tick follows the surface ---------------------------------
    function test_03_tick_follows_the_surface() {
        tryCompare(deck, "ticking", true)
        deck.hostVisible = false
        tryCompare(deck, "ticking", false)
        deck.hostVisible = true
        tryCompare(deck, "ticking", true)
        // and it keeps writing while nothing pauses it
        var t0 = deck.tick
        wait(200)
        verify(deck.tick > t0, "the tick advances after the remap")
        console.log("KNOTREMAP tick follows the surface ok")
    }

    // ---- 4. the shader clock is wrapped, not growing ---------------------
    function test_04_time_wrap() {
        deck.tick = 0
        compare(Number(knot.tw), 0, "t = 0 wraps to 0")
        deck.tick = 330
        verify(Math.abs(knot.tw - 0) < 0.001, "t = 330 wraps to 0 (one full period)")
        deck.tick = 21600                    // six hours, the state the live
        verify(knot.tw >= 0 && knot.tw < 330, "six hours stays inside one period")
        verify(Math.abs(knot.tw - 150) < 0.001, "six hours wraps to 150 s")
        // the whole point of the wrap: the two motion terms keep their phase
        deck.tick = 150 + 330 * 1000
        verify(Math.abs(knot.tw - 150) < 0.001, "a large t keeps the same phase")
        console.log("KNOTREMAP time wrap ok")
    }
}
