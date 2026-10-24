import QtQuick
import QtTest
import "../kit"
import "../live"
import "../live/CrewRoles.js" as Roles

// tst_crew_expanded.qml - behaviour of the Crew v2 focus view at 70 percent.
//
// Contract held by this file:
//   1. a click on the crew widget in the composed deck opens the panel;
//   2. every member lands in exactly one role lane, lane membership equals
//      CrewRoles.roleOf, an unknown name is utility;
//   3. the running count equals the feed (active within 60 s of `generated`);
//   4. hovering a token shows the tooltip with its name and its task;
//   5. a snapshot older than 180 s turns the panel stale and dims it;
//   6. the panel is 644 x 434 at panelScale 0.70, within 2 px, and follows
//      panelScale when it changes;
//   7. the panel-in animation is Easing.BezierSpline and its sampled curve
//      matches the spec bezier within 0.05;
//   8. no text in the panel is under 16 px and nothing draws outside it;
//   9. the back chevron closes the panel.
//
// Run:  tools/mac/run-qml-tests.sh tst_crew_expanded
TestCase {
    id: test
    name: "CrewExpanded"
    when: windowShown

    // 30 bots, two running, two idle, 26 dormant: the live snapshot shape.
    function buildFeed(ageS) {
        var t = Date.now() / 1000 - (ageS === undefined ? 0 : ageS)
        var names = ["default", "chief", "chief-a0", "chief-v3", "roger", "kagaya",
                     "atlas", "minato", "shizune", "yamato", "levi", "neji",
                     "urokodaki", "ban", "kakuzu", "itachi", "jiraiya", "merlin",
                     "gowther", "shino", "meliodas", "tanjiro", "yuri", "zenitsu",
                     "shikamaru", "shinobu", "tenten", "hermes-slack", "ibiki", "kakashi"]
        var bots = []
        for (var i = 0; i < names.length; i++) {
            var n = names[i]
            var running = (n === "default" || n === "minato")
            var idle = (n === "neji" || n === "shino")
            bots.push({
                "name": n,
                "provider": (i % 2 === 0) ? "opencode-go" : "anthropic",
                "state": running ? "active" : (idle ? "idle" : "dormant"),
                "last_active": running ? t - 10 : t - 7200,
                "tokens_24h": 1000 * (i + 1),
                "current_title": "Subagent: " + n + " lane work",
                "events": running ? [[t - 300, null, "live run"]] : []
            })
        }
        return {
            "generated": t,
            "totals": { "sessions_24h": 273 },
            "kanban": { "mac": { "running": 1, "blocked": 5, "done": 47 } },
            "bots": bots
        }
    }

    property var liveFeed: buildFeed(0)
    property var oldFeed: buildFeed(300)

    // independent evaluation of the spec curve, written here on purpose so the
    // panel's own bezierAt() is checked against different code
    function refBezier(t) {
        var x1 = 0.22, y1 = 1.0, x2 = 0.36, y2 = 1.0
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

    function collect(node, out, kind) {
        var kids = node.children
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i]
            if (kind === "text" && c.font !== undefined && c.text !== undefined && c.visible)
                out.push(c)
            collect(c, out, kind)
            if (c.contentItem !== undefined && c.contentItem !== null)
                collect(c.contentItem, out, kind)
        }
        return out
    }

    Window {
        id: win
        width: 900
        height: 620
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        Rectangle { anchors.fill: parent; color: Tokens.field }

        // deck on top while the click test runs, then hidden so the panel
        // takes the pointer for the hover test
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

        // no width or height here: the panel must report its own size
        CrewExpanded {
            id: panel
            z: 1
            crew: test.liveFeed
        }

        SignalSpy {
            id: closeSpy
            target: panel
            signalName: "closeRequested"
        }

        property alias panelRef: panel
        property alias closeSpyRef: closeSpy
    }

    function test_expand_on_click() {
        verify(deckLoader.item !== null, "deck did not load")
        var deck = deckLoader.item
        compare(deck.view, "", "deck starts at rest")
        var w = deck.crewWidget
        verify(w !== undefined && w !== null, "no crew widget")
        mouseClick(w)
        tryCompare(deck, "view", "crew", 2000)
        deckLoader.visible = false
        wait(50)
    }

    function test_members_grouped_into_four_lanes() {
        var p = win.panelRef
        p.crew = test.liveFeed
        tryCompare(p, "memberCount", 30, 1000)
        compare(p.tokens.length, 30, "one token per member")
        var byRole = ({})
        var i
        for (i = 0; i < Roles.ORDER.length; i++)
            byRole[Roles.ORDER[i]] = 0
        for (i = 0; i < p.tokens.length; i++) {
            var t = p.tokens[i]
            var want = Roles.roleOf(t.name)
            compare(t.role, want, "role of " + t.name)
            byRole[t.role] = byRole[t.role] + 1
        }
        compare(byRole["planners"], 7)
        compare(byRole["builders"], 4)
        compare(byRole["verifiers"], 7)
        compare(byRole["utility"], 12)
        for (i = 0; i < p.lanes.length; i++)
            compare(p.lanes[i].count, byRole[p.lanes[i].role], "lane count " + p.lanes[i].role)
        compare(Roles.roleOf("nobody-in-the-map"), "utility", "unknown name is utility")
        // prototype keys are not roles
        compare(Roles.roleOf("constructor"), "utility", "constructor is utility")
        compare(Roles.roleOf("toString"), "utility", "toString is utility")
        compare(Roles.roleOf("__proto__"), "utility", "__proto__ is utility")
    }

    function test_running_count_matches_feed() {
        var p = win.panelRef
        p.crew = test.liveFeed
        tryCompare(p, "runningCount", 2, 1000)
        var active = 0
        var bots = test.liveFeed.bots
        for (var i = 0; i < bots.length; i++)
            if (bots[i].state === "active" && (test.liveFeed.generated - bots[i].last_active) <= 60)
                active++
        compare(p.runningCount, active, "hero number equals the feed")
        var hero = findChild(p, "crewHero")
        verify(hero !== null, "no hero number")
        compare(hero.text, "2")
        compare(hero.visible, true)
        // capacity bar: one dot per member, blocked from the board count only
        var cap = findChild(p, "crewCapacity")
        verify(cap !== null, "no capacity bar")
        compare(p.capacity.length, 30, "one capacity dot per member")
        var amber = 0
        var ready = 0
        for (i = 0; i < p.capacity.length; i++) {
            if (p.capacity[i].seg === "blocked")
                amber++
            if (p.capacity[i].seg === "ready")
                ready++
        }
        // board blocked is 5 while only 2 bots are idle: the bar reports the
        // board, it does not shrink to the idle count
        compare(amber, 5, "blocked dots equal the board count")
        compare(p.capacity.length, 30, "never more dots than seats")
        // board numerals
        var kb = findChild(p, "crewKanban")
        verify(kb !== null, "no board row")
        compare(kb.visible, true)
    }

    function test_hover_shows_name_and_task() {
        var p = win.panelRef
        p.crew = test.liveFeed
        wait(60)
        compare(p.hoverId, "", "no tooltip at rest")
        var tip = findChild(p, "crewTip")
        verify(tip !== null, "no tip loader")
        compare(tip.active, false)
        // verifiers has no running member, so its lane task line can only come
        // from the hover path
        compare(p.lanes[2].task, "", "no task line without hover")
        p.hoverId = "neji"
        tryCompare(tip, "active", true, 1000)
        verify(tip.item !== null, "tip did not build")
        var first = tip.item.children[0].children[0]
        compare(first.text, "neji")
        var second = tip.item.children[0].children[1]
        compare(second.visible, true)
        verify(second.text.length > 0, "task line empty")
        // the hovered lane hands its task to the tooltip, not to a second line
        compare(p.lanes[2].task, "", "hovered lane must not double the task")
        verify(tip.x >= 24, "tip clipped left")
        verify(tip.x + tip.width <= p.width - 24 + 1, "tip clipped right")
        p.hoverId = ""
        tryCompare(tip, "active", false, 1000)
    }

    function test_stale_dims_and_shows_amber() {
        var p = win.panelRef
        p.crew = test.oldFeed
        tryCompare(p, "stale", true, 1000)
        var hero = findChild(p, "crewHero")
        var staleText = findChild(p, "crewStale")
        verify(staleText !== null, "no stale word")
        compare(hero.visible, false, "the number is replaced, not doubled")
        compare(staleText.visible, true)
        compare(String(staleText.color).toUpperCase(), "#FFB454")
        // stale members draw at 60 percent
        var dim = 0
        for (var i = 0; i < p.tokens.length; i++)
            if (p.tokens[i].state === "stale" && p.tokens[i].alpha <= 0.61)
                dim++
        verify(dim >= 20, "stale members must dim, saw " + dim)
        p.crew = test.liveFeed
        tryCompare(p, "stale", false, 1000)
    }

    function test_panel_size_is_seventy_percent() {
        var p = win.panelRef
        compare(p.panelScale, 0.70, "panelScale property")
        verify(Math.abs(p.width - 644) <= 2, "panel width " + p.width)
        verify(Math.abs(p.height - 434) <= 2, "panel height " + p.height)
        // golden ratio proportion kept, within a rounding step
        var ratio = p.width / p.height
        verify(Math.abs(ratio - 920 / 620) < 0.02, "proportion drifted: " + ratio)
        // panelScale is respected, not a constant
        p.panelScale = 0.5
        verify(Math.abs(p.width - 460) <= 2, "at 0.5 width " + p.width)
        verify(Math.abs(p.height - 310) <= 2, "at 0.5 height " + p.height)
        p.panelScale = 0.70
        verify(Math.abs(p.width - 644) <= 2)
    }

    function test_panel_in_uses_bezier_spline() {
        var p = win.panelRef
        var anim = findChild(p, "crewPanelIn")
        verify(anim !== null, "no panel-in animation")
        compare(anim.easing.type, Easing.BezierSpline, "panel-in easing")
        compare(anim.duration, 320, "panel-in duration")
        compare(p.panelOutMillis, 460, "close duration is recorded")
        var curve = anim.easing.bezierCurve
        verify(curve !== undefined && curve !== null, "no bezier curve on the easing")
        verify(curve.length >= 4, "curve too short")
        var spec = [0.22, 1, 0.36, 1]
        for (var i = 0; i < 4; i++)
            verify(Math.abs(Number(curve[i]) - spec[i]) < 0.001, "curve[" + i + "] = " + curve[i])
        // the sampled curve matches an independent evaluation of the spec
        var steps = [0.1, 0.25, 0.4, 0.5, 0.62, 0.75, 0.9]
        for (i = 0; i < steps.length; i++) {
            var got = p.bezierAt(steps[i])
            var want = test.refBezier(steps[i])
            verify(Math.abs(got - want) <= 0.05,
                   "bezierAt(" + steps[i] + ") = " + got + " want " + want)
        }
        // 4 to 6 percent overshoot on expand only, held by the deck's two step
        // scale animation (0.96 -> peak -> 1.0), never by the bezier itself
        verify(p.panelInPeak >= 1.04 && p.panelInPeak <= 1.06,
               "expand overshoot " + p.panelInPeak)
        compare(p.panelInRiseMillis + p.panelInSettleMillis, 320, "expand total")
        compare(p.bezierAt(1.0), 1.0)
        // the curve is monotonic: the overshoot is not smuggled into the bezier
        verify(p.bezierAt(0.9) <= 1.0, "bezier peaks above 1")
        // the deck drives the real open and close: same enum, in curve on open,
        // out curve on close, and no linear anywhere
        var deck = deckLoader.item
        verify(deck !== null, "deck not loaded")
        verify(deck.crewInCurve.length >= 4, "no deck in curve")
        verify(deck.crewOutCurve.length >= 4, "no deck out curve")
        var specOut = [0.4, 0.0, 0.2, 1.0]
        for (var j = 0; j < 4; j++) {
            verify(Math.abs(Number(deck.crewOutCurve[j]) - specOut[j]) < 0.001,
                   "deck out curve[" + j + "] = " + deck.crewOutCurve[j])
            verify(Math.abs(Number(deck.crewInCurve[j]) - spec[j]) < 0.001,
                   "deck in curve[" + j + "] = " + deck.crewInCurve[j])
        }
        compare(deck.crewInMillis, 320)
        compare(deck.crewOutMillis, 460)
        compare(deck.crewRiseMillis + deck.crewSettleMillis, deck.crewInMillis)
    }

    function test_wide_lane_never_clips() {
        // 20 utility bots in one lane: the lane has to shrink its own pitch
        var t = Date.now() / 1000
        var bots = []
        for (var i = 0; i < 20; i++)
            bots.push({ "name": "helper" + i, "provider": "opencode-go", "state": "dormant",
                        "last_active": t - 7200, "tokens_24h": 10, "current_title": "lane work",
                        "events": [] })
        var feed = { "generated": t, "totals": { "sessions_24h": 1 }, "bots": bots }
        var p = win.panelRef
        p.crew = feed
        tryCompare(p, "memberCount", 20, 1000)
        for (i = 0; i < p.tokens.length; i++) {
            var tk = p.tokens[i]
            verify(tk.x >= 0, "token left of panel")
            verify(tk.x + tk.w <= p.width - 24 + 1,
                   "token " + tk.name + " clips: " + (tk.x + tk.w) + " > " + (p.width - 24))
        }
        p.crew = test.liveFeed
        tryCompare(p, "memberCount", 30, 1000)
    }

    function test_lane_stagger_is_real() {
        var p = win.panelRef
        p.crew = test.liveFeed
        compare(p.tokenStaggerMillis, 18, "stagger per lane")
        p.openProgress = 0.5
        var first = p.laneFade(0)
        var last = p.laneFade(3)
        verify(first > last, "lane 0 must lead lane 3: " + first + " vs " + last)
        verify(first <= 1 && last >= 0, "fade stays in range")
        // a full 18 ms per lane apart, against the 320 ms panel in
        verify(Math.abs((0.5 * p.panelInMillis - 0) / (p.panelInMillis - 0) - first) < 0.001,
               "lane 0 fade " + first)
        p.openProgress = 1.0
        compare(p.laneFade(0), 1.0)
        compare(p.laneFade(3), 1.0)
    }

    function test_text_floor_and_bounds() {
        var p = win.panelRef
        p.crew = test.liveFeed
        p.openProgress = 1.0
        wait(80)
        var texts = collect(p, [], "text")
        verify(texts.length >= 8, "too few text items, saw " + texts.length)
        for (var i = 0; i < texts.length; i++) {
            var t = texts[i]
            verify(t.font.pixelSize >= 16,
                   "text under 16 px: '" + t.text + "' at " + t.font.pixelSize)
            var gx = t.mapToItem(p, 0, 0)
            verify(gx.x >= -1, "text left of panel: '" + t.text + "' at " + gx.x)
            verify(gx.y >= -1, "text above panel: '" + t.text + "' at " + gx.y)
            verify(gx.x + t.width <= p.width + 1, "text right of panel: '" + t.text + "'")
            verify(gx.y + t.height <= p.height + 1, "text below panel: '" + t.text + "'")
        }
    }

    function test_back_chevron_closes() {
        var p = win.panelRef
        compare(win.closeSpyRef.count, 0)
        mouseClick(p, 60, 12)
        tryCompare(win.closeSpyRef, "count", 1, 1000)
    }
}
