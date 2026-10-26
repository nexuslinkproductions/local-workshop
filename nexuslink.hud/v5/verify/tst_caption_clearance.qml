import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_caption_clearance.qml - the caption to numeral clearance the ink audit
// cannot see (POLISH-2 repair round).
//
// The audit measures painted ink, so a caption line box that crowds the numeral
// below it still passes there: the verifier reverted MacWidget.labelY to 98 and
// the audit printed violations=0. This test measures the line-box gap the way
// the audit's TEXT rows report geometry - the item origin mapped to the widget
// root plus the item's own contentHeight - and requires the caption's bottom to
// sit at least 3 px above the numeral's top. Measured at head: MAC 5.0, AGENTS
// 4.5, CREW 5.0, STORAGE 4.0, < CREW 4.0 px, so 3 px is a floor that passes now
// and fails if a caption goes back down.
//
// One case per widget, so a failure names the widget. The widgets stand at
// their deck slot sizes: AgentsWidget scales its block to fit, and measuring at
// a different size would measure a different layout.
//
// Run: tools/mac/run-qml-tests.sh tst_caption_clearance
TestCase {
    id: test
    name: "CaptionClearance"
    when: windowShown

    property bool loaded: false
    property var linkFeed: ({})
    property var agentsFeed: ({})
    property var crewFeed: ({})
    property var jobsFeed: ({})
    property var disksFeed: []

    function loadJson(rel, fallback) {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", rel, false)
        xhr.send()
        if (xhr.status === 0 || xhr.status === 200)
            return JSON.parse(xhr.responseText)
        return fallback
    }

    function loadFeeds() {
        if (test.loaded)
            return
        var crew = test.loadJson("fixtures/crew-live.json", ({}))
        // the fixture is a real snapshot: shift generated to now so the ages
        // the widgets render are live, same as tst_crew_list does
        if (crew && crew.generated && crew.bots) {
            var delta = Date.now() / 1000 - crew.generated
            crew.generated = Date.now() / 1000
            for (var i = 0; i < crew.bots.length; i++)
                if (typeof crew.bots[i].last_active === "number")
                    crew.bots[i].last_active += delta
        }
        test.linkFeed = test.loadJson("fixtures/maclink.json", ({}))
        test.agentsFeed = test.loadJson("../fixtures/agents.json", ({}))
        test.crewFeed = crew
        test.jobsFeed = test.loadJson("fixtures/jobs.json", ({}))
        test.disksFeed = test.loadJson("fixtures/storage-status.json", ({})).disks || []
        test.loaded = true
    }

    function collectItems(node, out) {
        var kids = node.children
        for (var i = 0; i < kids.length; i++) {
            out.push(kids[i])
            collectItems(kids[i], out)
        }
        return out
    }

    // the caption Text carrying exactly `label`
    function captionItem(widget, label) {
        var all = collectItems(widget, [])
        for (var i = 0; i < all.length; i++) {
            var it = all[i]
            if (it.text !== undefined && it.font !== undefined && it.visible
                    && String(it.text) === label)
                return it
        }
        return null
    }

    // the numeral beside the caption: the largest type on the widget
    function numeralItem(widget) {
        var all = collectItems(widget, [])
        var best = null
        var bestPx = 0
        for (var i = 0; i < all.length; i++) {
            var it = all[i]
            if (it.text === undefined || it.font === undefined || !it.visible
                    || String(it.text).length === 0)
                continue
            var px = it.font.pixelSize > 0 ? it.font.pixelSize : it.font.pointSize
            if (px > bestPx) {
                bestPx = px
                best = it
            }
        }
        return best
    }

    function checkClearance(widget, label) {
        var cap = test.captionItem(widget, label)
        verify(cap !== null, "caption '" + label + "' not found")
        var num = test.numeralItem(widget)
        verify(num !== null, "no numeral text found")
        verify(num !== cap, "numeral picked the caption")
        var capTop = cap.mapToItem(widget, 0, 0)
        var numTop = num.mapToItem(widget, 0, 0)
        var gap = numTop.y - capTop.y - cap.contentHeight
        verify(gap >= 3,
               "'" + label + "' bottom sits " + gap.toFixed(1) +
               " px above the numeral '" + num.text + "' top, need >= 3")
    }

    Window {
        id: win
        width: 1560
        height: 860
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Black.ttf") }

        // deck slot sizes from deck.qml so transforms match the real deck
        MacWidget {
            id: macW
            x: 20
            y: 20
            width: 360
            height: 340
            tick: 1
            link: test.linkFeed
        }
        AgentsWidget {
            id: agentsW
            x: 400
            y: 20
            width: 470.2
            height: 222.2
            tick: 1
            agents: test.agentsFeed
        }
        CrewWidget {
            id: crewW
            x: 890
            y: 20
            width: 408
            height: 330
            tick: 1
            crew: test.crewFeed
        }
        StorageWidget {
            id: storageW
            x: 400
            y: 380
            width: 395
            height: 235
            tick: 1
            disks: test.disksFeed
        }
        CrewExpanded {
            id: crewX
            x: 890
            y: 380
            tick: 1
            crew: test.crewFeed
            jobs: test.jobsFeed
        }
    }

    function test_01_mac_caption_clears_numeral() {
        test.loadFeeds()
        wait(120)
        test.checkClearance(macW, "MAC")
    }

    function test_02_agents_caption_clears_numeral() {
        test.loadFeeds()
        wait(40)
        test.checkClearance(agentsW, "AGENTS")
    }

    function test_03_crew_caption_clears_numeral() {
        test.loadFeeds()
        wait(40)
        test.checkClearance(crewW, "CREW")
    }

    function test_04_storage_caption_clears_numeral() {
        test.loadFeeds()
        wait(40)
        test.checkClearance(storageW, "STORAGE")
    }

    function test_05_crew_expanded_back_clears_hero() {
        test.loadFeeds()
        wait(40)
        test.checkClearance(crewX, "< CREW")
    }
}
