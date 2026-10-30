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
// QUESTS-OPS part B2 (instant: true throughout):
//   9.  Space ticks three rows, Shift+Down extends to five, Space unticks,
//       and the tick set follows list order, not press order
//   10. BUNDLE writes one record with an s_<8 hex> id, the order preserved,
//       the name defaulted from the bucket, the target devin
//   11. move up / move down change the sheet order and the stored order
//   12. the expanded json the sheet hands job-pack carries every field the
//       tool validates, asserted on the string
//   13. the list draws one sprint row and hides the members; the rotation
//       has one entry for the sprint and one per unbundled quest
//   14. UN-BUNDLE drops the record, clears the stamps, restores the rows
//   15. the sprint verbs run through runner with the expanded temp file;
//       FILE AS MAC CARDS is dead while the flag is off and under 600 ms
//   16. keys on the open detail: 1..4 set the rank through the detail's gate
//   (the job-pack side cases live in tools/tests/test_job_pack.sh)
//
// QUESTS-OPS WIRE:
//   17. no sprint writer wired: the press reports the build and the runner
//       never fires (the deck used to run job-pack on a path nothing wrote)
//   18. wired writer: the path is <injected dir>/sprint-<id>.json, no $HOME
//       literal, and the text handed over parses as the expanded sprint
//   19. fileAsMacCards is a real document field: defaults off, loads only a
//       boolean, round trips through toJson, and the gate follows it
//   20. sprint-file prints the tool's count line: real stdout puts one
//       "Created <id>" line per card BEFORE "created n of m cards", so the
//       amber reason slot shows "created 1 of 3 cards" on exit 5 and the
//       confirmation "created 3 of 3 cards" on exit 0
//   21. closing the detail hands the focus back to the list
//   22. a "__proto__" quest id loads as no entry: the default stands
//   23. a remembered category that empties out leaves the tab cursor on All
//   24. closing the bundle sheet, by save and by cancel, hands the focus
//       back to the panel the same way the detail close does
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

    // The argv runner and the sprint file writer as fakes: every call is a
    // record, never a process.
    QtObject {
        id: runLog
        property var argvCalls: []
        property var fileWrites: []
    }
    function runnerFake(argv, cb) {
        runLog.argvCalls.push(argv)
        cb(0, "ok line\n")
    }
    function writerFake(path, text, cb) {
        runLog.fileWrites.push([path, text])
        cb()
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
        conf.fileAsMacCards = false
        panel.jobs = test.feedOps
        panel.detailOpen = false
        panel.sheetOpen = false
        panel.sprintDetail = null
        panel.ticks = ({})
        panel.tickAnchor = -1
        panel.filterFocus = false
        panel.pickFilter("All")
        panel.runner = runnerFake
        panel.sprintWriter = writerFake
        panel.sprintDir = ""
        runLog.argvCalls = []
        runLog.fileWrites = []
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

    // ------------------------------------------------ QUESTS-OPS part B2 --
    function tickAt(i) {
        panel.jobList.setSelection(i)
        panel.toggleTick()
    }
    function tickIds() {
        var out = []
        for (var i = 0; i < panel.rows.length; i++)
            if (panel.ticks[panel.rows[i].id] === true)
                out.push(panel.rows[i].id)
        return out
    }

    function test_09_ticks_and_shift_range() {
        tickAt(0)      // j_d
        tickAt(1)      // j_b
        tickAt(2)      // j_c - the anchor lands on the last Space press
        compare(tickIds().length, 3, "three rows ticked")
        // Shift+Down twice extends the anchor range 2 -> 4: five ticks
        panel.navKey(Qt.Key_Down, Qt.ShiftModifier)
        panel.navKey(Qt.Key_Down, Qt.ShiftModifier)
        compare(tickIds().length, 5, "the range extends from the anchor")
        // Space on a ticked row unticks it
        compare(panel.jobList.selectedIndex, 4)
        panel.navKey(Qt.Key_Space)
        compare(tickIds().length, 4, "the ticked row unticks")
        // the set is ordered by list position, not press order
        compare(tickIds().join(","), "j_d,j_b,j_c,j_e",
                "tick order follows list order")
        compare(panel.tickCount, 4)
    }

    function test_10_bundle_creates_the_record() {
        tickAt(0)      // j_d Vari8
        tickAt(1)      // j_b HUD
        tickAt(2)      // j_c NLOS
        compare(tickIds().join(","), "j_d,j_b,j_c")
        panel.openBundleSheet()
        verify(panel.sheetOpen, "BUNDLE opens the sheet")
        verify(/^Sprint HUD \d{4}-\d{2}-\d{2}$/.test(panel.sheetName)
               || /^Sprint \w+ \d{4}-\d{2}-\d{2}$/.test(panel.sheetName),
               "default name is Sprint <category> <date>: " + panel.sheetName)
        var ids = []
        for (var i = 0; i < panel.sheetOrder.length; i++)
            ids.push(panel.sheetOrder[i].id)
        compare(ids.join(","), tickIds().join(","), "the sheet opens in tick order")
        compare(panel.sheetTarget, "devin", "the default target is devin")
        panel.saveSprint()
        verify(!panel.sheetOpen, "save closes the sheet")
        var sids = conf.sprintIds()
        compare(sids.length, 1, "one sprint record")
        verify(/^s_[0-9a-f]{8}$/.test(sids[0]),
               "the id matches the job-pack shape: " + sids[0])
        var rec = conf.sprintInfo(sids[0])
        compare(rec.quests.join(","), ids.join(","), "order preserved")
        compare(rec.target, "devin")
        compare(conf.sprintOf("j_d"), sids[0], "members carry the stamp")
        compare(panel.tickCount, 0, "the ticks cleared")
    }

    function test_11_move_changes_the_order() {
        tickAt(0)
        tickAt(1)
        tickAt(2)
        panel.openBundleSheet()
        compare(panel.sheetOrder[0].id, "j_d")
        panel.sheetSel = 0
        panel.sheetMove(1)
        compare(panel.sheetOrder[1].id, "j_d", "move down swaps")
        panel.sheetMove(-1)
        compare(panel.sheetOrder[0].id, "j_d", "move up puts it back")
        panel.sheetSel = 0
        panel.navKey(Qt.Key_Down, Qt.AltModifier)
        compare(panel.sheetOrder[1].id, "j_d", "Alt+Down reorders")
        compare(panel.sheetSel, 1, "the selection rides the moved row")
        panel.saveSprint()
        var rec = conf.sprintInfo(conf.sprintIds()[0])
        compare(rec.quests.join(","), "j_b,j_d,j_c",
                "the stored order is the rendered order")
    }

    function test_12_expanded_json_carries_every_field() {
        tickAt(0)
        tickAt(1)
        panel.openBundleSheet()
        panel.sheetGoal = "the goal"
        panel.saveSprint()
        var sid = conf.sprintIds()[0]
        var json = panel.expandSprintJson(sid)
        // every field the tool validates, asserted on the string
        verify(json.indexOf('"id":"' + sid + '"') >= 0, "sprint id")
        for (var f of ["\"name\":", "\"goal\":", "\"target\":\"devin\"",
                       "\"created\":", "\"lead\":", "\"quests\":"])
            verify(json.indexOf(f) >= 0, "top field " + f)
        for (var q of ["\"id\":\"j_d\"", "\"title\":", "\"priority\":\"P3\"",
                       "\"priority_rank\":3", "\"category\":", "\"workspace\":",
                       "\"branch\":", "\"acceptance\":", "\"jobPath\":"])
            verify(json.indexOf(q) >= 0, "quest field " + q)
        // and the document passes the tool's own validator
        var doc = JSON.parse(json)
        compare(doc.id, sid)
        compare(doc.quests.length, 2)
    }

    function test_13_sprint_is_one_entry() {
        tickAt(0)
        tickAt(1)
        panel.openBundleSheet()
        panel.saveSprint()
        var sid = conf.sprintIds()[0]
        // the list: one sprint row, members hidden
        var ids = []
        for (var i = 0; i < panel.rows.length; i++)
            ids.push(panel.rows[i].id)
        verify(ids.indexOf("sprint:" + sid) === 0, "the sprint row leads")
        verify(ids.indexOf("j_d") < 0 && ids.indexOf("j_b") < 0,
               "members are hidden")
        compare(panel.rows.length, 5, "4 unbundled + 1 sprint")
        verify(panel.rows[0].isSprint)
        compare(panel.rows[0].title, "SPRINT 2 quests")
        // the rotation pool: one entry for the sprint, members dropped
        var pids = []
        for (var k = 0; k < rotate.quests.length; k++)
            pids.push(rotate.quests[k].id)
        verify(pids.indexOf("sprint:" + sid) >= 0, "one rotation entry")
        verify(pids.indexOf("j_d") < 0, "member dropped from the rotation")
        compare(rotate.quests.length, 5)
        // opening the row opens the sprint detail
        panel.openJob(panel.rows[0])
        verify(panel.sprintDetail !== null, "the detail opens")
        compare(panel.sprintDetail.id, sid)
    }

    function test_14_unbundle_restores() {
        tickAt(0)
        tickAt(1)
        panel.openBundleSheet()
        panel.saveSprint()
        var sid = conf.sprintIds()[0]
        panel.openJob(panel.rows[0])
        panel.unbundle()
        compare(conf.sprintIds().length, 0, "the record is gone")
        compare(conf.sprintOf("j_d"), "", "the stamp cleared")
        compare(panel.rows.length, 6, "the members are back")
        compare(panel.rows[0].id, "j_d", "and back in the ops order")
        compare(panel.sprintDetail, null, "the detail closed")
        // the rotation drops the sprint entry too
        var pids = []
        for (var k = 0; k < rotate.quests.length; k++)
            pids.push(rotate.quests[k].id)
        compare(pids.length, 6)
        verify(pids.indexOf("sprint:" + sid) < 0)
    }

    function test_15_actions_and_the_cards_gate() {
        tickAt(0)
        tickAt(1)
        panel.openBundleSheet()
        panel.sheetTarget = "hermes"
        panel.saveSprint()
        var sid = conf.sprintIds()[0]
        panel.openJob(panel.rows[0])
        // COPY PACKAGE: writes the expanded json, then runs sprint-copy
        runLog.argvCalls = []
        runLog.fileWrites = []
        panel.sprintCall("sprint-copy")
        compare(runLog.fileWrites.length, 1, "the temp json is written")
        verify(runLog.fileWrites[0][0].indexOf("sprint-" + sid + ".json") >= 0)
        compare(runLog.argvCalls.length, 1)
        compare(runLog.argvCalls[0].join(" "),
                "job-pack sprint-copy " + panel.sprintFilePath(sid))
        compare(panel.detailConfirm, "ok line", "the tool's first line shows")
        // OPEN inherits the stored target hermes
        runLog.argvCalls = []
        panel.sprintCall("sprint-open")
        compare(runLog.argvCalls[0][1] + " " + runLog.argvCalls[0][2],
                "sprint-open hermes")
        // FILE AS MAC CARDS: flag off means the press does nothing
        runLog.argvCalls = []
        panel.fileCardsPressed()
        panel.fileCardsReleased()
        compare(runLog.argvCalls.length, 0, "flag off: dead control")
        // flag on but released before 600 ms still does nothing
        conf.fileAsMacCards = true
        panel.fileCardsPressed()
        panel.fileCardsReleased()
        compare(runLog.argvCalls.length, 0, "released under 600 ms: no shot")
        conf.fileAsMacCards = false
    }

    // ----------------------------------- 16. keys on the open detail -----
    // QUESTS-OPS R-PRIORITY: the PRIORITY label promises that 1..4 set the
    // shown job's rank while the detail is up. The detail owns the seam now:
    // its navKey routes the digit through pick(), and the popup's own
    // onPriorityPicked wiring lands the rank in the document.
    function detailInPanel() {
        // the popup's JobDetail: the only child that carries pick() + the gate
        var stack = [panel]
        while (stack.length > 0) {
            var o = stack.pop()
            if (typeof o.pick === "function" && o.showPriority !== undefined)
                return o
            var kids = o.children
            for (var i = 0; i < kids.length; i++)
                stack.push(kids[i])
        }
        return null
    }
    function test_16_detail_keys_set_the_rank() {
        panel.jobList.setSelection(0)
        panel.openJob(panel.jobList.selectedRow)
        verify(panel.detailOpen, "the detail is up")
        var det = detailInPanel()
        verify(det !== null, "the popup's detail is reachable")
        var jid = String(panel.selectedJob.id)
        for (var r = 1; r <= 4; r++) {
            verify(det.navKey(Qt.Key_0 + r) === true,
                   "the detail takes key " + r)
            compare(conf.priorityOf(jid), r, "rank " + r + " in the config")
            compare(det.priority, r, "the lit tag follows")
        }
        compare(priTagColour(det, "P4"), String(Tokens.acid),
                "the last rank is the lit tag")
        compare(priTagColour(det, "P1"), String(Tokens.textDim))
        var doc = JSON.parse(diskStub.writes[diskStub.writes.length - 1])
        compare(doc.quests[jid].priority, 4, "the last save carries the rank")
        // a key the detail does not own still falls through to the popup
        verify(det.navKey(Qt.Key_Up) === false)
        verify(det.navKey(Qt.Key_5) === false)
        // and the panel's own digit path stays shut while the detail is up:
        // no second write, no selected row re-ranked
        var writesBefore = diskStub.writes.length
        verify(panel.navKey(Qt.Key_1) === false)
        compare(diskStub.writes.length, writesBefore, "no second save")
        panel.back()
        compare(panel.detailOpen, false)
    }

    // ------------------------------------- QUESTS-OPS WIRE ---------------
    // The deck used to ship sprintWriter null and a literal "$HOME" path,
    // so every sprint press ran job-pack on a file nothing wrote. The panel
    // must now say why instead, and the live deck wires the real writer.

    function findByName(node, want) {
        var stack = [node]
        while (stack.length > 0) {
            var o = stack.pop()
            if (o.objectName === want)
                return o
            var kids = o.children
            for (var i = 0; i < kids.length; i++)
                stack.push(kids[i])
        }
        return null
    }

    // WIRE 1: no writer, no run. The press prints the one reason line.
    function test_17_no_writer_reports_the_build() {
        tickAt(0)
        tickAt(1)
        panel.openBundleSheet()
        panel.saveSprint()
        panel.openJob(panel.rows[0])
        panel.sprintWriter = null
        runLog.argvCalls = []
        runLog.fileWrites = []
        verify(panel.sprintCall("sprint-copy") === false,
               "the press refuses without a writer")
        compare(panel.detailReason, "no sprint writer wired in this build",
                "the reason names the build, not the file")
        compare(runLog.argvCalls.length, 0, "the runner never fires")
        compare(runLog.fileWrites.length, 0, "no writer, no write")
    }

    // WIRE 2: with a writer the handoff is a resolved path and the expanded
    // document; nothing carries the unexpanded $HOME literal any more.
    function test_18_writer_gets_a_real_path_and_the_expanded_json() {
        tickAt(0)
        tickAt(1)
        panel.openBundleSheet()
        panel.saveSprint()
        var sid = conf.sprintIds()[0]
        panel.sprintDir = "/tmp/quests-ops-wire"
        runLog.fileWrites = []
        runLog.argvCalls = []
        panel.openJob(panel.rows[0])
        verify(panel.sprintCall("sprint-copy") === true)
        compare(runLog.fileWrites.length, 1, "one write, one file")
        var path = String(runLog.fileWrites[0][0])
        compare(path, "/tmp/quests-ops-wire/sprint-" + sid + ".json",
                "the writer gets the resolved path")
        verify(path.indexOf("$HOME") < 0, "no literal $HOME in the path")
        var doc = JSON.parse(runLog.fileWrites[0][1])
        compare(doc.id, sid, "the text is the expanded sprint document")
        compare(doc.quests.length, 2)
        compare(runLog.argvCalls[0].join(" "),
                "job-pack sprint-copy " + path,
                "job-pack runs on the same resolved path")
    }

    // WIRE 3: the flag is a document field, not a table poke that can never
    // notify. The FILE AS MAC CARDS gate reads it like every other default.
    function test_19_file_flag_is_a_document_field() {
        compare(conf.fileAsMacCards, false, "the flag defaults off")
        var doc = JSON.parse(conf.toJson())
        compare(doc.fileAsMacCards, false, "toJson carries the field")

        verify(freshCfg.loadText("{\"version\":2,\"fileAsMacCards\":true}"),
               "a boolean field loads")
        compare(freshCfg.fileAsMacCards, true)
        diskStub.writes = []
        freshCfg.save()
        var out = JSON.parse(diskStub.writes[diskStub.writes.length - 1])
        compare(out.fileAsMacCards, true, "and it round trips to disk")

        // a non boolean is refused: the previous value stands
        verify(freshCfg.loadText("{\"version\":2,\"fileAsMacCards\":\"yes\"}"))
        compare(freshCfg.fileAsMacCards, true, "a string does not flip it")

        // the gate on the detail's card button follows the field
        var cards = findByName(panel, "fileAsMacCards")
        verify(cards !== null, "the FILE AS MAC CARDS item is reachable")
        compare(cards.enabledFlag, false, "gate off with the field false")
        conf.fileAsMacCards = true
        compare(cards.enabledFlag, true, "the field notifies the gate")
        conf.fileAsMacCards = false
        compare(cards.enabledFlag, false)
    }

    // WIRE 4: sprint-file shows the tool's count line; the exit code
    // decides the colour, not the presence of a line. The fed stdout is the
    // real shape - one "Created <id>" line per filed card, the count last -
    // because a first-line read shows a card id and never the count.
    function test_20_sprint_file_prints_the_tool_line() {
        tickAt(0)
        tickAt(1)
        panel.openBundleSheet()
        panel.saveSprint()
        panel.openJob(panel.rows[0])

        panel.runner = function (argv, cb) {
            runLog.argvCalls.push(argv)
            cb(5, "Created k_card_1  (todo, assignee=default)\n"
                + "created 1 of 3 cards\n")
        }
        verify(panel.sprintCall("sprint-file") === true)
        compare(panel.detailReason, "created 1 of 3 cards",
                "a stopped run shows the count, not the first card line")
        compare(panel.detailConfirm, "", "no false confirmation")

        panel.runner = function (argv, cb) {
            runLog.argvCalls.push(argv)
            cb(0, "Created k_card_1  (todo, assignee=default)\n"
                + "Created k_card_2  (todo, assignee=default)\n"
                + "Created k_card_3  (todo, assignee=default)\n"
                + "created 3 of 3 cards\n")
        }
        panel.sprintCall("sprint-file")
        compare(panel.detailReason, "")
        compare(panel.detailConfirm, "created 3 of 3 cards",
                "a clean file prints the same slot as a confirmation")
    }

    // WIRE 5: the detail takes the focus while it is up; the close has to
    // hand it back or the list's keys are dead from the first detail on.
    function test_21_detail_close_hands_the_focus_back() {
        win.requestActivate()
        panel.jobList.setSelection(0)
        panel.openJob(panel.jobList.selectedRow)
        verify(panel.detailOpen, "the detail is up")
        panel.back()
        verify(!panel.detailOpen, "the detail is down")
        // Focus lands through the delivery queue, not synchronously: pump it,
        // then the panel must be the focus item. Without the close handing
        // it back, nobody owns the keys and this stays false.
        tryCompare(panel, "activeFocus", true, 500)
        verify(win.activeFocusItem === panel,
               "the panel owns the keys again after the close")
    }

    // WIRE 6: "__proto__" is a live key in a parsed document; storing it
    // into a plain map sets the map's prototype instead of an entry.
    function test_22_proto_quest_id_changes_no_default() {
        var text = "{\"version\":2,\"quests\":{\"__proto__\":{"
                 + "\"priority\":1,\"category\":\"HUD\",\"sprint\":null,"
                 + "\"seen\":0},\"j_ok\":{\"priority\":2,\"category\":\"\","
                 + "\"sprint\":null,\"seen\":0}}}"
        verify(freshCfg.loadText(text))
        compare(freshCfg.priorityOf("__proto__"), freshCfg.ops.defaultPriority,
                "no entry: the default stands")
        compare(freshCfg.priorityOf("j_ok"), 2, "real ids still load")
        diskStub.writes = []
        freshCfg.save()
        var out = JSON.parse(diskStub.writes[diskStub.writes.length - 1])
        verify(Object.keys(out.quests).indexOf("__proto__") < 0,
               "and the save does not resurrect the key")
    }

    // WIRE 7: a remembered category that empties out used to leave
    // filterIndex pointing at the dead tab's slot, so the next Left or
    // Right started nowhere. The index recomputes from the effective tab.
    function test_23_dead_tab_leaves_the_cursor_on_all() {
        panel.pickFilter("HUD")
        compare(panel.effectiveFilter, "HUD")
        verify(panel.filterIndex > 0, "the cursor sits on the HUD tab")
        panel.jobs = test.feedNoHud
        compare(panel.effectiveFilter, "All",
                "the remembered pick falls back, it is not rewritten")
        compare(panel.filterIndex, 0,
                "the cursor recomputes to All, not the dead tab's slot")
        panel.filterFocus = true
        panel.navKey(Qt.Key_Right)
        compare(panel.effectiveFilter, "NLOS",
                "Right moves off All, the first live tab")
    }

    // WIRE 8: the bundle sheet hands the name field the focus while it is
    // up; save and cancel both close through closeSheet, which has to hand
    // it back to the panel or the list's keys are dead until a click - the
    // detail close's sibling path (WIRE 5 above).
    function test_24_sheet_close_hands_the_focus_back() {
        win.requestActivate()
        tickAt(0)
        tickAt(1)
        panel.openBundleSheet()
        verify(panel.sheetOpen, "the sheet is up")
        panel.saveSprint()
        verify(!panel.sheetOpen, "save closes the sheet")
        // Focus lands through the delivery queue, not synchronously.
        tryCompare(panel, "activeFocus", true, 500)
        verify(win.activeFocusItem === panel,
               "the panel owns the keys again after the save")

        // The save hid the two members under the sprint row at index 0, so
        // the second bundle is ticked off the first quest row at index 1.
        tickAt(1)
        panel.openBundleSheet()
        verify(panel.sheetOpen, "the sheet is up again")
        panel.back()       // the Escape path
        verify(!panel.sheetOpen, "cancel closes the sheet")
        tryCompare(panel, "activeFocus", true, 500)
        verify(win.activeFocusItem === panel,
               "the panel owns the keys again after the cancel")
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
