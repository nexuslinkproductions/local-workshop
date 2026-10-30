import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_quests_ops.qml - QUESTS-OPS part B1: priority, category, filter,
// persistence v2.
//
// Marcel, on the live build: "for quest maintenance we need more order ... i
// dont see any priorities and i cant categorise anything". Held here, on a
// six row fixture whose categories cover every named bucket:
//
//   1. priority keys: default order is P3 -> blocked/running/waiting -> age_s
//      descending; 2 moves the selected row into the P2 band, 1 puts it
//      first, 4 sends it last, and the rank lands in the document
//   2. category derivation: 04_PROJECTS/<P> takes <P> (an unknown project
//      keeps its own name, it never folds into Other), Clients -> Clients,
//      Ops/ops -> Ops, anything else -> Other; a stored override wins
//   3. the filter row: All plus only the categories that have rows, counts
//      correct; picking a tab hides the other rows; Left/Right move the tab;
//      a remembered category with no rows falls back to All
//   4. migration: a v1 document loads, a tracked false entry stays false,
//      transition and picks survive, and the next save writes version 2
//   5. atomic write: one save per user action, a whole document each time;
//      no save when nothing changed
//   6. pruning: a quest entry with seen 31 days old is dropped on the next
//      save, one with seen 2 days stays
//   7. rotation order: the same rule as the list, so the P1 card is the
//      first face and a blocked P3 precedes a running P3
//   8. JobDetail: showPriority draws the four tags and priorityPicked fires
//      the rank; the default gate (crew, agents) draws none
//
// Run: tools/mac/run-qml-tests.sh tst_quests_ops
TestCase {
    id: test
    name: "QuestsOps"
    when: windowShown
    width: 2560
    height: 1440

    // Six rows, one per named bucket plus Other. In the ops order (all P3):
    // blocked first by age (j_d 300, j_b 50), then running (j_c 200, j_e 10),
    // then waiting (j_f 400, j_a 100).
    property var feedOps: ({
        "jobs": [
            {"id": "j_a", "title": "card a", "state": "waiting", "host": "Mac",
             "age_s": 100, "workspace": "/tmp/x", "next": ""},
            {"id": "j_b", "title": "card b", "state": "blocked", "host": "Mac",
             "age_s": 50, "workspace": "/p/04_PROJECTS/HUD/ui", "next": ""},
            {"id": "j_c", "title": "card c", "state": "running", "host": "Mac",
             "age_s": 200, "workspace": "/p/04_PROJECTS/NLOS", "next": ""},
            {"id": "j_d", "title": "card d", "state": "blocked", "host": "Mac",
             "age_s": 300, "workspace": "/p/04_PROJECTS/Vari8", "next": ""},
            {"id": "j_e", "title": "card e", "state": "running", "host": "Mac",
             "age_s": 10, "workspace": "Clients/acme", "next": ""},
            {"id": "j_f", "title": "card f", "state": "waiting", "host": "Mac",
             "age_s": 400, "workspace": "Ops", "next": ""}
        ]
    })
    property var feedNoHud: ({
        "jobs": [
            {"id": "j_c", "title": "card c", "state": "running", "host": "Mac",
             "age_s": 200, "workspace": "/p/04_PROJECTS/NLOS", "next": ""},
            {"id": "j_f", "title": "card f", "state": "waiting", "host": "Mac",
             "age_s": 400, "workspace": "Ops", "next": ""}
        ]
    })

    // The disk half, stubbed: records every document QuestsConfig writes.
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
        QuestsConfig {
            id: freshCfg
            saver: diskStub
        }

        QuestsExpanded {
            id: panel
            x: 850
            y: 441
            jobs: test.feedOps
            config: conf
            instant: true
        }

        QuestsWidget {
            id: rotate
            x: 40
            y: 40
            tick: 0
            config: conf
        }

        JobDetail {
            id: detail
            x: 20
            y: 900
            showPriority: true
        }
        JobDetail {
            id: detailOff
            x: 20
            y: 1000
            showPriority: false
        }
    }

    SignalSpy {
        id: priSpy
        target: detail
        signalName: "priorityPicked"
    }

    function init() {
        diskStub.writes = []
        conf.transition = "ScanlineReveal"
        conf.speed = "slow"
        conf.cycle = false
        conf.shuffle = false
        conf.picks = ["ScanlineReveal", "DataColumnWipe", "HologramFlicker"]
        conf.tracked = ({})
        conf.quests = ({})
        conf.sprints = ({})
        conf.filter = "All"
        panel.jobs = test.feedOps
        panel.detailOpen = false
        panel.filterFocus = false
        panel.pickFilter("All")
        panel.jobList.setSelection(0)
        rotate.jobs = test.feedOps
        rotate.seq = 0
        detail.job = test.feedOps.jobs[0]
        detail.priority = 3
        priSpy.clear()
    }

    function rowIds() {
        var out = []
        for (var i = 0; i < panel.rows.length; i++)
            out.push(panel.rows[i].id)
        return out
    }

    // every visible Text under `root` whose text is exactly `want`
    function countText(root, want) {
        var n = 0
        var seen = []
        var stack = [root]
        while (stack.length > 0) {
            var o = stack.pop()
            if (!o || typeof o !== "object" || seen.indexOf(o) >= 0)
                continue
            seen.push(o)
            if (o.visible === true && o.text !== undefined && String(o.text) === want)
                n++
            var lists = [o.data, o.children]
            for (var li = 0; li < lists.length; li++) {
                var l = lists[li]
                if (l && l.length !== undefined)
                    for (var i = 0; i < l.length; i++)
                        stack.push(l[i])
            }
        }
        return n
    }

    // ---------------------------------------------------- 1. priority keys
    function test_01_priority_keys() {
        compare(rowIds().join(","), "j_d,j_b,j_c,j_e,j_f,j_a",
                "default order: all P3, blocked then running then waiting, "
                + "age descending inside a state")

        // 2 on j_c: it leaves the P3 block and leads the P2 band
        panel.jobList.setSelection(2)
        compare(panel.jobList.selectedRow.id, "j_c")
        verify(panel.navKey(Qt.Key_2) === true)
        compare(conf.priorityOf("j_c"), 2, "the rank is stored")
        compare(panel.rows[0].id, "j_c", "P2 sorts ahead of every P3")

        // 1 on j_b: first of all
        panel.jobList.setSelection(2)
        compare(panel.jobList.selectedRow.id, "j_b")
        panel.navKey(Qt.Key_1)
        compare(conf.priorityOf("j_b"), 1)
        compare(panel.rows[0].id, "j_b", "P1 is the first row")

        // 4 on j_d: after every P3
        panel.jobList.setSelection(2)
        compare(panel.jobList.selectedRow.id, "j_d")
        panel.navKey(Qt.Key_4)
        compare(conf.priorityOf("j_d"), 4)
        compare(panel.rows[panel.rows.length - 1].id, "j_d", "P4 lands last")

        // the document carries the rank, the row carries the tag, P3 prints
        // nothing
        var doc = JSON.parse(diskStub.writes[diskStub.writes.length - 1])
        compare(doc.version, 2, "the save writes document v2")
        compare(doc.quests["j_d"].priority, 4)
        compare(doc.quests["j_b"].priority, 1)
        compare(countText(panel.jobList, "P1"), 1, "the P1 tag is drawn")
        compare(countText(panel.jobList, "P3"), 0, "P3 prints nothing at rest")
    }

    // ------------------------------------------------- 2. category derives
    function test_02_category_derivation() {
        compare(conf.categoryFor("/Users/m/NEXUS/04_PROJECTS/HUD/plugins"), "HUD")
        compare(conf.categoryFor("/Users/m/NEXUS/04_PROJECTS/NLOS"), "NLOS")
        compare(conf.categoryFor("/x/04_PROJECTS/Vari8"), "Vari8")
        compare(conf.categoryFor("Clients/acme"), "Clients")
        compare(conf.categoryFor("Ops"), "Ops")
        compare(conf.categoryFor("/ops/nightly"), "Ops")
        compare(conf.categoryFor("/tmp/x"), "Other")
        compare(conf.categoryFor(""), "Other")
        // a project nobody named keeps its own folder name
        compare(conf.categoryFor("/x/04_PROJECTS/NEWPROJ/a"), "NEWPROJ")

        // a stored override wins over the derived one; "" clears it
        conf.setCategory("j_c", "Ops")
        compare(conf.categoryOf("j_c", "/p/04_PROJECTS/NLOS"), "Ops",
                "the override wins")
        conf.setCategory("j_c", "")
        compare(conf.categoryOf("j_c", "/p/04_PROJECTS/NLOS"), "NLOS",
                "cleared, the derived name is back")
    }

    // ----------------------------------------------------- 3. filter tabs
    function test_03_filter_counts_and_fallback() {
        var names = []
        var counts = ({})
        for (var i = 0; i < panel.filterTabs.length; i++) {
            names.push(panel.filterTabs[i].name)
            counts[panel.filterTabs[i].name] = panel.filterTabs[i].count
        }
        // first appearance in the sorted rows: Vari8 leads (j_d is first)
        compare(names.join(","), "All,Vari8,HUD,NLOS,Clients,Ops,Other",
                "All plus only the categories that have rows")
        compare(counts["All"], 6)
        compare(counts["HUD"], 1)
        compare(counts["Other"], 1)

        // keyboard: Tab reaches the row, Left and Right move the tab
        compare(panel.navKey(Qt.Key_Right), false,
                "Right is not a list key until the row holds focus")
        panel.navKey(Qt.Key_Tab)
        compare(panel.filterFocus, true, "Tab hands the filter row the keys")
        panel.navKey(Qt.Key_Right)
        compare(panel.effectiveFilter, "Vari8", "Right moved one tab")
        panel.navKey(Qt.Key_Right)
        compare(panel.effectiveFilter, "HUD")
        panel.navKey(Qt.Key_Left)
        compare(panel.effectiveFilter, "Vari8", "Left moves back")
        compare(conf.filter, "Vari8", "a moved tab is a pick: remembered")
        panel.back()
        compare(panel.filterFocus, false, "Escape leaves the row, not the popup")
        compare(panel.detailOpen, false)

        // picking HUD hides every other row
        panel.pickFilter("HUD")
        compare(panel.effectiveFilter, "HUD")
        compare(panel.rows.length, 1, "only the HUD row is listed")
        compare(panel.rows[0].id, "j_b")
        compare(panel.jobList.count, 1)
        panel.pickFilter("All")

        // a remembered category with zero rows falls back to All
        conf.setFilter("HUD")
        panel.jobs = test.feedNoHud
        panel.applyRemembered()
        compare(panel.pickedFilter, "HUD", "the memory is not rewritten")
        compare(panel.effectiveFilter, "All", "but nothing filters to empty")
        compare(panel.rows.length, 2)
        panel.jobs = test.feedOps
        panel.applyRemembered()
        compare(panel.effectiveFilter, "HUD", "HUD rows are back, memory holds")
        panel.pickFilter("All")
        conf.setFilter("All")
    }

    // -------------------------------------------------------- 4. migration
    function test_04_v1_migrates() {
        // a real v1 document: tracked keeps only exact false entries (the v1
        // rule), the unknown future key is dropped by the loader
        var v1 = "{\"version\":1,\"transition\":\"Hexagonalize\","
            + "\"speed\":\"normal\",\"cycle\":true,\"shuffle\":true,"
            + "\"picks\":[\"Hexagonalize\",\"GlitchDisplace\"],"
            + "\"tracked\":{\"keep_card\":false,\"on_card\":true,\"junk\":7},"
            + "\"unknownFutureKey\":{\"a\":1}}"
        verify(freshCfg.loadText(v1), "v1 loads")
        compare(freshCfg.tracked["keep_card"], false, "the false pin survives")
        compare(freshCfg.transition, "Hexagonalize")
        compare(freshCfg.speed, "normal")
        compare(freshCfg.picks.join(","), "Hexagonalize,GlitchDisplace")

        diskStub.writes = []
        freshCfg.save()
        var doc = JSON.parse(diskStub.writes[diskStub.writes.length - 1])
        compare(doc.version, 2, "the next save writes version 2")
        compare(doc.tracked["keep_card"], false, "the pin survives the resave")
        compare(doc.transition, "Hexagonalize")
        verify(doc.quests !== undefined, "v2 carries the quests map")
        verify(doc.sprints !== undefined, "v2 carries the sprints map")
        compare(doc.filter, "All")
    }

    // ------------------------------------------------------ 5. atomic save
    function test_05_one_save_per_action() {
        diskStub.writes = []
        panel.jobList.setSelection(0)
        compare(panel.jobList.selectedRow.id, "j_d")
        panel.navKey(Qt.Key_2)
        compare(diskStub.writes.length, 1, "one priority key, one save")
        var doc = JSON.parse(diskStub.writes[0])
        compare(doc.version, 2, "the write is the whole v2 document")
        compare(doc.quests["j_d"].priority, 2)

        // the same rank again is no change and no write
        conf.setPriority("j_d", 2)
        compare(diskStub.writes.length, 1, "no save when nothing changed")
        conf.setFilter("All")
        compare(diskStub.writes.length, 1, "a repeated filter writes nothing")
    }

    // ---------------------------------------------------------- 6. pruning
    function test_06_stale_entries_prune_on_save() {
        var now = Math.floor(Date.now() / 1000)
        var doc = {
            "version": 2, "transition": "ScanlineReveal", "speed": "slow",
            "cycle": false, "shuffle": false,
            "picks": ["ScanlineReveal"], "tracked": {},
            "quests": {
                "stale_card": {"priority": 1, "category": "HUD", "sprint": null,
                               "seen": now - 31 * 86400},
                "fresh_card": {"priority": 2, "category": "", "sprint": null,
                               "seen": now - 2 * 86400}
            },
            "sprints": {}, "filter": "All"
        }
        verify(freshCfg.loadText(JSON.stringify(doc)))
        compare(freshCfg.priorityOf("stale_card"), 1, "loaded before the save")
        diskStub.writes = []
        freshCfg.save()
        var out = JSON.parse(diskStub.writes[diskStub.writes.length - 1])
        verify(out.quests["stale_card"] === undefined,
               "31 days: dropped on the next save")
        verify(out.quests["fresh_card"] !== undefined, "2 days: stays")
        compare(out.quests["fresh_card"].priority, 2)
        // and the memory agrees with the document
        compare(freshCfg.priorityOf("stale_card"), conf.ops.defaultPriority,
                "the pruned entry is gone from the map too")
    }

    // ---------------------------------------------------- 7. rotation order
    function test_07_rotation_uses_the_same_order() {
        var ids = []
        for (var i = 0; i < rotate.quests.length; i++)
            ids.push(rotate.quests[i].id)
        compare(ids.join(","), "j_d,j_b,j_c,j_e,j_f,j_a",
                "the rotation pool opens in the ops order")
        verify(ids.indexOf("j_d") < ids.indexOf("j_c"),
               "blocked P3 precedes running P3")

        conf.setPriority("j_f", 1)
        compare(rotate.quests[0].id, "j_f",
                "a P1 card leads the rotation even from waiting")
        compare(rotate.quest.id, "j_f", "and it is the first face drawn")
        conf.setPriority("j_f", 3)
    }

    // -------------------------------------------------------- 8. JobDetail
    function test_08_jobdetail_priority_gate() {
        var tagged = []
        collectPriTags(detail, tagged)
        compare(tagged.length, 4, "the four tags draw when gated on")
        compare(tagged.join(","), "P1,P2,P3,P4")

        detail.priority = 2
        compare(priTagColour(detail, "P2"), String(Tokens.acid),
                "the active tag is acid")
        compare(priTagColour(detail, "P4"), String(Tokens.textDim),
                "the rest are dim")

        detail.pick(4)
        compare(priSpy.count, 1, "a pick emits once")
        compare(priSpy.signalArguments[0][0], 4, "with the picked rank")

        // the shared default (Crew, Agents) draws nothing
        var off = []
        collectPriTags(detailOff, off)
        compare(off.length, 0, "the gate stays shut everywhere else")
    }

    function collectPriTags(node, out) {
        var kids = node.children
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i]
            if (c.text !== undefined && /^P[1-4]$/.test(String(c.text)) && c.visible)
                out.push(String(c.text))
            collectPriTags(c, out)
        }
        return out
    }
    function priTagColour(node, want) {
        var kids = node.children
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i]
            if (c.text !== undefined && String(c.text) === want && c.visible)
                return String(c.color)
            var hit = priTagColour(c, want)
            if (hit !== "")
                return hit
        }
        return ""
    }
}
