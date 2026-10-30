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
// QUESTS-OPS A-R added the selection repairs an independent verifier measured
// on this Mac: Up and PageUp on the first row dropped the marker instead of
// clamping (the next Up then wrapped to the last row), a wheel scroll left the
// selection behind so the next key pulled the view back to row 0, and openJob
// reset the list to the top so returning from the detail lost the place.
//
// Held here, with 30 fixture rows (300 for the bar's floor):
//   1. the LIST state is capped at the crew popup's 560 px ceiling:
//      listTop 150 + 7 rows + footerH 44 = 558, never more
//   2. the content is 30 * 52 tall, the scroller's contentHeight is the sum
//      of the delegate heights, and every row is reachable: Down walks all
//      29 steps with the selected row inside the viewport at each step, End
//      pins the scroll to the last row, Home returns to the first
//   3. the 3 px scroll bar exists only while the content does not fit, its
//      share of the track is the viewport's share of the content, and the
//      24 px floor holds when 300 rows push the share under it
//   4. PageUp/PageDown move one 7-row viewport and the selected row is never
//      left outside the window
//   5. every popup's centre maps to the deck centre (1280, 720) within 1 px,
//      storage included, and the centre holds while the list-to-detail
//      height morph actually animates
//   6. the footer keeps one counter line: "N open" for the whole pool
//   7. the selection clamps at both ends: Up and PageUp on row 0 stay on 0,
//      Down and PageDown on the last row stay, and an empty list ignores
//      every key without ever jumping
//   8. a scroll that leaves the selected row outside the viewport moves the
//      selection to the first fully visible row, so the next key continues
//      from what the user is looking at
//   9. opening a row and coming back keeps the selected row and the scroll
//      offset; row 0 is only the default the popup opens with
//   10. the deck's ops-middle scene (feed assigned, then row 15 selected in
//      one synchronous block, as verify/deck.qml runs it under qml-shot)
//      lands the list at contentY 468: row 9 first on screen, the thumb
//      below the top of the track
//
// Keys are driven through the panel's navKey(), the same entry the Keys
// handlers dispatch to: the offscreen platform never grants active focus, so
// a synthetic keyClick would reach no item (that is why tst_crew_list runs on
// cocoa; this suite stays offscreen because it never needs a real key event).
// The wheel path is driven through contentY, the one seam every pointer
// scroll (wheel, drag, flick) shares.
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
    property var feed300: makeJobs(300)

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
        if (v === "storage")
            return deck.storagePanelItem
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
        var list = panel.jobList
        compare(panel.rows.length, 30, "every row is handed to the list")
        compare(list.count, 30)
        compare(list.contentH, 30 * 52, "the content is the whole list")
        // the scroller's height is measured from the delegates, not read back
        // from the same binding it sets
        var sum = 0
        var kids = list.scroller.contentItem.children
        for (var i = 0; i < kids.length; i++)
            if (kids[i].objectName === "jobRow")
                sum += kids[i].height
        compare(list.scroller.contentHeight, sum,
                "the scroller's contentHeight is the sum of the delegate heights")
        compare(panel.panelH, 150 + 7 * 52 + 44,
                "listTop + 7 rows + footer = 558, inside the crew ceiling")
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
        // the contract, not the implementation's formula: the bar's share of
        // the track is the viewport's share of the content
        var share = list.height / list.contentH
        verify(Math.abs(bar.height - share * list.height) < 1,
               "the bar's share of the track is the viewport's share: "
               + bar.height + " vs " + share * list.height)
        list.lastRow()
        verify(Math.abs(bar.y + bar.height - list.height) < 1,
               "scrolled to the end, the bar sits at the bottom")
        // the 24 px floor: 300 rows push the share well under it
        panel.jobs = test.feed300
        compare(list.contentH, 300 * 52)
        share = list.height / list.contentH
        verify(share * list.height < 24,
               "the share alone would be under the floor: " + share * list.height)
        compare(bar.height, 24, "the 24 px floor holds the thumb")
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
        var views = ["quests", "crew", "agents", "mac", "storage"]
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
        // and the centre holds through the list-to-detail height morph, this
        // time with the animation really running (instantFocus off), sampling
        // the panel height and the mapped centre on every pass
        deck.view = "quests"
        verify(waitFor(function () { return deck.questsPanelItem !== null }, 2000))
        var qp = deck.questsPanelItem
        deck.instantFocus = false
        qp.jobList.setSelection(0)
        qp.openJob(qp.jobList.selectedRow)
        compare(qp.detailOpen, true)
        var seen = {}
        var offCentre = 0
        var t0 = Date.now()
        while (Date.now() - t0 < 1500) {
            var c2 = qp.mapToItem(deck, qp.width / 2, qp.height / 2)
            if (Math.abs(c2.x - 1280) > 1 || Math.abs(c2.y - 720) > 1)
                offCentre++
            seen[Math.round(qp.panelH)] = true
            wait(30)
        }
        var frames = 0
        for (var h in seen)
            frames++
        verify(frames > 3, "the morph ran and frames were sampled: " + frames
               + " distinct heights")
        compare(offCentre, 0, "the centre held on every sampled frame")
        compare(qp.panelH, 720)
        qp.back()
        deck.instantFocus = true
        deck.view = ""
        wait(50)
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
        // the marker is a rule under the row plus the white title, never a
        // dot: every small Rectangle in a row is suspect, the 14 px pin is
        // the only one allowed
        var dots = []
        var pins = 0
        for (i = 0; i < kids.length; i++) {
            var o = kids[i]
            if (o.objectName === "jobRow")
                pins += collectDots(o, o, list, dots)
        }
        compare(pins, 30, "every row still draws its 14 px pin")
        compare(dots.length, 0,
                "no other small square in any row: " + dots.join(", "))
    }

    // counts the pin (the one allowed small square, at the right edge) and
    // collects every other Rectangle that is small in both dimensions as a
    // dot: the rail is a bar, the hairline is a rule, so only a dot can match
    function collectDots(node, row, list, out) {
        var pins = 0
        var kids = node.children
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i]
            if (c.visible === true && c.radius !== undefined
                    && c.width <= 14 && c.height <= 14) {
                var p = c.mapToItem(row, 0, 0)
                if (c.width === 14 && c.height === 14
                        && Math.abs(p.x - (row.width - list.rightPad - 14)) < 0.5)
                    pins++
                else if (c.width === 14 && c.height === 14 && list.showSelect
                         && Math.abs(p.x - list.leftPad) < 0.5)
                    // B2's tick square: the second allowed small square, at
                    // the left edge, only while the select column is on
                    continue
                else
                    out.push(String(c) + " @ " + Math.round(c.width) + "x"
                             + Math.round(c.height))
            }
            pins += collectDots(c, row, list, out)
        }
        return pins
    }

    // ---------------------------------- 7. the selection clamps at both ends
    function test_07_up_and_pageup_clamp_on_the_first_row() {
        var list = panel.jobList
        list.setSelection(0)
        panel.navKey(Qt.Key_Up)
        compare(list.selectedIndex, 0, "Up at row 0 stays on row 0")
        compare(list.scroller.contentY, 0)
        panel.navKey(Qt.Key_Up)
        compare(list.selectedIndex, 0,
                "a second Up still does not wrap to the last row")
        panel.navKey(Qt.Key_PageUp)
        compare(list.selectedIndex, 0, "PageUp at row 0 stays on row 0")
        // the round trip still works: Down moves off, Up comes back to 0
        panel.navKey(Qt.Key_Down)
        compare(list.selectedIndex, 1)
        panel.navKey(Qt.Key_Up)
        compare(list.selectedIndex, 0, "Down then Up lands back on row 0")
        // the bottom clamps the same way
        list.lastRow()
        compare(list.selectedIndex, 29)
        panel.navKey(Qt.Key_Down)
        compare(list.selectedIndex, 29, "Down at the last row stays")
        panel.navKey(Qt.Key_PageDown)
        compare(list.selectedIndex, 29, "PageDown at the last row stays")
    }

    // ------------------------- 8. the selection follows a pointer scroll
    function test_08_a_wheel_scroll_moves_the_selection() {
        var list = panel.jobList
        list.setSelection(0)
        // the one seam every pointer scroll (wheel, drag, flick) shares
        list.scroller.contentY = 900
        compare(list.selectedIndex, Math.ceil(900 / list.rowHeight),
                "the selection followed the view to the first fully visible row")
        panel.navKey(Qt.Key_Down)
        compare(list.selectedIndex, Math.ceil(900 / list.rowHeight) + 1,
                "Down continues from the row the user is looking at")
        compare(list.scroller.contentY, 900,
                "the view is not pulled back to a stale marker")
        // scrolling back up follows the same rule
        list.scroller.contentY = 100
        compare(list.selectedIndex, Math.ceil(100 / list.rowHeight),
                "scrolled up, the selection followed again")
        panel.navKey(Qt.Key_Up)
        compare(list.selectedIndex, Math.ceil(100 / list.rowHeight) - 1,
                "Up steps back from the visible row")
        verify(rowInWindow(list, list.selectedIndex),
               "the keyed row is back inside the viewport")
    }

    // ----------------------------- 9. open and back keep the place in the list
    function test_09_open_and_back_keep_the_row() {
        var list = panel.jobList
        list.setSelection(20)
        var y0 = list.scroller.contentY
        verify(y0 > 0, "row 20 pulled the view down: contentY=" + y0)
        panel.navKey(Qt.Key_Return)
        compare(panel.detailOpen, true)
        panel.back()
        compare(panel.detailOpen, false)
        compare(list.selectedIndex, 20,
                "the opened row is still selected on return")
        compare(list.scroller.contentY, y0,
                "the scroll offset is kept across the detail")
        verify(rowInWindow(list, 20), "the row is still in the viewport")
    }

    // --------------------------------- 10. an empty list ignores the keys
    function test_10_an_empty_list_ignores_the_keys() {
        var list = panel.jobList
        panel.jobs = ({ "jobs": [] })
        compare(list.count, 0, "the fixture is empty")
        compare(list.selectedIndex, -1, "no row means no selection")
        var keys = [Qt.Key_Up, Qt.Key_Down, Qt.Key_PageUp, Qt.Key_PageDown,
                    Qt.Key_Home, Qt.Key_End, Qt.Key_Return]
        for (var i = 0; i < keys.length; i++) {
            panel.navKey(keys[i])
            compare(list.selectedIndex, -1,
                    "key " + keys[i] + " keeps the empty -1, never a jump")
            compare(list.scroller.contentY, 0, "and the view never moves")
        }
        compare(panel.detailOpen, false, "Return on an empty list opens nothing")
        panel.jobs = test.feed30
    }

    // ------- 11. the ops-middle scene lands in the middle, not at the top
    // QUESTS-OPS R-RENDER: deck.qml's opsState assigns the feed and selects
    // row 15 in one synchronous block, because qml-shot runs no event loop
    // before the grab. A rendered frame that sat at contentY 0 would show the
    // ops-sorted row 0 first; the still is named for the middle, so the same
    // sequence is pinned here on the deck itself.
    function test_11_ops_middle_scene_scrolls_to_the_middle() {
        deck.view = "quests"
        var p = deck.questsPanelItem
        verify(p !== null, "the quests panel loaded synchronously")
        // the exact opsState("ops-middle") order: feed first, then select,
        // no timer, no queued call
        deck.jobs = test.makeJobs(30)
        p.jobList.setSelection(15)
        compare(p.jobList.count, 30,
                "the feed is in the list when the selection lands")
        compare(p.jobList.selectedIndex, 15)
        compare(p.jobList.scroller.contentY, 16 * 52 - 7 * 52,
                "row 15 sits at the window's bottom edge: contentY 468, not 0")
        compare(Math.floor(p.jobList.scroller.contentY / 52), 9,
                "the first fully visible row is index 9, not row 0")
        verify(p.jobList.overflow, "the scroll bar is drawn")
        verify(p.jobList.barY > 0,
               "the thumb is below the top of the track")
        deck.view = ""
    }
}
