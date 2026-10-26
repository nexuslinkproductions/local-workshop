import QtQuick
import QtTest
import "../live"
import "../live/feeds/AgentsBoth.js" as Both

// tst_agents.qml - the Agents feed with two boards (card AGENTS-FEED-BOTH).
//
// Contract held by this file, driven with fixture strings exactly like the
// script's output line (no network, no boards, no Quickshell):
//   1. both hosts fresh: the box shows the host sums
//   2. one host down: that host's state is error and its mark dims, the live host
//      stays live, the dead host's last good counts still add into the sums, and
//      the numeral plus the blocked/waiting line are still drawn
//   3. both hosts quiet: both stale, marks at 45 percent, the age token names the
//      older one
//   4. garbage or a missing host: the whole feed is error, counts read as zero
//   5. both hosts down: the box takes the error face; one host down does not
//   6. the widget draws the sums and the two host marks L and M
//   7. a hostless (old single board) object still renders as before
//
// Run: the Mac harness lives on ws/v5-s10-machar, not on this base:
//   tools/mac/run-qml-tests.sh tst_agents      (or qmltestrunner -input tst_agents.qml)
TestCase {
    id: test
    name: "AgentsBoth"
    when: windowShown
    width: 400
    height: 200

    readonly property int now: 1792840000
    readonly property int staleAfter: 900

    // one host entry as feeds/agentsboth.sh writes it
    function host(o) {
        var h = {
            "ok": true, "reason": "",
            "fetchedAt": test.now,
            "running": 2, "ready": 0, "blocked": 1, "waiting": 1,
            "lastEventTs": test.now - 30
        }
        for (var k in o)
            h[k] = o[k]
        return h
    }

    function raw(l, m) {
        return JSON.stringify({
            "fetchedAt": test.now, "blockedWindowDays": 7,
            "byHost": { "linux": host(l || {}), "mac": host(m || {}) }
        })
    }

    function load(l, m) {
        return Both.inflate(raw(l, m), test.now, test.staleAfter)
    }

    Window {
        id: win
        width: 400
        height: 200
        visible: true

        AgentsWidget {
            id: widget
            x: 10
            y: 10
            width: 346
            height: 129
            agents: ({})
        }
    }

    // every Text a widget actually draws, in draw order
    function textsOf(item) {
        var out = []
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c.text !== undefined && typeof c.text === "string")
                out.push(c.text)
            out = out.concat(textsOf(c))
        }
        return out
    }

    // ---- 1. both hosts fresh ----------------------------------------------
    function test_01_both_fresh() {
        var a = load({ "running": 2, "blocked": 1, "waiting": 1 },
                     { "running": 4, "ready": 1, "blocked": 5, "waiting": 2 })
        compare(a.status, "fresh")
        compare(a.running, 6, "running is the host sum")
        compare(a.blocked, 6, "blocked is the host sum")
        compare(a.waiting, 3, "waiting is the host sum")
        compare(a.ready, 1, "ready reported on its own")
        compare(a.blockedWindowDays, 7, "the 7 day window rides along")
        compare(a.hosts.length, 2)
        compare(a.byHost.linux.state, "fresh")
        compare(a.byHost.mac.state, "fresh")
        compare(a.byHost.mac.running, 4)
        compare(a.lastEventTs, test.now - 30, "the newest board event of the two")
        compare(a.ageS, 30)
    }

    // ---- 2. one host down: the other host keeps the box -------------------
    function test_02_mac_down_linux_live() {
        var a = load({ "running": 2, "blocked": 1, "waiting": 1 },
                     { "ok": false, "reason": "ssh mac failed",
                       "fetchedAt": test.now - 3600,
                       "running": 3, "ready": 1, "blocked": 0, "waiting": 1,
                       "lastEventTs": test.now - 3600 })
        compare(a.status, "error", "worst host wins the box state")
        compare(a.byHost.mac.state, "error")
        compare(a.byHost.linux.state, "fresh", "the live host stays live")
        compare(a.byHost.mac.ageS, 3600, "age is since the last good sample")
        compare(a.byHost.mac.reason, "ssh mac failed")
        compare(a.running, 5, "a dead ssh keeps the last good Mac counts")
        compare(a.byHost.mac.running, 3)

        widget.agents = a
        wait(50)
        compare(widget.isError, false, "one live host is not the error face")
        compare(widget.dimmed, 1.0, "one live host keeps the box bright")
        compare(widget.hostOpacity("mac"), 0.45, "the dead host dims to 45 percent")
        compare(widget.hostOpacity("linux"), 1.0)
        compare(widget.staleNote, "M stale 1h")

        var t = textsOf(widget)
        verify(t.indexOf("5") >= 0, "the running sum is still drawn, got " + t)
        verify(t.indexOf("1 blocked,") >= 0, "blocked line still drawn, got " + t)
        verify(t.indexOf("2 waiting") >= 0, "waiting still drawn, got " + t)
        verify(t.indexOf("L 2") >= 0, "the live host's mark, got " + t)
        verify(t.indexOf("M 3") >= 0, "the dead host's last good count, got " + t)
    }

    // ---- 3. both hosts quiet ----------------------------------------------
    function test_03_both_stale() {
        var a = load({ "lastEventTs": test.now - 7200 },
                     { "lastEventTs": test.now - 3 * 86400 })
        compare(a.status, "stale")
        compare(a.byHost.linux.state, "stale")
        compare(a.byHost.mac.state, "stale")
        compare(a.byHost.linux.ageS, 7200)
        compare(a.byHost.mac.ageS, 3 * 86400)

        widget.agents = a
        wait(50)
        compare(widget.isError, false, "a quiet board is not a dead one")
        compare(widget.hostOpacity("linux"), 0.45, "a stale mark steps back")
        compare(widget.staleNote, "M stale 3d", "the age token names the older host")
    }

    // ---- 4. unreadable ----------------------------------------------------
    function test_04_garbage_is_error_zeros() {
        var a = Both.inflate("not json at all", test.now, test.staleAfter)
        compare(a.status, "error")
        compare(a.running, 0)
        compare(a.byHost.linux, undefined, "no host may be invented")

        var b = Both.inflate(JSON.stringify({ "byHost": { "linux": host({}) } }),
                             test.now, test.staleAfter)
        compare(b.status, "error", "a missing host is not silently skipped")
    }

    // ---- 5. the error face is for both hosts down, not one -----------------
    function test_05_error_face_needs_both_down() {
        widget.agents = load({ "ok": false, "reason": "local board unreadable" },
                             { "ok": false, "reason": "ssh mac failed" })
        wait(50)
        var t = textsOf(widget)
        verify(t.indexOf("--") >= 0, "count replaced by -- when both are down, got " + t)
        verify(t.indexOf("source error") >= 0, "source error line, got " + t)
        compare(widget.dotCount, 0, "no dots on error")
        compare(widget.dimmed, 0.45, "both hosts down: the box steps back")
    }

    // ---- 6. the widget draws the sums and both marks ----------------------
    function test_06_widget_text() {
        widget.agents = load({ "running": 2, "blocked": 1, "waiting": 1 },
                             { "running": 4, "ready": 1, "blocked": 5, "waiting": 2 })
        wait(50)
        var t = textsOf(widget)
        verify(t.indexOf("6") >= 0, "numeral is the running sum, got " + t)
        verify(t.indexOf("6 blocked,") >= 0, "blocked sum drawn, got " + t)
        verify(t.indexOf("3 waiting") >= 0, "waiting sum drawn, got " + t)
        verify(t.indexOf("L 2") >= 0, "L mark drawn, got " + t)
        verify(t.indexOf("M 4") >= 0, "M mark drawn, got " + t)
        compare(widget.dotCount, 6, "one dot per running task")
        compare(widget.staleNote, "", "no age token while both hosts are fresh")
    }

    // ---- 7. the old single board object still renders ----------------------
    function test_07_hostless_object_still_renders() {
        widget.agents = ({ "status": "fresh", "running": 3, "blocked": 2, "waiting": 4, "ageS": 0 })
        wait(50)
        compare(widget.isError, false)
        compare(widget.anyHost, false, "no per host data")
        var t = textsOf(widget)
        verify(t.indexOf("3") >= 0, "the old shape still shows its count, got " + t)
        verify(t.indexOf("2 blocked,") >= 0, "and its status line, got " + t)
    }

    // ---- 8. the exact line the script prints with a cached Mac sample -----------
    // A cached Mac sample once came out with an extra closing brace, so JSON.parse
    // failed and the box showed "source error". This line must parse.
    function test_08_script_line_with_cached_mac_parses() {
        var raw = '{"fetchedAt":1793012496,"blockedWindowDays":7,"byHost":{"linux":{"ok":true,"reason":"","fetchedAt":1793012496,"running":0,"ready":0,"blocked":0,"waiting":0,"lastEventTs":1792382337},"mac":{"ok":true,"reason":"","fetchedAt":1793012497,"running":12,"ready":1,"blocked":13,"waiting":12,"lastEventTs":1793012492}}}'
        var a = Both.inflate(raw, 1793012500, 900)
        compare(a.reason, "", "a parse failure would say unreadable feed output")
        compare(a.running, 12, "the Mac sums reach the object")
    }
}
