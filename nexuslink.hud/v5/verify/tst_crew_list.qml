import QtQuick
import QtTest
import "../kit"
import "../live"
import "../live/CrewRoles.js" as Roles

// tst_crew_list.qml - the crew list and the popup contract (Crew v3, card
// t_73c2dc9f). Replaces tst_crew_expanded.qml: the s12 token panel is gone, so
// the old contract (tokens, capacity bar, two step scale) no longer describes
// anything on screen.
//
// Held here:
//   1. one component, three states: list, idle collapsed, detail;
//   2. the panel is 860 wide and its height follows the rows;
//   3. every member lands in exactly one role lane, lane counts match the feed,
//      running rows sort before blocked, blocked before waiting;
//   4. idle bots collapse to one line per lane and expand on tap;
//   5. a row tap opens JobDetail with the board card merged onto the bot facts
//      (assignee match), and back() returns to the list before it closes;
//   6. the transform is 600 ms on Easing.BezierSpline [0.65, 0, 0.35, 1], and
//      bezierAt matches an independent evaluation of that curve;
//   7. no text under 16 px and nothing draws outside the panel;
//   8. a tap on the crew widget opens the crew view, a tap on the agents widget
//      opens the agents popup (both are the same row component underneath).
//
// Run: tools/mac/run-qml-tests.sh tst_crew_list
TestCase {
    id: test
    name: "CrewList"
    when: windowShown

    property var crewFeed: ({})
    property var jobsFeed: ({})
    property bool loaded: false


    // The fixture is a real snapshot, so its timestamps are as old as the day it
    // was taken. Shift them so `generated` is now: the panel reads the wall
    // clock, and a test that renders a two hour old snapshot as if it were live
    // would only be measuring its own staleness.
    function freshen(feed) {
        if (!feed || !feed.generated || !feed.bots)
            return feed
        var now = Date.now() / 1000
        var delta = now - feed.generated
        var out = JSON.parse(JSON.stringify(feed))
        out.generated = now
        for (var i = 0; i < out.bots.length; i++) {
            var b = out.bots[i]
            if (typeof b.last_active === "number")
                b.last_active = b.last_active + delta
            if (Array.isArray(b.events))
                for (var j = 0; j < b.events.length; j++) {
                    var ev = b.events[j]
                    if (Array.isArray(ev) && typeof ev[0] === "number") {
                        ev[0] = ev[0] + delta
                        if (typeof ev[1] === "number")
                            ev[1] = ev[1] + delta
                    }
                }
        }
        return out
    }

    function loadFixtures() {
        if (test.loaded)
            return
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "fixtures/crew-live.json", false)
        xhr.send()
        if (xhr.status === 0 || xhr.status === 200)
            test.crewFeed = test.freshen(JSON.parse(xhr.responseText))
        var x2 = new XMLHttpRequest()
        x2.open("GET", "fixtures/jobs.json", false)
        x2.send()
        if (x2.status === 0 || x2.status === 200)
            test.jobsFeed = JSON.parse(x2.responseText)
        console.log("fixtures: crew=" + (test.crewFeed.bots ? test.crewFeed.bots.length : "none") + " jobs=" + (test.jobsFeed.jobs ? test.jobsFeed.jobs.length : "none"))
        test.loaded = true
    }

    // independent evaluation of the spec curve, written here on purpose
    function refBezier(t) {
        var x1 = 0.65, y1 = 0.0, x2 = 0.35, y2 = 1.0
        var lo = 0.0, hi = 1.0, u = t
        for (var i = 0; i < 40; i++) {
            u = (lo + hi) / 2
            var bx = 3 * Math.pow(1 - u, 2) * u * x1 + 3 * (1 - u) * Math.pow(u, 2) * x2 + Math.pow(u, 3)
            if (bx < t)
                lo = u
            else
                hi = u
        }
        return 3 * Math.pow(1 - u, 2) * u * y1 + 3 * (1 - u) * Math.pow(u, 2) * y2 + Math.pow(u, 3)
    }

    // Marcel's case: 30 bots must fit. The saved fixture is a real snapshot of
    // 15, so the height contract is measured on a 30 bot feed built here.
    function thirtyBots() {
        var now = Math.floor(Date.now() / 1000)
        // 4 planners, 5 builders, 7 verifiers, 14 utility: the real shape, and
        // the tail lane is the one that has to scroll
        var roles = []
        var want = [["planners", 4], ["builders", 5], ["verifiers", 7], ["utility", 14]]
        for (var r = 0; r < want.length; r++)
            for (var k = 0; k < want[r][1]; k++)
                roles.push(want[r][0])
        var bots = []
        for (var i = 0; i < 30; i++) {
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
        }
        return { "generated": now, "host": "linux", "bots": bots }
    }

    function collectTexts(node, out) {
        var kids = node.children
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i]
            if (c.font !== undefined && c.text !== undefined && c.visible)
                out.push(c)
            collectTexts(c, out)
        }
        return out
    }

    Window {
        id: win
        width: 1100
        height: 1000
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        Rectangle { anchors.fill: parent; color: Tokens.field }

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
            crew: test.crewFeed
            jobs: test.jobsFeed
            tick: 12.3
        }

        // never shown: the fill contract is the same sheet, asserted without
        // opening a second surface on screen
        AgentsExpanded {
            objectName: "agentsPanelProbe"
            visible: false
            jobs: test.jobsFeed
        }

        SignalSpy {
            id: closeSpy
            target: panel
            signalName: "closeRequested"
        }

        property alias panelRef: panel
        property alias closeSpyRef: closeSpy
    }

    function test_panel_width_and_height() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        p.jobs = test.jobsFeed
        compare(p.panelW, 860, "the approved width")
        compare(p.width, 860)
        verify(p.listHeight > 0, "list height must follow the rows")
        verify(p.height > p.listTop, "panel taller than its header")
        compare(p.detailOpen, false)
    }

    function test_members_and_lanes() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        tryCompare(p, "memberCount", test.crewFeed.bots.length, 1000)
        var byRole = ({})
        for (var i = 0; i < Roles.ORDER.length; i++)
            byRole[Roles.ORDER[i]] = 0
        for (i = 0; i < p.members.length; i++) {
            var m = p.members[i]
            byRole[m.role] = byRole[m.role] + 1
            verify(Roles.ORDER.indexOf(m.role) >= 0, "unknown role " + m.role)
            verify(m.host === "Mac" || m.host === "Linux", "host must be a word, saw " + m.host)
        }
        for (i = 0; i < p.lanes.length; i++)
            compare(p.lanes[i].count, byRole[p.lanes[i].role], "lane count " + p.lanes[i].role)
    }

    function test_running_rows_sort_first() {
        test.loadFixtures()
        var p = win.panelRef
        var order = { "running": 0, "blocked": 1, "waiting": 2, "idle": 3 }
        for (var l = 0; l < p.lanes.length; l++) {
            var active = p.lanes[l].active
            var last = -1
            for (var i = 0; i < active.length; i++) {
                var rank = order[active[i].state]
                verify(rank >= last, "lane " + p.lanes[l].role + " out of order at " + i)
                last = rank
            }
        }
        // against the fixture, not against the function that defines it
        var want = 0
        for (i = 0; i < test.crewFeed.bots.length; i++) {
            var b = test.crewFeed.bots[i]
            if (b.blocked === true)
                continue
            if (String(b.state).toLowerCase() === "active"
                    && (test.crewFeed.generated - Number(b.last_active)) <= 120)
                want++
        }
        compare(p.runningCount, want, "running count from the fixture")
    }

    function test_idle_collapses_and_expands() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        p.expandedRoles = []
        tryCompare(p, "memberCount", test.crewFeed.bots.length, 1000)
        var idleBefore = 0
        var rowsBefore = p.rowsShown
        for (var i = 0; i < p.lanes.length; i++)
            idleBefore += p.lanes[i].idle.length
        verify(idleBefore > 0, "fixture must carry idle bots")
        // no idle bot is drawn as a row while every line is collapsed
        for (i = 0; i < p.listModel.length; i++) {
            if (p.listModel[i].kind === "row")
                verify(p.listModel[i].member.state !== "idle", "idle bot drawn as a row")
        }
        var idleLines = 0
        for (i = 0; i < p.listModel.length; i++)
            if (p.listModel[i].kind === "idle") {
                idleLines++
                verify(p.listModel[i].label.indexOf("idle, tap to open") > 0, "idle label")
            }
        verify(idleLines > 0, "one idle line per lane with idle bots")
        // tapping the line opens those bots into rows
        var role = ""
        for (i = 0; i < p.lanes.length; i++)
            if (p.lanes[i].idle.length > 0 && role === "")
                role = p.lanes[i].role
        verify(role !== "", "no lane with idle bots")
        // only the selected role is drawn, so the case opens that role first
        p.selectedRole = role
        p.expandedRoles = []
        wait(60)
        rowsBefore = p.rowsShown
        compare(p.toggleRole(role), true, "first tap expands")
        tryCompare(p, "rowsShown", rowsBefore + countIdleOf(p, role), 1000)
        compare(p.toggleRole(role), false, "second tap collapses")
        tryCompare(p, "rowsShown", rowsBefore, 1000)
    }

    function countIdleOf(p, role) {
        for (var i = 0; i < p.lanes.length; i++)
            if (p.lanes[i].role === role)
                return p.lanes[i].idle.length
        return 0
    }

    function test_row_tap_opens_detail_with_board_facts() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        p.jobs = test.jobsFeed
        p.expandedRoles = []
        p.detailOpen = false
        // the bot whose board card carries a package path: whichever bot the
        // board moved to, the merge has to find it by assignee
        var target = null
        for (var i = 0; i < p.members.length; i++) {
            var candidate = p.jobForBot(p.members[i].bot)
            if (candidate.jobPath !== "") {
                target = p.members[i]
                break
            }
        }
        verify(target !== null, "no crew row has a board card in the fixture")
        p.openJob(target)
        tryCompare(p, "detailOpen", true, 1000)
        var job = p.selectedJob
        verify(job.title !== "", "detail needs a title")
        compare(job.host, "Mac", "host is a word")
        verify(job.jobPath !== "", "the popup needs a package path to hand job-pack")
        verify(job.workspace !== "", "board facts must reach the popup")
        // back returns to the list, a second back closes the panel
        compare(win.closeSpyRef.count, 0)
        p.back()
        tryCompare(p, "detailOpen", false, 1000)
        compare(win.closeSpyRef.count, 0, "back from detail must not close the panel")
        p.back()
        tryCompare(win.closeSpyRef, "count", 1, 1000)
    }

    // The user path: a click on a row, not a call to openJob. Without this the
    // popup could be unreachable on the deck and every other case would still
    // pass.
    function test_row_click_opens_the_popup() {
        test.loadFixtures()
        verify(deckLoader.item !== null, "deck did not load")
        var deck = deckLoader.item
        deck.crew = test.crewFeed
        deck.jobs = test.jobsFeed
        deck.view = "crew"
        var panel = deck.crewPanelItem
        verify(panel !== null, "no crew panel")
        tryCompare(panel, "memberCount", test.crewFeed.bots.length, 2000)
        compare(panel.detailOpen, false)
        var rowY = -1
        for (var i = 0; i < panel.listModel.length; i++) {
            if (panel.listModel[i].kind === "row") {
                rowY = panel.listModel[i].y
                break
            }
        }
        verify(rowY >= 0, "no row in the list")
        mouseClick(panel, 260, panel.listTop + rowY + 23)
        tryCompare(panel, "detailOpen", true, 2000)
        verify(panel.selectedJob.title !== "", "the popup must open with a job")
        deck.view = ""
    }

    // Ages come from the wall clock, not from the deck's uptime counter: with the
    // old form a deck that had been up an hour aged every bot by an hour.
    function test_ages_use_the_wall_clock() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        tryCompare(p, "memberCount", test.crewFeed.bots.length, 1000)
        var now = Date.now() / 1000
        verify(Math.abs(p.nowS - now) < 5, "nowS is not the wall clock: " + p.nowS + " vs " + now)
        // and the deck tick must not re-evaluate the layout chain
        var before = p.nowS
        p.tick = 99999
        wait(50)
        compare(p.nowS, before, "the tick must not move the clock")
    }

    function test_transform_contract() {
        test.loadFixtures()
        var p = win.panelRef
        compare(p.transformMillis, 600, "morph duration")
        var spec = [0.65, 0.0, 0.35, 1.0]
        verify(p.transformCurve.length >= 4, "curve too short")
        for (var i = 0; i < 4; i++)
            verify(Math.abs(Number(p.transformCurve[i]) - spec[i]) < 0.001,
                   "curve[" + i + "] = " + p.transformCurve[i])
        var steps = [0.1, 0.25, 0.4, 0.5, 0.62, 0.75, 0.9]
        for (i = 0; i < steps.length; i++) {
            var got = p.bezierAt(steps[i])
            var want = test.refBezier(steps[i])
            verify(Math.abs(got - want) <= 0.05,
                   "bezierAt(" + steps[i] + ") = " + got + " want " + want)
        }
        compare(p.bezierAt(0), 0)
        compare(p.bezierAt(1), 1)
        // the detail is one panel deeper, never a taller panel plus a list
        p.detailOpen = true
        tryCompare(p, "panelH", p.detailH, 2000)
        p.detailOpen = false
        tryCompare(p, "panelH", p.listHeight + p.listTop + p.timelineH + p.footerH, 2000)
    }

    function test_text_floor_and_bounds() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        p.jobs = test.jobsFeed
        p.detailOpen = false
        // the panel height is a 600 ms morph: let it settle before mapping text
        // positions, otherwise a row from the previous feed is measured mid flight
        wait(900)
        var texts = collectTexts(p, [])
        verify(texts.length >= 10, "too few text items, saw " + texts.length)
        for (var i = 0; i < texts.length; i++) {
            var t = texts[i]
            verify(t.font.pixelSize >= 16,
                   "text under 16 px: '" + t.text + "' at " + t.font.pixelSize)
            var gx = t.mapToItem(p, 0, 0)
            verify(gx.x >= -1, "text left of panel: '" + t.text + "'")
            verify(gx.y >= -1, "text above panel: '" + t.text + "'")
            verify(gx.x + t.width <= p.width + 1, "text right of panel: '" + t.text + "'")
            verify(gx.y + t.height <= p.height + 2, "text below panel: '" + t.text + "' at "
                   + (gx.y + t.height) + " > " + p.height)
        }
    }

    // The panel is a sheet, not a cut-out. Measured before the fix: with the
    // panel over a loud backdrop, every pixel of its 858 x 1074 box was
    // transparent (220 044 magenta samples), so rows and the popup sat directly
    // on whatever was behind them and the list read through the popup.
    function test_panel_paints_opaque_base() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        p.jobs = test.jobsFeed
        wait(60)
        var fill = findChild(p, "panelFill")
        verify(fill !== null, "the crew panel has no base fill (panelFill)")
        verify(fill.width >= p.width - 1 && fill.height >= p.height - 1,
               "base does not cover the panel: " + fill.width + "x" + fill.height
               + " vs " + p.width + "x" + p.height)
        compare(fill.color.a, 1, "the base must be opaque, not tinted")
        verify(fill.z < 0, "the base must paint under the rows and the popup")

        var agents = findChild(win, "agentsPanelProbe")
        verify(agents !== null, "no agents panel probe")
        var afill = findChild(agents, "panelFill")
        verify(afill !== null, "the agents popup has no base fill (panelFill)")
        compare(afill.color.a, 1, "the agents base must be opaque")
    }

    // A row is two lines, 18 px over 16 px. Measured on the shipped file: the
    // title box sat at 12..35 and the host line at 27..47 in a 46 px row, so
    // the host word overlapped the task line by 8 px and overran the row by 1.
    // This walks every visible text in every row: no two may intersect, and
    // none may leave the row box.
    function test_row_lines_do_not_collide() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        p.jobs = test.jobsFeed
        p.detailOpen = false
        wait(900)
        var rows = []
        collectRows(p, rows)
        verify(rows.length >= 5, "too few rows, saw " + rows.length)
        for (var r = 0; r < rows.length; r++) {
            var box = rows[r]
            var texts = []
            collectTexts(box, texts)
            for (var i = 0; i < texts.length; i++) {
                var t = texts[i]
                var ty = t.mapToItem(box, 0, 0)
                verify(ty.y >= -1 && ty.y + t.height <= box.height + 1,
                       "row text leaves its row: '" + t.text + "' "
                       + Math.round(ty.y) + ".." + Math.round(ty.y + t.height)
                       + " in " + box.height)
                for (var j = i + 1; j < texts.length; j++) {
                    var o = texts[j]
                    var oy = o.mapToItem(box, 0, 0)
                    var hOverlap = Math.min(ty.x + t.width, oy.x + o.width) - Math.max(ty.x, oy.x)
                    var vOverlap = Math.min(ty.y + t.height, oy.y + o.height) - Math.max(ty.y, oy.y)
                    verify(!(hOverlap > 1 && vOverlap > 1),
                           "row texts overlap: '" + t.text + "' and '" + o.text + "' "
                           + hOverlap + "x" + vOverlap)
                }
            }
        }
    }

    // The timeline band is 92 px tall with the rule at 56, so it holds two rows
    // of 16 px labels. Three card starts that all began in the same minute map
    // to the same x and overprinted at the right end ("neji just now" over
    // "default just now"). No two visible labels may intersect.
    function test_timeline_labels_do_not_overlap() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        p.jobs = test.jobsFeed
        p.detailOpen = false
        wait(900)
        var band = findChild(p, "timeline")
        verify(band !== null, "no timeline band")
        var texts = collectTexts(band, [])
        verify(texts.length >= 3, "timeline drew " + texts.length + " texts")
        for (var i = 0; i < texts.length; i++) {
            for (var j = i + 1; j < texts.length; j++) {
                var a = texts[i]
                var b = texts[j]
                var ax = a.mapToItem(band, 0, 0)
                var bx = b.mapToItem(band, 0, 0)
                var h = Math.min(ax.x + a.width, bx.x + b.width) - Math.max(ax.x, bx.x)
                var v = Math.min(ax.y + a.height, bx.y + b.height) - Math.max(ax.y, bx.y)
                verify(!(h > 1 && v > 1),
                       "timeline labels overlap: '" + a.text + "' and '" + b.text
                       + "' " + h + "x" + v)
            }
        }
    }

    // The footer legend sat at the timeline band's own top and overprinted
    // "LAST 2H" and the tick labels by 91x14 px. The band and the footer are two
    // stacked boxes; this holds their order.
    function test_footer_clears_the_timeline_band() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        p.jobs = test.jobsFeed
        p.detailOpen = false
        wait(900)
        var band = findChild(p, "timeline")
        var foot = findChild(p, "footer")
        verify(band !== null, "no timeline band")
        verify(foot !== null, "no footer block")
        var by = band.mapToItem(p, 0, 0).y
        var fy = foot.mapToItem(p, 0, 0).y
        verify(fy >= by + band.height - 1,
               "the footer starts at " + fy + " but the timeline band ends at "
               + (by + band.height) + ": the legend overprints the band")
        verify(fy + foot.height <= p.panelH + 1,
               "the footer runs past the panel: " + (fy + foot.height) + " > " + p.panelH)
    }

    // Marcel's rule: dots belong to the knot only. The rest form used to draw a
    // 15 pitch diamond lattice of ~450 dots. It must be a numeral plus short
    // text plus thin bars: no round mark anywhere in the widget.
    function test_rest_widget_has_no_dots() {
        test.loadFixtures()
        verify(deckLoader.item !== null, "deck did not load")
        var deck = deckLoader.item
        deck.crew = test.crewFeed
        wait(120)
        var w = deck.crewWidget
        verify(w !== null, "no crew widget")
        var bad = []
        var bars = 0
        collectShapes(w, bad, function (r) { if (r.height > r.width) bars++ })
        compare(bad.length, 0, "round marks in the rest widget: " + bad.join(", "))
        verify(bars >= 1, "no thin bars in the rest widget")
    }

    function collectShapes(item, bad, onBar) {
        if (item.children === undefined)
            return
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c.radius !== undefined && c.width !== undefined && c.visible) {
                if (c.radius > 0)
                    bad.push(Math.round(c.width) + "x" + Math.round(c.height)
                             + " r" + c.radius)
                else if (c.height > 12 && c.width <= 4)
                    onBar(c)
            }
            collectShapes(c, bad, onBar)
        }
    }

    function collectRows(item, out) {
        if (item.children === undefined)
            return
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            // the compact list draws one delegate per row, named crewRow
            if (c.objectName === "crewRow")
                out.push(c)
            collectRows(c, out)
        }
    }

    function test_widget_taps_open_the_panels() {
        test.loadFixtures()
        verify(deckLoader.item !== null, "deck did not load")
        var deck = deckLoader.item
        deck.crew = test.crewFeed
        deck.jobs = test.jobsFeed
        // each case leaves the deck as it found it, so this does not depend on
        // which case ran before it
        deck.view = ""
        deckLoader.visible = true
        wait(80)
        compare(deck.view, "", "deck starts at rest")
        mouseClick(deck.crewWidget)
        tryCompare(deck, "view", "crew", 2000)
        var crewPanel = findChild(deck, "crewPanel")
        verify(crewPanel !== null, "no crew panel loader")
        tryCompare(crewPanel, "active", true, 2000)
        deck.view = ""
        wait(60)
        var agents = findChild(deck, "agentsWidget")
        if (agents === null)
            agents = findChild(deck, "agentsW")
        verify(agents !== null, "no agents widget")
        mouseClick(agents)
        tryCompare(deck, "view", "agents", 2000)
        var agentsPanel = findChild(deck, "agentsPanel")
        verify(agentsPanel !== null, "no agents panel loader")
        tryCompare(agentsPanel, "active", true, 2000)
        deck.view = ""
        deckLoader.visible = false
    }

    // ---- POPUP-POLISH: the compact, navigable crew view -------------------
    // Marcel: "the crew view list is very long, i want my things to be compact
    // and navigatable". These cases hold the four roles as a rail with counts,
    // one role drawn at a time, at most 8 rows visible, and the keys.

    function test_role_rail_carries_every_role_with_its_count() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        tryCompare(p, "memberCount", test.crewFeed.bots.length, 1000)
        compare(p.rail.length, Roles.ORDER.length, "one rail line per role")
        var open = 0
        for (var i = 0; i < p.rail.length; i++) {
            var entry = p.rail[i]
            compare(entry.role, Roles.ORDER[i], "rail order follows CrewRoles.js")
            var lane = p.laneOf(entry.role)
            compare(entry.count, lane.count, "rail count for " + entry.role)
            verify(entry.label.length > 0, "rail line needs a word")
            if (entry.open) open++
        }
        compare(open, 1, "exactly one role is open")
        // the sum over the rail is the deck's roster: nothing is lost in the split
        var sum = 0
        for (i = 0; i < p.rail.length; i++)
            sum += p.rail[i].count
        compare(sum, p.memberCount, "rail counts add up to the roster")
    }

    function test_only_the_selected_role_is_drawn() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.crewFeed
        tryCompare(p, "memberCount", test.crewFeed.bots.length, 1000)
        for (var r = 0; r < Roles.ORDER.length; r++) {
            var role = Roles.ORDER[r]
            p.selectRole(role)
            compare(p.selectedRole, role)
            for (var i = 0; i < p.listModel.length; i++) {
                var e = p.listModel[i]
                if (e.kind !== "row" && e.kind !== "idle")
                    continue
                compare(e.role, role, "a " + e.kind + " line from another role is in the list")
                if (e.kind === "row")
                    compare(e.member.role, role, "row from another role")
            }
        }
    }

    function test_at_most_eight_rows_and_panel_under_560() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.thirtyBots()
        tryCompare(p, "memberCount", 30, 1000)
        var widest = 0
        for (var r = 0; r < Roles.ORDER.length; r++) {
            p.selectRole(Roles.ORDER[r])
            verify(p.listHeight <= p.maxVisibleRows * p.rowH,
                   "viewport is taller than 8 rows: " + p.listHeight)
            verify(p.height <= 560, "panel taller than 560 px: " + p.height + " for "
                   + Roles.ORDER[r])
            if (p.rowsShown > widest)
                widest = p.scrollMax > 0 ? Math.max(widest, p.rowsShown) : widest
        }
        verify(widest > 8, "the 30 bot feed must overflow at least one lane, saw " + widest)
        // and the whole panel is under 560 px with 30 bots, not just the viewport
        for (r = 0; r < Roles.ORDER.length; r++) {
            p.selectRole(Roles.ORDER[r])
            verify(p.height <= 560, "30 bots: panel is " + p.height + " px for " + Roles.ORDER[r])
        }
        p.crew = test.crewFeed
    }

    function test_the_list_scrolls_when_it_overflows() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.thirtyBots()
        tryCompare(p, "memberCount", 30, 1000)
        // find a role that carries more rows than the viewport holds
        var role = ""
        for (var r = 0; r < Roles.ORDER.length; r++) {
            p.selectRole(Roles.ORDER[r])
            if (p.scrollable) {
                role = Roles.ORDER[r]
                break
            }
        }
        verify(role !== "", "no role overflows: the fixture must carry a long lane")
        p.selectRole(role)
        verify(p.scrollMax > 0, "scrollMax must be positive for " + role)
        var indicator = findChild(p, "scrollIndicator")
        verify(indicator !== null, "no scroll indicator")
        verify(indicator.visible, "the indicator must show while the list overflows")
        verify(indicator.width <= 3, "the indicator must be thin, saw " + indicator.width)
        // scrolling the list moves the indicator, not the panel
        wait(700)                       // the 600 ms height morph has to settle
        var y0 = indicator.y
        var h0 = p.height
        p.contentY = p.scrollMax
        wait(30)
        verify(indicator.y > y0, "the indicator must travel with the scroll")
        compare(p.height, h0, "scrolling must not resize the panel")
        // a role that fits shows no indicator
        for (r = 0; r < Roles.ORDER.length; r++) {
            p.selectRole(Roles.ORDER[r])
            if (!p.scrollable) {
                verify(!indicator.visible, "no indicator for a list that fits: " + Roles.ORDER[r])
                break
            }
        }
    }

    function test_selection_scrolls_into_view() {
        test.loadFixtures()
        var p = win.panelRef
        p.crew = test.thirtyBots()
        tryCompare(p, "memberCount", 30, 1000)
        var role = ""
        for (var r = 0; r < Roles.ORDER.length; r++) {
            p.selectRole(Roles.ORDER[r])
            if (p.scrollable) {
                role = Roles.ORDER[r]
                break
            }
        }
        verify(role !== "", "no overflowing role in the fixture")
        p.selectRole(role)
        var n = p.listModel.length
        for (var i = 0; i < n; i++)
            p.moveSel(1)
        compare(p.sel, n - 1, "the selection reaches the last row")
        verify(p.contentY > 0, "the list must have scrolled to show it")
        var e = p.listModel[p.sel]
        verify(e.y >= p.contentY && e.y + p.rowH <= p.contentY + p.listHeight + 1,
               "the selected row is outside the viewport: y=" + e.y
               + " contentY=" + p.contentY + " h=" + p.listHeight)
        p.moveSel(-99)
        compare(p.sel, 0, "up stops at the first row")
        compare(p.contentY, 0, "and scrolls back to the top")
    }
}
