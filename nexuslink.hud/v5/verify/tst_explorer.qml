import QtQuick
import QtTest
import "../live"

// tst_explorer.qml - the s11 Find explorer, offscreen, no compositor, no windows.
//
// Opens the explorer from Find (Down on an empty query), then drives it with
// real keys, clicks and wheel. The launch seam records argv instead of running
// it, and the feeds are a fake Item, so the test starts nothing.
//
// Run (see tools/linux/explorer-gate.sh):
//   cd v5/verify && nice -n 19 ionice -c3 env QML_XHR_ALLOW_FILE_READ=1 QT_QPA_PLATFORM=offscreen \
//     QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic \
//     /usr/lib/qt6/bin/qmltestrunner -maxwarnings 0 -input tst_explorer.qml
TestCase {
    id: test
    name: "Explorer"
    when: windowShown
    width: 2560
    height: 1440

    readonly property string fixture: Qt.resolvedUrl("fixtures/explorer-tree").toString().replace("file://", "")
    readonly property string mediaFixture: Qt.resolvedUrl("fixtures/explorer-media").toString().replace("file://", "")
    readonly property string macFixtureUrl: Qt.resolvedUrl("fixtures/explorer-mac.txt").toString()
    property var launched: []
    property string stillDir: "/home/nexuslink/.hermes/cache/scratch/explorer2-stills"

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true

        Rectangle { anchors.fill: parent; color: "#06080a" }

        FindPill {
            id: find
            x: 0
            y: 0
            width: 2560
            height: 1440
            tick: 0
            feeds: fakeFeeds
            fileOps: fakeOps
            onOpenRequested: find.open = true
            onQueryEdited: q => find.query = q
            onCloseRequested: find.open = false
            macFeed: fakeMac
        }

        // Fixture reader standing in for feeds/MacFolderFeed.qml (no ssh runs).
        Item {
            id: fakeMac
            signal finished(string sub, string text)
            property int reads: 0
            property bool broken: false
            function read(sub) {
                reads++
                var t = ""
                if (!broken) {
                    var x = new XMLHttpRequest()
                    x.open("GET", test.macFixtureUrl, false)
                    x.send()
                    t = x.responseText
                }
                finished(sub, t)
            }
        }

        // Fixture stand-in for feeds/ExplorerFeeds.qml: records calls, answers on demand.
        Item {
            id: fakeFeeds
            signal smartDone(string text)
            signal thumbDone(string key, bool ok)
            signal textDone(string path, string text)
            signal hashDone(string dir, string text)

            property int smartRuns: 0
            property int thumbCalls: 0
            property int textCalls: 0
            property int hashCalls: 0
            property int active: 0
            property int maxActive: 0
            property string smartReply: "1366|1222|4|812|96|41"
            property string hashReply: "aaaa1111  ./f01.txt\naaaa1111  ./f03.txt\nbbbb2222  ./pic-a.png"

            function smartRead(roots) { smartRuns++ }
            function thumbMake(key, path, kind, out) {
                thumbCalls++
                active++
                maxActive = Math.max(maxActive, active)
                return true
            }
            function textRead(p) { textCalls++; textDone(p, "line one of the file\nline two of the file\nline three") }
            function hashRead(d) { hashCalls++; hashDone(d, hashReply) }
        }

        // The FileOps worker is another file; here only the hook is checked.
        Item {
            id: fakeOps
            property var actions: ["copy", "move", "rename", "trash"]
        }
    }

    property var ex: find.explorer

    // Panel sits at 360,151. Rows start at mainTop 176, 52 px each, in list view.
    function rowPoint(i) {
        var p = ex.listRowPoint(i)
        return { x: 360 + p.x, y: 151 + p.y }
    }

    function openExplorerFromFind() {
        win.requestActivate()
        wait(80)
        find.open = true
        wait(150)
        find.focusInput()
        wait(60)
        keyClick(Qt.Key_Down)
        wait(150)
    }

    function settle() { wait(350) }

    function finishThumb(key) {
        fakeFeeds.active = Math.max(0, fakeFeeds.active - 1)
        fakeFeeds.thumbDone(key, true)
        wait(20)
    }

    function test_01_closed_costs_nothing_then_down_opens() {
        find.home = "/home/nexuslink"
        find.open = false
        wait(120)
        compare(find.explorer, null, "loader inactive while closed (no explorer item)")
        openExplorerFromFind()
        compare(find.explorerOpen, true)
        verify(ex !== null, "explorer loaded")
        compare(find.hitCount(), 0, "Find hits are hidden while the explorer is open")
        ex.launch = function (argv) { test.launched.push(argv) }
        ex.view = "list"
        ex.folder = test.fixture
        settle()
        compare(ex.width, 1840)
        compare(ex.height, 1137)
    }

    function test_02_list_shows_all_entries_matching_ls() {
        // `ls -A` on the fixture is 40 (gate checks it); visible entries are 38.
        ex.showHidden = true
        settle()
        compare(ex.rowCount, 40, "hidden shown: every entry, as ls -A")
        ex.showHidden = false
        settle()
        compare(ex.rowCount, 38, "hidden hidden: ls -A minus dotfiles")
    }

    function test_03_folders_first_then_name() {
        compare(ex.rowAt(0).kind, "dir")
        compare(ex.rowAt(2).kind, "dir")
        verify(ex.rowAt(3).kind !== "dir", "first file after the folders")
        compare(ex.rowAt(0).name, "alpha")
        compare(ex.rowAt(3).name, "f01.txt")
    }

    function test_04_enter_folder_then_backspace_up() {
        ex.current = 0
        keyClick(Qt.Key_Return)
        settle()
        compare(ex.folder, test.fixture + "/alpha")
        compare(ex.rowCount, 1, "alpha holds one file")
        keyClick(Qt.Key_Backspace)
        settle()
        compare(ex.folder, test.fixture, "Backspace goes up")
    }

    function test_05_click_selects_double_click_opens_folder() {
        var p = rowPoint(1)
        mouseClick(win.contentItem, p.x, p.y)
        wait(80)
        compare(ex.current, 1, "click selects")
        mouseDoubleClickSequence(win.contentItem, p.x, p.y)
        settle()
        compare(ex.folder, test.fixture + "/beta", "double click opens the folder")
        keyClick(Qt.Key_Backspace)
        settle()
        compare(ex.folder, test.fixture)
    }

    function test_06_typing_reaches_the_input_and_filters() {
        ex.view = "list"
        settle()
        compare(find.editing, true, "Find input holds focus while the explorer is open")
        keyClick("f")
        keyClick("0")
        settle()
        compare(find.query, "f0", "typed characters reach the TextInput")
        compare(ex.rowCount, 9, "f01 to f09 only")
        find.query = ""
        settle()
        compare(ex.rowCount, 38)
    }

    function test_07_enter_file_runs_xdg_open_and_closes_find() {
        test.launched = []
        ex.current = 3
        keyClick(Qt.Key_Return)
        wait(120)
        compare(test.launched.length, 1, "exactly one process started")
        compare(test.launched[0][0], "xdg-open")
        compare(test.launched[0][1], test.fixture + "/f01.txt")
        compare(find.open, false, "Find closes after a file opens")
    }

    function test_08_middle_click_copies_path() {
        openExplorerFromFind()
        ex.launch = function (argv) { test.launched.push(argv) }
        ex.view = "list"
        ex.folder = test.fixture
        settle()
        test.launched = []
        var p = rowPoint(4)
        mouseClick(win.contentItem, p.x, p.y, Qt.MiddleButton)
        wait(80)
        compare(test.launched.length, 1)
        compare(test.launched[0][0], "wl-copy")
        compare(test.launched[0][1], test.fixture + "/f02.txt")
    }

    property var ctx: ({ path: "", x: 0, y: 0 })

    function test_09_right_click_is_the_fileops_hook() {
        ctx = { path: "", x: 0, y: 0 }
        ex.contextMenuRequested.connect(function (path, x, y) {
            test.ctx = { path: path, x: x, y: y }
        })
        var p = rowPoint(5)
        mouseClick(win.contentItem, p.x, p.y, Qt.RightButton)
        wait(80)
        compare(ctx.path, test.fixture + "/f03.txt", "right click names the row for the FileOps worker")
        verify(ctx.x > 0 && ctx.y > 0, "with a scene point")
        verify(ex.fileOps !== null && ex.fileOps.actions.length === 4, "fileOps seam is wired")
    }

    function test_10_escape_steps_back_then_closes() {
        keyClick(Qt.Key_Escape)
        wait(80)
        compare(find.explorerOpen, false, "first Escape leaves the explorer")
        compare(find.open, true, "Find stays open")
        keyClick(Qt.Key_Escape)
        wait(80)
        compare(find.open, false, "second Escape closes Find")
    }

    function test_11_mac_place_reads_fixture_and_caches() {
        openExplorerFromFind()
        ex.launch = function (argv) { test.launched.push(argv) }
        ex.setPlace("mac")
        settle()
        compare(ex.macState, "fresh")
        compare(fakeMac.reads, 1)
        compare(ex.rowCount, 3, "folders 04_PROJECTS and 06_AGENTS, file CONTEXT.md; .DS_Store hidden")
        ex.setPlace("mac")
        settle()
        compare(fakeMac.reads, 1, "second visit inside 30 s is served from cache")
    }

    function test_12_mac_navigate_and_back_read_only() {
        ex.current = 0
        keyClick(Qt.Key_Return)
        settle()
        compare(ex.macSub, "04_PROJECTS")
        compare(fakeMac.reads, 2, "one read per navigation")
        keyClick(Qt.Key_Backspace)
        settle()
        compare(ex.macSub, "")
        compare(fakeMac.reads, 2, "back to the cached root: no new read")
    }

    function test_13_mac_unreachable_is_honest_error() {
        fakeMac.broken = true
        ex.macFetch("06_AGENTS")
        settle()
        compare(ex.macState, "error")
        compare(ex.rowCount, 0)
        fakeMac.broken = false
    }

    function test_14_mac_stale_after_30_s_is_amber() {
        ex.macFetch("")
        settle()
        compare(ex.macStale(), false)
        compare(ex.stale, false)
        ex.macAt = Date.now() - 45000
        compare(ex.macStale(), true, "older than 30 s is stale")
        compare(ex.stale, true, "and the whole panel goes amber")
        verify(ex.macAgeS() >= 44, "age text source")
        verify(String(ex.line).toLowerCase().indexOf("ffb454") >= 0, "stale hairline is amber")
    }

    // Smart sets: counts once, cached 60 s, refreshed when stale.
    function test_15_smart_counts_and_60_s_cache() {
        ex.setPlace("home")
        settle()
        ex.smartAt = 0
        var before = fakeFeeds.smartRuns
        ex.smartRefresh()
        wait(60)
        compare(fakeFeeds.smartRuns, before + 1, "one scan")
        fakeFeeds.smartDone(fakeFeeds.smartReply)
        compare(ex.smartBadge("recent"), "1366")
        compare(ex.smartBadge("today"), "1222")
        compare(ex.smartBadge("large"), "4")
        compare(ex.smartBadge("images"), "812")
        compare(ex.smartBadge("videos"), "96")
        compare(ex.smartBadge("pdfs"), "41")
        ex.smartRefresh()
        wait(60)
        compare(fakeFeeds.smartRuns, before + 1, "inside 60 s: served from the count cache")
        ex.smartAt = Date.now() - 61000
        ex.smartRefresh()
        wait(60)
        compare(fakeFeeds.smartRuns, before + 2, "stale after 60 s: one new scan")
    }

    // Thumbnail cache key: stable for one path and mtime, changes with either.
    function test_16_thumb_cache_key_is_stable() {
        var a = ex.thumbKey("/home/x/Pictures/a.png", 1700000000000)
        var b = ex.thumbKey("/home/x/Pictures/a.png", 1700000000000)
        var c = ex.thumbKey("/home/x/Pictures/a.png", 1700000001000)
        var d = ex.thumbKey("/home/x/Pictures/b.png", 1700000000000)
        compare(a, b, "same path and mtime: same key")
        verify(a !== c, "mtime changes the key")
        verify(a !== d, "path changes the key")
        verify(ex.thumbPathOf(a).indexOf("/.cache/nexuslink-thumbs/") > 0, "cache lives under ~/.cache/nexuslink-thumbs")
        verify(ex.thumbPathOf(a).slice(-4) === ".png")
    }

    // Poster generation: never more than 2 jobs at once.
    function test_17_poster_jobs_are_capped_at_two() {
        ex.setPlace("home")
        ex.folder = test.mediaFixture
        ex.view = "auto"
        ex.thumbReady = ({})
        ex.thumbQueue = []
        ex.thumbActive = 0
        fakeFeeds.active = 0
        fakeFeeds.maxActive = 0
        fakeFeeds.thumbCalls = 0
        settle()
        compare(ex.rowCount, 7)
        for (var i = 0; i < ex.rowCount; i++)
            ex.requestThumb(i)
        compare(fakeFeeds.thumbCalls, 2, "two jobs started, the rest queued")
        compare(ex.thumbActive, 2)
        verify(fakeFeeds.maxActive <= 2, "no more than 2 concurrent processes")
        // finish jobs one at a time; each release starts exactly one more
        for (var g = 0; g < 8 && ex.thumbQueue.length + ex.thumbActive > 0; g++) {
            var key = ""
            if (ex.thumbQueue.length > 0)
                key = ex.thumbQueue[0].key
            else {
                for (var k in ex.thumbReady) { key = k; break }
            }
            finishThumb(key)
            verify(ex.thumbActive <= 2, "still capped while draining")
        }
        verify(fakeFeeds.maxActive <= 2, "cap held for the whole run")
        verify(fakeFeeds.thumbCalls >= 7, "every poster was requested once")
    }

    // Preview lane: text excerpt plus exact-copy relation from the folder hash.
    function test_18_text_preview_and_copy_relation() {
        ex.folder = test.fixture
        ex.view = "list"
        settle()
        ex.current = ex.rowIndex(test.fixture + "/f01.txt")
        settle()
        verify(ex.previewText.indexOf("line one") === 0, "first lines of the file: " + ex.previewText)
        verify(fakeFeeds.textCalls >= 1, "text read through the feed seam")
        verify(fakeFeeds.hashCalls >= 1, "folder hash requested once")
        var rel = ex.relations()
        var copies = 0
        for (var i = 0; i < rel.length; i++)
            if (rel[i].reason === "copy") copies++
        compare(copies, 1, "f01 and f03 share a hash: one copy relation")
    }

    // yuri hits in place: titles plus the dot-chain path.
    function test_19_search_hits_and_dot_chain() {
        ex.searchResults = [
            { path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/02-plan/CONTEXT.md", title: "02-plan" },
            { path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HAZE/CONTEXT.md", title: "HAZE" }
        ]
        find.query = "hud"
        settle()
        var hits = ex.searchHits()
        compare(hits.length, 2)
        compare(hits[0].title, "02-plan")
        verify(ex.chainOf(hits[0].path).indexOf("04_PROJECTS") === 0, "chain drops the home prefix")
        verify(ex.chainOf(hits[0].path).indexOf("  .  ") > 0, "segments joined by dots")
        find.query = ""
        ex.searchResults = []
        settle()
        compare(ex.searchHits().length, 0, "no query, no hit list")
    }

    // The 30 s guard is restarted by wheel scroll: reported as activity.
    function test_20_wheel_is_activity() {
        ex.folder = test.fixture
        ex.view = "list"
        settle()
        var before = find.activityN
        mouseWheel(win.contentItem, 360 + 300, 151 + 400, 0, -120)
        wait(150)
        verify(find.activityN > before, "wheel scroll counts as a sign of life")
    }

    // Keyboard model unchanged: Up/Down clamp, Enter opens a folder, Backspace up.
    function test_21_keyboard_model_unchanged() {
        ex.folder = test.fixture
        ex.view = "list"
        settle()
        ex.current = 0
        ex.handleKey(Qt.Key_Up)
        compare(ex.current, 0, "Up clamps at the top")
        ex.handleKey(Qt.Key_Down)
        compare(ex.current, 1)
        ex.handleKey(Qt.Key_Return)
        settle()
        verify(ex.folder === test.fixture + "/beta", "Enter opens the selected folder")
        ex.handleKey(Qt.Key_Backspace)
        settle()
        compare(ex.folder, test.fixture, "Backspace up again")
        ex.current = ex.rowCount - 1
        ex.handleKey(Qt.Key_Down)
        compare(ex.current, ex.rowCount - 1, "Down clamps at the end")
        compare(ex.handleKey(Qt.Key_Tab), false, "unknown keys fall through to Find")
    }

    // Stills for the vision review. Written to the scratch dir, not the plugin.
    function saveStill(name) {
        var done = false
        win.contentItem.grabToImage(function (r) {
            r.saveToFile(test.stillDir + "/" + name + ".png")
            done = true
        })
        tryVerify(function () { return done }, 4000, "still " + name)
    }

    function test_22_stills() {
        find.open = false
        wait(100)
        openExplorerFromFind()
        ex.launch = function (argv) { test.launched.push(argv) }
        ex.searchResults = []
        find.query = ""
        ex.thumbs = true

        ex.setPlace("pictures")
        ex.current = 0
        settle()
        saveStill("explorer2-pictures")

        ex.setPlace("projects")
        ex.current = 0
        settle()
        saveStill("explorer2-projects")

        ex.setPlace("projects")
        find.query = "hud"
        ex.searchResults = [
            { path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/02-plan/CONTEXT.md", title: "02-plan" },
            { path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/03-build/CONTEXT.md", title: "03-build" },
            { path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HAZE/CONTEXT.md", title: "HAZE" }
        ]
        settle()
        saveStill("explorer2-search")
        find.query = ""
        ex.searchResults = []

        ex.setPlace("mac")
        settle()
        ex.macAt = Date.now() - 14 * 60000
        ex.tick = 1
        settle()
        saveStill("explorer2-mac-stale")
        compare(ex.stale, true)
    }
}
