import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "../kit"
import "feeds"

// DeckV5.qml - Quickshell wrapper around the pure DeckView.
//
// HudV4 loads this file only when ~/.config/nexuslink/hud-v5 exists. It takes the
// same inputs as the other decks (stats, tokData, crew, shown) plus the host window,
// runs the feeds only while the deck is shown, and adapts the signals of the view to
// the plugin's launcher, the yuri search feed and the keyboard request for the Find field.
//
// The deck is laid out for 2560 x 1440 and scales to fit the slab it lives in.
Item {
    id: root

    // opaque base: the deck scales to fit, so on a non 16:9 host the letterbox
    // bands must still show the field (v5 kit Tokens.field) and never the
    // wallpaper behind the full-bleed window. First child, so it is behind all.
    Rectangle {
        anchors.fill: parent
        color: Tokens.field
        visible: !root.underEnvironment
    }

    // ---- same input contract as DeckCommand --------------------------------
    property var stats: ({})
    property var tokData: ({})
    property var crew: ({})
    property string screenName: ""
    property bool shown: true
    // HudV4 sets this while the Environment room is live under the deck; the
    // base below then steps aside so the room shows through.
    property bool underEnvironment: false
    // the host PanelWindow (HudV4 passes it); falls back to the attached window
    property var window: null
    readonly property var hostWindow: root.window ? root.window : QsWindow.window

    // ---- scale to fit ------------------------------------------------------
    readonly property real fit: Math.min(root.width / 2560, root.height / 1440)

    Component.onCompleted: {
        console.log("v5 deck loaded, host " + root.width + "x" + root.height + ", scale " + root.fit.toFixed(3)
                    + ", origin " + deckView.x + "," + deckView.y)
        root.syncHostKeys()
    }

    // ---- clock: minute precision, one wake per minute ----------------------
    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // ---- game mode ---------------------------------------------------------
    // The Linux detector (v5/gamemode/game_mode_watch.py) writes
    // ~/.local/state/nexuslink/game_mode.json while a fullscreen client holds
    // the output. This is the ONE reader: one FileView watch, no polling, and
    // kit GameMode turns the file into one bool that the deck and every feed
    // read. The deck itself handles the pause (DeckView.live); this file stops
    // the feeds, the Find idle guard and the keyboard request.
    FileView {
        id: gameFlag
        path: Quickshell.env("HOME") + "/.local/state/nexuslink/game_mode.json"
        watchChanges: true
        atomicWrites: true
        printErrors: false
        onFileChanged: gameFlag.reload()
        onLoaded: root.applyGameFlag()
        onLoadFailed: GameMode.apply("", Date.now())
    }
    // Staleness guard: runs only while paused and reads nothing new on its own.
    // refresh() fails open on a flag older than 300 s, so a detector that dies
    // mid game cannot keep the deck dark; the reload then picks up a heartbeat.
    Timer {
        interval: 60000
        repeat: true
        running: GameMode.paused
        onTriggered: {
            GameMode.refresh(Date.now())
            gameFlag.reload()
        }
    }
    // shown and not paused: what the feeds, the Find guard and the host
    // keyboard request follow.
    readonly property bool live: root.shown && !GameMode.paused

    function applyGameFlag() {
        var was = GameMode.paused
        var now = GameMode.apply(gameFlag.text(), Date.now())
        if (now !== was)
            console.log("v5 game mode: " + (now ? "paused" : "resumed")
                        + (now ? (" class=" + GameMode.className + " since=" + GameMode.since) : ""))
    }

    // ---- feeds (poll only while shown) -------------------------------------
    // No feed polls while a fullscreen game owns the output (root.live).
    LinkFeed { id: linkFeed; active: root.live }
    StorageFeed { id: storageFeed; active: root.live }
    // Mac place listing for the Explorer (read-only ssh, no timer; see MacFolderFeed.qml)
    MacFolderFeed { id: macFolder }
    // Smart counts, listings, metadata, poster frames, text previews and folder
    // hashes for the Explorer. Nothing runs until the explorer asks (see
    // feeds/ExplorerFeeds.qml).
    ExplorerFeeds { id: explorerFeeds }
    // File operations for the Explorer: copy, move, rename, new folder, trash,
    // undo. The script enforces the safety rules (protected paths, no overwrite,
    // freedesktop trash, append-only journal); see feeds/fileops.sh.
    FileOps {
        id: findOps
        runner: FileOpsShell { }
    }
    // P2 feeds (Agents kanban, MPRIS now playing). Same gate as every
    // other feed: they stop while a fullscreen game owns the output (root.live).
    // Exception, by card AGENTS-FEED-BOTH: the Agents feed reads two boards and
    // keeps a slow 15 min beat while paused (paused reads GameMode directly), so
    // the number is not stale when the game closes. Still one Timer, no ssh while
    // the Mac cache is younger than 30 s.
    AgentsFeed { id: agentsFeed; active: root.shown; paused: GameMode.paused }
    // The rows behind the Crew list, the Agents popup and the Quests card, plus
    // the job json each row's buttons hand to job-pack. Card QUESTS-LIVE made
    // this feed earn its keep at rest: the quests card draws one row at a time
    // on the deck, so the 60 s beat runs whenever the deck is live, not only
    // while a popup is open. That is one board read and one bounded ssh per
    // minute, and the popups now open onto a list that is already warm.
    JobsFeed {
        id: jobsFeed
        active: root.live
        paused: GameMode.paused
    }
    // job-pack, through ONE Process: no pack logic in QML, no file written by
    // the deck (the feed writes the job json, the script writes the markdown).
    JobPackShell { id: jobPack }
    // The argv runner is generic (argv[0] is the command, a path runs under bash,
    // the rest is passed through), so the two popup shells below reuse it instead
    // of growing a second Process wrapper: one process each, a second call while
    // running is refused with code 1 instead of stacking.
    //   memPack         maclink.sh mem for the MAC popup: the same single ssh as
    //                   the widget, 2 s while that popup is open.
    //   storageStatus   storage-utils status, 2 s while the STORAGE popup is open.
    //   storageAction   plan/run/big for the buttons, separate so a poll in flight
    //                   can never swallow a press.
    JobPackShell { id: memPack }
    JobPackShell { id: storageStatus }
    JobPackShell { id: storageAction }
    NowPlayingFeed { id: nowPlayingFeed; active: root.live }
    // The quests settings: QuestsConfig is the model and the validation, the
    // shell is the one FileView (watch) and the one write (tmp plus rename).
    // Card QUESTS-LIVE stores ~/.config/nexuslink/quests.json.
    QuestsConfig {
        id: questsCfg
        saver: QuestsConfigShell { onLoaded: text => questsCfg.loadText(text) }
    }
    // The sprint verbs' disk half (card QUESTS-OPS WIRE): the popup hands
    // (path, text, cb) and the file lands atomically beside
    // ~/.local/state/nexuslink/sprint-<id>.json before job-pack runs on it.
    SprintShell { id: sprintShell }
    FindFeed {
        id: findFeed
        // the deck is shown whenever this wrapper is alive; without this the
        // feed returns early on every keystroke and nothing is ever searched
        active: root.live
        query: deckView.findQuery
        filter: deckView.findFilter
    }
    AppLauncher {
        id: launcher
        dryRun: false
    }
    // Live window state for the launcher (running dot, focused icon, early end
    // of the launch hop). Hyprland toplevels, no polling: the Instantiator in
    // the feed follows Hyprland.toplevels directly.
    WindowsFeed { id: windowsFeed }

    // ---- launcher model (assets/apps.json, read once) ----------------------
    property var apps: []
    FileView {
        id: appsFile
        path: Qt.resolvedUrl("assets/apps.json").toString().replace(/^file:\/\//, "")
        blockLoading: true
        watchChanges: false
        printErrors: false
        onLoaded: {
            try {
                var j = JSON.parse(appsFile.text())
                root.apps = j.apps ? j.apps : []
            } catch (e) {
                console.log("v5 deck: apps.json parse failed: " + e)
            }
        }
    }

    // ---- the deck ----------------------------------------------------------
    DeckView {
        id: deckView
        width: 2560
        height: 1440
        scale: root.fit
        transformOrigin: Item.TopLeft
        x: Math.round((root.width - 2560 * root.fit) / 2)
        y: Math.round((root.height - 1440 * root.fit) / 2)

        shown: root.shown
        // The host layer surface hides for the occlusion pause and for game
        // mode, which is a remap the deck has to see: the knot's two cached
        // captures do not come back by themselves. HudV4 binds its PanelWindow
        // visible to exactly that; a plain window in a test harness has the
        // same property, and the fallback keeps `true` when there is no window.
        hostVisible: (root.hostWindow && root.hostWindow.visible !== undefined)
                     ? root.hostWindow.visible : true
        underEnvironment: root.underEnvironment
        now: clock.date
        crew: root.crew
        link: linkFeed.link
        disks: storageFeed.disks
        agents: agentsFeed.agents
        jobs: jobsFeed.jobs
        jobRun: function (argv, cb) { jobPack.run(argv, cb) }
        macRun: function (argv, cb) { memPack.run(argv, cb) }
        macMemCommand: Qt.resolvedUrl("feeds/maclink.sh").toString().replace("file://", "")
        storageRun: function (argv, cb) {
            // status is the 2 s poll and must never sit in front of a button
            var verb = (argv && argv.length > 1) ? String(argv[1]) : ""
            if (verb === "status")
                storageStatus.run(argv, cb)
            else
                storageAction.run(argv, cb)
        }
        storageUtil: "storage-utils"
        nowPlaying: nowPlayingFeed.nowPlaying
        questsConfig: questsCfg
        // the resolved state dir plus the writer the popup calls before every
        // sprint verb; the view never invents a path itself
        sprintWriter: function (path, text, cb) { sprintShell.write(path, text, cb) }
        sprintDir: sprintShell.dir
        apps: root.apps
        runningApps: windowsFeed
        findResults: findFeed.results
        findBusy: findFeed.busy
        findNote: findFeed.note
        findHome: Quickshell.env("HOME")
        findLaunch: function (argv) { Quickshell.execDetached(argv) }
        findMacFeed: macFolder
        findFeeds: explorerFeeds
        findFileOps: findOps

        // s10 bottom corner controls: the deck is pure QtQuick, the shell
        // command runner is injected here.
        cornerRun: function (argv) { Quickshell.execDetached(argv) }
        onCornerChiefRequested: console.log("v5 corners: chief requested (no shell toggle wired)")

        onFindQueryEdited: q => {
            deckView.findQuery = q
        }
        onFindFilterPicked: f => {
            deckView.findFilter = f
        }
        onLaunchRequested: app => launcher.launch(app)
        onFindHitActivated: hit => {
            if (hit && hit.path)
                Quickshell.execDetached(["xdg-open", String(hit.path)])
            // the opened app takes the screen, so Find closes and gives the keyboard back
            deckView.findOpen = false
        }
    }

    // ---- Find open state (IPC entry points, HudV4 forwards here) ----------
    // findOpen lives on the view; these are the only writers besides the view's
    // own rest pill and Escape handling.
    readonly property bool findOpen: deckView.findOpen

    function openFind() {
        if (!root.live)
            return false
        deckView.findOpen = true
        return true
    }
    function closeFind() {
        deckView.findOpen = false
        return true
    }

    onFindOpenChanged: {
        console.log("v5 find: open=" + root.findOpen)
        // a new search starts empty; the pill text follows deckView.findQuery
        if (!root.findOpen)
            deckView.findQuery = ""
        root.syncHostKeys()
    }

    // The deck hides (output off, shell state change) while Find is open: close it
    // so the surface gives the keyboard back instead of keeping Exclusive mode.
    // A game taking the output is the same case: Exclusive focus on a paused HUD
    // would eat the game's keys.
    onShownChanged: {
        if (!root.shown)
            deckView.findOpen = false
        root.syncHostKeys()
    }
    onLiveChanged: {
        if (!root.live)
            deckView.findOpen = false
        root.syncHostKeys()
    }

    // ---- inactivity guard ------------------------------------------------
    // Find holds the keyboard (the surface keyboard mode), so a
    // forgotten overlay would eat every key. One timer, armed only while Find
    // is open and restarted by every sign of life (open, query edit, filter,
    // selection move), closes Find after 30 s without input.
    readonly property int findIdleMillis: 30000
    Timer {
        id: findIdle
        interval: root.findIdleMillis
        repeat: false
        // No onRunningChanged restart here: restart() toggles running, which re-fired
        // the handler until the stack overflowed (RangeError). The binding already
        // starts the timer on open; the Connections below restart it on activity.
        running: root.findOpen && root.live
        onTriggered: {
            console.log("v5 find: inactivity guard closed Find after " + interval + " ms")
            deckView.findOpen = false
        }
    }
    Connections {
        target: deckView
        function onFindQueryChanged() { findIdle.restart() }
        function onFindFilterChanged() { findIdle.restart() }
        function onFindSelectedChanged() { findIdle.restart() }
        // explorer keys, clicks and wheel scroll are signs of life too
        function onFindActivity() { findIdle.restart() }
    }

    // Typing needs the keyboard: the host surface is WlrKeyboardFocus.None and is
    // asked for Exclusive only while Find is open (syncHostKeys). No
    // HyprlandFocusGrab: the compositor clears a grab armed on a background-layer
    // surface at once, and its onCleared closed Find on every open (live journal,
    // 22 and 23 Oct: "grab cleared" follows every "open=true"). Click-outside is
    // FindPill's full-overlay dismiss, Escape is FindPill's key handler.

    // Mirror the open state onto the host surface's layer-shell keyboard mode.
    // HudV4 declares findKeysWanted on the PanelWindow; a plain window (test
    // harness, floating copy) simply has no such property.
    function syncHostKeys() {
        var w = root.hostWindow
        if (w && w.findKeysWanted !== undefined)
            w.findKeysWanted = root.findOpen && root.live
    }
    onHostWindowChanged: root.syncHostKeys()
}
