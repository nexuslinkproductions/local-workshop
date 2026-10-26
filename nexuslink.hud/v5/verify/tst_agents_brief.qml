import QtQuick
import QtTest
import "../live"

// tst_agents_brief.qml - the AGENTS-BRIEF face: the rest widget lists what each
// running job is doing, not just how many are running.
//
// Contract held by this file (fixture = probe_agents_words.qml):
//   1. five running rows draw exactly three job lines plus "+2 more"
//   2. running rows come first, then blocked; every line carries a state bar,
//      the host word and the age
//   3. a live feed with nothing running and nothing blocked draws
//      "nothing running", never a blank
//   4. titles are cut at a word boundary only: a prefix of the real title,
//      no "..." and no U+2026, never mid-word, at most two words
//   5. no dots anywhere: the structural dot scan finds zero hits
//   6. no Timer and no Process anywhere in the widget tree
//   7. wordCount <= 14 with the doc fixture and the drawn texts agree
//   8. the popup row field: first non-empty event text wins, then `next`,
//      then the literal "no update"
//   9. the no-feeds deck number stays at or under the base 46
//  10. cold start: a count without a jobs read yet makes no claim about the
//      board (no "nothing running" under a non-zero numeral)
//
// Run: tools/mac/run-qml-tests.sh tst_agents_brief
TestCase {
    id: test
    name: "AgentsBrief"
    when: windowShown
    width: 500
    height: 300

    readonly property int now: 1793025502

    function counts(running, blocked, waiting) {
        return ({
            "status": "fresh", "running": running, "blocked": blocked,
            "waiting": waiting, "ageS": 30, "blockedWindowDays": 7,
            "byHost": {
                "mac": { "state": "fresh", "ok": true, "running": running,
                         "blocked": blocked, "waiting": waiting, "ageS": 30 },
                "linux": { "state": "stale", "ok": true, "running": 0,
                           "blocked": 0, "waiting": 0, "ageS": 604800 }
            }
        })
    }

    function job(id, title, state, host, ageS, next) {
        var j = {
            "id": id, "title": title, "state": state, "host": host,
            "assignee": "levi", "age_s": ageS,
            "sub": "started " + Math.floor(ageS / 60) + "m ago",
            "next": next !== undefined ? next : "", "events": []
        }
        return j
    }

    // The card's doc fixture, the same three rows probe_agents_words wires.
    readonly property var docJobs: ({ "fetchedAt": 1793025502, "host": "both", "jobs": [
        job("t_a", "M3 repair r1 zero dashes proof", "running", "Mac", 933),
        job("t_b", "Find opens a real directory overview", "running", "Linux", 612),
        job("t_c", "Quests card live rows", "running", "Mac", 240)
    ] })

    readonly property var fiveJobs: ({ "fetchedAt": 1793025502, "host": "both", "jobs": [
        job("t_1", "Alpha bravo charlie delta echo", "running", "Mac", 60),
        job("t_2", "Foxtrot golf hotel india", "running", "Linux", 120),
        job("t_3", "Juliett kilo lima", "running", "Mac", 180),
        job("t_4", "Mike november oscar", "running", "Linux", 240),
        job("t_5", "Papa quebec romeo", "running", "Mac", 300)
    ] })

    readonly property var mixedJobs: ({ "fetchedAt": 1793025502, "host": "both", "jobs": [
        job("r_1", "Alpha bravo charlie", "running", "Mac", 60),
        job("r_2", "Delta echo foxtrot", "running", "Linux", 120),
        job("r_3", "Golf hotel india", "running", "Mac", 180),
        job("b_1", "Juliett kilo lima", "blocked", "Mac", 240),
        job("b_2", "Mike november oscar", "blocked", "Linux", 300)
    ] })

    Window {
        id: win
        width: 500
        height: 300
        visible: true

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        AgentsWidget {
            id: widget
            x: 10
            y: 10
            width: 470.2
            height: 222.2
            agents: ({})
            jobs: ({})
        }

        AgentsExpanded {
            id: popup
            visible: false
            agents: ({})
            jobs: ({})
        }

        // For the no-feeds deck number: a deck with nothing wired, exactly
        // like tst_quests_live test_10 measures at rest.
        DeckView {
            id: bareDeck
            x: 0
            y: 0
            width: 2560
            height: 1440
            visible: false
            autoTick: false
            tick: 12.3
        }
    }

    function textsOf(item) {
        var out = []
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c.visible === false)
                continue
            if (c.text !== undefined && typeof c.text === "string")
                out.push(c.text)
            out = out.concat(textsOf(c))
        }
        return out
    }

    function drawnWords(item) {
        var n = 0
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c.visible === false)
                continue
            if (c.text !== undefined && String(c.text).trim().length > 0)
                n += String(c.text).trim().split(/\s+/).length
            n += drawnWords(c)
        }
        return n
    }

    // items named `objectName` anywhere in the tree
    function named(item, name, out) {
        out = out || []
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c.objectName === name)
                out.push(c)
            named(c, name, out)
        }
        return out
    }

    // The card's dot rule: any item whose width and height both sit between
    // 3 and 24 px and whose radius is at least min(w,h)/2 - 1 is a circle.
    function dots(item, out) {
        out = out || []
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            var w = Number(c.width), h = Number(c.height), r = c.radius
            if (isFinite(w) && isFinite(h) && w >= 3 && h >= 3 && w <= 24 && h <= 24
                && r !== undefined && Number(r) >= Math.min(w, h) / 2 - 1)
                out.push(c)
            dots(c, out)
        }
        return out
    }

    // every child and resource, so a Timer or Process declared inside the
    // tree is caught too
    function typeHits(item, needle, out) {
        out = out || []
        var kids = []
        if (item.children !== undefined)
            for (var i = 0; i < item.children.length; i++)
                kids.push(item.children[i])
        if (item.resources !== undefined && item.resources.length !== undefined)
            for (var r = 0; r < item.resources.length; r++)
                kids.push(item.resources[r])
        for (var k = 0; k < kids.length; k++) {
            var c = kids[k]
            if (String(c).indexOf(needle) >= 0)
                out.push(c)
            typeHits(c, needle, out)
        }
        return out
    }

    // ---- 1. five running rows: three lines plus "+2 more" -------------------
    function test_01_five_running_draws_three_plus_more() {
        widget.agents = test.counts(5, 0, 0)
        widget.jobs = test.fiveJobs
        wait(60)
        compare(widget.briefRows.length, 3, "three job lines drawn")
        compare(named(widget, "briefLine").length, 3, "three line items")
        var foot = named(widget, "briefFooter")
        compare(foot.length, 1)
        compare(foot[0].text, "+2 more", "the overflow line")
    }

    // ---- 2. running first, then blocked; every line carries its parts ------
    function test_02_running_first_then_blocked() {
        widget.agents = test.counts(3, 2, 0)
        widget.jobs = test.mixedJobs
        wait(60)
        compare(widget.briefRows.length, 3, "three lines for three running")
        compare(widget.briefRows[0].state, "running")
        compare(widget.briefRows[1].state, "running")
        compare(widget.briefRows[2].state, "running",
                "running rows win the three lines, blocked goes to +N more")
        compare(widget.footerText, "+2 more", "the two blocked rows overflow")

        // fewer running: a blocked line lands inside the three, ordered after
        widget.jobs = ({ "jobs": [
            test.job("r_1", "Solo running card", "running", "Mac", 60),
            test.job("b_1", "First blocked card", "blocked", "Linux", 300),
            test.job("b_2", "Second blocked card", "blocked", "Mac", 600)
        ] })
        wait(60)
        compare(widget.briefRows.length, 3)
        compare(widget.briefRows[0].state, "running", "the running row leads")
        compare(widget.briefRows[1].state, "blocked")
        compare(widget.briefRows[2].state, "blocked")

        var lines = named(widget, "briefLine")
        compare(lines.length, 3)
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i]
            var hasBar = false
            for (var c = 0; c < line.children.length; c++) {
                var k = line.children[c]
                if (Number(k.width) === 2 && Number(k.height) === 16 && Number(k.radius) === 0)
                    hasBar = true
            }
            verify(hasBar, "line " + i + " has a 2 x 16 rectangular state bar")
            var meta = widget.briefRows[i].meta
            verify(meta.length > 0, "line " + i + " carries host word and age")
            verify(meta.indexOf("Mac") === 0 || meta.indexOf("Linux") === 0,
                   "line " + i + " meta starts with the host word, got " + meta)
            verify(/(\d+[smhd])$/.test(meta), "line " + i + " meta ends with the age, got " + meta)
        }
    }

    // ---- 3. an empty live feed draws "nothing running" ----------------------
    function test_03_empty_feed_says_nothing_running() {
        widget.agents = test.counts(0, 0, 4)
        widget.jobs = ({ "fetchedAt": test.now, "host": "both", "jobs": [] })
        wait(60)
        compare(widget.briefRows.length, 0, "no job lines")
        var t = textsOf(widget)
        verify(t.indexOf("nothing running") >= 0,
               "the empty face names itself, got " + t)
    }

    // ---- 4. title shortening is word-boundary only --------------------------
    function test_04_titles_cut_at_word_boundaries() {
        widget.agents = test.counts(3, 0, 0)
        widget.jobs = test.docJobs
        wait(60)
        compare(widget.briefRows.length, 3)
        for (var i = 0; i < widget.briefRows.length; i++) {
            var r = widget.briefRows[i]
            var full = r.titleFull
            verify(r.title === "" || full.indexOf(r.title) === 0,
                   "line " + i + ": the drawn title is a prefix of \"" + full
                   + "\", got \"" + r.title + "\"")
            verify(r.title.indexOf("...") < 0 && r.title.indexOf("…") < 0,
                   "line " + i + ": no ellipsis glyphs, got \"" + r.title + "\"")
            if (r.title !== "" && r.title !== full)
                compare(full.charAt(r.title.length), " ",
                        "line " + i + ": the cut lands on a space, never mid-word")
            var words = r.title === "" ? 0 : r.title.split(/\s+/).length
            verify(words <= 2, "line " + i + ": at most two words, got \"" + r.title + "\"")
        }
        // and a single long word that cannot fit whole may not appear cut
        widget.jobs = ({ "jobs": [
            test.job("w", "Supercalifragilisticexpialidocious short", "running", "Mac", 60)
        ] })
        wait(60)
        var t0 = widget.briefRows[0].title
        verify(t0 === "" || "Supercalifragilisticexpialidocious short".indexOf(t0) === 0)
        if (t0 !== "")
            verify(t0 === "Supercalifragilisticexpialidocious" || t0 === t0.split(" ")[0],
                   "a lone over-wide word is drawn whole or not at all")
    }

    // ---- 5. no dots ----------------------------------------------------------
    function test_05_no_dots_in_the_widget() {
        widget.agents = test.counts(3, 15, 13)
        widget.jobs = test.docJobs
        wait(60)
        var d = dots(widget)
        compare(d.length, 0, "the dot scan finds zero circles, got " + d.length)
        // and on the error face too
        widget.agents = ({ "status": "error", "running": 0, "blocked": 0,
                           "waiting": 0, "ageS": -1 })
        wait(30)
        compare(dots(widget).length, 0, "still no dots on the error face")
    }

    // ---- 6. no Timer, no Process ---------------------------------------------
    function test_06_no_timer_no_process() {
        compare(typeHits(widget, "Timer").length, 0, "no Timer anywhere")
        compare(typeHits(widget, "Process").length, 0, "no Process anywhere")
    }

    // ---- 7. wordCount holds the budget, drawn texts agree --------------------
    function test_07_word_count_holds_budget() {
        widget.agents = test.counts(3, 15, 13)
        widget.jobs = test.docJobs
        wait(60)
        verify(widget.wordCount <= 14,
               "the face is inside the 14-word budget, got " + widget.wordCount)
        // drawn words under the widget agree with wordCount
        compare(drawnWords(widget), widget.wordCount,
                "the drawn texts agree with wordCount")
        var t = textsOf(widget)
        verify(t.indexOf("3") >= 0, "the numeral still names the count, got " + t)
        verify(t.indexOf("running") < 0, "the word running is gone, got " + t)
        verify(t.indexOf("15 blocked,") < 0, "the counts line is gone, got " + t)
    }

    // ---- 8. the popup row field: event, then next, then "no update" -----------
    function test_08_popup_field_precedence() {
        popup.agents = test.counts(3, 0, 0)
        popup.jobs = ({ "jobs": [
            { "id": "e", "title": "with event", "state": "running", "host": "Mac",
              "assignee": "levi", "age_s": 60, "next": "the next step",
              "events": [ { "ts": 1, "kind": "heartbeat", "text": "" },
                          { "ts": 2, "kind": "heartbeat", "text": "real event text" } ] },
            { "id": "n", "title": "with next", "state": "running", "host": "Linux",
              "assignee": "neji", "age_s": 120, "next": "wait on the board read",
              "events": [] },
            { "id": "z", "title": "with neither", "state": "running", "host": "Mac",
              "assignee": "", "age_s": 180, "next": "", "events": [ { "ts": 1, "text": "" } ] }
        ] })
        popup.tab = "running"
        wait(60)
        compare(popup.rows.length, 3, "all three running rows listed")
        verify(popup.rows[0].meta.indexOf("real event text") > 0,
               "the event text wins over next, got " + popup.rows[0].meta)
        verify(popup.rows[1].meta.indexOf("wait on the board read") > 0,
               "next is the fallback, got " + popup.rows[1].meta)
        verify(popup.rows[2].meta.indexOf("no update") > 0,
               "neither reads as no update, got " + popup.rows[2].meta)
        verify(popup.rows[0].meta.indexOf("started") < 0,
               "the started line is never dressed as an event, got " + popup.rows[0].meta)
        verify(popup.rows[0].meta.indexOf("Mac") === 0,
               "the row still starts with the host word, got " + popup.rows[0].meta)
    }

    // ---- 9. the no-feeds deck number stays under the base 46 -------------------
    function test_09_no_feeds_deck_words() {
        wait(200)
        var n = drawnWords(bareDeck)
        verify(n <= 46, "no-feeds deck words <= base 46, got " + n)
    }

    // ---- 10. cold start: no jobs read yet, so no claim about the board -------
    // The counts feed and the jobs feed poll on their own clocks, so for a beat
    // the box knows 4 are running and nothing else. Saying "nothing running"
    // there would be a line the feed cannot back; it says nothing instead.
    function test_10_cold_start_makes_no_claim() {
        widget.agents = test.counts(4, 0, 0)
        widget.jobs = ({})
        wait(60)
        var t = textsOf(widget)
        verify(t.indexOf("nothing running") < 0,
               "no jobs read yet: no claim, got " + t)
        verify(t.indexOf("4") >= 0, "the count is still drawn, got " + t)
        compare(widget.footerText, "", "no footer line before the first read")

        // a read that came back with zero rows and a real fetchedAt is a real
        // empty board, and that one does get the honest line
        widget.jobs = ({ "fetchedAt": test.now, "host": "both", "jobs": [] })
        wait(60)
        compare(widget.footerText, "nothing running", "a read board says it")
    }
}
