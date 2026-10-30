pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// DeckView.qml - the whole v5 deck as one pure QtQuick scene (2560 x 1440).
//
// Pure on purpose: it imports QtQuick and the kit only, so the same file renders
// offscreen on the GPU harness from fixtures and runs live inside the Quickshell
// wrapper (DeckV5.qml), which feeds the properties below.
//
// Layout follows the s3 design with Marcel's amendments: the knot is the one round
// hero at (1280, 550); Crew and Find sit on the outer margin bands (x 16 percent and
// 84 percent); nothing but the clock comes closer than 1.5 knot radii (405 px) to the
// knot edge; the launcher arc lies on the bottom band.
//
// Time: one Timer writes `tick` at Tokens.swarmTickHzMin (24 Hz, the low end of the 24 to 30 Hz band, to protect the idle budget). Every other motion (knot,
// drift, breath, pulses) is computed from `tick` by the widgets or the shader.
Item {
    id: root
    width: Tokens.targetW
    height: Tokens.targetH

    // ---- inputs ----------------------------------------------------------
    property bool shown: true
    property bool autoTick: true
    // Everything that costs a frame is gated on `live`, never on `shown`
    // alone: one fullscreen game (kit GameMode, written by the Linux detector)
    // stops the tick, the knot, the widgets, the focus blur and the launcher
    // pointer follow, while the deck keeps its state for the resume.
    readonly property bool live: root.shown && !GameMode.paused
    // The host layer surface (DeckV5 binds it from the window). The occlusion
    // pause and game mode unmap the surface without touching shown/live, so
    // without this the deck cannot tell a remap from a steady frame.
    property bool hostVisible: true
    // true when the Environment room sits under this view (full-bleed host):
    // the opaque base below steps aside so the room shows through.
    property bool underEnvironment: false
    property real tick: 0
    property date now: new Date()
    property var crew: ({})
    property var link: null
    property var disks: []
    // P2 feed outputs (DeckV5 binds AgentsFeed.agents, NowPlayingFeed.nowPlaying).
    // Empty default: each widget shows its own error state.
    property var agents: ({})
    // jobs feed (feeds/jobs.sh): the board rows the crew list and the Agents
    // popup open into JobDetail, plus the jobPath job-pack reads.
    property var jobs: ({})
    // Shell seam for job-pack, injected by DeckV5: function(argv, cb).
    property var jobRun: null
    property string packCommand: "job-pack"
    // The sprint verbs' file seam: DeckV5 wires feeds/SprintShell.qml, which
    // resolves the state dir itself. The view never invents a path: with the
    // writer null the quests popup reports the build instead of running
    // job-pack on a file nothing wrote.
    property var sprintWriter: null        // function(path, text, cb)
    property string sprintDir: ""
    // Shell seams for the MAC and STORAGE popups (card MACLINK-STORAGE). DeckV5
    // injects Quickshell Processes; a harness leaves them null and both popups
    // then poll nothing at all (no runner, no timer).
    property var macRun: null
    property string macMemCommand: ""
    property var storageRun: null
    property string storageUtil: "storage-utils"
    property var nowPlaying: ({})
    // The quests settings (QuestsConfig.qml, injected by DeckV5 with the disk
    // shell behind it). Left null, the card still rotates and the picker still
    // opens: only persistence is missing.
    property var questsConfig: null
    property var apps: []
    // Optional live window feed (object with stateFor(app) and windows).
    // DeckV5 wires feeds/WindowsFeed.qml here; the pure harness leaves it null
    // and the app model's own running/focused flags are used.
    property var runningApps: null
    property string findQuery: ""
    property string findFilter: "all"
    property var findResults: []
    property bool findBusy: false
    property string findNote: ""
    // selection index inside the Find overlay (DeckV5 restarts its idle guard on it)
    readonly property alias findSelected: find.selected
    // the explorer browses local files, so the yuri Find feed pauses while it is open
    readonly property bool findExplorer: find.explorerOpen
    // host seams for the explorer (DeckV5 sets them from Quickshell)
    property string findHome: ""
    property var findLaunch: function (argv) { }
    property var findMacFeed: null
    property var findFeeds: null
    property var findFileOps: null
    // argv runner for the s10 bottom corner controls (DeckV5 injects
    // Quickshell.execDetached; the offline harness records into an array).
    property var cornerRun: function (argv) { }

    // ---- view state ------------------------------------------------------
    // "" rest, "crew" or "storage" expanded panel. Find opens through findOpen.
    property string view: ""
    property bool findOpen: false
    readonly property bool focusActive: root.view !== "" || root.findOpen

    signal findQueryEdited(string q)
    signal findFilterPicked(string f)
    signal findHitActivated(var hit)
    // any explorer interaction (key, click, wheel) restarts the 30 s idle guard
    signal findActivity()
    signal launchRequested(var app)
    // bottom corner control: chief has no shell-side toggle yet, so the deck
    // only emits and DeckV5 logs (see CornerControls.qml).
    signal cornerChiefRequested()

    // ---- layout (px, DP-2) -----------------------------------------------
    readonly property real knotCx: Tokens.knotCentreX
    readonly property real knotCy: Tokens.knotCentreY
    readonly property real leftBandX: 420
    readonly property real rightBandX: 2150
    // s10 P2 slots as they stand after POPUP-POLISH: agents in the old LOCAL box
    // (1991.3, 451.7, 470.2 x 222.2), now_playing 80,84 to 480,160, today
    // 2060,84 to 2480,200. The old AGENTS box (161.2, 1084, 346.3 x 129) is
    // deliberately empty: the Quests widget takes the Today slot later, and
    // nothing moves into the space under the launcher band in this card.
    // Corners (chief/more, s10 corners_l/r) are not a live widget.

    // ---- pointer (deck coordinates) ---------------------------------------
    // One passive hover handler, no Timer. It only feeds the proximity field;
    // widgets keep their own MouseArea for clicks and hover.
    readonly property bool pointerInside: pointerOverride ? pointerForcedInside : deckPointer.hovered
    readonly property real pointerX: pointerOverride ? pointerForcedX
        : (deckPointer.hovered ? deckPointer.point.position.x : root.lastPointerX)
    readonly property real pointerY: pointerOverride ? pointerForcedY
        : (deckPointer.hovered ? deckPointer.point.position.y : root.lastPointerY)
    // Last position while inside, kept so a leave drags the field home from the
    // edge it left through instead of from nowhere.
    property real lastPointerX: -1000000
    property real lastPointerY: -1000000
    // Tests and stills: take the focus shell's target values instead of
    // animating to them. The offscreen render harness drives about three frames,
    // so a Behavior whose animation has not ticked yet still reads its start
    // value and a popup renders at opacity 0 (measured 2026-10-26: every popup
    // still came out empty while the panel itself was alive at opacity 1). With
    // this true the same state renders, one frame later, with no waiting.
    property bool instantFocus: false
    // Tests and stills: drive the field from fixed numbers.
    property bool pointerOverride: false
    property real pointerForcedX: -1000000
    property real pointerForcedY: -1000000
    property bool pointerForcedInside: false

    HoverHandler {
        id: deckPointer
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
        onPointChanged: {
            if (!root.pointerOverride && hovered) {
                root.lastPointerX = point.position.x
                root.lastPointerY = point.position.y
            }
        }
    }

    // ---- fonts -----------------------------------------------------------
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Black.ttf") }

    // ---- the single tick -------------------------------------------------
    // Tokens.ambientHz is the one number. It is not only the clock the shaders
    // read: the knot is captured through knotCache below, and scheduleUpdate()
    // is called from this timer, so the knot's geometry is re-rendered at the
    // ambient rate no matter how often the compositor asks this surface for a
    // frame. Before that, every display frame re-uploaded the knot's 216280
    // mesh vertices (QSGBatchRenderer re-uploads every batch per frame) and the
    // render thread burned 34 to 42 percent of a core at 144 Hz (measured
    // 2026-10-24).
    Timer {
        id: ticker
        property double t0: Date.now()
        interval: Math.round(1000 / Tokens.ambientHz)
        repeat: true
        running: root.live && root.autoTick && root.hostVisible
        onTriggered: {
            root.tick = (Date.now() - t0) / 1000
            if (knotCache.visible)
                knotCache.scheduleUpdate()
        }
    }

    // ---- knot capture refresh -------------------------------------------
    // The knot is the only part of the deck drawn through non-live captures
    // (knotCache here, the point texture in KnotSwarm), so it is the only part
    // with no CPU copy to rebuild from: a texture released while the surface is
    // unmapped comes back blank for good. Measured live 2026-10-26: after DP-2
    // was covered and uncovered, every widget was lit and animating while the
    // knot box held 0 lit pixels. Both captures are re-rendered on a remap, on
    // a resume and by the heal below.
    function refreshKnot() {
        if (knotSwarm)
            knotSwarm.refreshPoints()
        knotCache.scheduleUpdate()
        root.knotRefreshes++
    }
    // evidence for tst_knot_remap.qml, never read by the deck itself
    property int knotRefreshes: 0

    // Keep the shader clock continuous across a pause: t0 is the wall clock
    // origin, so without this every resume jumps t by the paused span.
    function restartTick() { ticker.t0 = Date.now() - root.tick * 1000 }

    // ---- popup centring ----------------------------------------------------
    // ONE rule for every expanded panel (QUESTS-OPS, Marcel: "the positioning
    // should be centered"). The three list popups used to sit at hand-placed
    // points (60,190 and 160,300); mac/storage were already centred by hand as
    // 1280 - 550 / 720 - 380. Bind each Loader's x/y to its own width/height:
    // a Loader takes the loaded item's size, so the panel stays centred while
    // the quests list-to-detail height morph runs.
    function centreX(w) { return Math.round((root.width - w) / 2) }
    function centreY(h) { return Math.round((root.height - h) / 2) }

    onHostVisibleChanged: {
        if (root.hostVisible) {
            root.restartTick()
            root.refreshKnot()
        }
    }
    onLiveChanged: {
        if (root.live) {
            root.restartTick()
            root.refreshKnot()
        }
    }

    // A driver purge, a DPMS cycle or a monitor hotplug has no event to hook,
    // and the loss is silent. One re-grab of the 2048 x 106 point asset every
    // 10 s (about 0.09 MB/s) restores the knot within 10 s instead of leaving
    // it gone until the shell restarts. Gated like the tick, and off whenever
    // the harness drives the clock itself.
    Timer {
        interval: 10000
        repeat: true
        running: root.live && root.hostVisible && root.autoTick
        onTriggered: root.refreshKnot()
    }

    // ---- field (never dimmed) --------------------------------------------
    Rectangle {
        anchors.fill: parent
        color: Tokens.field
        visible: !root.underEnvironment
    }

    // ---- HUD content: dims and softens while a focus view is open -------
    FocusDim {
        id: focusDim
        anchors.fill: parent
        // a focus view that was open when the game took the output must not
        // keep a layer and a MultiEffect alive
        active: root.focusActive && root.live
        instant: root.instantFocus

        // s10 wall labels (build_s10.py .wl: 700, 16 px, tracking .26em,
        // rgba(143,216,232,.40), line box 16 px at left 722 / 1718, top 546).
        // Flat on the far wall, so they sit under the knot and the widgets.
        Text {
            id: wallMacGate
            x: 722
            y: 546
            text: "MAC GATE"
            color: Tokens.ice
            opacity: 0.40
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.sizeCaption
            font.weight: Tokens.weightBold
            font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        }

        Text {
            id: wallSector7
            x: 1718
            y: 546
            text: "SECTOR 7"
            color: Tokens.ice
            opacity: 0.40
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.sizeCaption
            font.weight: Tokens.weightBold
            font.letterSpacing: Tokens.trackLabel * Tokens.sizeCaption
        }

        KnotSwarm {
            id: knotSwarm
            x: root.knotCx - 350
            y: root.knotCy - 350
            width: 700
            height: 700
            knotPx: Tokens.knotDiameter
            t: root.tick
            running: root.live
        }

        // Knot capture: the mesh is static (every dot's motion is in the vertex
        // shader), so the only thing that changes per tick is `t`. Capturing it
        // in a non-live ShaderEffectSource and re-rendering on the tick keeps
        // the 216280 mesh vertices off every other frame. Pixel parity with the
        // direct path is the gate (tools/linux/v5-shot.sh stills at the same t,
        // mean luma within 1 percent).
        ShaderEffectSource {
            id: knotCache
            x: knotSwarm.x
            y: knotSwarm.y
            width: knotSwarm.width
            height: knotSwarm.height
            sourceItem: knotSwarm
            hideSource: true
            live: false
            recursive: false
            smooth: false
            visible: root.live
            // The capture is only refreshed on a tick, so the first visible
            // frame after a resume must not be an empty texture.
            onVisibleChanged: if (visible) scheduleUpdate()
            Component.onCompleted: scheduleUpdate()
        }

        // s10 clock box: line-box top 64.9, centre x 1287.1 (s10-spacing.json).
        // The numeral row is centred in the widget and sits 6.1 px below its top.
        ClockWidget {
            x: 1287.1 - 350
            y: 64.9 - 6.1
            width: 700
            height: 130
            tick: root.tick
            shown: root.live
            now: root.now
        }

        // Positions: s10 box top-left minus the drawn content offset in the widget
        // (measured at rest, drift removed): crew (0.2, 24.6), mac (0.2, 4.1),
        // local (0.9, 4.1), storage (-0.1, 3.8). Sizes from the P2 widget reports.
        CrewWidget {
            id: crewW
            x: 184.4 - 0.2
            y: 248 - 24.6
            width: 408
            height: 330
            tick: root.tick
            shown: root.live
            hold: root.focusActive
            phase: 0.4
            crew: root.crew
            onExpandRequested: root.view = "crew"
        }

        MacWidget {
            id: macW
            x: 169.3 - 0.2
            y: 692.9 - 4.1
            width: 360
            height: 340
            tick: root.tick
            shown: root.live
            hold: root.focusActive
            phase: 1.9
            link: root.link
            onExpandRequested: root.view = "mac"
        }

        StorageWidget {
            id: storageW
            x: 2001.3 + 0.1
            y: 773 - 3.8
            width: 395
            height: 235
            tick: root.tick
            shown: root.live
            hold: root.focusActive
            phase: 4.4
            disks: root.disks
            opacity: root.findOpen ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            onExpandRequested: root.view = "storage"
        }

        // AGENTS at the s10 LOCAL slot (right column, l 1991.3 t 451.7 r 2461.5
        // b 673.9 in s10-spacing.json): the LOCAL widget retired with card
        // POPUP-POLISH and this box took its place, one size up.
        AgentsWidget {
            id: agentsW
            objectName: "agentsWidget"
            x: 1991.3
            y: 451.7
            width: 470.2
            height: 222.2
            tick: root.tick
            shown: root.live
            hold: root.focusActive
            phase: 5.6
            agents: root.agents
            // the Find results panel opens over this band
            opacity: root.findOpen ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            // tap opens the popup list: blocked, running, waiting, and one row
            // per card, which opens JobDetail in the same panel
            expandable: true
            onExpandRequested: root.view = "agents"
        }

        NowPlayingWidget {
            id: nowPlayingW
            x: 80
            y: 84
            width: 400
            height: 76
            tick: root.tick
            shown: root.live
            hold: root.focusActive
            phase: 0.9
            np: root.nowPlaying
        }

        // QUESTS in the s10 today box (2060, 84, 420 x 116). The card is 154
        // tall, not 116: the rotating view needs the label line, the typed
        // title, the next-step line and the pager rule, and a 116 px card cut
        // the title at two words. 154 keeps 58 px clear of the Find box
        // (find t 296), over the 56 px gap rule. No calendar, no Google: the
        // pool is the open board rows from both hosts.
        QuestsWidget {
            id: questsW
            x: 2060
            y: 84
            width: 420
            height: 154
            tick: root.tick
            shown: root.live
            hold: root.focusActive
            phase: 2.4
            jobs: root.jobs
            config: root.questsConfig
            onExpandRequested: root.view = "quests"
        }

        LauncherArc {
            id: launcherArc
            // Centred on the deck centre line: local centre (width/2) lands on
            // deck x 1280, so the whole group is mirror symmetric about it.
            x: 1280 - width / 2
            width: 1380
            // Ring top of the end tiles sits 12.2 px above y (drift removed): s10 launcher.t 1092.5.
            y: 1092.5 + 12.2
            tick: root.tick
            shown: root.live
            apps: root.apps
            runningApps: root.runningApps
            // the glyph wash (its own layer.effect) cannot live inside the
            // layered focus stage: it steps aside while a popup or Find is open
            flat: root.focusActive
            onLaunchRequested: app => root.launchRequested(app)
        }

        // s10 bottom corner controls (build_s10.py:98-102, s10-spacing.json
        // corners_l / corners_r). They sit on the margins, outside the
        // proximity field, so they never push a widget.
        CornerControls {
            id: corners
            shown: root.live && !root.findOpen
            run: root.cornerRun
            onChiefRequested: root.cornerChiefRequested()
        }
    }

    // ---- proximity field --------------------------------------------------
    // One invisible field, no Timer. It reads the pointer and writes proximity,
    // pushX and pushY into the widgets; the knot is not in the list, so it
    // is never pushed. FindPill is left out because its rest pill opens the
    // search by click and it is being rewritten in parallel.
    // While a focus view is open the field is told the pointer is not on the
    // deck: popups never push, and nothing behind one grows or slides.
    ProximityField {
        id: proxField
        pointerX: root.pointerX
        pointerY: root.pointerY
        inside: root.pointerInside && !root.focusActive
        widgets: [crewW, macW, storageW, agentsW]
    }

    // Read-only handles for tests and measurement (proximity, pushX, pushY,
    // grow). The deck itself never reads them.
    readonly property Item crewWidget: crewW
    // the open panel items, for stills, the frame strip and the perf probe
    // var, not Item: a Loader's item is a QObject to the linter, and the deck
    // has always shipped this accessor shape (see crewWidget above)
    readonly property var crewPanelItem: crewPanel.item
    readonly property var agentsPanelItem: agentsPanel.item
    readonly property Item macWidget: macW
    readonly property Item macPanelItem: macPanel.item
    readonly property Item storageWidget: storageW
    readonly property Item agentsWidget: agentsW
    readonly property Item nowPlayingWidget: nowPlayingW
    readonly property Item questsWidget: questsW
    readonly property var questsPanelItem: questsPanel.item
    readonly property var storagePanelItem: storagePanel.item
    readonly property Item launcherBand: launcherArc
    readonly property Item cornerControls: corners
    // pause evidence (tst_gamemode.qml): the four things a game mode has to stop
    readonly property Item knotSwarmItem: knotSwarm
    readonly property bool ticking: ticker.running
    readonly property bool focusDimActive: focusDim.active

    // ---- Find backdrop -----------------------------------------------------
    // The result tiles are soft fills, so while Find is open the deck behind
    // them nearly disappears (s3 shows no knot or widgets behind the results).
    Rectangle {
        anchors.fill: parent
        color: Tokens.field
        opacity: root.findOpen ? 0.92 : 0
        visible: opacity > 0.002
        Behavior on opacity {
            NumberAnimation {
                duration: root.findOpen ? Motion.focusInMillis : Motion.focusOutMillis
                easing.type: root.findOpen ? Easing.OutCubic : Easing.InOutQuad
            }
        }
    }

    // ---- Find (outside the dim so its open state stays sharp) -------------
    // The overlay is deck sized (0,0, 2560 x 1440) and draws the rest pill at
    // 1960,338 and the s3 results view in deck coordinates. While closed only
    // the 380 x 68 pill takes input, so the widgets below keep their hover.
    FindPill {
        id: find
        // The rest pill is drawn at 1960,338 inside this overlay (FindPill.qml). While
        // closed, the offset puts it on the s10 find box (2000,296). Open, the overlay
        // is back at 0,0 so the results stay centred.
        x: root.findOpen ? 0 : 40
        y: root.findOpen ? 0 : -42
        Behavior on x { NumberAnimation { duration: Motion.focusInMillis; easing.type: Easing.OutCubic } }
        Behavior on y { NumberAnimation { duration: Motion.focusInMillis; easing.type: Easing.OutCubic } }
        width: 2560
        height: 1440
        tick: root.tick
        open: root.findOpen
        query: root.findQuery
        filter: root.findFilter
        results: root.findResults
        busy: root.findBusy
        note: root.findNote
        home: root.findHome
        launch: root.findLaunch
        macFeed: root.findMacFeed
        feeds: root.findFeeds
        fileOps: root.findFileOps
        opacity: (root.view === "") ? 1 : Tokens.focusDim
        Behavior on opacity { NumberAnimation { duration: Motion.focusInMillis; easing.type: Easing.OutCubic } }
        onOpenRequested: root.findOpen = true
        onQueryEdited: q => root.findQueryEdited(q)
        onFilterPicked: f => root.findFilterPicked(f)
        onHitActivated: hit => root.findHitActivated(hit)
        onCloseRequested: root.findOpen = false
        onActivity: root.findActivity()
    }

    // ---- dismiss layer and expanded panels --------------------------------
    MouseArea {
        anchors.fill: parent
        visible: root.view !== ""
        onClicked: root.view = ""
    }

    // Crew panel motion contract, read by tst_crew_expanded. BezierSpline only:
    // in 320 ms [0.22,1,0.36,1,1,1], out 460 ms [0.4,0,0.2,1,1,1].
    readonly property int crewInMillis: 320
    readonly property int crewOutMillis: 460
    readonly property int crewRiseMillis: 200
    readonly property int crewSettleMillis: 120
    readonly property var crewInCurve: [0.22, 1, 0.36, 1, 1, 1]
    readonly property var crewOutCurve: [0.4, 0, 0.2, 1, 1, 1]

    Loader {
        id: crewPanel
        objectName: "crewPanel"
        // Crew v3 list: 860 wide (Marcel's ruling, size stays as is), height
        // follows the rows and grows to the detail when a row opens.
        x: root.centreX(width)
        y: root.centreY(height)
        active: root.view === "crew" || opacity > 0.01
        opacity: root.view === "crew" ? 1 : 0
        // expand: 0.96 -> 1.045 (200 ms) -> 1.0 (120 ms), 320 ms total. Close:
        // one 460 ms step back to 0.96, no overshoot. BezierSpline only.
        property real crewScale: root.instantFocus ? 1.0 : 0.96
        scale: crewScale
        Behavior on opacity {
            enabled: !root.instantFocus
            NumberAnimation {
                duration: root.view === "crew" ? root.crewInMillis : root.crewOutMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.view === "crew" ? root.crewInCurve : root.crewOutCurve
            }
        }
        SequentialAnimation {
            id: crewIn
            NumberAnimation {
                target: crewPanel
                property: "crewScale"
                // the panel no longer carries its own zoom numbers: the shell
                // owns the 4.5 percent overshoot and the 200 ms rise, and the
                // panel owns the 600 ms list-to-detail morph inside it
                to: 1.045
                duration: root.crewRiseMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.crewInCurve
            }
            NumberAnimation {
                target: crewPanel
                property: "crewScale"
                to: 1.0
                duration: root.crewSettleMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.crewInCurve
            }
        }
        SequentialAnimation {
            id: crewOut
            NumberAnimation {
                target: crewPanel
                property: "crewScale"
                to: 0.96
                duration: root.crewOutMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.crewOutCurve
            }
        }
        Connections {
            target: root
            function onViewChanged() {
                if (root.view === "crew")
                    crewIn.restart()
                else
                    crewOut.restart()
            }
        }
        // The panel takes the keys when it opens: Up/Down/Enter/Escape are its
        // own navigation (CrewExpanded.Keys), and an item only receives them
        // with active focus.
        onLoaded: if (item)
                      item.forceActiveFocus()
        sourceComponent: Component {
            CrewExpanded {
                crew: root.crew
                jobs: root.jobs
                tick: root.tick
                runner: root.jobRun
                packCommand: root.packCommand
                onCloseRequested: root.view = ""
            }
        }
    }

    // AGENTS popup: the same rows and the same JobDetail, opened by a tap on
    // the Agents widget. Same shell motion as the crew panel, no second surface.
    Loader {
        id: agentsPanel
        objectName: "agentsPanel"
        x: root.centreX(width)
        y: root.centreY(height)
        active: root.view === "agents" || opacity > 0.01
        opacity: root.view === "agents" ? 1 : 0
        scale: root.view === "agents" ? 1 : 0.96
        Behavior on opacity {
            enabled: !root.instantFocus
            NumberAnimation {
                duration: root.view === "agents" ? root.crewInMillis : root.crewOutMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.view === "agents" ? root.crewInCurve : root.crewOutCurve
            }
        }
        Behavior on scale {
            enabled: !root.instantFocus
            NumberAnimation {
                duration: root.view === "agents" ? root.crewInMillis : root.crewOutMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.view === "agents" ? root.crewInCurve : root.crewOutCurve
            }
        }
        onLoaded: if (item)
                      item.forceActiveFocus()
        sourceComponent: Component {
            AgentsExpanded {
                jobs: root.jobs
                // the counts the widget draws, not a second reading of the board
                agents: root.agents
                tick: root.tick
                runner: root.jobRun
                packCommand: root.packCommand
                onCloseRequested: root.view = ""
            }
        }
    }

    // QUESTS popup: the same rows and the same JobDetail in the same shell
    // motion, opened by a tap on the Quests card. It adds the pin, which is the
    // only control the crew and agents lists do not have.
    Loader {
        id: questsPanel
        objectName: "questsPanel"
        x: root.centreX(width)
        y: root.centreY(height)
        active: root.view === "quests" || opacity > 0.01
        opacity: root.view === "quests" ? 1 : 0
        scale: root.view === "quests" ? 1 : 0.96
        Behavior on opacity {
            enabled: !root.instantFocus
            NumberAnimation {
                duration: root.view === "quests" ? root.crewInMillis : root.crewOutMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.view === "quests" ? root.crewInCurve : root.crewOutCurve
            }
        }
        Behavior on scale {
            enabled: !root.instantFocus
            NumberAnimation {
                duration: root.view === "quests" ? root.crewInMillis : root.crewOutMillis
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.view === "quests" ? root.crewInCurve : root.crewOutCurve
            }
        }
        onLoaded: if (item)
                      item.forceActiveFocus()
        sourceComponent: Component {
            QuestsExpanded {
                jobs: root.jobs
                config: root.questsConfig
                tick: root.tick
                instant: root.instantFocus
                runner: root.jobRun
                packCommand: root.packCommand
                sprintWriter: root.sprintWriter
                sprintDir: root.sprintDir
                onCloseRequested: root.view = ""
            }
        }
    }

    // MAC focus view: same in-place shell as the crew panel (scale 0.94 to 1,
    // OutBack overshoot 1.22 is about 5.5 percent, return InOutQuad without overshoot).
    Loader {
        id: macPanel
        // 1280 - 550 / 720 - 380 was this same rule written out; the numbers
        // are identical (730 / 340), so the panel does not move
        x: root.centreX(width)
        y: root.centreY(height)
        width: 1100
        height: 760
        active: root.view === "mac" || opacity > 0.01
        opacity: root.view === "mac" ? 1 : 0
        scale: root.view === "mac" ? 1 : 0.94
        Behavior on opacity { enabled: !root.instantFocus; NumberAnimation { duration: root.view === "mac" ? Motion.stageInMillis : Motion.stageOutMillis; easing.type: Easing.OutCubic } }
        Behavior on scale {
            enabled: !root.instantFocus
            NumberAnimation {
                duration: root.view === "mac" ? Motion.expandMillis : Motion.returnMillis
                easing.type: root.view === "mac" ? Easing.OutBack : Easing.InOutQuad
                easing.overshoot: 1.22
            }
        }
        sourceComponent: Component {
            MacExpanded {
                link: root.link
                tick: root.tick
                runner: root.macRun
                memCommand: root.macMemCommand
                onCloseRequested: root.view = ""
            }
        }
    }

    Loader {
        id: storagePanel
        x: root.centreX(width)
        y: root.centreY(height)
        width: 1100
        height: 760
        active: root.view === "storage" || opacity > 0.01
        opacity: root.view === "storage" ? 1 : 0
        scale: root.view === "storage" ? 1 : 0.94
        Behavior on opacity { enabled: !root.instantFocus; NumberAnimation { duration: root.view === "storage" ? Motion.stageInMillis : Motion.stageOutMillis; easing.type: Easing.OutCubic } }
        Behavior on scale {
            enabled: !root.instantFocus
            NumberAnimation {
                duration: root.view === "storage" ? Motion.expandMillis : Motion.returnMillis
                easing.type: root.view === "storage" ? Easing.OutBack : Easing.InOutQuad
                easing.overshoot: 1.22
            }
        }
        sourceComponent: Component {
            StorageExpanded {
                disks: root.disks
                runner: root.storageRun
                util: root.storageUtil
                onCloseRequested: root.view = ""
            }
        }
    }
}
