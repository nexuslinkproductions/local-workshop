import QtQuick
import QtTest
import "../live"

// tst_popup_stable.qml - the deck must not move behind a popup (card
// POPUP-POLISH, items 1 and 2), and the launcher must keep its glyphs.
//
// Measured on the live build 3c169c3, in Marcel's words: "when going into crew
// view or any other pop up, some of the app icons disappear and reappear when
// going back out" and "everything moves in the background when a pop up is
// expanded".
//
// Three roots, held here:
//   1. the FocusDim blur is the stage's OWN layer.effect. As a sibling effect
//      that drew a hidden stage it made every nested layer.effect (the glyph
//      wash on all 11 launcher tiles and all 5 corner controls) draw nothing.
//      The RENDERED half of that fix is tools/mac/polish-stills.sh, which counts
//      lit pixels per tile AND per corner control in every popup state.
//   2. the focus stage carried a 0.965 scale, which moved every widget and the
//      launcher band by up to 38 px. It is gone: with a focus view open the
//      stage scale is 1 and every rect is where it was at rest, measured in DECK
//      coordinates (mapToItem), not in the widget's own parent.
//   3. the proximity field pushed and grew widgets while a popup was open, and
//      the idle drift kept wandering. A popup never pushes: with a focus view
//      open every widget is still (pushAnim 0, drift 0, grow 0).
//
// Run: tools/mac/run-qml-tests.sh tst_popup_stable
TestCase {
    id: test
    name: "PopupStable"
    when: windowShown
    width: 2560
    height: 1440

    property var appsModel: []

    function loadApps() {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "../live/assets/apps.json", false)
        xhr.send()
        if (xhr.status === 0 || xhr.status === 200)
            test.appsModel = JSON.parse(xhr.responseText).apps
    }

    DeckView {
        id: deck
        x: 0
        y: 0
        width: 2560
        height: 1440
        autoTick: false
        tick: 12.3
        apps: test.appsModel
        pointerOverride: true
        pointerForcedInside: true
        // the pointer sits on the crew widget, which is the case that used to
        // grow one widget and shove its neighbours
        pointerForcedX: 388
        pointerForcedY: 388
    }

    readonly property var watch: [deck.crewWidget, deck.macWidget, deck.storageWidget,
                                 deck.agentsWidget, deck.nowPlayingWidget, deck.todayWidget]

    function tiles() {
        var arc = deck.launcherBand
        var out = []
        for (var i = 0; i < arc.children.length; i++) {
            var t = arc.children[i]
            if (t && t.index !== undefined && t.app !== undefined)
                out.push(t)
        }
        return out
    }

    // tryVerify acts on the test object; this one polls any item
    function waitFor(pred, item, timeout) {
        var deadline = Date.now() + timeout
        while (Date.now() < deadline) {
            if (pred(item))
                return true
            wait(40)
        }
        return pred(item)
    }

    // Deck coordinates. A parent-relative x/y would miss exactly the bug this
    // watches for: the whole HUD content sits inside the focus stage, so a
    // stage transform moves every widget without touching w.x or w.y.
    function rectOf(w) {
        var p = w.mapToItem(deck, 0, 0)
        return [Math.round(p.x), Math.round(p.y), Math.round(w.width), Math.round(w.height)]
    }

    readonly property var stage: findChild(deck, "focusStage")

    function test_01_pointer_grows_and_pushes_at_rest() {
        test.loadApps()
        compare(deck.view, "", "the deck starts at rest")
        wait(400)                                  // the grow spring settles
        verify(deck.crewWidget.grow > 0.5,
               "the field must grow the widget under the pointer, saw " + deck.crewWidget.grow)
        verify(Math.abs(deck.macWidget.pushAnimX) + Math.abs(deck.macWidget.pushAnimY) > 0.01,
               "the field must push a neighbour at rest")
        verify(Math.abs(deck.crewWidget.driftX) + Math.abs(deck.crewWidget.driftY) > 0.01,
               "the idle drift must be alive at rest")
        compare(test.tiles().length, 11, "eleven launcher tiles")
        compare(test.stage.scale, 1, "the focus stage is unscaled at rest")
    }

    function test_02_every_popup_holds_the_deck_still() {
        test.loadApps()
        wait(300)
        var rest = []
        for (var i = 0; i < test.watch.length; i++)
            rest.push(test.rectOf(test.watch[i]))
        var tileRest = []
        for (i = 0; i < test.tiles().length; i++)
            tileRest.push(test.rectOf(test.tiles()[i]))

        var states = ["crew", "agents", "mac", "storage"]
        for (var s = 0; s < states.length; s++) {
            deck.view = states[s]
            wait(300)
            // the popup is really open, or this case proves nothing
            compare(deck.focusActive, true, "focus view must be active for " + states[s])
            for (i = 0; i < test.watch.length; i++) {
                var w = test.watch[i]
                // grow and push are springs: they settle on the target over a
                // few hundred ms, so they are waited for, not sampled once
                var ok = waitFor(function (x) {
                    return Math.abs(x.grow) < 0.01 && Math.abs(x.pushAnimX) < 0.01
                           && Math.abs(x.pushAnimY) < 0.01
                }, w, 2500)
                verify(ok, "the deck still moves behind " + states[s] + ": grow=" + w.grow
                       + " push=" + w.pushAnimX + "," + w.pushAnimY)
                compare(w.driftX, 0, "drift x behind " + states[s])
                compare(w.driftY, 0, "drift y behind " + states[s])
                // the rect itself, as the card asks: all other widget rects identical
                compare(test.rectOf(w), rest[i], "rect moved behind " + states[s])
            }
            // the deck itself: the stage must dim in place, never scale. That the
            // glyphs are still DRAWN is not provable from item properties (the
            // failure was a texture/composite one) and is graded on the rendered
            // frames by tools/mac/polish-stills.sh instead.
            compare(test.stage.scale, 1, "the focus stage scales behind " + states[s])
            compare(test.tiles().length, tileRest.length,
                    "tile count changed behind " + states[s])
            for (i = 0; i < test.tiles().length; i++)
                compare(test.rectOf(test.tiles()[i]), tileRest[i],
                        "launcher tile " + i + " moved behind " + states[s])
            deck.view = ""
            wait(200)
        }

        // and Find, which is the same focus state through a different door
        deck.findOpen = true
        wait(300)
        compare(deck.focusActive, true)
        for (i = 0; i < test.watch.length; i++) {
            var f = test.watch[i]
            verify(waitFor(function (x) {
                return Math.abs(x.grow) < 0.01 && Math.abs(x.pushAnimX) < 0.01
            }, f, 2500), "the deck still moves behind Find: grow=" + f.grow)
            compare(test.rectOf(f), rest[i], "rect moved behind Find")
        }
        compare(test.stage.scale, 1, "the focus stage scales behind Find")
        deck.findOpen = false
        wait(300)

        // closing restores the pointer behaviour: the gate is not a dead field
        verify(deck.crewWidget.grow > 0.5, "the field comes back after the last popup")
        compare(test.stage.scale, 1, "the stage stays unscaled after closing")
    }
}
