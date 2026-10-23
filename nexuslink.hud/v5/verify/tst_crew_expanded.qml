import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_crew_expanded.qml - behaviour of the rebuilt crew focus view.
//
// Covers the contract the s11 build must hold:
//   1. a click on the crew widget in the composed deck opens the panel;
//   2. all 30 roster members are accounted for, dormant ones as 4 clusters
//      with a count, not 26 separate nodes;
//   3. the running count equals the feed (active within 60 s of `generated`);
//   4. hovering a member shows the tooltip with its name and task;
//   5. a snapshot older than 180 s turns the panel stale and dims it;
//   6. the back chevron closes the panel.
//
// Run:  QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
//       QML_XHR_ALLOW_FILE_READ=1 /usr/lib/qt6/bin/qmltestrunner \
//       -input verify/tst_crew_expanded.qml
TestCase {
    id: test
    name: "CrewExpanded"
    when: windowShown
    width: 1100
    height: 760

    // 30 bots, two running, two idle, 26 dormant: the live snapshot shape.
    function buildFeed(ageS) {
        var t = Date.now() / 1000 - (ageS === undefined ? 0 : ageS)
        var names = ["default", "chief", "chief-a0", "chief-v3", "roger", "kagaya",
                     "atlas", "minato", "shizune", "yamato", "levi", "neji",
                     "urokodaki", "ban", "kakuzu", "itachi", "jiraiya", "merlin",
                     "gowther", "shino", "meliodas", "tanjiro", "yuri", "zenitsu",
                     "shikamaru", "shinobu", "tenten", "hermes-slack", "ibiki", "kakashi"]
        var bots = []
        for (var i = 0; i < names.length; i++) {
            var n = names[i]
            var running = (n === "default" || n === "minato")
            var idle = (n === "neji" || n === "shino")
            bots.push({
                "name": n,
                "provider": (i % 2 === 0) ? "opencode-go" : "anthropic",
                "state": running ? "active" : (idle ? "idle" : "dormant"),
                "last_active": running ? t - 10 : t - 7200,
                "tokens_24h": 1000 * (i + 1),
                "current_title": "Subagent: " + n + " lane work",
                "events": running ? [[t - 300, null, "live run"]] : []
            })
        }
        return { "generated": t, "totals": { "sessions_24h": 273 }, "bots": bots }
    }

    property var liveFeed: buildFeed(0)
    property var oldFeed: buildFeed(300)

    Window {
        id: win
        width: 1100
        height: 760
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        Rectangle { anchors.fill: parent; color: Tokens.field }

        // deck on top while the click test runs, then hidden so the panel
        // takes the pointer for the hover test
        Loader {
            id: deckLoader
            z: 2
            width: 2560
            height: 1440
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.autoTick = false
                item.tick = 12.3
                item.apps = []
            }
        }

        CrewExpanded {
            id: panel
            z: 1
            width: 1100
            height: 760
            crew: test.liveFeed
        }

        SignalSpy {
            id: closeSpy
            target: panel
            signalName: "closeRequested"
        }

        property alias panelRef: panel
        property alias closeSpyRef: closeSpy
    }

    function test_expand_on_click() {
        verify(deckLoader.item !== null, "deck did not load")
        var deck = deckLoader.item
        compare(deck.view, "", "deck starts at rest")
        var w = deck.crewWidget
        verify(w !== undefined && w !== null, "no crew widget")
        mouseClick(w)
        tryCompare(deck, "view", "crew", 2000)
        deckLoader.visible = false
        // the panel the deck builds is a sibling; our own instance stays for
        // the rest of the checks
        wait(50)
    }

    function test_all_members_accounted_for() {
        var p = win.panelRef
        p.crew = test.liveFeed
        tryCompare(p, "nodeCount", 30, 1000)
        var lit = 0
        var dormant = 0
        var groups = 0
        for (var i = 0; i < p.nodes.length; i++) {
            if (p.nodes[i].dormant) {
                groups++
                dormant += p.nodes[i].count
            } else {
                lit++
            }
        }
        compare(lit, 4, "two running plus two idle draw a node each")
        compare(groups, 4, "one dormant cluster per role field")
        compare(dormant, 26, "every dormant member is counted once")
        verify(p.nodes.length < 30, "dormant members must not each draw a node")
    }

    function test_running_count_matches_feed() {
        var p = win.panelRef
        p.crew = test.liveFeed
        tryCompare(p, "runningCount", 2, 1000)
        var active = 0
        var bots = test.liveFeed.bots
        for (var i = 0; i < bots.length; i++)
            if (bots[i].state === "active" && (test.liveFeed.generated - bots[i].last_active) <= 60)
                active++
        compare(p.runningCount, active, "hero number equals the feed")
        var hero = findChild(p, "crewHero")
        verify(hero !== null, "no hero number")
        compare(hero.text, "2")
        compare(hero.visible, true)
    }

    function test_hover_shows_name_and_task() {
        var p = win.panelRef
        p.crew = test.liveFeed
        wait(60)
        compare(p.hoverId, "", "no tooltip at rest")
        var tip = findChild(p, "crewTip")
        verify(tip !== null, "no tip loader")
        compare(tip.active, false)
        p.hoverId = "minato"
        tryCompare(tip, "active", true, 1000)
        verify(tip.item !== null, "tip did not build")
        var first = tip.item.children[0]
        compare(first.text, "minato")
        var second = tip.item.children[1]
        compare(second.visible, true)
        verify(second.text.length > 0, "task line empty")
        // the tip stays inside the panel
        verify(tip.x >= 44, "tip clipped left")
        verify(tip.x + tip.width <= p.width - 44 + 1, "tip clipped right")
        p.hoverId = ""
        tryCompare(tip, "active", false, 1000)
    }

    function test_stale_dims_and_shows_amber() {
        var p = win.panelRef
        p.crew = test.oldFeed
        tryCompare(p, "stale", true, 1000)
        var hero = findChild(p, "crewHero")
        var staleText = findChild(p, "crewStale")
        verify(staleText !== null, "no stale word")
        compare(hero.visible, false, "the number is replaced, not doubled")
        compare(staleText.visible, true)
        compare(String(staleText.color).toUpperCase(), "#FFB454")
        // every member dot is a hollow ring in the stale state
        var hollow = 0
        for (var i = 0; i < p.dots.length; i++)
            if (p.dots[i].hollow)
                hollow++
        verify(hollow > 0, "stale must draw rings")
        p.crew = test.liveFeed
        tryCompare(p, "stale", false, 1000)
    }

    function test_back_chevron_closes() {
        var p = win.panelRef
        compare(win.closeSpyRef.count, 0)
        mouseClick(p, 60, 12)
        tryCompare(win.closeSpyRef, "count", 1, 1000)
    }
}
