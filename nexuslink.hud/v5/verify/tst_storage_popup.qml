import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_storage_popup.qml - the STORAGE popup and its utilities (card t_9a46cf68).
//
// Held here:
//   1. the status poll asks for exactly [storage-utils, status] and lands the
//      RAM numbers, the zram line and the top 5 processes;
//   2. disks are thin bars with numbers, one bar per mount, width = used share;
//   3. every action button shows what it would free (plan) before it runs;
//   4. a destructive action NEVER fires on a short press: it needs the full
//      600 ms hold, and it fires once per hold;
//   5. each button sends exactly [storage-utils, run, <action>] and shows the
//      bytes it freed; a refusal is reported instead of swallowed;
//   6. ANALYZE sends [storage-utils, big] and lists the 8 biggest dirs;
//   7. there is no clear-RAM button and the footer says why (page cache is
//      reclaimed by the kernel, so a button would be a lie);
//   8. no timer while the popup is closed, every text at least 16 px.
//
// Run: tools/mac/run-qml-tests.sh tst_storage_popup
TestCase {
    id: test
    name: "StoragePopup"
    when: windowShown

    property var statusFeed: ({})
    property var bigFeed: ({})
    property var calls: []

    readonly property var deckDisks: [
        { "label": "ROOT", "fs": "btrfs", "mount": "/", "usedPct": 41.2,
          "sizeBytes": 1.0e12, "usedBytes": 4.12e11, "freeBytes": 5.88e11 },
        { "label": "T7", "fs": "exfat", "mount": "/run/media/nexuslink/T7", "usedPct": 81,
          "sizeBytes": 1.0e12, "usedBytes": 8.1e11, "freeBytes": 1.9e11 },
        { "label": "KINGSTON", "fs": "ntfs3", "mount": "/run/media/nexuslink/KINGSTON", "usedPct": 72,
          "sizeBytes": 1.0e12, "usedBytes": 7.2e11, "freeBytes": 2.8e11 }
    ]

    function loadJson(path, fallback) {
        var xhr = new XMLHttpRequest()
        try {
            xhr.open("GET", path, false)
            xhr.send()
        } catch (e) {
            return fallback
        }
        try {
            return JSON.parse(xhr.responseText)
        } catch (e) {
            return fallback
        }
    }

    // The fake storage-utils. Same argv the real script gets, same JSON shape.
    function fakeRunner(argv, cb) {
        test.calls = test.calls.concat([argv])
        if (!cb)
            return
        var verb = argv.length > 1 ? String(argv[1]) : ""
        var action = argv.length > 2 ? String(argv[2]) : ""
        if (verb === "status")
            cb(0, JSON.stringify(test.statusFeed))
        else if (verb === "big")
            cb(0, JSON.stringify(test.bigFeed))
        else if (verb === "plan")
            cb(0, JSON.stringify({ "action": action, "freeB": 1200000000, "paths": ["/x"] }))
        else if (verb === "run") {
            if (action === "journal")
                cb(0, JSON.stringify({ "action": action, "freedB": 0, "ok": false,
                                       "error": "journald: vacuum needs root" }))
            else
                cb(0, JSON.stringify({ "action": action, "freedB": 1180000000, "ok": true, "error": "" }))
        } else
            cb(2, "")
    }

    function callsFor(verb) {
        var out = []
        for (var i = 0; i < test.calls.length; i++)
            if (test.calls[i].length > 1 && String(test.calls[i][1]) === verb)
                out.push(test.calls[i])
        return out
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

    Window {
        id: win
        width: 1160
        height: 800
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }

        Rectangle { anchors.fill: parent; color: Tokens.field }

        StorageExpanded {
            id: panel
            x: 20
            y: 20
            disks: test.deckDisks
            runner: test.fakeRunner
        }

        property alias panelRef: panel
    }

    function initTestCase() {
        test.statusFeed = test.loadJson("fixtures/storage-status.json", ({}))
        test.bigFeed = test.loadJson("fixtures/storage-big.json", ({}))
        verify(test.statusFeed.mem !== undefined, "status fixture missing mem")
        verify(test.bigFeed.dirs !== undefined, "big fixture missing dirs")
    }

    function test_01_status_poll() {
        var p = win.panelRef
        tryVerify(function () { return p.polls > 0 }, 2000, "the open popup must poll status")
        var st = test.callsFor("status")
        compare(st.length > 0, true)
        compare(st[0].join("|"), "storage-utils|status", "one status argv, nothing else")
        tryCompare(p, "availText", "9.3 GB", 2000)
        compare(p.procs.length, 5)
        var b = test.blob()
        verify(b.indexOf("AVAILABLE") >= 0, "available must be on screen")
        verify(b.indexOf("USED OF") >= 0, "used of total missing")
        verify(b.indexOf("ZRAM 1.1 GB") >= 0, "zram line missing")
        verify(b.indexOf("firefox") >= 0, "top process missing")
        verify(b.indexOf("2.1 GB") >= 0, "top process size missing")
    }

    function test_02_disks_are_thin_bars() {
        var p = win.panelRef
        var all = collectItems(p, [])
        var fills = []
        for (var i = 0; i < all.length; i++)
            if (all[i].objectName === "diskFill")
                fills.push(all[i])
        compare(fills.length, 3, "one fill per mount")
        for (i = 0; i < fills.length; i++) {
            compare(fills[i].height, 8, "bars are 8 px, not a cell grid")
            var row = p.rows[i]
            var want = fills[i].parent.width * row.pct / 100
            verify(Math.abs(fills[i].width - want) < 1.5,
                   "fill width must be the used share: " + fills[i].width + " vs " + want)
        }
        var b = test.blob()
        verify(b.indexOf("ROOT") >= 0, "root row missing")
        verify(b.indexOf("T7") >= 0, "T7 row missing")
        verify(b.indexOf("KINGSTON") >= 0, "third mount missing")
        verify(b.indexOf("412 GB / 1.0 TB") >= 0, "used / total missing: " + b)
        verify(b.indexOf("81% USED") >= 0, "percent missing")
    }

    function test_03_plans_show_what_a_run_would_free() {
        var p = win.panelRef
        tryVerify(function () { return p.buttonFor("caches").figure !== "" }, 2000,
                  "the plan figure must land before a press")
        compare(p.buttonFor("caches").figure, "FREE 1.2 GB")
        var plans = test.callsFor("plan")
        compare(plans.length, 5, "one plan per action")
        compare(plans[0].join("|"), "storage-utils|plan|caches")
        compare(p.buttonCount, 5)
    }

    function test_04_short_press_never_runs() {
        var p = win.panelRef
        var btn = p.buttonFor("caches")
        test.calls = []
        compare(p.holdMs, 600, "the hold is 600 ms")
        btn.press()
        wait(300)
        btn.release()
        wait(80)
        compare(test.callsFor("run").length, 0, "a 300 ms press must run nothing")
        compare(btn.hold, 0, "the fill must reset on release")
    }

    function test_05_hold_runs_once_and_shows_freed_bytes() {
        var p = win.panelRef
        var btn = p.buttonFor("caches")
        test.calls = []
        btn.press()
        tryVerify(function () { return test.callsFor("run").length === 1 }, 2000,
                  "a held press must run the action")
        compare(test.callsFor("run")[0].join("|"), "storage-utils|run|caches")
        compare(btn.result, "FREED 1.2 GB")
        btn.release()
        wait(200)
        compare(test.callsFor("run").length, 1, "one run per hold")
    }

    function test_06_every_action_sends_its_own_verb() {
        var p = win.panelRef
        var ids = ["caches", "trash", "journal", "uv", "scratch24h"]
        for (var i = 0; i < ids.length; i++) {
            var btn = p.buttonFor(ids[i])
            verify(btn !== null, "no button for " + ids[i])
            test.calls = []
            btn.press()
            tryVerify(function () { return test.callsFor("run").length === 1 }, 2000,
                      "hold did not fire " + ids[i])
            compare(test.callsFor("run")[0].join("|"), "storage-utils|run|" + ids[i])
            btn.release()
            wait(40)
        }
    }

    function test_07_a_refusal_is_reported() {
        var p = win.panelRef
        p.fire("journal")
        compare(p.noticeBad, true, "a refusal is not a success")
        verify(p.notice.indexOf("journald") >= 0, "the script's line must reach the popup: " + p.notice)
        compare(p.buttonFor("journal").result, "FAILED")
    }

    function test_08_analyze_lists_the_biggest_dirs() {
        var p = win.panelRef
        test.calls = []
        p.analyzeButtonRef.press()
        compare(test.callsFor("big").length, 1, "ANALYZE is read only, one click, one call")
        compare(test.callsFor("big")[0].join("|"), "storage-utils|big")
        compare(p.bigDirs.length, 8)
        compare(p.showBig, true)
        var b = test.blob()
        verify(b.indexOf("BIGGEST UNDER HOME") >= 0, "the block must say what it shows")
        verify(b.indexOf(".cache/uv") >= 0, "dirs missing from the list")
        verify(b.indexOf("18.4 GB") >= 0, "dir size missing")
        wait(80)
        // eight rows must all sit above the QUICK ACTIONS heading: the first cut
        // of this list ran its last row into that label
        var all = collectItems(p, [])
        var rows = []
        var heading = null
        for (var i = 0; i < all.length; i++) {
            if (all[i].objectName === "dirRow")
                rows.push(all[i])
            if (all[i].text === "QUICK ACTIONS")
                heading = all[i]
        }
        compare(rows.length, 8)
        verify(heading !== null, "QUICK ACTIONS heading not found")
        var last = rows[rows.length - 1]
        var lastY = last.mapToItem(p, 0, 0).y + last.height
        var headY = heading.mapToItem(p, 0, 0).y
        verify(lastY <= headY, "the last dir row overlaps the heading: " + lastY + " vs " + headY)
    }

    function test_09_no_clear_ram_button() {
        var p = win.panelRef
        for (var i = 0; i < p.buttonCount; i++) {
            var label = String(p.buttonAt(i).text)
            verify(label.indexOf("RAM") < 0, "no fake clear-RAM button, found " + label)
        }
        verify(String(p.analyzeButtonRef.text).indexOf("RAM") < 0)
        var b = test.blob()
        verify(b.indexOf("PAGE CACHE IS RECLAIMABLE") >= 0,
               "the footer must say why there is no clear-RAM button")
    }

    function test_10_no_timer_while_closed() {
        var p = win.panelRef
        p.pollMs = 40
        p.polls = 0
        p.visible = false
        wait(250)
        compare(p.pollRunning, false, "a closed popup must not tick")
        compare(p.polls, 0, "a closed popup must not poll")
        p.visible = true
        tryVerify(function () { return p.polls > 0 }, 1500, "an open popup must poll")
        p.pollMs = 2000
    }

    function test_12_button_labels_fit() {
        var p = win.panelRef
        wait(60)
        var all = collectItems(p, [])
        var labels = []
        for (var i = 0; i < all.length; i++)
            if (all[i].objectName === "actionLabel")
                labels.push(all[i])
        verify(labels.length >= 6, "expected 6 button labels, saw " + labels.length)
        for (i = 0; i < labels.length; i++) {
            var t = labels[i]
            verify(t.implicitWidth <= t.width + 1,
                   "label does not fit its button: '" + t.text + "' needs "
                   + t.implicitWidth + ", has " + t.width)
            verify(t.truncated !== true, "label is elided: '" + t.text + "'")
        }
        // six on one row, no two of them touching
        for (i = 0; i < p.buttonCount; i++) {
            var a = p.buttonAt(i)
            if (i + 1 < p.buttonCount) {
                var b = p.buttonAt(i + 1)
                verify(a.x + a.width < b.x + 1, "buttons overlap at " + i)
            }
        }
        verify(p.buttonAt(p.buttonCount - 1).x + p.buttonAt(p.buttonCount - 1).width
               < p.analyzeButtonRef.x, "the last action overlaps ANALYZE")
        verify(p.analyzeButtonRef.x + p.analyzeButtonRef.width <= p.width - 40,
               "ANALYZE runs off the panel")
    }

    function test_11_text_floor_and_bounds() {
        var p = win.panelRef
        p.visible = true
        wait(60)
        var texts = collectTexts(p)
        verify(texts.length >= 16, "too few text items, saw " + texts.length)
        for (var i = 0; i < texts.length; i++) {
            var t = texts[i]
            verify(t.font.pixelSize >= Tokens.minTypeSize,
                   "text under 16 px: '" + t.text + "' at " + t.font.pixelSize)
            var gx = t.mapToItem(p, 0, 0)
            verify(gx.x >= -1, "text left of the panel: '" + t.text + "'")
            verify(gx.x + t.width <= p.width + 1, "text right of the panel: '" + t.text + "'")
            verify(gx.y + t.height <= p.height + 1, "text below the panel: '" + t.text + "'")
        }
    }
}
