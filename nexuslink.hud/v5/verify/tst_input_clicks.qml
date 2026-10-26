import QtQuick
import QtTest

// tst_input_clicks.qml - pointer clicks on the composed s10 deck.
//
// Composes the scene the way HudV4 does for the command window (full bleed):
// an opaque base, the Environment slot under it, and DeckView with
// underEnvironment true. Synthetic mouse clicks land on the widget centres and
// the Find pill centre, then the deck's own state is read back.
//
// Run (offscreen, software, low priority):
//   env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic \
//     nice -n 19 ionice -c3 /usr/lib/qt6/bin/qmltestrunner -maxwarnings 0 \
//     -input nexuslink.hud/v5/verify/tst_input_clicks.qml
//
// Centres are deck coordinates (2560 x 1440). Find pill rest centre: the rest
// pill is drawn at 1960,338 (380 x 68) and FindPill's overlay sits at 40,-42.
TestCase {
    id: test
    name: "InputClicks"
    when: windowShown
    width: 2560
    height: 1440

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true

        Rectangle {
            anchors.fill: parent
            color: "#06080a"
        }

        Loader {
            id: envHost
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/Environment.qml")
        }

        Loader {
            id: deckLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.autoTick = true
                item.shown = true
                item.underEnvironment = true
                item.crew = ({})
            }
        }
    }

    property var deck: deckLoader.item

    function centre(it) {
        return { x: it.x + it.width / 2, y: it.y + it.height / 2 }
    }

    function test_01_find_pill_click_opens() {
        wait(100)
        verify(deck !== null, "deck loaded")
        compare(deck.findOpen, false)
        // rest pill centre: 1960 + 40 + 190, 338 - 42 + 34
        mouseClick(win.contentItem, 2190, 330)
        wait(120)
        compare(deck.findOpen, true)
    }

    function test_02_crew_click_expands() {
        deck.findOpen = false
        deck.view = ""
        wait(400)
        var c = centre(deck.crewWidget)
        mouseClick(win.contentItem, c.x, c.y)
        // macOS offscreen swaps frames more slowly than Linux: poll for the
        // state instead of assuming the click has been through a frame in 120 ms.
        tryVerify(function () { return deck.view === "crew" }, 800)
        compare(deck.view, "crew")
    }

    function test_03_mac_click_reaches_widget() {
        deck.view = ""
        wait(400)
        var clicks = macSpy.count
        var c = centre(deck.macWidget)
        mouseClick(win.contentItem, c.x, c.y)
        wait(60)
        compare(macSpy.count, clicks + 1)
    }

    // Fixture link (same shape as fixtures/link.json) with a fresh timestamp.
    function freshLink(n, ageS) {
        var s = []
        for (var i = 0; i < n; i++)
            s.push(4 + (i * 7) % 40)
        s[5] = 92
        return {
            ts: Date.now() / 1000 - (ageS || 0),
            route: "direct", tunnel: "active",
            rtt_ms: { last: 5, median: 7.5, min: 4, max: 92, samples: s },
            mac: { batt: 100, state: "charged", rem: null, load: [3.94, 4.45, 4.81],
                   up_min: 13, thermal: "nominal",
                   kanban: { running: 0, ready: 1, blocked: 15 } }
        }
    }

    function test_04_mac_click_expands() {
        deck.view = ""
        deck.link = freshLink(60, 0)
        wait(400)
        var c = centre(deck.macWidget)
        mouseClick(win.contentItem, c.x, c.y)
        wait(500)
        compare(deck.view, "mac")
    }

    function test_05_mac_view_shows_fresh_link() {
        deck.view = ""
        deck.link = freshLink(60, 0)
        wait(400)
        deck.view = "mac"
        wait(500)
        var p = deck.macPanelItem
        verify(p !== null, "mac panel loaded")
        compare(p.linkState, "fresh")
        compare(p.shownSamples, 60)
        compare(p.thermalText, "nominal")
        compare(p.kanbanState, "ok")
        // MACLINK-STORAGE (t_9a46cf68) added RAM, disk, load, a caption and the
        // computation footer to this panel: still one screen, no wall of text.
        verify(p.wordCount < 60, "under 60 words at rest, got " + p.wordCount)
    }

    function test_06_mac_view_stale_and_error() {
        deck.view = ""
        deck.link = freshLink(60, 60)
        wait(400)
        deck.view = "mac"
        wait(500)
        compare(deck.macPanelItem.linkState, "stale")
        deck.view = ""
        deck.link = null
        wait(400)
        deck.view = "mac"
        wait(500)
        compare(deck.macPanelItem.linkState, "error")
        compare(deck.macPanelItem.heroText, "")
    }

    function test_07_mac_dismiss_click_closes() {
        deck.link = freshLink(60, 0)
        deck.view = "mac"
        wait(500)
        mouseClick(win.contentItem, 100, 1300)
        tryVerify(function () { return deck.view === "" }, 800)
        compare(deck.view, "")
    }

    SignalSpy {
        id: macSpy
        target: deck ? deck.macWidget : null
        signalName: "clicked"
    }

    // ---- slot geometry (card POPUP-POLISH, item 5) -------------------------
    // The numbers are hud-candidates/comp-r1/s10/s10-spacing.json, boxes key.
    // LOCAL retired and the AGENTS widget took its box; the old AGENTS box under
    // the launcher band is deliberately empty now.
    function test_08_slot_geometry() {
        var eps = 1.5
        function near(a, b) { return Math.abs(a - b) <= eps }

        var agents = deck.agentsWidget
        verify(agents !== null, "the deck has no agents widget")
        verify(near(agents.x, 1991.3), "agents x is " + agents.x + ", want 1991.3 (LOCAL slot)")
        verify(near(agents.y, 451.7), "agents y is " + agents.y + ", want 451.7 (LOCAL slot)")
        verify(near(agents.width, 470.2), "agents width is " + agents.width + ", want 470.2")
        verify(near(agents.height, 222.2), "agents height is " + agents.height + ", want 222.2")

        // The boxes that did not move. The widget ITEM origin is the s10 box
        // origin minus the offset its own drawing starts at, which DeckView
        // records at each widget (crew 0.2,24.6 - mac 0.2,4.1 - storage -0.1,3.8);
        // the AGENTS widget draws from its own origin, so it sits on the box.
        var want = ([
            ["crew", deck.crewWidget, 184.2, 223.4],
            ["mac", deck.macWidget, 169.1, 688.8],
            ["storage", deck.storageWidget, 2001.4, 769.2],
            ["quests", deck.questsWidget, 2060, 84],
            ["now_playing", deck.nowPlayingWidget, 80, 84]
        ])
        for (var i = 0; i < want.length; i++) {
            var w = want[i][1]
            verify(w !== null, "no " + want[i][0] + " widget")
            verify(near(w.x, want[i][2]), want[i][0] + " x is " + w.x + ", want " + want[i][2])
            verify(near(w.y, want[i][3]), want[i][0] + " y is " + w.y + ", want " + want[i][3])
        }

        // nothing sits in the old AGENTS box (161.2, 1084, 346.3 x 129)
        var occupants = [deck.crewWidget, deck.macWidget, deck.storageWidget,
                         deck.agentsWidget, deck.questsWidget, deck.nowPlayingWidget]
        for (i = 0; i < occupants.length; i++) {
            var o = occupants[i]
            var inside = o.x < 161.2 + 346.3 && o.x + o.width > 161.2
                      && o.y < 1084 + 129 && o.y + o.height > 1084
            verify(!inside, "the old AGENTS slot is not empty: " + o.objectName
                   + " sits at " + o.x + "," + o.y)
        }

        // and no LOCAL widget is left on the deck
        var leftovers = []
        findByName(deck, "localWidget", leftovers)
        compare(leftovers.length, 0, "the LOCAL widget is gone from the deck")
    }

    function findByName(item, name, out) {
        if (item === null || item === undefined || item.children === undefined)
            return out
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c.objectName === name || (name === "localWidget" && c.localAi !== undefined))
                out.push(c)
            findByName(c, name, out)
        }
        return out
    }
}
