import QtQuick

// QuestsConfig.qml - what the quests view remembers, and how it validates it.
//
// Pure QtQuick: no Quickshell import, so the test harness can load it and
// drive it. Writing to disk is injected (`saver`), the shell object
// feeds/QuestsConfigShell.qml owns the process and the file watch.
//
// The store (Marcel, 2026-10-26) is ~/.config/nexuslink/quests.json, the same
// config dir the deck already reads its hud-v5 marker from. This file owns the
// whole document and keeps it small and forward compatible: unknown keys are
// dropped, unknown values fall back to the defaults below.
//
// Two things live here:
//   the seam      transition, speed, cycle, shuffle, the cycle set
//   the track map card id -> true/false, the pin a row in the quests popup
//                 writes (r3: "pin a quest from the list to start the
//                 rotation"). A card with no entry is tracked, so a fresh
//                 install rotates the pool it finds.
//
// QUESTS-OPS part B1 (Marcel: "i dont see any priorities and i cant
// categorise anything"): the document grows to version 2. A v1 file migrates
// in place - every v1 field keeps its value - and the new sections land:
//   quests   id -> { priority 1..4, category override, sprint id, seen }
//            the seen stamp is refreshed by noteLive() while the card is in
//            the feed; a stamp older than ops.pruneDays is dropped on the
//            next save
//   sprints  sprint id -> { name, goal, quests, target, created } - the
//            document half of B2's sprint bundles
//   filter   the popup's remembered category tab
// Every change below lives in the ONE table `ops` so a default is a one-line
// edit, not a code read. Writes are explicit user actions only (a key, a
// tap): nothing in this file schedules a save.
//
// Validation is the point of this file: the JSON is external input, so every
// field is checked against the shipped set and a bad value must not silently
// pick a shader that has no pack.
QtObject {
    id: root

    // ---- the shipped set, in picker order -------------------------------
    // Exactly tools/gltr-build.py --list minus Slide, the plain push: card
    // QUESTS-LIVE asks for the eight digital candidates, and Slide is not one
    // of them. Its pack is still on disk and one line in the generator brings
    // it back, so nothing was deleted to get here.
    readonly property var names: [
        "ScanlineReveal", "DataColumnWipe", "LuminanceKey", "RGBSplitTear",
        "HologramFlicker", "NoiseDissolve", "Hexagonalize", "GlitchDisplace"
    ]
    // Marcel 2026-10-26: digital transitions, not editorial page turns. The
    // scanline reveal is the calmest of the set and the only one whose reveal
    // order is legible on a single still: it is the default.
    readonly property string defaultTransition: "ScanlineReveal"
    // Slow is Marcel's default: 900 ms on Motion.curveInOut. Normal is the
    // other end of the same band he set for this seam, 700 ms: nothing
    // selects a duration below 700 ms any more (520 ms was the r3 number and
    // it shipped in the picker for one round).
    readonly property real slowS: 0.9
    readonly property real normalS: 0.7

    // ---- the QUESTS-OPS table: every B1 default, in one place ------------
    // Marcel tunes the behaviour here without reading the rest of the file.
    readonly property var ops: ({
        // Four priorities, rank 1..4: P1 now, P2 next, P3 normal, P4 later.
        // P3 is the default and prints nothing at rest, so an untouched list
        // looks exactly like it did before the card landed.
        "defaultPriority": 3,
        "priorityMin": 1,
        "priorityMax": 4,
        // The one sort rule, shared by the popup list and the 45 s rotation:
        // priority rank ascending, then state in this order, then age_s
        // descending (the card that waited longest comes first).
        "stateOrder": ["blocked", "running", "waiting", "idle"],
        // Category from the workspace path, first matching rule wins.
        // "project" takes the path segment right after the marker as spelled,
        // so a new project folder shows under its own name and never folds
        // into Other.
        "categoryRules": [
            { "marker": "04_PROJECTS", "kind": "project" },
            { "marker": "Clients", "as": "Clients" },
            { "marker": "Ops", "as": "Ops" },
            { "marker": "ops", "as": "Ops" }
        ],
        "categoryOther": "Other",
        // The tab the popup opens on; a remembered category with no rows
        // falls back to this.
        "defaultFilter": "All",
        // A stored quest entry whose seen stamp is older than this many days
        // is dropped on the next save.
        "pruneDays": 30,
        // The only targets a sprint may name (B2 bundles for these).
        "sprintTargets": ["devin", "hermes", "hermes-mac"],
        // FILE AS MAC CARDS is off by default: even when this is true the
        // sprint detail still holds the press for 600 ms, because one press
        // must mean one shot of hermes kanban create per quest.
        "fileAsMacCards": false
    })

    // ---- state ----------------------------------------------------------
    property string transition: root.defaultTransition
    property string speed: "slow"                 // slow | normal
    property bool cycle: false                    // walk `picks` in order
    property bool shuffle: false                  // walk `picks` out of order
    // The three recommendations, and every entry must be in `names`: a cycle
    // through a name with no pack would resolve to a missing .frag.qsb, so
    // tst_quests_transition asserts the whole set resolves.
    property var picks: [root.defaultTransition, "DataColumnWipe", "HologramFlicker"]
    // card id -> tracked. Absent means tracked (see isTracked).
    property var tracked: ({})
    // Injected writer: write(text) puts the document on disk. null in tests
    // that only exercise the model, and null in a tree with no shell.
    property var saver: null
    // Bumped on every accepted load, so a view can re-read without polling.
    property int revision: 0

    // ---- document v2 state ------------------------------------------------
    // quest id -> { priority, category, sprint, seen }. An id with no entry
    // is the default: P3 and its derived category, so the map only carries
    // what Marcel actually touched.
    property var quests: ({})
    // sprint id -> { name, goal, quests, target, created }: the document half
    // of B2's sprint bundles. B1 owns the shape so B2 does not guess it.
    property var sprints: ({})
    // the popup's remembered filter tab
    property string filter: "All"
    // FILE AS MAC CARDS: a real document field, not a poke into `ops` - the
    // table only ships the default. The live flag flips in quests.json, the
    // same rule as every other setting, and the gate binds to this so the
    // change notifies.
    property bool fileAsMacCards: root.ops.fileAsMacCards === true

    readonly property real transitionS: root.speed === "normal" ? root.normalS : root.slowS
    readonly property bool known: root.names.indexOf(root.transition) >= 0

    // The transition for one rotation step: the pick itself, or the pick's
    // entry in `picks`. Deterministic in the step, so a shuffle replays the
    // same order after a restart instead of flickering per frame.
    function nameForStep(step) {
        if (!root.cycle && !root.shuffle)
            return root.known ? root.transition : root.defaultTransition
        var list = root.picks
        if (!list || list.length === 0)
            return root.known ? root.transition : root.defaultTransition
        var i = step < 0 ? 0 : step
        if (root.shuffle) {
            var h = (i * 2654435761) % 4294967296
            i = Math.floor((h / 4294967296) * list.length)
        } else {
            i = i % list.length
        }
        return list[i]
    }

    function setTransition(name) {
        if (root.names.indexOf(name) < 0)
            return false
        root.transition = name
        // Picking adds the name to the cycle set, same rule as togglePick: the
        // set is whatever Marcel marked, there is no cap to get asymmetric about.
        if (root.picks.indexOf(name) < 0)
            root.picks = root.picks.concat([name])
        root.save()
        return true
    }

    function setSpeed(s) {
        root.speed = s === "normal" ? "normal" : "slow"
        root.save()
    }

    function togglePick(name) {
        var i = root.picks.indexOf(name)
        if (i >= 0) {
            if (root.picks.length > 1) {
                var copy = root.picks.slice()
                copy.splice(i, 1)
                root.picks = copy
            }
        } else {
            root.picks = root.picks.concat([name])
        }
        root.save()
    }

    // ---- the track map --------------------------------------------------
    // Untracked is the only state worth writing: a card that has never been
    // touched is tracked, so an empty document means "rotate everything".
    function isTracked(id) {
        var key = String(id === undefined || id === null ? "" : id)
        if (key === "")
            return false
        return root.tracked[key] !== false
    }
    function setTracked(id, on) {
        var key = String(id === undefined || id === null ? "" : id)
        if (key === "")
            return false
        var copy = {}
        for (var k in root.tracked)
            copy[k] = root.tracked[k]
        if (on === false)
            copy[key] = false
        else
            delete copy[key]
        root.tracked = copy
        root.save()
        return true
    }
    function toggleTracked(id) {
        return root.setTracked(id, !root.isTracked(id))
    }

    // ---- per-quest entries ----------------------------------------------
    // One entry per touched card: { priority, category, sprint, seen }. The
    // mutators never save: the caller saves once per user action, so a key
    // press costs exactly one document write.
    function epoch() {
        return Math.floor(Date.now() / 1000)
    }
    function entry(id) {
        var key = String(id === undefined || id === null ? "" : id)
        if (key === "")
            return null
        var e = root.quests[key]
        return (e && typeof e === "object") ? e : null
    }
    // fn(entry) returns false for "nothing changed"; a changed entry gets a
    // fresh seen stamp and the map is reassigned so every binding re-reads.
    function mutateEntry(id, fn) {
        var key = String(id === undefined || id === null ? "" : id)
        if (key === "")
            return false
        var cur = root.quests[key]
        var e = (cur && typeof cur === "object")
            ? { "priority": cur.priority, "category": cur.category,
                "sprint": cur.sprint, "seen": cur.seen }
            : { "priority": 0, "category": "", "sprint": null, "seen": 0 }
        if (fn(e) === false)
            return false
        e.seen = root.epoch()
        var copy = {}
        for (var k in root.quests)
            copy[k] = root.quests[k]
        copy[key] = e
        root.quests = copy
        return true
    }
    // The feed stamps liveness: noteLive refreshes seen on entries whose id
    // is in the live jobs list. It mutates the entry in place on purpose -
    // no property notify, no write: the stamp lands on the next user save.
    function noteLive(ids) {
        if (!Array.isArray(ids))
            return
        var live = {}
        for (var i = 0; i < ids.length; i++)
            live[String(ids[i])] = true
        var now = root.epoch()
        var q = root.quests
        for (var k in q) {
            var e = q[k]
            if (live[k] && e && typeof e === "object")
                e.seen = now
        }
    }

    // ---- priority ---------------------------------------------------------
    function priorityOf(id) {
        var e = root.entry(id)
        var p = e ? Math.round(Number(e.priority)) : 0
        return (p >= root.ops.priorityMin && p <= root.ops.priorityMax)
            ? p : root.ops.defaultPriority
    }
    function setPriority(id, rank) {
        var r = Math.round(Number(rank))
        if (!isFinite(r) || r < root.ops.priorityMin || r > root.ops.priorityMax)
            return false
        var ok = root.mutateEntry(id, function (e) {
            if (e.priority === r)
                return false
            e.priority = r
            return true
        })
        if (ok)
            root.save()
        return ok
    }

    // ---- category ---------------------------------------------------------
    // The derived name walks the path's segments; the first rule that
    // matches wins. "project" takes the folder after the marker as spelled:
    // an unknown project shows under its own name, never folded into Other.
    function categoryFor(path) {
        var p = String(path === undefined || path === null ? "" : path)
        if (p === "")
            return root.ops.categoryOther
        var segs = p.split("/")
        var rules = root.ops.categoryRules
        for (var r = 0; r < rules.length; r++) {
            var idx = segs.indexOf(rules[r].marker)
            if (idx < 0)
                continue
            if (rules[r].kind === "project") {
                if (idx + 1 < segs.length && segs[idx + 1] !== "")
                    return segs[idx + 1]
                continue
            }
            return rules[r].as
        }
        return root.ops.categoryOther
    }
    function categoryOverride(id) {
        var e = root.entry(id)
        return (e && typeof e.category === "string") ? e.category : ""
    }
    // The stored override wins over the derived name.
    function categoryOf(id, path) {
        var over = root.categoryOverride(id)
        return over !== "" ? over : root.categoryFor(path)
    }
    function setCategory(id, name) {
        var n = String(name === undefined || name === null ? "" : name)
        var ok = root.mutateEntry(id, function (e) {
            if (e.category === n)
                return false
            e.category = n
            return true
        })
        if (ok)
            root.save()
        return ok
    }

    // ---- sprints (document half; the UI lands with B2) --------------------
    function sprintOf(id) {
        var e = root.entry(id)
        var s = e ? e.sprint : null
        return (typeof s === "string" && s !== "") ? s : ""
    }
    function sprintInfo(id) {
        var s = root.sprints[String(id === undefined || id === null ? "" : id)]
        return (s && typeof s === "object") ? s : null
    }
    function sprintIds() {
        var out = []
        for (var k in root.sprints)
            out.push(k)
        return out
    }
    function questsInSprint(id) {
        var s = root.sprintInfo(id)
        return (s && s.quests instanceof Array) ? s.quests.slice() : []
    }
    // The sprint id has to satisfy job-pack's s_[0-9a-f]{8} validator: it is
    // derived from a value stable per sprint (fnv-1a over the record fields),
    // with a retry on collision so two sprints a second apart never share it.
    function sprintIdFor(name, goal, target, extra) {
        var s = String(name) + "|" + String(goal) + "|" + String(target)
                + "|" + String(extra === undefined ? "" : extra)
        var tries = 0
        while (tries < 64) {
            var h = 2166136261
            var seed = s + "|" + tries
            for (var i = 0; i < seed.length; i++) {
                h = h ^ seed.charCodeAt(i)
                h = (h * 16777619) >>> 0
            }
            var hex = ("0000000" + h.toString(16)).slice(-8)
            var id = "s_" + hex
            if (root.sprints[id] === undefined)
                return id
            tries++
        }
        return "s_" + ("0000000" + (root.epoch() % 4294967295).toString(16)).slice(-8)
    }
    function createSprint(name, goal, target, questIds) {
        var t = String(target === undefined || target === null ? "" : target)
        if (root.ops.sprintTargets.indexOf(t) < 0)
            t = root.ops.sprintTargets[0]
        var qs = []
        if (questIds instanceof Array)
            for (var i = 0; i < questIds.length; i++)
                if (typeof questIds[i] === "string" && questIds[i] !== ""
                        && qs.indexOf(questIds[i]) < 0)
                    qs.push(questIds[i])
        var id = root.sprintIdFor(name, goal, t, qs.join(","))
        var copy = {}
        for (var k in root.sprints)
            copy[k] = root.sprints[k]
        copy[id] = { "name": String(name || ""), "goal": String(goal || ""),
                     "quests": qs, "target": t, "created": root.epoch() }
        root.sprints = copy
        // membership is written in the same pass: one save lands the record
        // and the sprint stamp on every member.
        for (var m = 0; m < qs.length; m++)
            root.mutateEntry(qs[m], function (e) {
                e.sprint = id
                return true
            })
        root.save()
        return id
    }
    // Reversible by construction: the record goes and every member's sprint
    // stamp clears, so the quests come back to the list untouched.
    function deleteSprint(sprintId) {
        var key = String(sprintId === undefined || sprintId === null ? "" : sprintId)
        if (key === "" || root.sprints[key] === undefined)
            return false
        var members = root.questsInSprint(key)
        var copy = {}
        for (var k in root.sprints)
            if (k !== key)
                copy[k] = root.sprints[k]
        root.sprints = copy
        for (var i = 0; i < members.length; i++)
            root.mutateEntry(members[i], function (e) {
                if (e.sprint !== key)
                    return false
                e.sprint = null
                return true
            })
        root.save()
        return true
    }
    // Assign or clear a card's sprint ("" clears). Both halves of the
    // membership move together, then ONE save lands the whole document.
    function setSprint(id, sprintId) {
        var key = String(id === undefined || id === null ? "" : id)
        if (key === "")
            return false
        var next = (sprintId === undefined || sprintId === null)
            ? "" : String(sprintId)
        var prev = root.sprintOf(key)
        if (prev === next)
            return false
        root.mutateEntry(key, function (e) {
            e.sprint = next === "" ? null : next
            return true
        })
        var copy = {}
        for (var k in root.sprints)
            copy[k] = root.sprints[k]
        if (prev !== "" && copy[prev]) {
            var oldList = copy[prev].quests instanceof Array ? copy[prev].quests : []
            var kept = []
            for (var i = 0; i < oldList.length; i++)
                if (String(oldList[i]) !== key)
                    kept.push(oldList[i])
            copy[prev] = { "name": copy[prev].name, "goal": copy[prev].goal,
                           "quests": kept, "target": copy[prev].target,
                           "created": copy[prev].created }
        }
        if (next !== "" && copy[next]) {
            var list = copy[next].quests instanceof Array ? copy[next].quests.slice() : []
            if (list.indexOf(key) < 0)
                list.push(key)
            copy[next] = { "name": copy[next].name, "goal": copy[next].goal,
                           "quests": list, "target": copy[next].target,
                           "created": copy[next].created }
        }
        root.sprints = copy
        root.save()
        return true
    }

    // ---- the remembered filter --------------------------------------------
    function setFilter(name) {
        var n = String(name === undefined || name === null ? "" : name)
        if (n === "")
            n = root.ops.defaultFilter
        if (n === root.filter)
            return false
        root.filter = n
        root.save()
        return true
    }

    // ---- the one order -----------------------------------------------------
    // The popup list and the 45 s rotation share this comparator: priority
    // rank ascending, then the ops.stateOrder rank, then age_s descending.
    // "active" is the rotation pool's word for a running card.
    function stateRank(raw) {
        var s = String(raw === undefined || raw === null ? "" : raw).toLowerCase()
        if (s === "active" || s === "streaming")
            s = "running"
        if (s === "error" || s === "failed")
            s = "blocked"
        var i = root.ops.stateOrder.indexOf(s)
        return i >= 0 ? i : root.ops.stateOrder.length
    }
    function sortRows(rows) {
        if (!Array.isArray(rows))
            return []
        var copy = rows.slice()
        copy.sort(function (a, b) {
            var pa = root.priorityOf(a && a.id)
            var pb = root.priorityOf(b && b.id)
            if (pa !== pb)
                return pa - pb
            var sa = root.stateRank(a && a.state)
            var sb = root.stateRank(b && b.state)
            if (sa !== sb)
                return sa - sb
            var aa = Number(a && a.age_s)
            var bb = Number(b && b.age_s)
            if (!isFinite(aa))
                aa = -1
            if (!isFinite(bb))
                bb = -1
            return bb - aa
        })
        return copy
    }

    // ---- the document ---------------------------------------------------
    function toJson() {
        return JSON.stringify({ "version": 2,
                                "transition": root.transition,
                                "speed": root.speed,
                                "cycle": root.cycle,
                                "shuffle": root.shuffle,
                                "picks": root.picks,
                                "tracked": root.tracked,
                                "quests": root.questsOut(),
                                "sprints": root.sprints,
                                "filter": root.filter,
                                "fileAsMacCards": root.fileAsMacCards })
    }

    // The serialized quest entry keeps all four keys, exactly the v2 shape.
    function questsOut() {
        var out = {}
        for (var k in root.quests) {
            var e = root.quests[k]
            if (!e || typeof e !== "object")
                continue
            var p = Math.round(Number(e.priority))
            out[k] = {
                "priority": (p >= root.ops.priorityMin && p <= root.ops.priorityMax)
                    ? p : root.ops.defaultPriority,
                "category": typeof e.category === "string" ? e.category : "",
                "sprint": (typeof e.sprint === "string" && e.sprint !== "")
                    ? e.sprint : null,
                "seen": isFinite(Number(e.seen)) ? Math.floor(Number(e.seen)) : 0
            }
        }
        return out
    }

    // A loaded quest entry: unknown fields and bad values drop to the
    // defaults, same rule as the v1 fields above.
    function cleanEntry(e) {
        if (!e || typeof e !== "object")
            return null
        var p = Math.round(Number(e.priority))
        var s = e.seen
        return {
            "priority": (p >= root.ops.priorityMin && p <= root.ops.priorityMax) ? p : 0,
            "category": typeof e.category === "string" ? e.category : "",
            "sprint": (typeof e.sprint === "string" && e.sprint !== "")
                ? e.sprint : null,
            "seen": isFinite(Number(s)) ? Math.floor(Number(s)) : 0
        }
    }
    function cleanSprint(s) {
        if (!s || typeof s !== "object")
            return null
        var t = String(s.target === undefined || s.target === null ? "" : s.target)
        var qs = []
        if (s.quests instanceof Array)
            for (var i = 0; i < s.quests.length; i++)
                if (typeof s.quests[i] === "string" && s.quests[i] !== ""
                        && qs.indexOf(s.quests[i]) < 0)
                    qs.push(s.quests[i])
        return {
            "name": typeof s.name === "string" ? s.name : "",
            "goal": typeof s.goal === "string" ? s.goal : "",
            "quests": qs,
            "target": root.ops.sprintTargets.indexOf(t) >= 0
                ? t : root.ops.sprintTargets[0],
            "created": isFinite(Number(s.created)) ? Math.floor(Number(s.created)) : 0
        }
    }

    // Never throws: a corrupt or partial file leaves the defaults in place.
    // A v1 document migrates in place: its fields keep their values and the
    // v2 sections simply start empty.
    function loadText(text) {
        var doc = null
        try {
            doc = JSON.parse(String(text || ""))
        } catch (e) {
            return false
        }
        if (!doc || typeof doc !== "object")
            return false
        if (typeof doc.transition === "string" && root.names.indexOf(doc.transition) >= 0)
            root.transition = doc.transition
        if (doc.speed === "normal" || doc.speed === "slow")
            root.speed = doc.speed
        if (typeof doc.cycle === "boolean")
            root.cycle = doc.cycle
        if (typeof doc.shuffle === "boolean")
            root.shuffle = doc.shuffle
        if (doc.picks instanceof Array) {
            var kept = []
            for (var i = 0; i < doc.picks.length; i++) {
                var n = doc.picks[i]
                if (typeof n === "string" && root.names.indexOf(n) >= 0
                        && kept.indexOf(n) < 0)
                    kept.push(n)
            }
            if (kept.length > 0)
                root.picks = kept
        }
        if (doc.tracked && typeof doc.tracked === "object") {
            var map = {}
            for (var key in doc.tracked)
                if (key !== "" && doc.tracked[key] === false)
                    map[String(key)] = false
            root.tracked = map
        }
        // v2 sections; a v1 file carries none of these and keeps the defaults.
        // "__proto__" is a live key in a parsed document: assigning it into a
        // plain map sets the map's prototype instead of storing an entry, so
        // a quest or sprint id spelled that way is skipped, never stored.
        if (doc.quests && typeof doc.quests === "object") {
            var q = {}
            for (var qk in doc.quests) {
                var ce = root.cleanEntry(doc.quests[qk])
                if (qk !== "" && qk !== "__proto__" && ce !== null)
                    q[String(qk)] = ce
            }
            root.quests = q
        }
        if (doc.sprints && typeof doc.sprints === "object") {
            var sp = {}
            for (var sk in doc.sprints) {
                var cs = root.cleanSprint(doc.sprints[sk])
                if (sk !== "" && sk !== "__proto__" && cs !== null)
                    sp[String(sk)] = cs
            }
            root.sprints = sp
        }
        if (typeof doc.filter === "string" && doc.filter !== "")
            root.filter = doc.filter
        if (typeof doc.fileAsMacCards === "boolean")
            root.fileAsMacCards = doc.fileAsMacCards
        root.revision = root.revision + 1
        return true
    }

    // The only write path. Pruning happens here, never on a timer: a quest
    // entry whose seen stamp is older than ops.pruneDays is dropped from the
    // map and from the document in the same save.
    function save() {
        var cut = root.epoch() - root.ops.pruneDays * 86400
        var q = {}
        var pruned = false
        for (var k in root.quests) {
            var e = root.quests[k]
            var seen = (e && isFinite(Number(e.seen))) ? Number(e.seen) : 0
            if (seen < cut) {
                pruned = true
                continue
            }
            q[k] = e
        }
        if (pruned)
            root.quests = q
        if (root.saver && typeof root.saver.write === "function")
            root.saver.write(root.toJson())
    }
}
