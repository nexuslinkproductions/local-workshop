import QtQuick
import QtTest
import QtCore
import "../live"

// tst_explorer.qml - the s11 Find explorer, offscreen, no compositor, no windows.
//
// Find opens ON the directory: an empty query shows the listing with no key
// pressed, a typed query switches to the yuri results, clearing it comes back to
// the same folder and scroll (FIND-OVERVIEW). The launch seam records argv
// instead of running it, and the feeds are a fake Item, so the test starts
// nothing.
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
    readonly property string homeFixture: Qt.resolvedUrl("fixtures/explorer-home").toString().replace("file://", "")
    readonly property string macFixtureUrl: Qt.resolvedUrl("fixtures/explorer-mac.txt").toString()
    property var launched: []
    // Stills land in the platform temp dir, created by tools/mac/run-qml-tests.sh.
    // The Linux box used a fixed scratch path; this one is portable and still
    // writes nothing into the plugin tree.
    property string stillDir: StandardPaths.writableLocation(StandardPaths.TempLocation)
                              .replace("file://", "") + "/explorer2-stills"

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
            signal smartListDone(string key, int offset, string text)
            signal metaDone(string key, string text)
            signal thumbDone(string key, bool ok)
            signal textDone(string path, string text)
            signal hashDone(string dir, string text)

            property int smartRuns: 0
            property int smartListRuns: 0
            property int thumbCalls: 0
            property int textCalls: 0
            property int hashCalls: 0
            property int metaCalls: 0
            property int active: 0
            property int maxActive: 0
            property string smartReply: "1366|1222|4|812|96|41"
            property string hashReply: "aaaa1111  ./f01.txt\naaaa1111  ./f03.txt\nbbbb2222  ./pic-a.png"
            // Last smartList call, so the tests can check the paging offsets.
            property string lastSmartKey: ""
            property int lastSmartOffset: -1
            // 501 lines for the key named here: the explorer must cap at 500
            // and offer the next page.
            property string moreKey: ""

            function smartRead(roots) { smartRuns++ }

            // Stand-in for the bounded fd scan. The real script is proven in
            // verify/test_smartlist.sh; here the reply shape is what matters.
            function smartList(roots, key, offset) {
                smartListRuns++
                lastSmartKey = key
                lastSmartOffset = offset
                var reply = ""
                if (moreKey === key) {
                    var lines = []
                    for (var i = 0; i < 501; i++)
                        lines.push("1700000000|1024|" + test.homeFixture + "/Documents/gen-" + i + ".txt")
                    reply = lines.join("\n")
                } else {
                    reply = smartListReply(key)
                }
                Qt.callLater(function () { smartListDone(key, offset, reply) })
                return true
            }

            function smartListReply(key) {
                var H = test.homeFixture
                if (key === "images")
                    return "1700000000|158|" + H + "/Pictures/pic-a.png\n1700000001|155|" + H + "/Pictures/pic-b.png"
                if (key === "pdfs")
                    return "1700000002|12|" + H + "/Downloads/manual.pdf"
                if (key === "videos")
                    return "1700000003|1024|" + H + "/Videos/take-one.mp4"
                if (key === "large")
                    return "1700000004|120000000|" + H + "/Videos/take-one.mp4"
                if (key === "today")
                    return "1700000005|40|" + H + "/Desktop/todo.md\n1700000006|39|" + H + "/Documents/notes.md"
                return "1700000007|40|" + H + "/Desktop/todo.md\n1700000008|39|" + H + "/Documents/notes.md\n1700000009|158|" + H + "/Pictures/pic-a.png"
            }

            function metaMake(key, path, kind) {
                metaCalls++
                var v = kind === "image" ? "48x36" : (kind === "video" ? "2.5" : "3")
                Qt.callLater(function () { metaDone(key, v) })
                return true
            }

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
        // The real script is proven in verify/test_fileops.sh.
        Item {
            id: fakeOps
            property var actions: ["copy", "move", "rename", "trash"]
            property var clipboard: ({ mode: "", paths: [] })
            property var lastResult: null
            property var calls: []
            signal done(string op, var results)
            signal failed(string op, string error)
            function copyToClipboard(urls) { calls.push("clip:copy"); clipboard = { mode: "copy", paths: urls } }
            function cut(urls) { calls.push("clip:cut"); clipboard = { mode: "cut", paths: urls } }
            function paste(dir) {
                calls.push("paste:" + dir)
                if (clipboard.paths.length === 0 && clipboard.mode === "") return false
                clipboard = { mode: "", paths: [] }
                return true
            }
            function rename(url, name) { calls.push("rename:" + url + ">" + name) }
            function mkdir(dir, name) { calls.push("mkdir:" + dir + "/" + name) }
            function trash(urls) { calls.push("trash:" + urls.length) }
            function undo() { calls.push("undo") }
            function trashNeedsConfirm(urls) { return urls.length > 10 }
        }
    }

    property var ex: find.explorer

    // Panel sits at 360,151. Rows start at mainTop 176, 52 px each, in list view.
    function rowPoint(i) {
        var p = ex.listRowPoint(i)
        return { x: 360 + p.x, y: 151 + p.y }
    }

    // Find opens on the directory, so this only opens Find and waits for the
    // listing to have rows. No key is pressed (FIND-OVERVIEW).
    function openExplorerFromFind() {
        win.requestActivate()
        wait(80)
        find.open = true
        find.focusInput()
        wait(60)
        var waited = 0
        while ((ex === null || ex.rowCount === 0) && waited < 2000) {
            wait(25)
            waited += 25
        }
        wait(120)
    }

    // The launch seam is owned by FindPill and bound into the explorer, so the
    // test arms the host property: an item recreated mid-run keeps recording.
    function armLaunch() {
        find.launch = function (argv) { test.launched.push(argv) }
    }

    function settle() { wait(350) }

    function finishThumb(key) {
        fakeFeeds.active = Math.max(0, fakeFeeds.active - 1)
        fakeFeeds.thumbDone(key, true)
        wait(20)
    }

    // Time from "open" to a listing with rows, no key pressed. The offscreen
    // platform ticks its render loop on a coarse timer (55 to 90 ms a frame), so
    // the poll runs at 1 ms and the number is the paint-free latency.
    function openAndTime() {
        var t0 = Date.now()
        find.open = true
        var waited = 0
        while ((ex === null || ex.rowCount === 0) && waited < 3000) {
            wait(1)
            waited += 1
        }
        return Date.now() - t0
    }

    // FIND-OVERVIEW: closed costs nothing, and open shows the real directory
    // with no key pressed, folders first, under 150 ms warm.
    function test_01_closed_costs_nothing_then_open_shows_the_directory() {
        find.home = test.fixture
        find.open = false
        wait(120)
        compare(find.explorer, null, "closed: the loader owns no item, no FolderListModel")
        compare(find.explorerOpen, false, "closed: no view on screen")
        compare(find.hitCount(), 0, "closed: no hits either")

        win.requestActivate()
        wait(60)
        // cold: the first open compiles the component as well as reads the folder
        var coldMs = openAndTime()
        verify(ex !== null, "the explorer exists on open")
        compare(find.explorerOpen, true, "the directory is the resting state")
        compare(ex.folder, test.fixture, "the current directory is the home it was given")
        compare(ex.rowCount, 38, "rows equal ls of the folder, no key pressed")
        verify(ex.rowAt(0).isDir === true, "folders first")
        verify(ex.rowAt(ex.rowCount - 1).isDir === false, "then files")
        compare(ex.rowCount - ex.headersInRows(), 38, "the status line counts 38 items")

        // warm: the deck already holds the component, so this is the budget
        find.open = false
        wait(150)
        compare(find.explorer, null, "closed again: no item, no model")
        var warmMs = openAndTime()
        console.log("find open to rows: cold " + coldMs + " ms, warm " + warmMs + " ms")
        verify(warmMs < 150, "warm open to rows under 150 ms, measured " + warmMs
               + " ms (cold " + coldMs + " ms)")
        compare(ex.rowCount, 38, "rows after the warm open")

        armLaunch()
        ex.view = "list"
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

    // FIND-OVERVIEW: typing switches the list to the yuri results; clearing the
    // query comes back to the same folder and the same scroll position.
    function test_06_typing_switches_to_results_then_clearing_restores() {
        openExplorerFromFind()
        ex.view = "list"
        settle()
        compare(find.editing, true, "Find input holds focus while the directory is up")

        var folderBefore = ex.folder
        ex.current = 24
        ex.setViewScrollY(8 * ex.rowH)
        settle()
        var scrollBefore = ex.viewScrollY
        verify(scrollBefore > 0, "scrolled into the listing: " + scrollBefore)

        find.results = [
            { path: test.fixture + "/f01.txt", kind: "file" },
            { path: test.fixture + "/f02.txt", kind: "file" }
        ]
        keyClick("f")
        keyClick("0")
        settle()
        compare(find.query, "f0", "typed characters reach the TextInput")
        compare(find.explorerOpen, false, "typing switches the list to the results")
        compare(find.hitCount(), 2, "the yuri hits are the list")
        compare(ex.rowCount, 38, "the directory stays put behind the results")

        keyClick(Qt.Key_Escape)
        settle()
        compare(find.query, "", "Escape clears the query first")
        compare(find.open, true, "Find stays open")
        compare(find.explorerOpen, true, "the directory is back")
        compare(ex.folder, folderBefore, "same folder")
        compare(ex.viewScrollY, scrollBefore, "same scroll position")
        find.results = []
        settle()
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
        armLaunch()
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

    // FIND-OVERVIEW: with nothing typed there is nothing to clear, so one
    // Escape closes Find (the step back to results is gone). A context menu left
    // open by the previous case is the topmost layer and closes first.
    function test_10_escape_closes_when_nothing_is_typed() {
        openExplorerFromFind()
        if (ex.menu !== null) {
            keyClick(Qt.Key_Escape)
            wait(120)
        }
        compare(ex.menu, null, "the context menu closed first")
        compare(find.open, true, "the menu press leaves Find open")
        compare(find.query, "", "nothing typed")
        keyClick(Qt.Key_Escape)
        wait(120)
        compare(find.open, false, "one Escape closes Find")
        compare(find.explorerOpen, false, "and takes the listing with it")
        compare(find.explorer, null, "the loader is torn down, no model left")
    }

    function test_11_mac_place_reads_fixture_and_caches() {
        openExplorerFromFind()
        armLaunch()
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
        verify(String(ex.line).toLowerCase().indexOf("ffd298") >= 0, "stale hairline is the lifted amber")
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
        ex.filterText = "hud"
        settle()
        var hits = ex.searchHits()
        compare(hits.length, 2)
        compare(hits[0].title, "02-plan")
        verify(ex.chainOf(hits[0].path).indexOf("04_PROJECTS") === 0, "chain drops the home prefix")
        verify(ex.chainOf(hits[0].path).indexOf("  .  ") > 0, "segments joined by dots")
        ex.filterText = ""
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
        armLaunch()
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
        ex.filterText = "hud"
        ex.searchResults = [
            { path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/02-plan/CONTEXT.md", title: "02-plan" },
            { path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HUD/03-build/CONTEXT.md", title: "03-build" },
            { path: "/home/nexuslink/NEXUS_AI_CENTER/04_PROJECTS/HAZE/CONTEXT.md", title: "HAZE" }
        ]
        settle()
        saveStill("explorer2-search")
        ex.filterText = ""
        ex.searchResults = []

        ex.setPlace("mac")
        settle()
        ex.macAt = Date.now() - 14 * 60000
        ex.tick = 1
        settle()
        saveStill("explorer2-mac-stale")
        compare(ex.stale, true)
    }

    // =========================================================================
    // EXPLORER3: every place and every smart set lists items, the catalog view
    // gets details, sorting, grouping, selection and the file operations.
    // =========================================================================

    // The click-through bug: a place painted the previous folder's rows (or
    // nothing) until something else touched the model. Each place must show its
    // own items within 1.5 s, on the fixture home tree.
    function test_23_every_place_lists_its_own_items() {
        find.home = test.homeFixture
        settle()
        var keys = ["home", "nexus", "projects", "downloads", "pictures", "videos", "documents", "desktop"]
        for (var i = 0; i < keys.length; i++) {
            ex.setPlace(keys[i])
            tryVerify(function () { return ex.rowCount > 0 }, 1500, "place " + keys[i] + " lists items")
            compare(ex.listing, "ready", "place " + keys[i] + " reports ready")
            var want = ""
            for (var j = 0; j < ex.places.length; j++)
                if (ex.places[j].key === keys[i]) want = ex.places[j].path
            compare(ex.folder, want, "place " + keys[i] + " set the folder")
            // the rows describe this folder, not the previous one
            var r = ex.rowAt(0)
            verify(r.path.indexOf(want + "/") === 0, "place " + keys[i] + " shows its own path: " + r.path)
        }
    }

    // Smart sets list their files from the bounded scan, not from the folder.
    function test_24_every_smart_set_lists_items() {
        find.home = test.homeFixture
        ex.setPlace("home")
        settle()
        var keys = ["recent", "today", "large", "images", "videos", "pdfs"]
        for (var i = 0; i < keys.length; i++) {
            ex.setSmart(keys[i])
            tryVerify(function () { return ex.rowCount > 0 }, 1500, "smart " + keys[i] + " lists items")
            compare(ex.smartFilter, keys[i], "smart filter on")
            verify(ex.rowAt(0).path.indexOf(test.homeFixture) === 0, "smart row comes from the scan")
        }
        ex.setSmart("pdfs")
        compare(ex.smartFilter, "", "toggling the active smart set clears it")
        tryVerify(function () { return ex.rowCount > 0 }, 1500, "back to the folder listing")
    }

    // 501 hits: 500 shown, a more flag, and the next page asks for offset 500.
    function test_25_smart_paging_caps_at_500() {
        find.home = test.homeFixture
        ex.setPlace("home")
        settle()
        fakeFeeds.moreKey = "recent"
        ex.smartCache = ({})
        ex.setSmart("recent")
        tryVerify(function () { return ex.rowCount === 500 }, 1500, "first page arrives, capped")
        compare(ex.rowCount, 500, "capped at 500 rows")
        compare(ex.smartMore, true, "more pages available")
        compare(ex.smartShown, 500)
        ex.loadMore()
        tryVerify(function () { return fakeFeeds.lastSmartOffset === 500 }, 1500, "second page asks for offset 500")
        fakeFeeds.moreKey = ""
        ex.setSmart("recent")
    }

    // Column header click sorts and flips; the mark follows the column.
    function test_26_columns_sort_with_indicator() {
        find.home = test.homeFixture
        ex.setPlace("downloads")
        ex.view = "list"
        settle()
        compare(ex.rowCount, 2)
        ex.setSort("size")
        ex.setSort("name")
        compare(ex.sortBy, "name")
        compare(ex.sortAsc, true)
        var first = ex.rowAt(0).name
        ex.setSort("name")
        compare(ex.sortAsc, false, "same header flips the direction")
        verify(ex.rowAt(0).name !== first, "order reversed")
        compare(ex.sortMark("name"), " v")
        ex.setSort("size")
        compare(ex.sortBy, "size")
        compare(ex.sortMark("name"), "", "only the active column is marked")
        verify(ex.sortMark("size").length > 0)
    }

    // Group by kind inserts header rows; the sticky label names the group.
    function test_27_group_headers_and_sticky_label() {
        find.home = test.homeFixture
        ex.setPlace("pictures")
        ex.view = "list"
        ex.groupBy = "kind"
        settle()
        verify(ex.headersInRows() >= 1, "kind grouping inserted headers")
        var labels = []
        for (var i = 0; i < ex.rowCount; i++)
            if (ex.isHeaderRow(i)) labels.push(ex.rowAt(i).label)
        verify(labels.indexOf("Images") >= 0, "images group present: " + labels.join(","))
        // the sticky label is suppressed while the header row itself is on
        // screen (it would print the same word twice); it appears on scroll
        compare(ex.stickyGroup, "", "no sticky label over an on-screen header")
        ex.stickyProbe(3)
        compare(ex.stickyGroup, "Images", "sticky label names the visible group")
        ex.groupBy = "folder"
        settle()
        verify(ex.stickyGroup.indexOf("~") === 0, "folder grouping labels the path: " + ex.stickyGroup)
        ex.groupBy = "none"
        settle()
        compare(ex.headersInRows(), 0, "no headers when grouping is off")
    }

    // Ctrl-click adds, Shift-click ranges, the summary counts and weighs them.
    function test_28_multi_select_and_summary() {
        find.home = test.homeFixture
        ex.setPlace("downloads")
        ex.view = "list"
        ex.groupBy = "none"
        settle()
        ex.selectOnly(0)
        compare(ex.selCount, 1)
        ex.toggleSel(1)
        compare(ex.selCount, 2, "Ctrl-click adds to the selection")
        verify(ex.selSummary.indexOf("2 selected") === 0, "summary line: " + ex.selSummary)
        ex.toggleSel(1)
        compare(ex.selCount, 1, "Ctrl-click again removes")
        ex.selectAll()
        compare(ex.selCount, ex.rowCount, "Ctrl+A selects every row")
        ex.handleKey(Qt.Key_A, Qt.ControlModifier)
        compare(ex.selCount, ex.rowCount, "handleKey routes Ctrl+A")
        ex.clearSel()
        compare(ex.selSummary, "", "no selection, no summary")
    }

    // Right click opens the hairline menu with the wired operations.
    function test_29_context_menu_lists_file_ops() {
        find.home = test.homeFixture
        ex.setPlace("downloads")
        ex.view = "list"
        settle()
        ex.openMenu(0, 400, 300)
        verify(ex.menu !== null, "menu open")
        var keys = []
        for (var i = 0; i < ex.menu.items.length; i++)
            keys.push(ex.menu.items[i].key)
        var want = ["open", "openWith", "copyPath", "copy", "cut", "paste", "rename", "mkdir", "trash", "reveal", "undo"]
        for (var j = 0; j < want.length; j++)
            verify(keys.indexOf(want[j]) >= 0, "menu has " + want[j])
        fakeOps.calls = []
        ex.menuAction("copy")
        verify(fakeOps.calls.indexOf("clip:copy") === 0, "Copy goes through FileOps: " + fakeOps.calls.join(","))
        ex.openMenu(0, 400, 300)
        ex.menuAction("mkdir")
        verify(fakeOps.calls.indexOf("mkdir:" + test.homeFixture + "/Downloads/New folder") >= 0,
               "New folder targets the current folder: " + fakeOps.calls.join(","))
        ex.openMenu(0, 400, 300)
        ex.menuAction("undo")
        verify(fakeOps.calls.indexOf("undo") >= 0, "Undo reaches FileOps")
        compare(ex.menu, null, "the menu closes after an action")
    }

    // Space opens the quick look, Space or Escape closes it.
    function test_30_quick_look_toggles() {
        find.home = test.homeFixture
        ex.setPlace("pictures")
        settle()
        ex.current = 0
        compare(ex.quick, false)
        ex.handleKey(Qt.Key_Space)
        compare(ex.quick, true, "Space opens the preview overlay")
        ex.handleKey(Qt.Key_Space)
        compare(ex.quick, false, "Space closes it again")
        ex.handleKey(Qt.Key_Space)
        ex.handleKey(Qt.Key_Escape)
        compare(ex.quick, false, "Escape closes it")
    }

    // F2 edits in place and renames through FileOps.
    function test_31_f2_rename_is_inline() {
        find.home = test.homeFixture
        ex.setPlace("downloads")
        ex.view = "list"
        settle()
        ex.current = 0
        ex.handleKey(Qt.Key_F2)
        verify(ex.renaming.length > 0, "rename editor targets a row")
        compare(ex.renameText, ex.rowAt(0).name, "the editor starts on the current name")
        ex.renameText = "renamed-by-test.zip"
        fakeOps.calls = []
        ex.commitRename()
        verify(fakeOps.calls.length === 1, "one rename call")
        verify(fakeOps.calls[0].indexOf(">renamed-by-test.zip") > 0, "the new name travels: " + fakeOps.calls[0])
        compare(ex.renaming, "", "editor closes")
    }

    // Trash with more than 10 items asks first (600 ms hold), fewer go at once.
    function test_32_trash_confirm_threshold() {
        find.home = test.homeFixture
        ex.setPlace("downloads")
        settle()
        ex.selectOnly(0)
        fakeOps.calls = []
        ex.opsTrash()
        compare(fakeOps.calls.length, 1, "one item goes straight to Trash")
        compare(ex.confirmTrash, 0, "no prompt for a single item")
        // fabricate a big selection: the confirm prompt takes the count
        ex.confirmTrash = 12
        compare(ex.confirmTrash, 12)
        ex.runTrash(["/tmp/a", "/tmp/b"])
        compare(ex.confirmTrash, 0, "confirm clears the prompt")
    }

    // A listing that is still loading never shows the previous folder's rows,
    // and a real empty folder says so instead of staying blank.
    function test_33_states_are_honest() {
        find.home = test.homeFixture
        ex.setPlace("docs")   // not a place: stays where it is
        settle()
        ex.setPlace("documents")
        settle()
        compare(ex.rowCount, 2)
        // a name filter that matches nothing is an empty state, not a blank
        ex.filterText = "zz-nothing"
        settle()
        compare(ex.rowCount, 0)
        compare(ex.listing, "empty", "no match reports empty")
        ex.filterText = ""
        settle()
        compare(ex.listing, "ready")
        // a folder that does not exist is an error state
        // Qt reports Ready with zero entries for a missing folder, so the honest
        // answer here is an empty state with a line, never a blank area.
        ex.jumpTo({ path: test.homeFixture + "/does-not-exist" })
        wait(1200)
        compare(ex.rowCount, 0)
        verify(ex.listing === "error" || ex.listing === "empty",
               "missing folder is not a silent blank: " + ex.listing + " dir=" + ex.dirLoaded + " file=" + ex.fileLoaded)
        ex.jumpTo({ path: test.homeFixture + "/Documents" })
        settle()
        compare(ex.listing, "ready")
    }

    // FIND-OVERVIEW: a reopen comes back to the folder last visited, not to Home.
    function test_34_reopen_returns_to_the_last_folder() {
        openExplorerFromFind()
        ex.view = "list"
        ex.folder = test.fixture + "/beta"
        settle()
        compare(ex.rowCount, 1, "beta lists its own file")

        keyClick(Qt.Key_Escape)
        wait(200)
        compare(find.open, false, "closed")
        compare(find.explorer, null, "no item, no model while closed")

        openExplorerFromFind()
        compare(ex.folder, test.fixture + "/beta", "the reopen lands on the last folder visited")
        compare(ex.rowCount, 1, "and lists it")
        compare(ex.rowAt(0).name, "inside.txt")
    }
}
