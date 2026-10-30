import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_quests_scroll.qml - QUESTS-OPS part A: every quest row is reachable.
//
// Root cause read from the live build af5b9b2: QuestsExpanded sliced its rows
// at maxRows 9 and drew a "+N more open" line, but the panel had no Flickable
// anywhere, so rows past the ninth could never be reached. The same card's
// second defect was positional: the three list popups sat at hand-placed
// points (60,190 and 160,300) on a 2560 x 1440 deck instead of centred.
//
// Held here, with 30 fixture rows:
//   1. the LIST state is capped at the crew popup's 560 px ceiling:
//      listTop 150 + 7 rows + footerH 44 = 558, never more
//   2. the content is 30 * 52 tall and every row is reachable: Down walks all
//      29 steps with the selected row inside the viewport at each step, End
//      pins the scroll to the last row, Home returns to the first
//   3. the 3 px scroll bar exists only while the content does not fit, and its
//      height is the viewport share of the content
//   4. PageUp/PageDown move one 7-row viewport and the selected row is never
//      left outside the window
//   5. every popup's centre maps to the deck centre (1280, 720) within 1 px,
//      including through the list-to-detail height morph
//   6. the footer keeps one counter line: "N open" for the whole pool
//
// Keys are driven through the panel's navKey(), the same entry the Keys
// handlers dispatch to: the offscreen platform never grants active focus, so
// a synthetic keyClick would reach no item (that is why tst_crew_list runs on
// cocoa; this suite stays offscreen because it never needs a real key event).
//
// Run: tools/mac/run-qml-tests.sh tst_quests_scroll
TestCase {
    id: test
    name: "QuestsScroll"
    when: windowShown
    width: 2560
    height: 1440

    property var feed30: makeJobs(30)
    property var feed5: makeJobs(5)

    function makeJobs(n) {
        var out = []
        for (var i = 0; i < n; i++) {
            out.push({
                "id": "j" + i,
                "title": "card " + i,
                "state": i % 3 === 0 ? "running" : (i % 3 === 1 ? "blocked" : "waiting"),
                "host": i % 2 === 0 ? "Mac" : "Linux",
                "age_s": i * 120,
                "next": "step " + i
            })
        }
        return { "jobs": out }
    }

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        Rectangle { anchors.fill: parent; color: Tokens.field }

        // The panel alone, for the scroll contract. It carries a config the
        // same way the deck injects one, so the rows come out in the ops
        // order (QUESTS-OPS part B1), not feed order.
        QuestsConfig { id: conf }
        QuestsExpanded {
            id: panel
            x: 850
            y: 441
            jobs: test.feed30
            config: conf
            instant: true
        }

        // The deck, for the centring contract (painted over the panel).
        DeckView {
            id: deck
            x: 0
            y: 0
            width: 2560
            height: 1440
            autoTick: false
            instantFocus: true
            tick: 12.3
            jobs: test.feed30
        }
    }

    function rowInWindow(list, i) {
        var top = i * list.rowHeight
        return top >= list.scroller.contentY - 0.01
               && top + list.rowHeight <= list.scroller.contentY + list.height + 0.01
    }

    function panelFor(v) {
        if (v === "quests")
            return deck.questsPanelItem
        if (v === "crew")
            return deck.crewPanelItem
        if (v === "agents")
            return deck.agentsPanelItem
        if (v === "mac")
            return deck.macPanelItem
        return null
    }

    // tryVerify acts on the test object; this one polls any predicate, the
    // same shape tst_popup_stable carries
    function waitFor(pred, timeout) {
        var deadline = Date.now() + timeout
        while (Date.now() < deadline) {
            if (pred())
                return true
            wait(40)
        }
        return pred()
    }

    function init() {
        panel.jobs = test.feed30
        panel.detailOpen = false
        panel.jobList.setSelection(0)
        deck.view = ""
        wait(20)
    }

    // ------------------------------------------------ 1. the 560 px ceiling
    function test_01_panel_caps_at_seven_rows() {
        compare(panel.rows.length, 30, "every row is handed to the list")
        compare(panel.jobList.count, 30)
        compare(panel.jobList.contentH, 30 * 52, "the content is the whole list")
        compare(panel.jobList.scroller.contentHeight, 30 * 52)
        compare(panel.panelH, 150 + 7 * 52 + 44,
                "listTop + 7 rows + footer = 558")
        verify(panel.panelH <= 560, "the crew ceiling holds: " + panel.panelH)
        compare(panel.countLine, "30 open", "the footer counts the whole pool")
    }

    // ------------------------------------- 2. every row inside the viewport
    function test_02_every_row_reaches_the_window() {
        var list = panel.jobList
        compare(list.selectedIndex, 0, "the selection opens on the first row")
        for (var i = 1; i < 30; i++) {
            panel.navKey(Qt.Key_Down)
            compare(list.selectedIndex, i, "Down selects row " + i)
            verify(rowInWindow(list, i),
                   "row " + i + " is inside the viewport, contentY="
                   + list.scroller.contentY)
        }
        compare(list.selectedIndex, 29, "the last row is reachable")
        panel.navKey(Qt.Key_End)
        compare(list.selectedIndex, 29)
        verify(rowInWindow(list, 29), "End keeps the last row in view")
        compare(list.scroller.contentY, list.scrollMax,
                "End pins the scroll to the bottom")
        panel.navKey(Qt.Key_Home)
        compare(list.selectedIndex, 0)
        verify(rowInWindow(list, 0), "Home lands back on the first row")
        compare(list.scroller.contentY, 0)
    }

    // --------------------------------------- 3. the bar tracks the share
    function test_03_the_bar_tracks_the_share() {
        var list = panel.jobList
        var bar = list.scrollBarItem
        verify(bar !== null && bar !== undefined, "the scroll bar exists")
        compare(bar.visible, true, "shown while 30 rows do not fit")
        compare(bar.width, 3, "a 3 px bar, not dots")
        var expect = list.height * list.height / list.contentH
        verify(Math.abs(bar.height - expect) < 1,
               "the bar is the viewport share: " + bar.height + " vs " + expect)
        list.lastRow()
        verify(Math.abs(bar.y + bar.height - list.height) < 1,
               "scrolled to the end, the bar sits at the bottom")
        list.firstRow()
        panel.jobs = test.feed5
        compare(list.contentH, 5 * 52)
        compare(bar.visible, false, "hidden when the rows fit")
        compare(panel.panelH, 150 + 5 * 52 + 44,
                "and the panel shrinks with it")
        panel.jobs = test.feed30
    }

    // ------------------------------------- 4. pages move one viewport
    function test_04_pages_keep_the_selection_in_view() {
        var list = panel.jobList
        list.setSelection(0)
        panel.navKey(Qt.Key_PageDown)
        compare(list.selectedIndex, 7, "PageDown moves one 7-row viewport")
        verify(rowInWindow(list, 7))
        panel.navKey(Qt.Key_PageDown)
        compare(list.selectedIndex, 14)
        verify(rowInWindow(list, 14))
        panel.navKey(Qt.Key_End)
        compare(list.selectedIndex, 29)
        verify(rowInWindow(list, 29), "the selected row is in view after End")
        panel.navKey(Qt.Key_PageUp)
        compare(list.selectedIndex, 22)
        verify(rowInWindow(list, 22), "and after PageUp")
        // Enter opens the selected row through the same openJob a click uses.
        // QUESTS-OPS part B1 sorted the rows: index 22 is the third waiting
        // card under the ops order, j23
        compare(String(panel.rows[22].id), "j23", "the sorted row 22")
        panel.navKey(Qt.Key_Return)
        compare(panel.detailOpen, true)
        compare(String(panel.selectedJob.id), String(panel.rows[22].id))
        panel.back()
        compare(panel.detailOpen, false)
    }

    // --------------------------------------- 5. centred on the deck centre
    function test_05_every_popup_centres_on_the_deck() {
        var views = ["quests", "crew", "agents", "mac"]
        for (var v = 0; v < views.length; v++) {
            deck.view = views[v]
            verify(waitFor(function () {
                return panelFor(views[v]) !== null
            }, 2000), "the " + views[v] + " popup loaded")
            var item = panelFor(views[v])
            var c = item.mapToItem(deck, item.width / 2, item.height / 2)
            verify(Math.abs(c.x - 1280) <= 1,
                   views[v] + " centre x is the deck centre: " + c.x)
            verify(Math.abs(c.y - 720) <= 1,
                   views[v] + " centre y is the deck centre: " + c.y)
            deck.view = ""
            wait(50)
        }
        // and the centre holds through the list-to-detail height morph
        deck.view = "quests"
        verify(waitFor(function () { return deck.questsPanelItem !== null }, 2000))
        var qp = deck.questsPanelItem
        qp.openJob(qp.rows[0])
        compare(qp.detailOpen, true)
        compare(qp.panelH, 720)
        var c2 = qp.mapToItem(deck, qp.width / 2, qp.height / 2)
        verify(Math.abs(c2.x - 1280) <= 1, "still centred on x: " + c2.x)
        verify(Math.abs(c2.y - 720) <= 1,
               "centred through the morph: " + c2.y)
        qp.back()
        deck.view = ""
    }

    // --------------------------------------- 6. the marker is one rule, not a dot
    function test_06_selection_marker_is_a_rule() {
        var list = panel.jobList
        list.setSelection(4)
        var marked = []
        var kids = list.scroller.contentItem.children
        for (var i = 0; i < kids.length; i++) {
            var k = kids[i]
            if (k.objectName === "jobRow" && k.selected === true)
                marked.push(k)
        }
        compare(marked.length, 1, "exactly one row carries the marker")
        compare(marked[0].index, 4, "on the selected row")
        // the marker is a rule under the row plus the white title, never a dot
        var dots = []
        for (i = 0; i < kids.length; i++) {
            var o = kids[i]
            if (o.objectName === "jobRow")
                collectDots(o, dots)
        }
        compare(dots.length, 0, "no square dot in any row: " + dots.join(", "))
    }

    function collectDots(item, out) {
        var kids = item.children
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i]
            if (c.visible === true && c.width === c.height
                    && c.width >= 3 && c.width <= 24 && c.radius !== undefined
                    && c.radius * 2 >= c.width)
                out.push(String(c) + " @ " + Math.round(c.width) + "px")
            collectDots(c, out)
        }
    }
}
