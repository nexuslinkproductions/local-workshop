import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_mac_popup.qml - the MAC popup after MACLINK-STORAGE (card t_9a46cf68).
//
// Held here:
//   1. the panel renders from ONE fixture: RTT numeral, RAM, disk, load, battery,
//      thermal and the three queue numerals all come from the feed;
//   2. the line chart is a line: 60 slots, one point per sample, y mapped over
//      0..120 ms, and a sample over the 100 ms limit sits inside the band;
//   3. no dots anywhere: no circular Rectangle in the panel;
//   4. every text is at least 16 px and stays inside the panel;
//   5. live memory: no timer while the popup is closed, a 2 s timer while it is
//      open, and the runner is called with [macCommand, "mem"], never anything
//      else (one ssh in maclink.sh does the actual read);
//   6. a dead link does not blank the memory and disk numbers: they come from
//      their own poll.
//
// Run: tools/mac/run-qml-tests.sh tst_mac_popup
TestCase {
    id: test
    name: "MacPopup"
    when: windowShown

    property var feed: ({})
    property var calls: []
    property string reply: ""
    property int replyCode: 0

    function fakeRunner(argv, cb) {
        test.calls = test.calls.concat([argv])
        if (cb)
            cb(test.replyCode, test.reply)
    }

    function loadFeed() {
        if (test.feed && test.feed.rtt_ms)
            return test.feed
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "fixtures/maclink.json", false)
        xhr.send()
        var f = JSON.parse(xhr.responseText)
        // A frozen fixture reads as old the moment it is written, so anchor it.
        f.ts = Date.now() / 1000
        test.feed = f
        test.reply = JSON.stringify({ "ts": Math.floor(f.ts), "mem": f.mac.mem, "disk": f.mac.disk })
        return f
    }

    function collectItems(node, out) {
        var kids = node.children
        for (var i = 0; i < kids.length; i++) {
            out.push(kids[i])
            collectItems(kids[i], out)
        }
        return out
    }

    function collectTexts(node) {
        var all = collectItems(node, [])
        var out = []
        for (var i = 0; i < all.length; i++)
            if (all[i].font !== undefined && all[i].text !== undefined && all[i].visible)
                out.push(all[i])
        return out
    }

    function blob() {
        var t = collectTexts(panel, [])
        var s = ""
        for (var i = 0; i < t.length; i++)
            s += t[i].text + "\n"
        return s
    }

    function stopPolling() {
        panel.runner = null
        panel.memCommand = ""
    }

    Window {
        id: win
        width: 1160
        height: 800
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }

        Rectangle { anchors.fill: parent; color: Tokens.field }

        MacExpanded {
            id: panel
            x: 20
            y: 20
            link: test.feed
            tick: 1
        }

        property alias panelRef: panel
    }

    function test_01_renders_from_the_fixture() {
        var f = test.loadFeed()
        wait(80)
        var p = win.panelRef
        compare(p.linkState, "fresh")
        compare(p.shownSamples, 60)
        compare(p.heroText, String(Math.round(f.rtt_ms.last)))
        compare(p.memText, "13.7 / 16.0 GB")
        compare(p.diskText, "12.6 / 421 GB")
        compare(p.loadText, "1.4")
        compare(p.battText, "87 % discharging")
        compare(p.thermalText, "nominal")
        compare(p.queueText(p.queueRows[0]), "RUNNING 2")
        compare(p.queueText(p.queueRows[1]), "READY 5")
        compare(p.queueText(p.queueRows[2]), "BLOCKED 1")
        var b = test.blob()
        verify(b.indexOf("MAC") >= 0, "title missing")
        verify(b.indexOf("RAM") >= 0, "RAM label missing")
        verify(b.indexOf("DISK") >= 0, "disk label missing")
        verify(b.indexOf("LOAD") >= 0, "load label missing")
        verify(b.indexOf("BATTERY") >= 0, "battery line missing")
        verify(b.indexOf("THERMAL") >= 0, "thermal line missing")
        verify(b.indexOf("FREE + INACTIVE + SPECULATIVE") >= 0, "the RAM caption must say how it is computed")
    }

    function test_02_the_line_is_a_line() {
        test.loadFeed()
        wait(40)
        var p = win.panelRef
        var pts = p.points()
        compare(pts.length, 60, "one slot per sample")
        compare(p.pointCount(), 60, "no gaps in a full fixture")
        for (var i = 1; i < pts.length; i++)
            verify(pts[i].x > pts[i - 1].x, "x must increase: " + i)
        var ceiling = p.chartH
        var slow = 0
        for (i = 0; i < pts.length; i++) {
            verify(pts[i].y >= 0 && pts[i].y <= ceiling,
                   "point outside the plot: " + pts[i].y)
            var v = p.sampleAt(i)
            if (v >= p.chartLimitMs)
                slow++
        }
        verify(slow > 0, "the fixture must contain samples over the limit")
        // the limit rule sits at h - 100/120 of the plot, so a slow sample is above
        var yLimit = ceiling - (p.chartLimitMs / p.chartCeilMs) * ceiling
        for (i = 0; i < pts.length; i++)
            if (p.sampleAt(i) >= p.chartLimitMs)
                verify(pts[i].y <= yLimit + 0.01,
                       "a slow sample must sit in the band: " + pts[i].y + " vs " + yLimit)
    }

    function test_03_no_dots() {
        test.loadFeed()
        wait(40)
        var all = collectItems(win.panelRef, [])
        var circles = []
        for (var i = 0; i < all.length; i++) {
            var c = all[i]
            if (c.radius === undefined || c.width === undefined)
                continue
            if (c.width >= 3 && c.radius * 2 >= c.width)
                circles.push(c.objectName || (c.width + "x" + c.height + " r" + c.radius))
        }
        compare(circles.length, 0, "circular rectangles in the panel: " + circles.join(", "))
    }

    function test_04_text_floor_and_bounds() {
        test.loadFeed()
        wait(40)
        var p = win.panelRef
        var texts = collectTexts(p)
        verify(texts.length >= 14, "too few text items, saw " + texts.length)
        for (var i = 0; i < texts.length; i++) {
            var t = texts[i]
            verify(t.font.pixelSize >= Tokens.minTypeSize,
                   "text under 16 px: '" + t.text + "' at " + t.font.pixelSize)
            var gx = t.mapToItem(p, 0, 0)
            verify(gx.x >= -1, "text left of the panel: '" + t.text + "'")
            verify(gx.x + t.width <= p.width + 1, "text right of the panel: '" + t.text + "'")
            verify(gx.y >= -1, "text above the panel: '" + t.text + "'")
            verify(gx.y + t.height <= p.height + 1, "text below the panel: '" + t.text + "'")
        }
    }

    function test_05_no_timer_while_closed() {
        test.loadFeed()
        var p = win.panelRef
        test.calls = []
        p.pollMs = 40
        p.runner = test.fakeRunner
        p.memCommand = "/tmp/fake-maclink.sh"
        p.polls = 0
        p.visible = false
        wait(200)
        compare(p.pollRunning, false, "a closed popup must not tick")
        compare(p.polls, 0, "a closed popup must not poll")
        compare(test.calls.length, 0, "a closed popup must not run anything")

        p.visible = true
        tryVerify(function () { return p.polls > 0 }, 1500, "an open popup must poll")
        verify(p.pollRunning, "the timer must run while open")
        compare(test.calls[0].join("|"), "/tmp/fake-maclink.sh|mem",
                "one call, maclink.sh mem")

        var n = p.polls
        p.visible = false
        wait(200)
        compare(p.polls, n, "closing must stop the polls")
        test.stopPolling()
        p.pollMs = 2000
    }

    function test_06_poll_feeds_the_live_number() {
        var f = test.loadFeed()
        var p = win.panelRef
        p.mem = null
        p.disk = null
        p.pollMs = 40
        test.calls = []
        test.reply = JSON.stringify({
            "mem": { "totalB": 17179869184, "usedB": 8589934592, "freeB": 1, "pageBytes": 16384 },
            "disk": f.mac.disk
        })
        p.runner = test.fakeRunner
        p.memCommand = "/x/maclink.sh"
        p.visible = true
        tryCompare(p, "memText", "8.0 / 16.0 GB", 2000)
        compare(p.memFrac.toFixed(2), "0.50")
        test.stopPolling()
        p.pollMs = 2000
    }

    function test_07_dead_link_keeps_memory() {
        var f = test.loadFeed()
        var p = win.panelRef
        test.stopPolling()
        test.feed = f
        p.mem = f.mac.mem
        p.disk = f.mac.disk
        wait(60)
        compare(p.linkState, "fresh")
        var keep = test.feed
        test.feed = null
        wait(80)
        compare(p.linkState, "error")
        compare(p.heroText, "", "an error link shows no number")
        compare(p.memText, "13.7 / 16.0 GB", "memory survives a dead link")
        compare(p.diskText, "12.6 / 421 GB", "disk survives a dead link")
        test.feed = keep
        wait(60)
        compare(p.linkState, "fresh")
    }
}
