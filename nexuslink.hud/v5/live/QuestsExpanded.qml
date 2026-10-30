pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// QuestsExpanded.qml - the quests popup: the shared job list, opened by a tap
// on the Quests card.
//
// Card QUESTS-LIVE item 2: "Expand (click) = the shared job list popup (same
// component as Crew and Agents) and the row click opens JobDetail". So this
// file adds no row rendering of its own: the rows are JobList.qml, the detail
// is JobDetail.qml, and the header is the only thing that is quest specific.
//
// It also owns the one control the other two lists do not have: the pin. A
// press on a row's square puts that card in or out of the rotation, and the
// answer is written to ~/.config/nexuslink/quests.json through QuestsConfig
// (the deck injects the object; this file never touches the disk).
//
// QUESTS-OPS (Marcel, live af5b9b2): "i cant scroll through the quests". The
// list used to be clipped to maxRows 9 with the remainder only counted in a
// "+N more open" line, and there was no Flickable anywhere, so rows past the
// ninth were unreachable. Now every row goes to JobList, the list scrolls
// inside a 7-row viewport, and the LIST state of the panel is capped at the
// same 560 px ceiling the crew popup holds: 150 + 7 * 52 + 44 = 558. Up/Down,
// PageUp/PageDown, Home/End and Enter drive the selection through navKey;
// Space stays unbound for the part B multi select.
//
// Part B1 (Marcel: "i dont see any priorities and i cant categorise
// anything"): the rows now come out in the ops order from QuestsConfig -
// priority rank, then blocked/running/waiting, then the longest wait first -
// and each row carries `pri` so the list can draw the P1/P2/P4 tag (P3
// prints nothing). Keys 1..4 set the rank on the selected row; the popup
// owns the config, the key press is the one save. A filter row sits on top
// of the list: text tabs for All plus every category that actually has a
// row, each with its count, the active one in acid with a 2 px rule under
// it. Tab hands the row the keys, Left/Right move between tabs, a pick is
// remembered in the document, and a remembered category with no rows falls
// back to All.
//
// Data: `jobs` is the jobs feed (feeds/jobs.sh --host both). No Timer, no
// animation at rest.
Item {
    id: root

    property var jobs: ({})
    property var config: null
    property var runner: null
    property string packCommand: "job-pack"
    property real tick: 0
    // Stills and tests: take the target values instead of animating to them.
    // The deck's own instantFocus flag exists for the same reason (a grabbed
    // frame three frames in never sees an animation's end value, so the detail
    // used to render at opacity 0 over a sheet that never grew).
    property bool instant: false

    readonly property int panelW: 860
    readonly property int gut: 24
    readonly property int rowH: 52
    readonly property int listTop: 150
    readonly property int footerH: 44
    readonly property int detailH: 720
    // the crew popup's ceiling for the LIST state; the viewport is the whole
    // rows that fit inside it, floor((560 - 150 - 44) / 52) = 7 rows = 364 px
    readonly property int maxPanelH: 560
    readonly property int viewH: Math.floor(
        (root.maxPanelH - root.listTop - root.footerH) / root.rowH) * root.rowH

    implicitWidth: root.panelW
    width: root.panelW
    property real panelH: root.listTop + root.listHeight + root.footerH
    implicitHeight: root.panelH
    height: root.panelH

    readonly property int transformMillis: 600
    readonly property var transformCurve: [0.65, 0, 0.35, 1, 1, 1]

    signal closeRequested()

    property bool detailOpen: false
    property var selectedJob: ({})

    // ---- adapter ---------------------------------------------------------
    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    function stateOf(raw) {
        var s = root.str(raw).toLowerCase()
        if (s === "running" || s === "active")
            return "running"
        if (s === "blocked")
            return "blocked"
        return "waiting"
    }
    function list() {
        var j = root.jobs
        if (Array.isArray(j))
            return j
        if (j && typeof j === "object" && Array.isArray(j.jobs))
            return j.jobs
        return []
    }
    function ageWords(s) {
        var n = Number(s)
        if (!isFinite(n) || n < 0)
            return ""
        if (n < 60)
            return "now"
        if (n < 3600)
            return Math.floor(n / 60) + "m"
        if (n < 86400)
            return Math.floor(n / 3600) + "h"
        return Math.floor(n / 86400) + "d"
    }
    readonly property var rowsAll: {
        var out = []
        var src = root.list()
        for (var i = 0; i < src.length; i++) {
            var j = src[i]
            if (!j || typeof j !== "object" || root.str(j.title) === "")
                continue
            // a bundled quest reads through its sprint, never as a row of its
            // own, so the member stays in rowsAll for expansion and leaves the
            // drawn list
            if (root.config && root.config.sprintOf
                    && root.config.sprintOf(j.id) !== "")
                continue
            // host first, then the one clause that says why, exactly like the
            // Agents popup builds it, so the same card reads the same in both
            var meta = root.str(j.host)
            var next = root.str(j.next) !== "" ? root.str(j.next) : root.str(j.sub)
            if (next !== "")
                meta += (meta !== "" ? "  " : "") + next
            out.push({
                "id": root.str(j.id),
                "title": root.str(j.title),
                "meta": meta,
                "age": root.ageWords(j.age_s),
                "age_s": j.age_s,
                "state": root.stateOf(j.state),
                // the config owns the rank and the bucket: a stored override
                // in the document wins over the derived category
                "pri": root.config && root.config.priorityOf
                       ? root.config.priorityOf(j.id) : 3,
                "category": root.config && root.config.categoryOf
                            ? root.config.categoryOf(j.id, j.workspace) : "Other",
                "job": j
            })
        }
        return out
    }
    // One row per sprint record, newest first: `SPRINT n quests` for the
    // title, name and target for the meta, and the dim rail because a bundle
    // carries no live state of its own.
    readonly property var sprintRows: {
        var out = []
        if (!root.config || !root.config.sprints)
            return out
        var ids = []
        for (var k in root.config.sprints)
            ids.push(k)
        ids.sort(function (a, b) {
            return Number(root.config.sprints[b].created)
                 - Number(root.config.sprints[a].created)
        })
        for (var i = 0; i < ids.length; i++) {
            var s = root.config.sprints[ids[i]]
            var n = s.quests instanceof Array ? s.quests.length : 0
            out.push({
                "id": "sprint:" + ids[i],
                "sprintId": ids[i],
                "isSprint": true,
                "title": "SPRINT " + n + " quests",
                "meta": root.str(s.name) + "  " + root.str(s.target),
                "age": "",
                "state": "idle",
                "pri": 3,
                "category": "",
                "job": null
            })
        }
        return out
    }
    readonly property int total: root.rowsAll.length + root.sprintRows.length
    // the ops order: the same rule the rotation uses, so the card on the deck
    // and the top row here agree on what matters most
    readonly property var rowsSorted: {
        if (root.config && root.config.sortRows)
            return root.config.sortRows(root.rowsAll)
        return root.rowsAll
    }
    // every row of the picked bucket, or the whole sorted pool on All; sprint
    // rows sit on top of the quest rows, first and newest first
    readonly property var rows: {
        if (root.effectiveFilter === "All")
            return root.sprintRows.concat(root.rowsSorted)
        var out = []
        for (var i = 0; i < root.rowsSorted.length; i++)
            if (root.rowsSorted[i].category === root.effectiveFilter)
                out.push(root.rowsSorted[i])
        return out
    }
    readonly property int contentH: Math.max(1, root.rows.length) * root.rowH
    readonly property int listHeight: Math.min(root.viewH, root.contentH)
    readonly property string countLine: root.total + " open"
    readonly property int trackedCount: {
        var n = 0
        for (var i = 0; i < root.rowsAll.length; i++)
            if (!root.config || root.config.isTracked(root.rowsAll[i].id))
                n++
        return n
    }
    readonly property var trackedIds: root.config ? root.config.tracked : ({})

    // The feed row for a quest id, bundled or not: sprint expansion reads the
    // members the drawn list hides.
    function jobFor(id) {
        var src = root.list()
        for (var i = 0; i < src.length; i++)
            if (root.str(src[i] && src[i].id) === id)
                return src[i]
        return null
    }

    // ---- QUESTS-OPS part B2: multi select ---------------------------------
    // id -> true for the ticked rows. The set is memory only; nothing it does
    // writes until SAVE SPRINT lands.
    property var ticks: ({})
    // The row the last Space press happened on, or where a shift range began.
    property int tickAnchor: -1
    readonly property int tickCount: {
        var n = 0
        for (var i = 0; i < root.rows.length; i++)
            if (root.ticks[root.rows[i].id] === true)
                n++
        return n
    }
    // The ticked rows ordered by list position, not press order: the bundle
    // order the sheet opens with.
    function tickedOrdered() {
        var out = []
        for (var i = 0; i < root.rows.length; i++) {
            var r = root.rows[i]
            if (!r.isSprint && root.ticks[r.id] === true)
                out.push(r)
        }
        return out
    }
    function toggleTick() {
        var row = list.selectedRow
        if (!row || row.isSprint)
            return
        var t = {}
        for (var k in root.ticks)
            t[k] = root.ticks[k]
        if (t[row.id] === true)
            delete t[row.id]
        else
            t[row.id] = true
        root.ticks = t
        root.tickAnchor = list.selectedIndex
    }
    // Shift+Up / Shift+Down extends a contiguous range from the anchor; the
    // anchor itself never moves.
    function extendTicks(dir) {
        if (root.rows.length === 0)
            return
        if (root.tickAnchor < 0 || root.tickAnchor >= root.rows.length)
            root.tickAnchor = Math.max(0, list.selectedIndex)
        var ni = Math.max(0, Math.min(root.rows.length - 1,
                                    list.selectedIndex + dir))
        list.setSelection(ni)
        var a = Math.min(root.tickAnchor, ni)
        var b = Math.max(root.tickAnchor, ni)
        var t = {}
        for (var k in root.ticks)
            t[k] = root.ticks[k]
        for (var i = a; i <= b; i++)
            if (!root.rows[i].isSprint)
                t[root.rows[i].id] = true
        root.ticks = t
    }

    // ---- the sprint sheet -------------------------------------------------
    property bool sheetOpen: false
    property var sheetOrder: []            // row objects, in bundle order
    property int sheetSel: 0
    property string sheetName: ""
    property string sheetGoal: ""
    property string sheetTarget: "devin"
    property string sheetReason: ""
    property string sheetConfirm: ""
    // The default name: the active bucket when one is picked, else the most
    // common category among the ticked quests, else All.
    function defaultSprintName() {
        var cat = root.effectiveFilter
        if (cat === "All") {
            var counts = ({})
            var best = ""
            var bestN = 0
            var src = root.tickedOrdered()
            for (var i = 0; i < src.length; i++) {
                var c = root.str(src[i].category)
                if (c === "")
                    continue
                counts[c] = (counts[c] || 0) + 1
                if (counts[c] > bestN) {
                    bestN = counts[c]
                    best = c
                }
            }
            if (best !== "")
                cat = best
        }
        var d = new Date()
        var mm = ("0" + (d.getMonth() + 1)).slice(-2)
        var dd = ("0" + d.getDate()).slice(-2)
        return "Sprint " + cat + " " + d.getFullYear() + "-" + mm + "-" + dd
    }
    function openBundleSheet() {
        var rows = root.tickedOrdered()
        if (rows.length === 0)
            return
        root.sheetOrder = rows
        root.sheetSel = 0
        root.sheetName = root.defaultSprintName()
        root.sheetGoal = ""
        root.sheetTarget = "devin"
        root.sheetReason = ""
        root.sheetConfirm = ""
        root.sheetOpen = true
        nameEdit.forceActiveFocus()
    }
    function sheetMove(dir) {
        var i = root.sheetSel + dir
        if (i < 0 || i >= root.sheetOrder.length)
            return
        var copy = root.sheetOrder.slice()
        var t = copy[root.sheetSel]
        copy[root.sheetSel] = copy[i]
        copy[i] = t
        root.sheetOrder = copy
        root.sheetSel = i
    }
    function saveSprint() {
        if (!root.config || !root.config.createSprint || root.sheetOrder.length === 0)
            return
        var ids = []
        for (var i = 0; i < root.sheetOrder.length; i++)
            ids.push(root.sheetOrder[i].id)
        root.config.createSprint(root.sheetName, root.sheetGoal,
                                 root.sheetTarget, ids)
        root.ticks = ({})
        root.tickAnchor = -1
        root.closeSheet()
    }
    // The one way out of the sheet: save, the two CANCEL taps and Escape all
    // land here, so a closing path cannot drop the focus hand-off - the name
    // field owned it while the sheet was up and the panel takes it back the
    // same way onDetailOpenChanged does for the detail face.
    function closeSheet() {
        root.sheetOpen = false
        root.forceActiveFocus()
    }

    // ---- the sprint detail and the package verbs ---------------------------
    property var sprintDetail: null        // the open sprint record, or null
    property string detailReason: ""
    property string detailConfirm: ""
    property bool detailBusy: false
    // The same seams JobDetail uses: the argv runner declared at the top of
    // this file, plus a file writer the deck wires to feeds/SprintShell.qml;
    // both are fakes in the test. The writer is load bearing: sprintDir used
    // to ship a literal "$HOME" string this file cannot expand, and a null
    // writer meant a press ran job-pack on a path nothing wrote. Now the dir
    // is resolved by the deck and a missing writer stops the verb.
    property var sprintWriter: null        // function(path, text, cb)
    property string sprintDir: ""
    function sprintFilePath(sid) {
        return root.sprintDir + "/sprint-" + sid + ".json"
    }
    // The expanded document job-pack validates: the record plus one full feed
    // row per member, in bundle order. The test asserts each field on the
    // string, so the shape lives here and nowhere else.
    function expandSprintJson(sid) {
        var s = root.config && root.config.sprintInfo
                ? root.config.sprintInfo(sid) : null
        if (!s)
            return ""
        var qs = []
        var ids = s.quests instanceof Array ? s.quests : []
        for (var i = 0; i < ids.length; i++) {
            var j = root.jobFor(ids[i]) || ({})
            var rank = root.config.priorityOf ? root.config.priorityOf(ids[i]) : 3
            qs.push({
                "id": ids[i],
                "title": root.str(j.title),
                "priority": "P" + rank,
                "priority_rank": rank,
                "category": root.config.categoryOf
                            ? root.config.categoryOf(ids[i], j.workspace) : "Other",
                "workspace": root.str(j.workspace),
                "branch": root.str(j.branch),
                "acceptance": root.str(j.acceptance),
                "jobPath": root.str(j.jobPath),
                "state": root.str(j.state),
                "host": root.str(j.host),
                "age_s": Number(j.age_s) || 0,
                "next": root.str(j.next),
                "events": j.events instanceof Array ? j.events : [],
                "commits": j.commits instanceof Array ? j.commits : [],
                "files": j.files instanceof Array ? j.files : []
            })
        }
        return JSON.stringify({
            "id": sid,
            "name": root.str(s.name),
            "goal": root.str(s.goal),
            "target": root.str(s.target),
            "created": Number(s.created) || 0,
            "lead": "",
            "quests": qs
        })
    }
    // The one line a tool answer is judged by. sprint-copy, sprint-open and
    // the writer answer with one sentence, so their first line is the answer.
    // sprint-file is different on purpose: hermes kanban create prints one
    // "Created <id>  (<status>, assignee=<x>)" line per card and job-pack
    // prints its "created n of m cards" summary LAST, so on a hold that files
    // part of the queue the first line is a card line and the count - the
    // line that says the run stopped - never reaches the deck. That verb
    // therefore takes the last non-empty line, skipping trailing whitespace
    // and blank lines.
    function verbLine(verb, out) {
        var lines = root.str(out).split("\n")
        if (verb !== "sprint-file")
            return lines[0]
        for (var i = lines.length - 1; i >= 0; i--) {
            var t = lines[i].trim()
            if (t !== "")
                return t
        }
        return ""
    }
    // verb is sprint-copy | sprint-open | sprint-file; target only for open.
    function sprintCall(verb) {
        var s = root.sprintDetail
        if (!s || root.detailBusy)
            return false
        var sid = s.id !== undefined ? s.id : ""
        if (sid === "")
            return false
        var path = root.sprintFilePath(sid)
        var text = root.expandSprintJson(sid)
        if (root.runner === null || root.runner === undefined) {
            root.detailReason = "no command runner wired in this build"
            return false
        }
        // No writer means the deck could not write the file job-pack is about
        // to read. The old build still ran the verb and the tool refused on a
        // missing path; the reason now names the seam that is absent.
        if (root.sprintWriter === null || root.sprintWriter === undefined) {
            root.detailReason = "no sprint writer wired in this build"
            return false
        }
        var argv = [root.packCommand, verb]
        if (verb === "sprint-open") {
            var t = root.str(s.target)
            argv.push(t === "hermes-mac" ? "hermes-mac"
                    : (t === "hermes" ? "hermes" : "devin"))
        }
        argv.push(path)
        root.detailReason = ""
        root.detailConfirm = ""
        root.detailBusy = true
        // The writer calls back with (code, text): a failed write must not
        // hand job-pack a missing or half file, so its own line becomes the
        // reason - the same rule a failed verb follows.
        var fire = function (wcode, wtext) {
            if (wcode !== undefined && wcode !== null && wcode !== 0) {
                root.detailBusy = false
                var wline = root.verbLine(verb, wtext)
                root.detailReason = wline !== "" ? wline : ("sprint write exited " + wcode)
                return
            }
            root.runner(argv, function (code, out) {
                root.detailBusy = false
                var line = root.verbLine(verb, out)
                if (code === 0) {
                    root.detailReason = ""
                    root.detailConfirm = line !== "" ? line : "done"
                } else {
                    root.detailConfirm = ""
                    root.detailReason = line !== "" ? line : ("job-pack exited " + code)
                }
            })
        }
        root.sprintWriter(path, text, fire)
        return true
    }
    // The press-and-release seam the MouseArea and the test share: the gate
    // starts only while the feature flag is on, and a release cancels it.
    function fileCardsPressed() {
        if (fileCards.enabledFlag)
            holdGate.restart()
    }
    function fileCardsReleased() {
        holdGate.stop()
    }
    function unbundle() {
        var s = root.sprintDetail
        if (!s || !root.config || !root.config.deleteSprint)
            return
        root.config.deleteSprint(s.id)
        root.sprintDetail = null
    }
    function openSprint(row) {
        var s = root.config && root.config.sprintInfo
                ? root.config.sprintInfo(row.sprintId) : null
        if (!s)
            return
        var copy = {}
        for (var k in s)
            copy[k] = s[k]
        copy["id"] = row.sprintId
        root.sprintDetail = copy
        root.detailReason = ""
        root.detailConfirm = ""
    }

    // ---- the filter row -------------------------------------------------
    // The tabs: All plus every category that actually has a row, in the order
    // each first appears in the sorted pool, so the tab order is the order
    // Marcel meets the work.
    property int filterIndex: 0
    // true while the keys are on the tabs (Tab toggles); Left/Right move
    property bool filterFocus: false
    // what the user picked this open; the document's `filter` seeds it
    property string pickedFilter: "All"
    readonly property var filterTabs: {
        var tabs = [{ "name": "All", "count": root.rowsSorted.length }]
        var seen = { "All": true }
        for (var i = 0; i < root.rowsSorted.length; i++) {
            var c = root.rowsSorted[i].category
            if (seen[c])
                continue
            seen[c] = true
            var n = 0
            for (var k = 0; k < root.rowsSorted.length; k++)
                if (root.rowsSorted[k].category === c)
                    n++
            tabs.push({ "name": c, "count": n })
        }
        return tabs
    }
    // The picked tab while it still has rows; a category that emptied out
    // falls back to All without rewriting what was remembered.
    readonly property string effectiveFilter: {
        if (root.pickedFilter === "All")
            return "All"
        for (var i = 0; i < root.filterTabs.length; i++)
            if (root.filterTabs[i].name === root.pickedFilter)
                return root.pickedFilter
        return "All"
    }
    // The keyboard cursor follows the effective tab: a remembered category
    // that emptied out used to leave filterIndex on the dead tab's slot, so
    // the next Left or Right started from nowhere.
    function syncFilterIndex() {
        var idx = 0
        for (var i = 0; i < root.filterTabs.length; i++)
            if (root.filterTabs[i].name === root.effectiveFilter) {
                idx = i
                break
            }
        root.filterIndex = idx
    }
    onEffectiveFilterChanged: root.syncFilterIndex()
    // The remembered pick lands here on open (the document owns the memory).
    function applyRemembered() {
        root.pickedFilter = (root.config && root.config.filter !== undefined)
            ? String(root.config.filter) : "All"
    }
    function pickFilter(name) {
        var n = root.str(name)
        if (n === "")
            n = "All"
        root.pickedFilter = n
        root.syncFilterIndex()
        if (root.config && root.config.setFilter)
            root.config.setFilter(n)
        // a new bucket is a new list: the keys restart on its first row
        list.setSelection(0)
    }
    function moveTab(d) {
        if (root.filterTabs.length === 0)
            return
        var i = root.filterIndex + d
        i = Math.max(0, Math.min(root.filterTabs.length - 1, i))
        root.filterIndex = i
        root.pickFilter(root.filterTabs[i].name)
    }
    // Keys 1..4 set the rank on the selected row; the popup owns the write,
    // so the key press is the one save.
    function keyPriority(rank) {
        var row = list.selectedRow
        if (!root.config || !root.config.setPriority || !row)
            return false
        return root.config.setPriority(row.id, rank)
    }
    // The feed stamps liveness on the stored entries; nothing is written.
    function noteLive() {
        if (!root.config || !root.config.noteLive)
            return
        var ids = []
        var src = root.list()
        for (var i = 0; i < src.length; i++)
            ids.push(root.str(src[i] && src[i].id))
        root.config.noteLive(ids)
    }
    onJobsChanged: root.noteLive()

    function toggleTrack(row) {
        if (!root.config || !row || root.str(row.id) === "")
            return
        root.config.setTracked(row.id, !root.config.isTracked(row.id))
    }
    function openJob(row) {
        if (!row)
            return
        if (row.isSprint) {
            root.openSprint(row)
            return
        }
        if (!row.job)
            return
        root.selectedJob = row.job
        root.detailOpen = true
        // the list keeps the row and the scroll offset it was left on;
        // row 0 is only the open-time default (Component.onCompleted)
    }
    function back() {
        // Escape unwinds one layer at a time: the sheet first, then the
        // sprint detail, the job detail, the filter row, the popup last.
        if (root.sheetOpen) {
            root.closeSheet()
            return
        }
        if (root.sprintDetail !== null) {
            root.sprintDetail = null
            return
        }
        if (root.detailOpen) {
            root.detailOpen = false
            return
        }
        // Escape unwinds one layer at a time: the filter row's keys first,
        // the popup only after
        if (root.filterFocus) {
            root.filterFocus = false
            return
        }
        root.closeRequested()
    }
    readonly property bool tallMode: root.detailOpen || root.sheetOpen
                                     || root.sprintDetail !== null
    // The mode is computed inline, not through tallMode: a bound property can
    // still hold its old value while the onChanged slot runs, and the morph
    // frame count gate samples this exact transition.
    function settleHeight() {
        var tall = root.detailOpen || root.sheetOpen || root.sprintDetail !== null
        root.panelH = tall
            ? root.detailH
            : root.listTop + root.listHeight + root.footerH
    }
    onDetailOpenChanged: {
        root.settleHeight()
        // The detail owns the keys while it is up and gives nothing back on
        // close; without this the list never sees another key press.
        if (!root.detailOpen)
            root.forceActiveFocus()
    }
    onSheetOpenChanged: root.settleHeight()
    onSprintDetailChanged: root.settleHeight()
    onListHeightChanged: {
        if (!root.tallMode)
            root.settleHeight()
    }
    Component.onCompleted: {
        root.settleHeight()
        root.applyRemembered()
        root.noteLive()
        // the popup opens with the keys already on the first row
        list.setSelection(0)
    }

    Behavior on panelH {
        enabled: !root.instant
        NumberAnimation {
            duration: root.transformMillis
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transformCurve
        }
    }

    focus: true
    Keys.onEscapePressed: root.back()
    // One dispatch for every nav key; the suite drives the same function
    // because the offscreen platform never grants active focus (the panel is
    // what owns focus on the live deck, so the keys land here). Space is not
    // bound: it belongs to the part B multi select.
    function navKey(k, mods) {
        var m = mods === undefined ? 0 : mods
        // the sheet owns the keys while it is open: Alt+Up/Down reorders the
        // order list, plain Up/Down moves its selection, Enter saves.
        if (root.sheetOpen) {
            if (k === Qt.Key_Up) {
                if (m & Qt.AltModifier)
                    root.sheetMove(-1)
                else
                    root.sheetSel = Math.max(0, root.sheetSel - 1)
                return true
            }
            if (k === Qt.Key_Down) {
                if (m & Qt.AltModifier)
                    root.sheetMove(1)
                else
                    root.sheetSel = Math.min(root.sheetOrder.length - 1,
                                             root.sheetSel + 1)
                return true
            }
            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                root.saveSprint()
                return true
            }
            return false
        }
        if (root.sprintDetail !== null || root.detailOpen)
            return false
        switch (k) {
        case Qt.Key_Space:
            // Space is the tick: it toggles the selected row and moves the
            // anchor a shift range extends from.
            root.toggleTick()
            return true
        case Qt.Key_Up:
            // Up from the filter row hands the keys back to the list
            if (root.filterFocus) {
                root.filterFocus = false
                return true
            }
            if (m & Qt.ShiftModifier) {
                root.extendTicks(-1)
                return true
            }
            list.moveSelection(-1)
            return true
        case Qt.Key_Down:
            if (m & Qt.ShiftModifier) {
                root.extendTicks(1)
                return true
            }
            list.moveSelection(1)
            return true
        case Qt.Key_PageUp:
            list.pageSelection(-1)
            return true
        case Qt.Key_PageDown:
            list.pageSelection(1)
            return true
        case Qt.Key_Home:
            list.firstRow()
            return true
        case Qt.Key_End:
            list.lastRow()
            return true
        case Qt.Key_Return:
        case Qt.Key_Enter:
            root.openJob(list.selectedRow)
            return true
        case Qt.Key_Tab:
            // the filter row is reachable by keyboard: Tab alternates the
            // keys between the tabs and the list
            if (!root.detailOpen && root.filterTabs.length > 1)
                root.filterFocus = !root.filterFocus
            return true
        case Qt.Key_Left:
            if (root.filterFocus) {
                root.moveTab(-1)
                return true
            }
            return false
        case Qt.Key_Right:
            if (root.filterFocus) {
                root.moveTab(1)
                return true
            }
            return false
        case Qt.Key_1:
        case Qt.Key_2:
        case Qt.Key_3:
        case Qt.Key_4:
            if (root.detailOpen)
                return false
            return root.keyPriority(k - Qt.Key_0)
        }
        return false
    }
    Keys.onPressed: event => {
        if (root.navKey(event.key, event.modifiers))
            event.accepted = true
    }

    // The sheet: opaque base under every child, same contract as the crew and
    // agents panels. Without it the deck behind the popup shows through.
    Rectangle {
        objectName: "panelFill"
        z: -1
        anchors.fill: parent
        color: Tokens.field
    }

    // ---- header ----------------------------------------------------------
    Text {
        x: root.gut
        y: 12
        visible: !root.tallMode
        text: "< QUESTS"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightMedium
        font.letterSpacing: 16 * Tokens.trackLabel

        MouseArea {
            anchors.fill: parent
            anchors.margins: -8
            cursorShape: Qt.PointingHandCursor
            onClicked: root.back()
        }
    }

    Text {
        id: hero
        x: root.gut
        y: 30
        visible: !root.tallMode
        text: String(root.trackedCount)
        color: Tokens.white
        font.family: Tokens.fontFamily
        font.pixelSize: 68
        font.weight: Tokens.weightRegular
        font.letterSpacing: -Tokens.trackClock * 68
    }

    Text {
        x: hero.x + hero.width + 20
        y: 68
        visible: !root.tallMode
        text: "in the rotation"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 18
        font.weight: Tokens.weightRegular
    }

    Text {
        x: root.width - root.gut - width
        y: 44
        visible: !root.tallMode
        text: "press a square to pin a card"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightRegular
    }

    // ---- the filter row --------------------------------------------------
    // All plus every category that actually has a row, each with its count.
    // The active tab is acid with a 2 px rule under it, the rest dim. Hidden
    // when only All would show: one bucket is no choice to make. Tab hands
    // it the keys, Left/Right move it, the pointer picks the same path.
    Row {
        id: filterRow
        objectName: "filterRow"
        x: root.gut
        // the hero's 68 px box ends at 115; the tabs start at 118 so the text
        // audit sees no overlap between the count and the row
        y: 118
        height: 20
        spacing: 26
        visible: !root.tallMode && root.filterTabs.length > 1

        Repeater {
            model: root.filterTabs

            delegate: Item {
                id: tab
                required property var modelData
                required property int index
                width: tabText.width
                height: 20
                readonly property bool activeTab: root.effectiveFilter === tab.modelData.name

                Text {
                    id: tabText
                    text: tab.modelData.name + " " + tab.modelData.count
                    color: tab.activeTab ? Tokens.acid : Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: tab.activeTab ? Tokens.weightMedium : Tokens.weightRegular
                }
                Rectangle {
                    y: 18
                    width: tabText.width
                    height: 2
                    color: Tokens.acid
                    visible: tab.activeTab
                }
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -6
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pickFilter(tab.modelData.name)
                }
            }
        }
    }

    Rectangle {
        x: root.gut
        y: 142
        width: root.width - 2 * root.gut
        height: 1
        color: Tokens.white
        opacity: 0.12
        visible: !root.tallMode
    }

    // ---- rows ------------------------------------------------------------
    JobList {
        id: list
        y: root.listTop
        width: root.width
        leftPad: root.gut
        rightPad: root.gut
        rowHeight: root.rowH
        visible: !root.tallMode
        emptyText: "no open cards"
        showTrack: true
        trackedIds: root.trackedIds
        showPriority: true
        showSelect: true
        checkedIds: root.ticks
        rows: root.rows
        scrollable: true
        viewportH: root.viewH
        onRowActivated: r => root.openJob(r)
        onTrackToggled: r => root.toggleTrack(r)
        onTickToggled: r => {
            // the square carries the same press Space does: toggle and anchor
            if (!r || r.isSprint)
                return
            var i = root.rows.indexOf(r)
            if (i >= 0)
                list.setSelection(i)
            root.toggleTick()
        }
    }
    // the suite reads the list through the panel
    readonly property alias jobList: list

    // ---- footer ----------------------------------------------------------
    Item {
        y: root.listTop + root.listHeight
        width: root.width
        height: root.footerH
        visible: !root.tallMode

        Rectangle {
            x: root.gut
            y: 0
            width: root.width - 2 * root.gut
            height: 1
            color: Tokens.white
            opacity: 0.12
        }
        Text {
            x: root.gut
            y: 14
            text: root.countLine
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }
        // BUNDLE exists only while rows are ticked: at rest the footer is the
        // same counter line it always was, same words, same length contract.
        Text {
            x: root.gut + 110
            y: 14
            visible: root.tickCount > 0
            text: "BUNDLE " + root.tickCount
            color: Tokens.acid
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium

            MouseArea {
                anchors.fill: parent
                anchors.margins: -8
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openBundleSheet()
            }
        }
    }

    // ---- the detail state ------------------------------------------------
    JobDetail {
        width: root.width
        height: root.detailH
        visible: root.detailOpen
        opacity: root.detailOpen ? 1 : 0
        job: root.selectedJob
        runner: root.runner
        packCommand: root.packCommand
        // only this popup turns the control on; the detail emits the pick and
        // the popup owns the write, so a tap is exactly one save
        showPriority: true
        priority: root.config && root.config.priorityOf
                  ? root.config.priorityOf(root.str(root.selectedJob && root.selectedJob.id))
                  : 3
        onPriorityPicked: rank => {
            if (root.config && root.config.setPriority)
                root.config.setPriority(root.str(root.selectedJob.id), rank)
        }
        onCloseRequested: root.back()

        Behavior on opacity {
            enabled: !root.instant
            NumberAnimation {
                duration: root.transformMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.transformCurve
            }
        }
    }

    // ---- the bundle sheet --------------------------------------------------
    // In the same panel at the detail height: NAME, GOAL, the ordered rows,
    // the target tabs, then SAVE SPRINT / CANCEL. Text entry lands in the
    // TextInputs, Alt+Up/Down reorders, plain keys stay on the order list.
    Item {
        id: sheet
        width: root.width
        height: root.detailH
        visible: root.sheetOpen

        Text {
            x: root.gut
            y: 12
            text: "< CANCEL"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
            MouseArea {
                anchors.fill: parent
                anchors.margins: -8
                cursorShape: Qt.PointingHandCursor
                onClicked: root.closeSheet()
            }
        }

        Text {
            x: root.gut
            y: 44
            text: "SPRINT"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
        }

        Repeater {
            model: [
                { "label": "NAME", "y": 76 },
                { "label": "GOAL", "y": 122 }
            ]
            delegate: Item {
                required property var modelData
                x: 0
                y: modelData.y
                width: sheet.width
                height: 34
                Text {
                    x: root.gut
                    width: 120
                    text: modelData.label
                    color: Tokens.textLabel
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightMedium
                    font.letterSpacing: 16 * Tokens.trackLabel
                }
            }
        }
        TextInput {
            id: nameEdit
            objectName: "sprintNameEdit"
            x: root.gut + 130
            y: 76
            width: sheet.width - x - root.gut
            height: 34
            text: root.sheetName
            onTextChanged: root.sheetName = text
            color: Tokens.white
            selectionColor: Tokens.acid
            selectedTextColor: Tokens.field
            font.family: Tokens.fontFamily
            font.pixelSize: 18
            font.weight: Tokens.weightRegular
        }
        TextInput {
            id: goalEdit
            objectName: "sprintGoalEdit"
            x: root.gut + 130
            y: 122
            width: sheet.width - x - root.gut
            height: 34
            text: root.sheetGoal
            onTextChanged: root.sheetGoal = text
            color: Tokens.white
            selectionColor: Tokens.acid
            selectedTextColor: Tokens.field
            font.family: Tokens.fontFamily
            font.pixelSize: 18
            font.weight: Tokens.weightRegular
        }

        Text {
            x: root.gut
            y: 168
            text: "ORDER"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
        }
        Column {
            id: orderColumn
            x: root.gut
            y: 194
            width: sheet.width - 2 * root.gut
            Repeater {
                model: root.sheetOrder
                delegate: Item {
                    id: orderRow
                    required property var modelData
                    required property int index
                    width: orderColumn.width
                    height: 36
                    readonly property bool sel: root.sheetSel === orderRow.index
                    Text {
                        x: 0
                        y: 8
                        text: (orderRow.index + 1) + "  "
                              + (orderRow.modelData.pri >= 1 && orderRow.modelData.pri !== 3
                                 ? "P" + orderRow.modelData.pri + "  " : "")
                              + orderRow.modelData.category + "  " + orderRow.modelData.title
                        color: orderRow.sel ? Tokens.white : Tokens.ink
                        elide: Text.ElideRight
                        width: parent.width - 120
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        font.weight: Tokens.weightRegular
                    }
                    // the reorder verbs sit on the selected row only, so a
                    // resting sheet never grows extra words
                    Text {
                        x: parent.width - 110
                        y: 8
                        visible: orderRow.sel
                        text: "UP"
                        color: Tokens.acid
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        font.weight: Tokens.weightMedium
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -8
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.sheetMove(-1)
                        }
                    }
                    Text {
                        x: parent.width - 60
                        y: 8
                        visible: orderRow.sel
                        text: "DOWN"
                        color: Tokens.acid
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        font.weight: Tokens.weightMedium
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -8
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.sheetMove(1)
                        }
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Tokens.white
                        opacity: orderRow.sel ? 0.5 : 0.06
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.sheetSel = orderRow.index
                    }
                }
            }
        }

        Text {
            x: root.gut
            y: Math.min(560, 208 + orderColumn.height)
            text: "TARGET"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
        }
        Row {
            x: root.gut + 130
            y: Math.min(560, 208 + orderColumn.height)
            spacing: 30
            Repeater {
                model: [
                    { "label": "DEVIN NEXT", "target": "devin" },
                    { "label": "HERMES LINUX", "target": "hermes" },
                    { "label": "HERMES MAC", "target": "hermes-mac" }
                ]
                delegate: Text {
                    required property var modelData
                    text: modelData.label
                    color: root.sheetTarget === modelData.target
                           ? Tokens.acid : Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightMedium
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -8
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.sheetTarget = modelData.target
                    }
                }
            }
        }

        Text {
            x: root.gut
            y: 626
            width: sheet.width - 2 * root.gut
            visible: root.sheetReason !== ""
            text: root.sheetReason
            color: Tokens.amber
            elide: Text.ElideRight
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }

        Row {
            x: root.gut
            y: 660
            spacing: 34
            Text {
                text: "SAVE SPRINT"
                color: Tokens.acid
                font.family: Tokens.fontFamily
                font.pixelSize: 18
                font.weight: Tokens.weightMedium
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -8
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.saveSprint()
                }
            }
            Text {
                text: "CANCEL"
                color: Tokens.ink
                font.family: Tokens.fontFamily
                font.pixelSize: 18
                font.weight: Tokens.weightMedium
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -8
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.closeSheet()
                }
            }
        }
    }

    // ---- the sprint detail -------------------------------------------------
    // The bundle as one item: name, goal, ordered quests with their priority
    // tags, target, and the action row wired to job-pack's sprint verbs.
    Item {
        id: sprintDetailItem
        width: root.width
        height: root.detailH
        visible: root.sprintDetail !== null

        Text {
            x: root.gut
            y: 12
            text: "< BACK"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
            MouseArea {
                anchors.fill: parent
                anchors.margins: -8
                cursorShape: Qt.PointingHandCursor
                onClicked: root.sprintDetail = null
            }
        }

        Text {
            x: root.gut
            y: 44
            width: sprintDetailItem.width - 2 * root.gut - 140
            text: root.sprintDetail ? root.str(root.sprintDetail.name) : ""
            color: Tokens.white
            elide: Text.ElideRight
            maximumLineCount: 2
            wrapMode: Text.WordWrap
            font.family: Tokens.fontFamily
            font.pixelSize: 32
            font.weight: Tokens.weightMedium
            lineHeight: 0.95
        }
        Text {
            x: sprintDetailItem.width - root.gut - width
            y: 50
            text: root.sprintDetail ? root.str(root.sprintDetail.target) : ""
            color: Tokens.ice
            font.family: Tokens.fontFamily
            font.pixelSize: 18
            font.weight: Tokens.weightMedium
        }

        Repeater {
            model: [
                { "label": "GOAL", "value": root.sprintDetail ? root.str(root.sprintDetail.goal) : "", "y": 150 },
                { "label": "TARGET", "value": root.sprintDetail ? root.str(root.sprintDetail.target) : "", "y": 184 }
            ]
            delegate: Item {
                required property var modelData
                x: 0
                y: modelData.y
                width: sprintDetailItem.width
                height: 30
                Text {
                    x: root.gut
                    width: 120
                    text: modelData.label
                    color: Tokens.textLabel
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightMedium
                    font.letterSpacing: 16 * Tokens.trackLabel
                }
                Text {
                    x: root.gut + 130
                    width: sprintDetailItem.width - x - root.gut
                    text: modelData.value !== "" ? modelData.value : "none recorded"
                    color: modelData.value === "" ? Tokens.textDim : Tokens.ink
                    elide: Text.ElideRight
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightRegular
                }
            }
        }

        Text {
            x: root.gut
            y: 228
            text: "QUESTS"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
        }
        Column {
            x: root.gut
            y: 254
            width: sprintDetailItem.width - 2 * root.gut
            spacing: 6
            Repeater {
                model: root.sprintDetail && root.sprintDetail.quests instanceof Array
                       ? root.sprintDetail.quests : []
                delegate: Text {
                    required property var modelData
                    required property int index
                    readonly property var job: root.jobFor(modelData)
                    readonly property int rank: root.config && root.config.priorityOf
                                                ? root.config.priorityOf(modelData) : 3
                    width: parent.width
                    text: (index + 1) + "  "
                          + (rank !== 3 ? "P" + rank + "  " : "")
                          + root.str(job && job.title !== "" ? job.title : modelData)
                    color: Tokens.ink
                    elide: Text.ElideRight
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightRegular
                }
            }
        }

        Text {
            x: root.gut
            y: 626
            width: sprintDetailItem.width - 2 * root.gut
            visible: root.detailReason !== ""
            text: root.detailReason
            color: Tokens.amber
            elide: Text.ElideRight
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }
        Text {
            x: root.gut
            y: 626
            width: sprintDetailItem.width - 2 * root.gut
            visible: root.detailReason === "" && root.detailConfirm !== ""
            text: root.detailConfirm
            color: Tokens.textDim
            elide: Text.ElideRight
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }

        Row {
            x: root.gut
            y: 660
            spacing: 26
            Repeater {
                model: [
                    { "label": "COPY PACKAGE", "verb": "sprint-copy" },
                    { "label": "OPEN IN DEVIN NEXT", "verb": "sprint-open", "target": "devin" },
                    { "label": "OPEN IN HERMES", "verb": "sprint-open" }
                ]
                delegate: Text {
                    required property var modelData
                    readonly property string verb: modelData.verb
                    text: modelData.label
                    color: root.detailBusy ? Tokens.textDim : Tokens.acid
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightMedium
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -8
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (modelData.verb === "sprint-open"
                                       && modelData.target === "devin") {
                                // OPEN IN DEVIN NEXT always means devin, never
                                // the stored target
                                var s = root.sprintDetail
                                if (s) {
                                    var keep = s.target
                                    s.target = "devin"
                                    root.sprintCall("sprint-open")
                                    s.target = keep
                                }
                            } else {
                                root.sprintCall(modelData.verb)
                            }
                        }
                    }
                }
            }
            // FILE AS MAC CARDS is its own control: off means dim and dead;
            // on still needs a 600 ms hold, the one new Timer in this card,
            // started on press and cancelled on release.
            Text {
                id: fileCards
                objectName: "fileAsMacCards"
                readonly property bool enabledFlag: root.config
                                                    && root.config.fileAsMacCards === true
                text: "FILE AS MAC CARDS"
                color: fileCards.enabledFlag
                       ? (root.detailBusy ? Tokens.textDim : Tokens.acid)
                       : Tokens.textDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightMedium
                Timer {
                    id: holdGate
                    interval: 600
                    repeat: false
                    onTriggered: root.sprintCall("sprint-file")
                }
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -8
                    cursorShape: Qt.PointingHandCursor
                    onPressed: root.fileCardsPressed()
                    onReleased: root.fileCardsReleased()
                    onCanceled: root.fileCardsReleased()
                }
            }
            // last in the row: destructive only to the bundle, never the
            // quests, so it sits after the actions that ship the sprint
            Text {
                text: "UN-BUNDLE"
                color: root.detailBusy ? Tokens.textDim : Tokens.ink
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightMedium
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -8
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.unbundle()
                }
            }
        }
    }
}
