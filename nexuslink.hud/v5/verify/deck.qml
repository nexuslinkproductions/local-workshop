import QtQuick
import "../kit"
import "../live"

// Full deck still at 2560 x 1440 from fixtures. Render with the GPU harness so the
// knot shader draws. Two markers are rewritten by the render script per state:
// VIEWSTATE (view) and FINDSTATE (find open).
//
// apps mirrors the 11 entries of live/assets/apps.json in the shipped order
// (5 + hero + 5, OBS Studio before the hero), so the GPU scene shows the real
// band. It is inlined because the v5-shot harness does not enable file XHR
// (QML_XHR_ALLOW_FILE_READ); tst_launcher_symmetry.qml reads the real file and
// is the check that the two lists agree in count and order.
Item {
    id: root
    width: 2560
    height: 1440

    // ---- the quests still state ------------------------------------------
    // tools/mac/render-quests-live.sh passes the output png as the last
    // argument and this scene reads the state from its name, one grab per
    // process (the offscreen box answers exactly one):
    //   rest.png            the card at rest on the deck
    //   seam-scanline.png   mid transition, ScanlineReveal at half the window
    //   seam-datacolumn.png mid transition, DataColumnWipe
    //   seam-holo.png       mid transition, HologramFlicker
    //   list.png            the shared job list popup
    //   detail.png          JobDetail for the first row
    //   picker.png          the transition picker open on the card
    // Any other name (audit.sh runs this file with no png argument) is rest.
    readonly property string shotName: {
        var a = Qt.application.arguments
        for (var i = a.length - 1; i >= 0; i--)
            if (a[i].indexOf(".png") > 0)
                return String(a[i]).replace(/^.*\//, "").replace(/\.png$/, "")
        return "rest"
    }
    readonly property bool wantsPopup: root.shotName === "list" || root.shotName === "detail"
                                       || root.shotName.indexOf("ops-") === 0

    QuestsConfig { id: questsCfg }

    // The popup state has to be set without a Timer: under tools/qml-shot.sh
    // the event loop does not run during the settle delay (measured: a 100 ms
    // Timer never fired once in a 1400 ms window), so anything that waits for a
    // tick never happens. A Loader creates its item synchronously, so the panel
    // is there on the same call and the detail opens in Component.onCompleted.
    function openDetailIfAsked() {
        if (root.shotName !== "detail")
            return
        var p = deck.questsPanelItem
        if (!p || !p.rows || p.rows.length === 0)
            return
        p.openJob(p.rows[0])
        console.log("quests still: detail open=" + p.detailOpen + " h=" + p.panelH
                    + " vis=" + p.visible + " op=" + p.opacity
                    + " job=" + (p.selectedJob && p.selectedJob.id ? p.selectedJob.id : "?")
                    + " view=" + deck.view + " instant=" + deck.instantFocus)
    }

    Component.onCompleted: {
        var s = root.shotName
        if (s.indexOf("seam-") === 0) {
            var names = { "seam-scanline": "ScanlineReveal",
                          "seam-datacolumn": "DataColumnWipe",
                          "seam-holo": "HologramFlicker" }
            var step = s === "seam-scanline" ? 1 : (s === "seam-datacolumn" ? 2 : 3)
            questsCfg.transition = names[s] !== undefined ? names[s] : "ScanlineReveal"
            deck.tick = 10
            deck.questsWidget.stepTo(step)
            // half way through the seam window, in eased terms near 0.5
            deck.tick = 10 + 0.5 * questsCfg.transitionS
        } else if (s.indexOf("at-") === 0) {
            // at-2 / at-3: the card at rest on that rotation step, seam NOT
            // armed. tools/mac/check-seam-mix.py compares a seam frame against
            // the two rest frames it sits between.
            var n = Number(s.substring(3))
            deck.tick = 10
            deck.questsWidget.stepTo(n)
            deck.questsWidget.transArmed = false
            deck.tick = 12
        } else if (s === "picker") {
            deck.questsWidget.openPicker()
        } else if (s.indexOf("ops-") === 0) {
            // QUESTS-OPS part B2 stills: each ops-* name drives the popup to
            // the state it is named for, synchronously, because the offscreen
            // harness runs no event loop during the settle delay. This branch
            // has to win over wantsPopup: an ops name also asks for instant
            // focus, and taking the generic branch first would leave the
            // 30 row feed and the ops state unapplied.
            deck.view = "quests"
            root.opsState(s)
        } else if (root.wantsPopup) {
            deck.view = "quests"
            root.openDetailIfAsked()
        }
    }

    // A 30 row feed: mixed states, categories and ages, so the middle scroll
    // and the category counts have something real to show.
    function opsFeed() {
        var jobs = []
        var cats = ["/p/04_PROJECTS/HUD", "/p/04_PROJECTS/NLOS", "Clients/acme",
                    "Ops", "/tmp/x", "/p/04_PROJECTS/Vari8"]
        var states = ["running", "blocked", "waiting"]
        for (var i = 0; i < 30; i++) {
            jobs.push({
                "id": "ops_" + i, "title": "ops card " + i,
                "state": states[i % 3], "host": i % 2 ? "Mac" : "Linux",
                "age_s": 120 + i * 97, "sub": "", "next": "next step " + i,
                "workspace": cats[i % cats.length], "branch": "ws/ops-" + i,
                "acceptance": "tests green", "jobPath": "/tmp/ops_" + i + ".job.json",
                "events": [], "commits": [], "files": []
            })
        }
        return { "jobs": jobs }
    }
    function opsState(s) {
        var p = deck.questsPanelItem
        if (!p)
            return
        deck.jobs = root.opsFeed()
        if (s === "ops-middle") {
            // the selection at row 15 scrolls the window to the middle. The
            // feed above is already in the list when this runs: assigning
            // deck.jobs re-evaluates the panel's bound rows synchronously,
            // so count is 30 and the clamp sees the real length (contentY
            // lands at 468, rows 9 to 15 on screen). tst_quests_scroll's
            // test_11 drives the same sequence on the deck.
            p.jobList.setSelection(15)
        } else if (s === "ops-filtered") {
            p.pickFilter("HUD")
        } else if (s === "ops-priority") {
            var cfg = deck.questsConfig
            var src = p.rows
            for (var i = 0; i < src.length && i < 4; i++)
                cfg.setPriority(src[i].id, i + 1)
            p.jobList.setSelection(0)
            p.openJob(p.jobList.selectedRow)
        } else if (s === "ops-bundling") {
            for (var t = 0; t < 3; t++) {
                p.jobList.setSelection(t)
                p.toggleTick()
            }
        } else if (s === "ops-sprint") {
            for (var b = 0; b < 3; b++) {
                p.jobList.setSelection(b)
                p.toggleTick()
            }
            p.openBundleSheet()
            p.sheetName = "Sprint HUD 2026-10-30"
            p.sheetGoal = "bundle the queue"
            p.saveSprint()
            p.jobList.setSelection(0)
            p.openJob(p.rows[0])
        }
    }

    DeckView {
        id: deck
        anchors.fill: parent
        autoTick: false
        tick: 12.3
        now: new Date(2026, 9, 23, 1, 2, 0)
        view: "VIEWSTATE"
        findOpen: FINDSTATE
        // A popup still has to be at full opacity on the first grabbed frame.
        instantFocus: root.wantsPopup
        questsConfig: questsCfg
        findQuery: FINDSTATE ? "hud" : ""
        findResults: FINDSTATE ? [
            { title: "HUD main screen build", path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/MAIN-SCREEN-BUILD.md", kind: "md", score: 9.1 },
            { title: "HUD dashboard design", path: "/home/nexuslink/.hermes/skills/creative/hud-dashboard-design/SKILL.md", kind: "md", score: 8.2 },
            { title: "Quickshell HUD development", path: "/home/nexuslink/.hermes/skills/software-development/quickshell-hud-development/SKILL.md", kind: "md", score: 7.7 },
            { title: "HudV4", path: "/home/nexuslink/.config/omarchy/plugins/nexuslink.hud/v4/HudV4.qml", kind: "code", score: 6.9 },
            { title: "hud-collect notes", path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/OMARCHY-HUD/notes.md", kind: "md", score: 6.1 },
            { title: "comp-r1 s3 README", path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/hud-candidates/comp-r1/s3/README.md", kind: "md", score: 5.8 },
            { title: "AGENTS", path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/AGENTS.md", kind: "md", score: 5.2 }
        ] : []
        agents: ({ status: "error", running: 0, blocked: 0, waiting: 0 })
        // The open pool the Quests card rotates (feeds/jobs.sh shape). Four
        // rows: one running, one blocked with a reason, two waiting. Card ids
        // match the qsb-independent part of the still: nothing here reads a
        // pack or a board.
        jobs: ({
            "fetchedAt": 1792849000, "host": "both",
            "jobs": [
                { "id": "t_a1", "title": "Quests live card in the today slot", "state": "running",
                  "host": "Mac", "age_s": 5400, "sub": "started 1h ago", "next": "",
                  "jobPath": "/Users/marcelspatz/.local/state/nexuslink/packs/t_a1.job.json",
                  "workspace": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD", "branch": "ws/v5-s10-quests-live",
                  "commits": [{ "sha": "d5059e0", "subject": "quests r6" }],
                  "acceptance": "branch + sha, tests green, renders", "files": ["nexuslink.hud/v5/live/QuestsWidget.qml"],
                  "events": [] },
                { "id": "t_b2", "title": "Verifier verdict on the repaired seam", "state": "blocked",
                  "host": "Linux", "age_s": 190000, "sub": "blocked: two rulings fail as written",
                  "next": "two rulings fail as written, rerun after the repair",
                  "jobPath": "", "workspace": "", "branch": "", "commits": [], "files": [], "events": [] },
                { "id": "t_c3", "title": "Storage popup utilities", "state": "waiting",
                  "host": "Mac", "age_s": 900, "sub": "todo, not started", "next": "",
                  "jobPath": "", "workspace": "", "branch": "", "commits": [], "files": [], "events": [] },
                { "id": "t_d4", "title": "Fleet digest for the week", "state": "waiting",
                  "host": "Linux", "age_s": 400000, "sub": "todo, not started", "next": "",
                  "jobPath": "", "workspace": "", "branch": "", "commits": [], "files": [], "events": [] }
            ]
        })
        link: ({ route: "direct", tunnel: "active",
                 rtt_ms: { median: 7.5, last: 8, min: 5, max: 92,
                           samples: [8, 7, 7, 11, 5, 92, 11, 6, 8, 7, 7, 7, 71, 8, 6, 5, 9, 9, 17, 62, 5, 8, 6, 8] },
                 mac: { load: [3.94, 4.45, 4.81], batt: 100, state: "charged", rem: "0:00", up_min: 13 } })
        disks: [
            { label: "ROOT", fs: "btrfs", mount: "/", usedPct: 47, sizeBytes: 1.2e12, usedBytes: 5.64e11, freeBytes: 6.85e11 },
            { label: "T7", fs: "exfat", mount: "/run/media/nexuslink/T7", usedPct: 81, sizeBytes: 1.0e12, usedBytes: 8.1e11, freeBytes: 1.9e11 },
            { label: "KINGSTON", fs: "ntfs3", mount: "/run/media/nexuslink/KINGSTON", usedPct: 72, sizeBytes: 1.0e12, usedBytes: 7.2e11, freeBytes: 2.8e11 },
            { label: "DATA", fs: "ntfs3", mount: "/run/media/nexuslink/DATA", usedPct: 0.4, sizeBytes: 1.0e12, usedBytes: 4.0e9, freeBytes: 9.96e11 }
        ]
        crew: [
            { id: "a01748", parent: null, model: "model-a", tools: 33, tokens: 125381, idle_s: 32, title: "Draft beta issues", activity: "starting new turn" },
            { id: "a1d052", parent: null, model: "model-a", tools: 158, tokens: 139559, idle_s: 20, title: "Enable the new mode", activity: "receiving stream response" },
            { id: "683c2c", parent: "a1d052", model: "model-a", tools: 9, tokens: 3645, idle_s: 17, title: "Composition study s1", activity: "receiving stream response" },
            { id: "b2c3d4", parent: null, model: "model-c", tools: 12, tokens: 48210, idle_s: 3600, title: "Review HUD perf PR", activity: "" },
            { id: "c4d5e6", parent: null, model: "model-b", tools: 4, tokens: 9120, idle_s: 7200, title: "Mac fleet digest", activity: "" }
        ]
        apps: [
            { id: "hermes", name: "Hermes", glyph: "hermes", launches: 3, running: true, size: "tile" },
            { id: "devin", name: "Devin", glyph: "devin", launches: 8, running: false, size: "tile" },
            { id: "files", name: "Files", glyph: "files", launches: 2, running: false, size: "tile" },
            { id: "terminal", name: "Terminal", glyph: "terminal", launches: 0, running: false, size: "tile" },
            { id: "chromium", name: "Chromium", glyph: "chrome", launches: 0, running: false, size: "tile" },
            { id: "discord", name: "Discord", glyph: "discord", launches: 3, running: false, size: "tile" },
            { id: "x", name: "X", glyph: "x", launches: 0, running: false, size: "tile" },
            { id: "youtube", name: "YouTube", glyph: "youtube", launches: 0, running: false, size: "tile" },
            { id: "whatsapp", name: "WhatsApp", glyph: "whatsapp", launches: 0, running: false, size: "tile" },
            { id: "obs", name: "OBS Studio", glyph: "obs", launches: 1, running: false, size: "tile" },
            { id: "arc-raiders", name: "ARC Raiders", glyph: "arc-raiders", launches: 0, running: true, size: "feature" }
        ]
    }
}
