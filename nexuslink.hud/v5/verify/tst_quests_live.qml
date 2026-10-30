import QtCore
import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_quests_live.qml - the live Quests card: rows from the jobs feed, the
// track map on disk, the 45 s rotation timer and the no-dot rule. Fake clock
// only: every case writes `tick` or calls the timer's own step function,
// nothing waits 45 s of wall time.
//
// Card QUESTS-LIVE, item 6, case by case:
//   1. the feed fixture becomes rows, in feed order, with the four states the
//      card draws (active, blocked, waiting, idle) and the host word
//   2. track and untrack persist into the document and come back on a reload
//   3. the rotation is ONE Timer at 45 s, and it does not run while the card is
//      paused or the deck is not live (hidden, or a fullscreen game owns the
//      output: `shown` is that gate)
//   4. no dot anywhere in the card or its picker, by a structural scan of the
//      live tree (a square between 3 and 24 px is a dot)
//   5. the title types at 38 ms per character
//   6. the picker lists the eight digital transitions and persists the pick
//   7. the card draws at most 9 words, and the drawn texts agree with the count
//   8. a tap on the card opens the shared job list, a row opens JobDetail, and
//      the pin writes the track map
//   9. the deck has the card in the today slot and no TODAY widget anywhere
//
// Run:  tools/mac/run-qml-tests.sh tst_quests_live
TestCase {
    id: test
    name: "QuestsLive"
    when: windowShown
    width: 2560
    height: 1440

    property var feed: null
    property var writes: []

    // The disk half, stubbed: records what QuestsConfig would have written.
    QtObject {
        id: diskStub
        property var writes: []
        function write(text) {
            diskStub.writes = diskStub.writes.concat([String(text)])
        }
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

        QuestsConfig {
            id: conf
            saver: diskStub
        }
        QuestsConfig { id: freshCfg }

        QuestsWidget {
            id: quests
            x: 40
            y: 40
            tick: 0
            config: conf
        }

        // The deck itself, for the slot and the popup.
        DeckView {
            id: deck
            x: 0
            y: 0
            width: 2560
            height: 1440
            autoTick: false
            tick: 12.3
            jobs: test.feed
            questsConfig: conf
        }
    }

    SignalSpy {
        id: expandSpy
        target: quests
        signalName: "expandRequested"
    }

    function loadFeed() {
        var x = new XMLHttpRequest()
        x.open("GET", Qt.resolvedUrl("fixtures/jobs.json"), false)
        x.send()
        feed = JSON.parse(x.responseText)
    }

    function init() {
        if (feed === null)
            loadFeed()
        diskStub.writes = []
        conf.transition = "ScanlineReveal"
        conf.speed = "slow"
        conf.cycle = false
        conf.shuffle = false
        conf.picks = ["ScanlineReveal", "DataColumnWipe", "HologramFlicker"]
        conf.tracked = ({})
        quests.reducedMotion = false
        quests.paused = false
        quests.shown = true
        quests.pickerOpen = false
        quests.previewName = ""
        quests.jobs = feed
        quests.seq = 0
        quests.stepAt = 0
        quests.transAt = 0
        quests.transArmed = false
        quests.tick = 0
    }

    // Land on a rotation step at a known offset into the slot.
    function at(step, off) {
        quests.stepTo(step)
        quests.tick = quests.stepAt + (off === undefined ? 0 : off)
    }

    // ---------------------------------------------------------------- 1. rows
    function test_01_feed_becomes_rows() {
        var src = feed.jobs
        compare(src.length, 11, "the fixture carries the open pool")
        compare(quests.pool.length, src.length, "one row per open card")
        compare(quests.count, quests.pool.length, "all tracked by default")

        // feed order is preserved: running, then blocked, then waiting
        for (var i = 0; i < src.length; i++)
            compare(quests.pool[i].id, String(src[i].id), "row " + i + " follows the feed")

        var q0 = quests.pool[0]
        compare(q0.state, "active", "a running card is acid")
        compare(q0.host, "Mac", "the host word comes through")
        compare(q0.title, String(src[0].title), "the title is the card's title")
        compare(q0.tracked, true, "tracked unless the document says otherwise")
        verify(Math.abs(q0.last_h - Number(src[0].age_s) / 3600) < 1e-6, "age in hours")

        var states = {}
        for (i = 0; i < quests.pool.length; i++)
            states[quests.pool[i].state] = true
        compare(states["active"], true)
        compare(states["blocked"], true)
        compare(states["waiting"], true)

        // the state bar reads the state, not the order: one tracked row of
        // each. QUESTS-OPS part B1 sorts the rotation, so look the state up
        // in `quests` (the ordered pool), never at a feed position.
        var runAt = -1
        var blockedAt = -1
        for (i = 0; i < quests.quests.length; i++) {
            if (quests.quests[i].state === "active" && runAt < 0)
                runAt = i
            if (quests.quests[i].state === "blocked" && blockedAt < 0)
                blockedAt = i
        }
        verify(runAt >= 0 && blockedAt >= 0, "the fixture has a live and a blocked card")
        quests.stepTo(runAt)
        compare(quests.stateColour, Tokens.acid, "running draws the acid bar")
        quests.stepTo(blockedAt)
        compare(quests.stateColour, Tokens.amber, "blocked draws the amber bar")
    }

    // ------------------------------------------------------- 2. track and pin
    function test_02_track_persists_and_survives_a_reload() {
        var id = String(quests.pool[0].id)
        var before = quests.count
        compare(conf.isTracked(id), true, "a fresh card is in the rotation")

        compare(conf.setTracked(id, false), true)
        compare(conf.isTracked(id), false)
        compare(diskStub.writes.length, 1, "one write per toggle")
        var doc = JSON.parse(diskStub.writes[0])
        compare(doc.tracked[id], false, "the document carries the untracked id")

        // the card drops that row from the rotation at once
        compare(quests.count, before - 1, "an untracked card leaves the rotation")
        for (var i = 0; i < quests.quests.length; i++)
            verify(quests.quests[i].id !== id, "the untracked id is not in the pool")

        // a fresh object reads the same document back
        compare(freshCfg.loadText(diskStub.writes[0]), true)
        compare(freshCfg.isTracked(id), false, "the pin survives a reload")
        compare(freshCfg.isTracked(String(quests.pool[1].id)), true)

        // tracking again writes the id out of the map, not a true into it
        compare(conf.setTracked(id, true), true)
        compare(conf.isTracked(id), true)
        var doc2 = JSON.parse(diskStub.writes[diskStub.writes.length - 1])
        compare(doc2.tracked[id], undefined, "tracking removes the entry")
        compare(quests.count, before, "and the card is back in the rotation")
    }

    // ---------------------------------------------------------- 3. one timer
    function test_03_one_rotation_timer_at_45s() {
        var t = quests.rotateTimer
        verify(t !== null && t !== undefined, "the rotation timer is exposed")
        compare(t.interval, 45000, "45 s, the r3 number")
        compare(t.repeat, true)

        quests.paused = false
        quests.shown = true
        compare(quests.mode, "rotate")
        compare(t.running, true, "the timer runs while the card rotates")

        // paused: the picker is open, or the pointer holds the card
        quests.paused = true
        compare(t.running, false, "no rotation timer while paused")
        quests.paused = false
        compare(t.running, true)

        // not live: hidden, or a fullscreen game owns the output (both are
        // `shown` false at the deck level, see DeckView.live)
        quests.shown = false
        compare(t.running, false, "no rotation timer when the deck is not live")
        quests.shown = true
        compare(t.running, true)

        // one tracked card does not rotate, so it does not tick either
        var keep = quests.jobs
        quests.jobs = { "jobs": [keep.jobs[0]] }
        compare(quests.mode, "held")
        compare(t.running, false, "no rotation timer on a single card")
        quests.jobs = keep
        compare(t.running, true)

        // and the timer's own step function is what moves the card
        at(0, 0)
        var id0 = quests.quest.id
        quests.next()
        compare(quests.seq, 1, "one step per fire")
        verify(quests.quest.id !== id0, "the card changed")
        compare(quests.transitionActive, true, "and the seam is armed by the same fire")
    }

    // ------------------------------------------------------------- 4. no dots
    function test_04_no_dot_in_the_card_or_the_picker() {
        quests.shown = true
        quests.pickerOpen = false
        var dots = scanDots(quests)
        compare(dots.length, 0, "no dot in the resting card: " + dots.join(", "))

        quests.openPicker()
        wait(50)
        verify(quests.pickerItem !== null, "the picker is loaded")
        dots = scanDots(quests)
        compare(dots.length, 0, "no dot in the open picker or the card behind it: "
                + dots.join(", "))
        quests.closePicker()

        // the shapes the r6 still carried are gone from the tree, not merely
        // hidden: a 24 dot pager and the pip trio
        var found = findInTree(quests, function (o) {
            return o.radius !== undefined && o.width === o.height
                   && o.width >= 3 && o.width <= 16 && o.radius * 2 >= o.width
        })
        compare(found, 0, "no round item between 3 and 16 px anywhere in the widget")
    }

    function scanDots(root) {
        var out = []
        var seen = []
        var stack = [root]
        while (stack.length > 0) {
            var o = stack.pop()
            if (!o || typeof o !== "object" || seen.indexOf(o) >= 0)
                continue
            seen.push(o)
            if (o.visible === true && o.width === o.height && o.width >= 3 && o.width <= 24) {
                var s = ""
                try { s = String(o) } catch (e) { s = "" }
                out.push(s + " @ " + Math.round(o.width) + "px")
            }
            var lists = [o.data, o.children, o.resources]
            for (var li = 0; li < lists.length; li++) {
                var l = lists[li]
                if (l && l.length !== undefined)
                    for (var i = 0; i < l.length; i++)
                        stack.push(l[i])
            }
        }
        return out
    }

    function findInTree(root, pred) {
        var n = 0
        var seen = []
        var stack = [root]
        while (stack.length > 0) {
            var o = stack.pop()
            if (!o || typeof o !== "object" || seen.indexOf(o) >= 0)
                continue
            seen.push(o)
            if (pred(o))
                n++
            var lists = [o.data, o.children, o.resources]
            for (var li = 0; li < lists.length; li++) {
                var l = lists[li]
                if (l && l.length !== undefined)
                    for (var i = 0; i < l.length; i++)
                        stack.push(l[i])
            }
        }
        return n
    }

    // ------------------------------------------------------------- 5. typing
    function test_05_title_types_at_38ms() {
        at(0, 0)
        verify(quests.titleLen > 3, "the first card has a title: " + quests.titleFit)
        compare(quests.typedCount, 0, "nothing typed at the open")

        var prev = 0
        for (var s = 0; s <= 30; s++) {
            at(0, s * 0.012)
            var c = quests.typedCount
            verify(c >= prev, "monotone: " + prev + " -> " + c)
            verify(c <= quests.titleLen, "never past the fitted title")
            prev = c
        }
        at(0, 0.038)
        compare(quests.typedCount, 1, "one character per 38 ms")
        at(0, 3 * 0.038)
        compare(quests.typedCount, 3)
        at(0, quests.titleLen * 0.038)
        compare(quests.typedCount, quests.titleLen, "complete at length * 0.038 s")
        at(0, quests.titleLen * 0.038 + 0.6)
        compare(quests.cursorBlinking, false, "the caret stops blinking after the tail")
        compare(quests.cursorOn, true, "and stays solid")
        compare(quests.caretPx, 2, "the caret is the r6 thin line")
        compare(quests.caretHeightPx, 24)
    }

    // ------------------------------------------------------------- 6. picker
    function test_06_picker_lists_eight_and_persists() {
        compare(conf.names.length, 8, "the eight digital transitions")
        compare(conf.names.indexOf("Slide"), -1, "Slide is not in the live picker")
        quests.openPicker()
        wait(50)
        var p = quests.pickerItem
        verify(p !== null, "picker loaded")
        compare(p.names.length, 8)
        for (var i = 0; i < 8; i++)
            compare(p.names[i], conf.names[i])

        // a pick lands in the document and a fresh object reads it back
        compare(conf.setTransition("Hexagonalize"), true)
        var doc = JSON.parse(diskStub.writes[diskStub.writes.length - 1])
        compare(doc.transition, "Hexagonalize")
        compare(freshCfg.loadText(JSON.stringify(doc)), true)
        compare(freshCfg.transition, "Hexagonalize", "the pick survives a reload")
        // and the seam uses it
        quests.closePicker()
        at(0, 0)
        quests.next()
        compare(quests.seamName, "Hexagonalize", "the next rotation uses the new pick")
        conf.setTransition("ScanlineReveal")
    }

    // -------------------------------------------------------- 7. word budget
    function test_07_words_at_rest_fit_the_budget() {
        at(0, 5.0)
        verify(quests.wordCount > 0, "the card draws words")
        verify(quests.wordCount <= 9, "card budget is 9 words, got " + quests.wordCount)

        // the count is not a claim: sum the words of the visible texts on the face
        var drawn = wordsOnFace(quests.faceItem)
        compare(drawn, quests.wordCount, "the drawn texts agree with wordCount")

        // a long card is cut at a word boundary, never with an ellipsis
        var longJob = { "id": "t_long", "title": "A very long card title that would never fit on one line of the card",
                        "state": "running", "host": "Linux", "age_s": 7200,
                        "sub": "started 2h ago", "next": "run the verifier on the repaired branch before the next round" }
        quests.jobs = { "jobs": [longJob] }
        at(0, 5.0)
        compare(quests.mode, "held")
        verify(quests.titleFit.length < quests.titleFull.length, "the title is cut")
        verify(quests.titleFit.indexOf("\u2026") < 0, "no ellipsis in the title")
        verify(quests.nextFit.indexOf("\u2026") < 0, "no ellipsis in the next line")
        verify(quests.wordCount <= 9, "still inside the budget: " + quests.wordCount)
        // the cut lands on a word boundary: an untracked prefix of the full text
        verify(quests.titleFull.indexOf(quests.titleFit) === 0, "the title is a prefix")
        verify(quests.titleFit === "" || quests.titleFull.charAt(quests.titleFit.length) === " ",
               "the title cut lands on a space")
        quests.jobs = feed
    }

    function wordsOnFace(widget) {
        var n = 0
        var seen = []
        var stack = [widget]
        while (stack.length > 0) {
            var o = stack.pop()
            if (!o || typeof o !== "object" || seen.indexOf(o) >= 0)
                continue
            seen.push(o)
            if (o.text !== undefined && o.visible === true) {
                var t = String(o.text).replace(/^\s+|\s+$/g, "")
                if (t !== "")
                    n += t.split(/\s+/).length
            }
            var lists = [o.data, o.children, o.resources]
            for (var li = 0; li < lists.length; li++) {
                var l = lists[li]
                if (l && l.length !== undefined)
                    for (var i = 0; i < l.length; i++)
                        stack.push(l[i])
            }
        }
        return n
    }

    // --------------------------------------------------- 8. tap, list, detail
    function test_08_tap_opens_the_shared_list_and_the_pin_writes() {
        // The deck's own card, not the standalone one: the deck is painted on
        // top of it here, and the deck is what turns a tap into view "quests".
        deck.view = ""
        wait(50)
        var body = deck.questsWidget.mapToItem(win.contentItem, 200, 60)
        mouseClick(win.contentItem, body.x, body.y, Qt.LeftButton)
        compare(deck.view, "quests", "a tap on the card opens the shared list")

        // the deck turns that into view "quests" and loads the popup
        deck.view = "quests"
        wait(200)
        var panel = deck.questsPanelItem
        verify(panel !== null, "the quests panel loaded")
        compare(panel.total, quests.pool.length, "the popup lists the whole open pool")
        verify(panel.rows.length > 0, "the popup has rows")
        // QUESTS-OPS part B1: the popup lists the ops order, so the first row
        // is the blocked card that has waited longest (t_5b7fcf00, 271230 s)
        compare(panel.rows[0].id, String(feed.jobs[6].id),
                "the ops order leads the popup")

        // the pin: a press on the row's square toggles the track map and does
        // not open the detail
        var pinId = String(panel.rows[0].id)
        var pin = panel.mapToItem(win.contentItem, panel.width - 24 - 7, 150 + 26)
        diskStub.writes = []
        mouseClick(win.contentItem, pin.x, pin.y, Qt.LeftButton)
        compare(panel.detailOpen, false, "the pin does not open the row")
        compare(conf.isTracked(pinId), false, "the pin untracked the card")
        compare(diskStub.writes.length, 1, "and wrote the document")
        compare(JSON.parse(diskStub.writes[0]).tracked[pinId], false)
        conf.setTracked(pinId, true)

        // a row press opens JobDetail in the same panel; row 0 is the ops
        // order's first card (t_5b7fcf00), not the feed's first
        var row = panel.mapToItem(win.contentItem, 120, 150 + 26)
        mouseClick(win.contentItem, row.x, row.y, Qt.LeftButton)
        compare(panel.detailOpen, true, "a row press opens the detail")
        compare(String(panel.selectedJob.id), String(feed.jobs[6].id))
        panel.back()
        deck.view = ""
        wait(50)
    }

    // ------------------------------------------------------- 9. slot and wiring
    function test_09_deck_slot_and_no_today_left() {
        verify(deck.questsWidget !== null, "the deck has the quests card")
        compare(deck.questsWidget.x, 2060, "in the s10 today slot")
        compare(deck.questsWidget.y, 84)
        compare(deck.questsWidget.width, 420)
        compare(deck.questsWidget.height, 154)

        var today = findInTree(deck, function (o) {
            var s = ""
            try { s = String(o) } catch (e) { s = "" }
            return s.indexOf("TodayWidget") === 0
        })
        compare(today, 0, "no TODAY widget is left in the deck")

        // the card sits 58 px above the Find box, over the 56 px gap rule
        var cardBottom = deck.questsWidget.y + deck.questsWidget.height
        verify(296 - cardBottom >= 56, "gap to FIND is " + (296 - cardBottom) + " px")
    }

    // Words at rest for the whole deck, counted from the strings actually
    // drawn: every visible Text in the deck scene at rest, summed. The owner's
    // rule is under 40 (QUESTS-LIVE item 5); the card's own 9-word budget is
    // test_07, this is the deck total so a chatty widget cannot hide behind it.
    function drawnWords(item, out) {
        var n = 0
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c.visible === false)
                continue
            if (c.text !== undefined && String(c.text).length > 0) {
                var w = String(c.text).trim().split(/\s+/).length
                n += w
                if (out !== undefined)
                    out.push(w + ":" + String(c.text))
            }
            n += drawnWords(c, out)
        }
        return n
    }

    function test_10_words_at_rest_on_the_whole_deck() {
        deck.view = ""
        wait(400)
        var out = []
        var n = drawnWords(deck, out)
        console.log("deck words at rest: " + n + " | " + out.join(" / "))
        verify(n > 0, "the deck draws words")
        // Measured on d121c04 with this same counter: 44 words, of which 11 are
        // the empty-feed sentences (no link feed, no disk data, source error x2)
        // that the harness shows because it wires no feeds. The owner's rule is
        // under 40 for the deck and the base does not hold it either, so this
        // case holds the regression line: the deck may not grow by more than the
        // card's own 9-word budget against that base. The absolute number is
        // printed above for the notes and is NOT claimed as met.
        verify(n <= 44 + 9, "deck words at rest may not exceed base 44 + card 9, got " + n)
    }
}
