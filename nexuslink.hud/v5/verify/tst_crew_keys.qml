import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_crew_keys.qml - the keyboard path of the compact crew list (card
// POPUP-POLISH): Up/Down move the selection, Enter opens the row in JobDetail,
// Escape goes back one level and then closes the panel.
//
// Why a suite of its own: a key click only reaches an item that holds ACTIVE
// focus, and active focus is only granted inside the window the test runner
// shows. tst_crew_list keeps the panel in its own Window (it needs the deck and
// the mouse path), so the keys are held here, on an item of the TestCase
// itself. Runs on the cocoa platform (tools/mac/run-qml-tests.sh gui_suites).
//
// Run: tools/mac/run-qml-tests.sh tst_crew_keys
TestCase {
    id: test
    name: "CrewKeys"
    when: windowShown

    property var crewFeed: ({})
    property var jobsFeed: ({})
    property bool loaded: false

    function thirtyBots() {
        var now = Math.floor(Date.now() / 1000)
        var want = [["planners", 4], ["builders", 5], ["verifiers", 7], ["utility", 14]]
        var roles = []
        for (var r = 0; r < want.length; r++)
            for (var k = 0; k < want[r][1]; k++)
                roles.push(want[r][0])
        var bots = []
        for (var i = 0; i < 30; i++)
            bots.push({
                "name": "bot" + (i < 9 ? "0" : "") + (i + 1),
                "role": roles[i],
                "state": "active",
                "current_title": "task line number " + (i + 1) + " for the deck",
                "last_active": now - (30 + i * 40),
                "host": i % 3 === 0 ? "mac" : "linux",
                "blocked": false,
                "tokens_24h": 100 - i,
                "events": []
            })
        return { "generated": now, "host": "linux", "bots": bots }
    }

    function loadFixtures() {
        if (test.loaded)
            return
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "fixtures/jobs.json", false)
        xhr.send()
        if (xhr.status === 0 || xhr.status === 200)
            test.jobsFeed = JSON.parse(xhr.responseText)
        test.crewFeed = test.thirtyBots()
        test.loaded = true
    }

    CrewExpanded {
        id: panel
        crew: test.crewFeed
        jobs: test.jobsFeed
        tick: 12.3
    }

    SignalSpy {
        id: closeSpy
        target: panel
        signalName: "closeRequested"
    }

    // The panel is the only focusable item here, so it takes the keys the way
    // the live deck hands them over (DeckView forces focus when a panel opens).
    function takeFocus() {
        panel.forceActiveFocus()
        tryCompare(panel, "activeFocus", true, 2000)
    }

    function test_down_and_up_move_the_selection() {
        test.loadFixtures()
        panel.crew = test.crewFeed
        panel.detailOpen = false
        tryCompare(panel, "memberCount", 30, 2000)
        panel.selectRole("planners")
        wait(80)
        test.takeFocus()
        compare(panel.sel, 0, "the selection starts on the first row")
        keyClick(Qt.Key_Down)
        compare(panel.sel, 1, "down moves one row")
        keyClick(Qt.Key_Down)
        compare(panel.sel, 2, "down again")
        keyClick(Qt.Key_Up)
        compare(panel.sel, 1, "up moves back")
        // a key on a row of an empty role does nothing instead of breaking
        panel.selectRole("verifiers")
        wait(60)
        panel.sel = panel.listModel.length - 1
        keyClick(Qt.Key_Down)
        compare(panel.sel, panel.listModel.length - 1, "down stops at the last row")
    }

    function test_enter_opens_and_escape_backs_out() {
        test.loadFixtures()
        panel.crew = test.crewFeed
        panel.jobs = test.jobsFeed
        panel.detailOpen = false
        panel.selectRole("planners")
        wait(80)
        test.takeFocus()
        keyClick(Qt.Key_Return)
        tryCompare(panel, "detailOpen", true, 2000)
        var want = panel.listModel[0]
        compare(panel.selectedJob.title,
                panel.jobForBot(want.member.bot).title,
                "enter opens the row the selection is on")
        keyClick(Qt.Key_Escape)
        tryCompare(panel, "detailOpen", false, 2000)
        compare(closeSpy.count, 0, "escape from the detail goes back, not out")
        keyClick(Qt.Key_Escape)
        tryCompare(closeSpy, "count", 1, 2000)
    }

    function test_keys_scroll_the_selected_row_into_view() {
        test.loadFixtures()
        panel.crew = test.crewFeed
        panel.detailOpen = false
        panel.selectRole("utility")          // 14 bots, the lane that overflows
        wait(80)
        test.takeFocus()
        verify(panel.scrollable, "utility must overflow the 8 row viewport")
        compare(panel.sel, 0)
        compare(panel.contentY, 0, "the list starts at the top")
        for (var i = 0; i < 8; i++)
            keyClick(Qt.Key_Down)
        compare(panel.sel, 8, "eight downs land on the ninth row")
        verify(panel.contentY > 0, "the list must have scrolled to keep it visible")
        var e = panel.listModel[panel.sel]
        verify(e.y >= panel.contentY && e.y + panel.rowH <= panel.contentY + panel.listHeight + 1,
               "the selected row is outside the viewport: y=" + e.y
               + " contentY=" + panel.contentY + " h=" + panel.listHeight)
    }
}
