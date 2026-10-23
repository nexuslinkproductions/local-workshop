import QtQuick
import QtTest
import "../live"

// tst_explorer.qml - the Find explorer, offscreen, no compositor, no windows.
//
// Opens the explorer from Find (Down on an empty query), then drives it with
// real keys and clicks. The launch seam records argv instead of running it, so
// the test starts nothing. The Mac place reads a fixture through macArgv.
//
// Run (see tools/linux/explorer-gate.sh):
//   cd v5/verify && nice -n 19 ionice -c3 env QT_QPA_PLATFORM=offscreen \
//     QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic \
//     /usr/lib/qt6/bin/qmltestrunner -maxwarnings 0 -input tst_explorer.qml
TestCase {
    id: test
    name: "Explorer"
    when: windowShown
    width: 2560
    height: 1440

    readonly property string fixture: Qt.resolvedUrl("fixtures/explorer-tree").toString().replace("file://", "")
    readonly property string macFixtureUrl: Qt.resolvedUrl("fixtures/explorer-mac.txt").toString()
    property var launched: []
    property string stillDir: "/home/nexuslink/.hermes/cache/scratch/explorer-stills"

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
            onOpenRequested: find.open = true
            onQueryEdited: q => find.query = q
            onCloseRequested: find.open = false
            macFeed: fakeMac
        }

        // Fixture reader standing in for feeds/MacFolderFeed.qml (no ssh runs).
        // read() answers synchronously with the fixture file, or "" when broken.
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
    }

    property var ex: find.explorer

    // Explorer panel is at 520,400. List rows start at y 132, 52 px each.
    function rowPoint(i) {
        return { x: 520 + 400, y: 400 + 132 + i * 52 + 26 }
    }

    function openExplorerFromFind() {
        win.requestActivate()
        wait(80)
        find.open = true
        wait(120)
        find.focusInput()
        wait(60)
        keyClick(Qt.Key_Down)
        wait(120)
    }

    function settle() { wait(350) }

    function test_01_down_opens_explorer() {
        find.home = "/home/nexuslink"
        find.open = false
        wait(100)
        compare(find.explorer, null, "loader inactive while closed (no explorer item)")
        openExplorerFromFind()
        compare(find.explorerOpen, true)
        verify(ex !== null, "explorer loaded")
        compare(find.hitCount(), 0, "Find hits are hidden while the explorer is open")
        ex.launch = function (argv) { test.launched.push(argv) }
        ex.folder = test.fixture
        settle()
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
        wait(60)
        compare(ex.current, 1, "click selects")
        mouseDoubleClickSequence(win.contentItem, p.x, p.y)
        settle()
        compare(ex.folder, test.fixture + "/beta", "double click opens the folder")
        keyClick(Qt.Key_Backspace)
        settle()
        compare(ex.folder, test.fixture)
    }

    function test_06_typing_filters_current_folder() {
        keyClick("f")
        keyClick("0")
        settle()
        compare(find.query, "f0")
        compare(ex.rowCount, 9, "f01 to f09 only")
        find.query = ""
        settle()
        compare(ex.rowCount, 38)
    }

    function test_07_enter_file_runs_xdg_open_and_closes_find() {
        test.launched = []
        ex.current = 3
        keyClick(Qt.Key_Return)
        wait(100)
        compare(test.launched.length, 1, "exactly one process started")
        compare(test.launched[0][0], "xdg-open")
        compare(test.launched[0][1], test.fixture + "/f01.txt")
        compare(find.open, false, "Find closes after a file opens")
    }

    function test_08_middle_click_copies_path() {
        openExplorerFromFind()
        ex.launch = function (argv) { test.launched.push(argv) }
        ex.folder = test.fixture
        settle()
        test.launched = []
        var p = rowPoint(4)
        mouseClick(win.contentItem, p.x, p.y, Qt.MiddleButton)
        wait(60)
        compare(test.launched.length, 1)
        compare(test.launched[0][0], "wl-copy")
        compare(test.launched[0][1], test.fixture + "/f02.txt")
    }

    function test_09_escape_steps_back_then_closes() {
        keyClick(Qt.Key_Escape)
        wait(60)
        compare(find.explorerOpen, false, "first Escape leaves the explorer")
        compare(find.open, true, "Find stays open")
        keyClick(Qt.Key_Escape)
        wait(60)
        compare(find.open, false, "second Escape closes Find")
    }

    function test_10_mac_place_reads_fixture_and_caches() {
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

    function test_11_mac_navigate_and_back_read_only() {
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

    function test_12_mac_unreachable_is_honest_error() {
        fakeMac.broken = true
        ex.macFetch("06_AGENTS")
        settle()
        compare(ex.macState, "error")
        compare(ex.rowCount, 0)
    }

    function test_13_mac_stale_after_30_s() {
        fakeMac.broken = false
        ex.macFetch("")
        settle()
        compare(ex.macStale(), false)
        ex.macAt = Date.now() - 45000
        compare(ex.macStale(), true, "older than 30 s is stale (dim, with age)")
        verify(ex.macAgeS() >= 44, "age text source")
    }

    function test_14_closed_costs_nothing() {
        find.open = false
        wait(100)
        compare(find.explorerOpen, false)
        compare(find.explorer, null, "Loader inactive: no explorer item, no models")
    }

    // Stills for the vision review. Written to the scratch dir, not the plugin.
    function saveStill(name) {
        var done = false
        win.contentItem.grabToImage(function (r) {
            r.saveToFile(test.stillDir + "/" + name + ".png")
            done = true
        })
        tryVerify(function () { return done }, 3000, "still " + name)
    }

    function test_15_stills() {
        find.open = false
        wait(80)
        openExplorerFromFind()
        ex.launch = function (argv) { test.launched.push(argv) }
        ex.folder = "/home/nexuslink"
        settle()
        saveStill("explorer-home")

        ex.folder = "/home/nexuslink/NEXUS_AI_CENTER"
        settle()
        saveStill("explorer-nexus-ai-center")

        ex.folder = test.fixture
        settle()
        find.query = "pic"
        wait(500)
        saveStill("explorer-thumbs")
        compare(ex.rowCount, 2, "pic-a.png and pic-b.png only")
        find.query = ""
        settle()

        fakeMac.broken = true
        ex.setPlace("mac")
        settle()
        saveStill("explorer-mac-unreachable")
        compare(ex.macState, "error")
    }
}
