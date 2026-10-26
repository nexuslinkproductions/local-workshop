import QtQuick

// QuestsConfig.qml - what the quests view remembers, and how it validates it.
//
// Pure QtQuick: no Quickshell import, so the test harness can load it and
// drive it. Writing to disk is injected (`saver`), the shell object
// feeds/QuestsConfigShell.qml owns the process and the file watch.
//
// The store (Marcel, 2026-10-26) is ~/.config/nexuslink/quests.json, the same
// config dir the deck already reads its hud-v5 marker from. The quests track
// state does not live there yet (it comes from the feed), so this file owns the
// whole document and keeps it small and forward compatible: unknown keys are
// dropped, unknown values fall back to the defaults below.
//
// Validation is the point of this file: the JSON is external input, so every
// field is checked against the shipped set and a bad value must not silently
// pick a shader that has no pack.
QtObject {
    id: root

    // ---- the shipped set, in picker order -------------------------------
    // Exactly tools/gltr-build.py --list, in that order: the default first,
    // then the two other recommendations, then the rest of the digital set,
    // and Slide (a plain push) last. Slide is an option, never the default.
    readonly property var names: [
        "ScanlineReveal", "DataColumnWipe", "LuminanceKey", "RGBSplitTear",
        "HologramFlicker", "NoiseDissolve", "Hexagonalize", "GlitchDisplace",
        "Slide"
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

    // ---- state ----------------------------------------------------------
    property string transition: root.defaultTransition
    property string speed: "slow"                 // slow | normal
    property bool cycle: false                    // walk `picks` in order
    property bool shuffle: false                  // walk `picks` out of order
    // The three recommendations, and every entry must be in `names`: a cycle
    // through a name with no pack would resolve to a missing .frag.qsb, so
    // tst_quests_transition asserts the whole set resolves.
    property var picks: [root.defaultTransition, "DataColumnWipe", "HologramFlicker"]
    // Injected writer: write(text) puts the document on disk. null in tests
    // that only exercise the model, and null in a tree with no shell.
    property var saver: null
    // Bumped on every accepted load, so a view can re-read without polling.
    property int revision: 0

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

    // ---- the document ---------------------------------------------------
    function toJson() {
        return JSON.stringify({ "version": 1,
                                "transition": root.transition,
                                "speed": root.speed,
                                "cycle": root.cycle,
                                "shuffle": root.shuffle,
                                "picks": root.picks })
    }

    // Never throws: a corrupt or partial file leaves the defaults in place.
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
        root.revision = root.revision + 1
        return true
    }

    function save() {
        if (root.saver && typeof root.saver.write === "function")
            root.saver.write(root.toJson())
    }
}
