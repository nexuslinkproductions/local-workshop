import QtQuick
import "../live"

// polish-stills.qml - 1:1 still of the deck in ONE state, for the POPUP-POLISH
// visual gate. tools/mac/polish-stills.sh renders every state.
//
// The state comes from the output file name (the harness passes it as the last
// argument, and one grab per process is what this offscreen box actually
// answers, so one state per run):
//   rest.png  crew.png  agents.png  mac.png  storage.png  find.png  closed.png
//
// The room is composed as the live host composes it (corners-grab.qml) and the
// fixtures are the numbers the stills were approved against. Two machine lines
// go to stdout for the pixel and rect checks:
//   ICONBOX <i> <x> <y> <w> <h>        every launcher tile, deck pixels
//   RECT <name> <x> <y> <w> <h>        every deck widget, deck pixels
Item {
    id: root
    width: 2560
    height: 1440

    // ---- the state under test ---------------------------------------------
    readonly property string shotName: {
        var a = Qt.application.arguments
        for (var i = a.length - 1; i >= 0; i--)
            if (a[i].indexOf(".png") > 0)
                return String(a[i]).replace(/^.*\//, "").replace(/\.png$/, "")
        return "rest"
    }

    // ---- fixtures --------------------------------------------------------
    property var appsModel: []
    property var agentsModel: ({})
    property var crewModel: ({})
    property var jobsModel: ({})

    function loadJson(path) {
        var xhr = new XMLHttpRequest()
        try {
            xhr.open("GET", path, false)
            xhr.send()
        } catch (e) {
            return null
        }
        if (!xhr.responseText)
            return null
        try {
            return JSON.parse(xhr.responseText)
        } catch (e) {
            return null
        }
    }

    // 30 bots over the four roles, running first, one blocked per idle lane,
    // ages spread so the age words and the timeline ticks carry real values.
    function buildCrew() {
        var nowS = Math.floor(Date.now() / 1000)
        var rows = [
            ["itachi", "verifiers", "active", "Popup polish review", 25, "linux"],
            ["levi", "builders", "active", "Compact crew nav", 90, "mac"],
            ["roger", "planners", "active", "Plan the s10 slot move", 240, "mac"],
            ["neji", "verifiers", "active", "Verify the icon fix", 400, "linux"],
            ["minato", "builders", "active", "Move Agents to the Local slot", 900, "linux"],
            ["kagaya", "planners", "active", "Crew tab counts", 1500, "mac"],
            ["yamato", "builders", "active", "Spacing test", 2400, "linux"],
            ["ban", "verifiers", "active", "Frame strip", 3600, "linux"],
            ["kakuzu", "verifiers", "active", "Contrast AA", 5400, "linux"],
            ["jiraiya", "verifiers", "active", "Job detail keys", 7200, "linux"],
            ["merlin", "verifiers", "active", "Scroll indicator", 9000, "linux"],
            ["shizune", "builders", "active", "Row age words", 11000, "linux"],
            ["urokodaki", "verifiers", "active", "Blur fallback", 14400, "linux"],
            ["atlas", "planners", "active", "Peer check", 18000, "mac"],
            ["chief", "planners", "active", "Deck budget", 22000, "linux"],
            ["default", "planners", "active", "Popup never pushes", 26000, "mac"],
            ["gowther", "utility", "blocked", "", 300, "linux"],
            ["shino", "utility", "blocked", "", 800, "linux"],
            ["tanjiro", "utility", "active", "Media sync", 2000, "linux"],
            ["yuri", "utility", "active", "Router", 3300, "mac"],
            ["zenitsu", "utility", "active", "Voice lane", 5000, "linux"],
            ["shikamaru", "utility", "active", "Ledger", 6800, "linux"],
            ["shinobu", "utility", "active", "Inbox", 8800, "linux"],
            ["tenten", "utility", "active", "Icons", 12000, "linux"],
            ["hermes-slack", "utility", "active", "Gateway", 16000, "linux"],
            ["ibiki", "utility", "active", "Fleet watch", 20000, "mac"],
            ["kakashi", "utility", "active", "Recon", 24000, "linux"],
            ["meliodas", "utility", "active", "Storage", 30000, "linux"],
            ["chief-a0", "planners", "active", "Second chair", 34000, "linux"],
            ["chief-v3", "planners", "active", "Third chair", 40000, "linux"]
        ]
        var bots = []
        for (var i = 0; i < rows.length; i++) {
            var r = rows[i]
            bots.push({
                "name": r[0], "role": r[1], "state": r[2],
                "current_title": r[3], "last_active": nowS - r[4],
                "host": r[5], "blocked": r[2] === "blocked",
                "tokens_24h": 1000 - i, "events": []
            })
        }
        return { "generated": nowS, "host": "linux", "bots": bots }
    }

    function buildJobs() {
        var nowS = Math.floor(Date.now() / 1000)
        return {
            "fetchedAt": nowS,
            "host": "both",
            "jobs": [
                { "id": "t_mac1", "title": "Popup polish: compact crew nav", "state": "running",
                  "host": "Mac", "assignee": "levi", "age_s": 90, "sub": "started 1m ago",
                  "next": "", "workspace": "", "branch": "ws/v5-s10-polish1",
                  "events": [], "commits": [], "acceptance": "", "files": [], "jobPath": "" },
                { "id": "t_lin1", "title": "Verify the icon fix", "state": "running",
                  "host": "Linux", "assignee": "neji", "age_s": 400, "sub": "started 6m ago",
                  "next": "", "workspace": "", "branch": "ws/v5-s10-polish1",
                  "events": [], "commits": [], "acceptance": "", "files": [], "jobPath": "" },
                { "id": "t_mac2", "title": "Mac only card: stale popup data", "state": "blocked",
                  "host": "Mac", "assignee": "itchy", "age_s": 900,
                  "sub": "blocked: needs the Mac board", "next": "wait on the board read",
                  "workspace": "", "branch": "", "events": [], "commits": [],
                  "acceptance": "", "files": [], "jobPath": "" },
                { "id": "t_lin2", "title": "Frame strip", "state": "waiting",
                  "host": "Linux", "assignee": "ban", "age_s": 3600,
                  "sub": "todo, not started", "next": "",
                  "workspace": "", "branch": "", "events": [], "commits": [],
                  "acceptance": "", "files": [], "jobPath": "" }
            ]
        }
    }

    Component.onCompleted: {
        var a = loadJson(Qt.resolvedUrl("../live/assets/apps.json"))
        root.appsModel = a && a.apps ? a.apps : []
        var g = loadJson(Qt.resolvedUrl("../fixtures/agents.json"))
        root.agentsModel = g ? g : ({})
        root.crewModel = buildCrew()
        root.jobsModel = buildJobs()
        var s = root.shotName
        deck.view = (s === "crew" || s === "agents" || s === "mac" || s === "storage") ? s : ""
        deck.findOpen = (s === "find")
        console.log("POLISH_STILLS shot=" + s + " view=" + deck.view
                    + " find=" + deck.findOpen + " apps=" + root.appsModel.length)
        root.report()
    }

    Environment {
        anchors.fill: parent
        origin: Qt.point(0, 0)
        world: Qt.rect(0, 0, 2560, 1440)
    }

    DeckView {
        id: deck
        anchors.fill: parent
        underEnvironment: true
        // one state per process, rendered from the target values: the harness
        // drives about three frames, so an animation that has not ticked would
        // freeze the popup at opacity 0
        instantFocus: true
        autoTick: false
        tick: 12.3
        now: new Date(2026, 9, 26, 17, 8, 0)
        apps: root.appsModel
        agents: root.agentsModel
        crew: root.crewModel
        jobs: root.jobsModel
    }

    // ---- machine lines ---------------------------------------------------
    // ICONBOX: the tile in DECK pixels (for the pixel count, which is measured
    // on the frame itself) and in BAND pixels (for the identity check: the focus
    // stage scales by design, so deck coordinates of a dimmed tile move even
    // when the tile has not moved inside its band).
    // RECT: every deck widget in its PARENT's coordinates, which is the layout
    // rect the card asks to hold still.
    function report() {
        var arc = deck.launcherBand
        if (arc) {
            for (var i = 0; i < arc.children.length; i++) {
                var t = arc.children[i]
                if (!t || t.index === undefined || t.app === undefined)
                    continue
                var p = t.mapToItem(root, 0, 0)
                console.log("ICONBOX " + t.index + " " + Math.round(p.x) + " "
                            + Math.round(p.y) + " " + Math.round(t.width) + " "
                            + Math.round(t.height) + " " + Math.round(t.x) + " "
                            + Math.round(t.y) + " "
                            + (t.app && t.app.id ? String(t.app.id) : "?"))
            }
        }
        var names = ["crewWidget", "macWidget", "agentsWidget", "storageWidget",
                     "nowPlayingWidget", "todayWidget", "launcherBand"]
        for (var k = 0; k < names.length; k++) {
            var w = deck[names[k]]
            if (!w)
                continue
            // DECK coordinates, not the widget's parent: the whole HUD sits in
            // the focus stage, so a stage transform moves every widget without
            // touching w.x or w.y (that is how a pull-back hid from this gate
            // once already).
            var q = w.mapToItem(root, 0, 0)
            console.log("RECT " + names[k] + " " + Math.round(q.x) + " " + Math.round(q.y)
                        + " " + Math.round(w.width) + " " + Math.round(w.height))
        }
        // the five s10 corner controls: the bottom band the tile scan never
        // looked at, and where the glyph wash was still vanishing.
        var cc = deck.cornerControls
        if (cc) {
            var n = 0
            for (var c = 0; c < cc.children.length; c++) {
                var ctl = cc.children[c]
                if (!ctl || ctl.width < 8 || ctl.height < 8)
                    continue
                var r = ctl.mapToItem(root, 0, 0)
                console.log("CORNERBOX " + n + " " + Math.round(r.x) + " " + Math.round(r.y)
                            + " " + Math.round(ctl.width) + " " + Math.round(ctl.height)
                            + " " + ctl.label)
                n++
            }
        }
    }
}
