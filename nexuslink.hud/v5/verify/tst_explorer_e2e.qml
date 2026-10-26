import QtQuick
import QtTest
import QtCore
import "../live"
import "../live/feeds"

// tst_explorer_e2e.qml - the v5 explorer against a real directory tree.
//
// Every other explorer suite reads fixtures and drives a fake FileOps. This one
// creates a real tree under ~/.hermes/cache/scratch/e2e-files/<ts>/ (names with
// spaces, umlauts, quotes, leading dots, a symlink, a 0-byte file, an unreadable
// file, a long name, two names differing only by case, a 2000-entry dir), runs
// the REAL feeds/fileops.sh and asserts on the disk after every step.
//
// The harness has no process API and cannot load Quickshell, so the runner and
// launch seams go through verify/e2e/bridge.py, which runs the argv the product
// built. Clicks are real mouse events on the scene; keys go through
// FileExplorer.handleKey, the same router FindPill calls.
//
// Run it with verify/run-e2e.sh (E2E_VISIBLE=1 to watch).

TestCase {
    id: test
    name: "ExplorerE2E"
    when: windowShown
    width: 1840
    height: 1137

    // assigned in initTestCase: QStandardPaths is empty during property binding
    property string homeDir: ""
    property string scratchRoot: ""
    property string envPath: ""

    property var env: ({})
    property string tree: ""
    property string work: ""
    property string out: ""
    property string big: ""
    property string runDir: ""
    property var launched: []
    property var hits: []
    property var opened: []

    Window {
        id: win
        width: 1840
        height: 1137
        visible: true
        color: "#06080a"

        FileExplorer {
            id: ex
            anchors.fill: parent
            home: test.runDir
            folder: test.work
            view: "list"
            fileOps: ops
            feeds: e2eFeeds
            macFeed: e2eMac
            tick: 0
            searchResults: test.hits
            onFileOpened: test.opened.push(path)
            launch: function (argv) {
                test.launched.push(argv)
                test.sh(argv)
            }
        }

        FileOps {
            id: ops
            runner: bridgeRunner
        }

        // The runner seam FileOpsShell fills in production: the same argv
        // (nice 10, bash, feeds/fileops.sh, args) run for real.
        QtObject {
            id: bridgeRunner
            function run(args, cb) {
                var argv = ["nice", "-n", "10", "bash", test.env.script].concat(args)
                var x = new XMLHttpRequest()
                x.onreadystatechange = function () {
                    if (x.readyState !== XMLHttpRequest.DONE)
                        return
                    var t = String(x.responseText)
                    var i = t.indexOf("\n")
                    var code = parseInt(t.substring(0, i), 10)
                    cb(isNaN(code) ? 127 : code, t.substring(i + 1))
                }
                x.open("GET", test.env.base + "/run?a="
                       + encodeURIComponent(JSON.stringify(argv)), true)
                x.send()
            }
        }

        // feeds seam: text preview and folder hash really read the tree; the
        // smart scan and poster cache belong to another card and answer empty.
        Item {
            id: e2eFeeds
            signal smartDone(string text)
            signal smartListDone(string key, int offset, string text)
            signal metaDone(string key, string text)
            signal thumbDone(string key, bool ok)
            signal textDone(string path, string text)
            signal hashDone(string dir, string text)
            property int textCalls: 0
            property int hashCalls: 0
            function smartRead(roots) { smartDone("0|0|0|0|0|0") }
            function smartList(roots, key, offset) { smartListDone(key, offset, ""); return true }
            function metaMake(key, path, kind) { return true }
            function thumbMake(key, path, kind, outdir) { return false }
            function textRead(p) {
                textCalls++
                var r = test.sh(["head", "-n", "40", p])
                textDone(p, r.out)
            }
            function hashRead(d) {
                hashCalls++
                var r = test.sh(["bash", "-c", "cd \"$1\" && sha256sum *", "bash", d])
                hashDone(d, r.out)
            }
        }

        // The real Mac read is one ssh call; the stub ssh refuses the host, so
        // this drives the explorer's honest unreachable state.
        Item {
            id: e2eMac
            signal finished(string sub, string text)
            property int reads: 0
            function read(sub) {
                reads++
                var cmd = "echo __OK__ && cd \"$HOME/NEXUS_AI_CENTER\" && ls -1A | head -n 500"
                var r = test.sh(["timeout", "6", "ssh", "-o", "BatchMode=yes",
                                 "-o", "ConnectTimeout=3", "mac", cmd])
                var t = String(r.out)
                if (t.indexOf("__OK__") !== 0)
                    t = ""
                finished(sub, t)
            }
        }


    }

    // ---- harness helpers ---------------------------------------------------
    function sh(argv) {
        var x = new XMLHttpRequest()
        x.open("GET", env.base + "/run?a=" + encodeURIComponent(JSON.stringify(argv)), false)
        x.send()
        var t = String(x.responseText)
        var i = t.indexOf("\n")
        var code = parseInt(t.substring(0, i), 10)
        return { code: isNaN(code) ? 127 : code, out: t.substring(i + 1) }
    }

    function exists(p) { return sh(["test", "-e", p]).code === 0 }
    function isLink(p) { return sh(["test", "-L", p]).code === 0 }
    function sha(p) { return String(sh(["sha256sum", p]).out).split(/\s+/)[0] }
    function readFile(p) { return sh(["cat", p]).out }
    function dirNames(p) { return String(sh(["ls", "-1A", p]).out).split("\n").filter(function (s) { return s.length > 0 }) }
    function trashNames() { return dirNames(runDir + "/xdg-data/Trash/files") }

    function waitFor(f, ms) {
        var t = 0
        while (!f() && t < ms) { wait(50); t += 50 }
        return f()
    }

    function nav(p) {
        ex.place = "local"
        ex.smartFilter = ""
        ex.jumpTo({ path: p })
        var ok = waitFor(function () { return ex.folder === p && ex.listing !== "loading" }, 10000)
        // every step starts from a known order, so a click target is predictable
        ex.sortBy = "name"
        ex.sortAsc = true
        ex.applyRows()
        // listRowPoint does not know contentY, and a ListView keeps it across
        // model changes, so every click step starts from the top again
        ex.current = ex.firstRow()
        ex.scrollToCurrent()
        wait(120)
        return ok
    }

    // Rows outside the visible block cannot be hit by a mouse at all: the click
    // falls through to the panel background. Guard instead of blaming the UI.
    function visibleRow(p) {
        var i = ex.rowIndex(p)
        if (i < 0) return -1
        var pt = ex.listRowPoint(i)
        return pt.y < ex.mainTop + ex.mainH - ex.rowH ? i : -1
    }

    function clickRow(p, mods) {
        var i = visibleRow(p)
        if (i < 0) return -1
        var pt = ex.listRowPoint(i)
        mouseClick(ex, pt.x, pt.y, Qt.LeftButton, mods === undefined ? Qt.NoModifier : mods)
        wait(80)
        return i
    }

    function key(k, m) { return ex.handleKey(k, m === undefined ? Qt.NoModifier : m) }

    function opsSettled() { return !ops.busy && ops.queue.length === 0 }

    function runTrashAndWait() {
        ex.opsTrash()
        waitFor(function () { return !ops.busy && ops.lastResult !== null }, 15000)
        wait(200)
    }

    // ---- setup ------------------------------------------------------------
    function initTestCase() {
        homeDir = String(StandardPaths.writableLocation(StandardPaths.HomeLocation)).replace("file://", "")
        scratchRoot = homeDir + "/.hermes/cache/scratch/e2e-files"
        envPath = scratchRoot + "/current/env.json"
        var x = new XMLHttpRequest()
        x.open("GET", "file://" + envPath, false)
        x.send()
        compare(x.status, 200, "run-e2e.sh wrote " + envPath)
        env = JSON.parse(x.responseText)
        tree = String(env.E2E_TREE)
        runDir = tree.replace(/\/tree$/, "")
        work = tree + "/work"
        out = work + "/out"
        big = work + "/big"

        // safety: never drive the real home, only the scratch tree
        verify(tree.indexOf(scratchRoot + "/") === 0, "tree is under the scratch dir: " + tree)
        compare(exists(tree), true)
        compare(exists(work), true)
        compare(exists(work + "/noperm.txt"), true)
        compare(sh(["test", "-r", work + "/noperm.txt"]).code === 0, false,
                "the unreadable fixture really is unreadable")

        ex.folder = work
        ex.startLocalListing()
        verify(waitFor(function () { return ex.listing === "ready" }, 15000), "listing ready")
    }

    function cleanupTestCase() {
        // put the permission back so the tree can be pruned
        sh(["chmod", "644", work + "/noperm.txt"])
        sh(["chmod", "-R", "u+rwX", tree])
    }

    // ---- listing ----------------------------------------------------------
    function test_01_lists_the_real_folder() {
        compare(ex.listing, "ready")
        compare(ex.rowCount, parseInt(env.E2E_WORK_COUNT, 10),
                "row count equals the non-hidden entries on disk")
        verify(ex.rowIndex(work + "/name with spaces.txt") >= 0, "space name listed")
        verify(ex.rowIndex(work + "/umlaut \u00e4\u00f6\u00fc \u00df.txt") >= 0, "umlaut name listed")
        verify(ex.rowIndex(work + "/.hidden-note") < 0, "dotfile hidden by default")
        ex.showHidden = true
        wait(150)
        verify(ex.rowIndex(work + "/.hidden-note") >= 0, "dotfile listed when hidden shown")
        ex.showHidden = false
        wait(150)
    }

    function test_02_click_enters_folder_and_back() {
        clickRow(work + "/alpha")
        compare(ex.folder, work, "single click selects, not enters")
        compare(ex.selCount, 1, "single click selected the folder row")
        mouseDoubleClickSequence(ex, ex.listRowPoint(ex.rowIndex(work + "/alpha")).x,
                                 ex.listRowPoint(ex.rowIndex(work + "/alpha")).y)
        waitFor(function () { return ex.folder === work + "/alpha" && ex.listing === "ready" }, 8000)
        compare(ex.folder, work + "/alpha", "double click enters")
        verify(ex.rowIndex(work + "/alpha/nested") >= 0, "nested dir listed")

        compare(key(Qt.Key_Backspace), true, "Backspace is consumed")
        waitFor(function () { return ex.folder === work && ex.listing === "ready" }, 8000)
        compare(ex.folder, work, "Backspace goes up")

        // breadcrumb back: enter beta, then click the first crumb
        clickRow(work + "/beta")
        ex.goInto(ex.rowIndex(work + "/beta"))
        waitFor(function () { return ex.folder === work + "/beta" }, 8000)
        compare(ex.folder, work + "/beta")
        var c = ex.crumbs()
        compare(c.length, 4, "~ . tree . work . beta")
        ex.jumpTo(c[0])
        waitFor(function () { return ex.folder === test.runDir && ex.listing === "ready" }, 8000)
        compare(ex.folder, runDir, "the ~ crumb jumps to home")
        ex.jumpTo(c[2])
        waitFor(function () { return ex.folder === test.work && ex.listing === "ready" }, 8000)
        compare(ex.folder, work, "the work crumb jumps back")
    }

    // ---- selection --------------------------------------------------------
    function test_03_select_one_many_range_all() {
        nav(work)
        var n = ex.rowCount
        clickRow(work + "/doc.txt")
        compare(ex.selCount, 1, "one click selects one row")
        compare(ex.sel[work + "/doc.txt"], true)

        clickRow(work + "/Case.txt", Qt.ControlModifier)
        compare(ex.selCount, 2, "ctrl click adds")

        clickRow(work + "/Case.txt")
        ex.rangeSel(visibleRow(work + "/Case.txt") + 3)
        compare(ex.selCount, 4, "shift range covers anchor to click")

        compare(key(Qt.Key_A, Qt.ControlModifier), true)
        compare(ex.selCount, n - (n - ex.rowCount), "ctrl+A selects every visible row")
        compare(ex.selCount, ex.rowCount, "ctrl+A count equals the row count")
        ex.clearSel()
        // dotfiles and group headers are skipped by selectAll
        ex.groupBy = "kind"
        wait(200)
        key(Qt.Key_A, Qt.ControlModifier)
        compare(ex.selCount, ex.rowCount - ex.headersInRows(),
                "select all skips group headers")
        ex.groupBy = "none"
        ex.clearSel()
        wait(150)
    }

    // ---- copy and paste ---------------------------------------------------
    function test_04_copy_paste_keeps_source_and_bytes() {
        // reverse name order puts the tail of the list (zero.bin, umlaut) on
        // screen, where a user can actually click it
        var b = work + "/umlaut \u00e4\u00f6\u00fc \u00df.txt"
        var c = work + "/zero.bin"
        var hb = sha(b)
        var hc = sha(c)
        nav(work)
        ex.sortBy = "name"
        ex.sortAsc = false
        ex.applyRows()
        wait(250)
        clickRow(b)
        compare(ex.selCount, 1, "umlaut row selected by click")
        clickRow(c, Qt.ControlModifier)
        compare(ex.selCount, 2, "ctrl click adds the zero byte file")
        key(Qt.Key_C, Qt.ControlModifier)
        compare(ops.clipboard.mode, "copy")

        nav(out)
        var before = dirNames(out).length
        key(Qt.Key_V, Qt.ControlModifier)
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 20000), "copy finished")
        wait(400)
        compare(ops.lastResult.ok, true, "copy reported success")
        compare(sha(out + "/umlaut \u00e4\u00f6\u00fc \u00df.txt"), hb, "umlaut copy byte identical")
        compare(sha(out + "/zero.bin"), hc, "zero byte copy byte identical")
        compare(exists(b), true, "source still there after copy")
        compare(exists(c), true)
        compare(dirNames(out).length, before + 2)

        // a name with spaces, reached by typing a filter like a user would
        nav(work)
        ex.filterText = "name with"
        wait(250)
        compare(ex.rowCount, 1, "the filter leaves one row")
        var sp = work + "/name with spaces.txt"
        var hs = sha(sp)
        clickRow(sp)
        compare(ex.selCount, 1)
        key(Qt.Key_C, Qt.ControlModifier)
        ex.filterText = ""
        nav(out)
        key(Qt.Key_V, Qt.ControlModifier)
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 20000), "copy finished")
        wait(400)
        compare(sha(out + "/name with spaces.txt"), hs, "space name copy byte identical")
        compare(exists(sp), true)
    }

    function test_05_cut_paste_removes_source() {
        var s = work + "/cutme.txt"
        var h = sha(s)
        nav(work)
        clickRow(s)
        key(Qt.Key_X, Qt.ControlModifier)
        compare(ops.clipboard.mode, "cut")
        nav(out)
        key(Qt.Key_V, Qt.ControlModifier)
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 15000), "move finished")
        wait(300)
        compare(ops.lastResult.ok, true, "move reported success")
        compare(exists(s), false, "source gone after cut and paste")
        compare(sha(out + "/cutme.txt"), h, "moved bytes match")
        compare(ops.clipboard.mode, "", "clipboard cleared after a cut paste")
    }

    function test_06_paste_onto_existing_name_never_overwrites() {
        var src = work + "/doc.txt"
        var existing = out + "/doc.txt"
        var oldBody = readFile(existing)
        var srcHash = sha(src)
        nav(work)
        clickRow(src)
        key(Qt.Key_C, Qt.ControlModifier)
        nav(out)
        key(Qt.Key_V, Qt.ControlModifier)
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 15000), "copy finished")
        wait(300)
        compare(readFile(existing), oldBody, "existing file untouched")
        compare(exists(out + "/doc.txt (copy 1)"), true, "collision landed as (copy 1)")
        compare(sha(out + "/doc.txt (copy 1)"), srcHash, "the copy holds the source bytes")
    }

    // ---- rename ----------------------------------------------------------
    function test_07_f2_rename() {
        var p = work + "/case.txt"
        var h = sha(p)
        nav(work)
        clickRow(p)
        compare(key(Qt.Key_F2), true)
        compare(ex.renaming, p, "F2 opens the inline editor on the row")
        ex.renameText = "renamed by e2e.txt"
        ex.commitRename()
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 15000), "rename finished")
        wait(300)
        compare(ops.lastResult.ok, true)
        compare(exists(p), false, "old name gone")
        compare(sha(work + "/renamed by e2e.txt"), h, "renamed file keeps its bytes")
    }

    function test_08_rename_onto_existing_name_is_refused() {
        var p = work + "/renamed by e2e.txt"
        var target = work + "/Case.txt"
        var h = sha(p)
        var th = sha(target)
        clickRow(p)
        key(Qt.Key_F2)
        ex.renameText = "Case.txt"
        ex.commitRename()
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 15000), "rename answered")
        wait(300)
        compare(ops.lastResult.ok, false, "collision refused instead of overwriting")
        verify(String(ops.lastResult.error).length > 0, "with an error string: " + ops.lastResult.error)
        compare(sha(p), h, "source untouched")
        compare(sha(target), th, "target untouched")
        verify(ex.toast.indexOf("failed") >= 0, "toast says the rename failed: " + ex.toast)
    }

    function test_09_case_only_rename() {
        var p = work + "/Case.txt"
        var h = sha(p)
        clickRow(p)
        key(Qt.Key_F2)
        ex.renameText = "CASE.txt"
        ex.commitRename()
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 15000), "rename answered")
        wait(300)
        compare(ops.lastResult.ok, true, "case-only rename on a case-sensitive fs")
        compare(exists(work + "/CASE.txt"), true)
        compare(sha(work + "/CASE.txt"), h)
    }

    function test_10_rename_with_a_slash_is_refused() {
        var p = work + "/zero.bin"
        clickRow(p)
        key(Qt.Key_F2)
        ex.renameText = "sub/zero.bin"
        ex.commitRename()
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 15000), "rename answered")
        wait(300)
        compare(ops.lastResult.ok, false, "a slash in the name is refused")
        compare(exists(work + "/zero.bin"), true, "file keeps its name")
        compare(exists(work + "/sub"), false, "no directory was created")
    }

    function test_11_empty_rename_changes_nothing() {
        var p = work + "/zero.bin"
        clickRow(p)
        key(Qt.Key_F2)
        ex.renameText = "   "
        ex.commitRename()
        wait(300)
        compare(exists(p), true, "blank name leaves the file alone")
        compare(ex.renaming, "", "editor closed")
    }

    // ---- new folder -------------------------------------------------------
    function test_12_new_folder() {
        nav(work)
        var before = dirNames(work).length
        ex.menuAction("mkdir")
        verify(waitFor(function () { return dirNames(work).indexOf("New folder") >= 0 }, 10000),
                "New folder exists on disk")
        compare(dirNames(work).length, before + 1)
        verify(waitFor(function () { return ex.rowIndex(work + "/New folder") >= 0 }, 8000),
                "and the explorer refreshed to show it")
    }

    // ---- trash + undo -----------------------------------------------------
    function test_13_trash_needs_confirm_then_undo_restores() {
        nav(work)
        var victims = []
        ex.clearSel()
        for (var i = 1; i <= 12; i++) {
            var p = work + "/trash-" + i + ".txt"
            var idx = ex.rowIndex(p)
            verify(idx >= 0, "row for " + p)
            ex.toggleSel(idx)
            victims.push(p)
        }
        compare(ex.selCount, 12)
        var hashes = victims.map(sha)
        var trashBefore = trashNames().length

        runTrashAndWait.call(this)
        // 12 items is over the confirm threshold, so nothing may be deleted yet
        compare(ex.confirmTrash, 12, "confirm prompt for a big trash")
        compare(ex.pendingTrash.length, 12)
        for (var j = 0; j < victims.length; j++)
            compare(exists(victims[j]), true, "still on disk before the hold: " + victims[j])

        ex.runTrash(ex.pendingTrash)
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 20000), "trash finished")
        wait(400)
        compare(ops.lastResult.ok, true, "trash reported success")
        for (var k = 0; k < victims.length; k++)
            compare(exists(victims[k]), false, "moved out of the folder: " + victims[k])
        verify(trashNames().length >= trashBefore + 12, "12 entries in the freedesktop trash")

        compare(key(Qt.Key_Z, Qt.ControlModifier), true)
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null
                                      && ops.lastResult.op === "undo" }, 20000), "undo finished")
        wait(400)
        compare(ops.lastResult.ok, true, "undo reported success")
        for (var m = 0; m < victims.length; m++) {
            compare(exists(victims[m]), true, "restored: " + victims[m])
            compare(sha(victims[m]), hashes[m], "restored byte identical: " + victims[m])
        }
    }

    function test_14_unreadable_file_errors_honestly() {
        var p = work + "/noperm.txt"
        // copy must fail loudly or copy the bytes; never claim a phantom copy
        nav(work)
        ex.filterText = "noperm"
        wait(250)
        compare(ex.rowCount, 1, "the unreadable file is the only row in view")
        clickRow(p)
        compare(ex.selCount, 1, "selected for the copy")
        key(Qt.Key_C, Qt.ControlModifier)
        ex.filterText = ""
        nav(out)
        var before = dirNames(out).length
        key(Qt.Key_V, Qt.ControlModifier)
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 15000), "copy answered")
        wait(300)
        if (ops.lastResult.ok) {
            // reflink clones the extents without reading them, which is a real
            // copy: prove the bytes instead of accepting the flag
            verify(exists(out + "/noperm.txt"), "success means the file is really there")
            compare(sha(out + "/noperm.txt"), sha(p), "and byte identical")
        } else {
            verify(String(ops.lastResult.error).length > 0, "error text: " + ops.lastResult.error)
            compare(dirNames(out).length, before, "no half-copy left in the target")
            compare(exists(out + "/noperm.txt"), false)
        }

        // trash only renames, so this one may honestly succeed
        nav(work)
        ex.filterText = "noperm"
        wait(250)
        clickRow(p)
        ex.filterText = ""
        runTrashAndWait.call(this)
        compare(ops.lastResult.op, "trash")
        if (ops.lastResult.ok) {
            compare(exists(p), false, "trashed")
            verify(trashNames().indexOf("noperm.txt") >= 0, "in the trash")
        } else {
            compare(exists(p), true, "honest failure keeps the file")
            verify(String(ops.lastResult.error).length > 0)
        }
    }

    // ---- big folder, sort, filter, search ---------------------------------
    function test_15_two_thousand_entries() {
        nav(big)
        compare(ex.rowCount, parseInt(env.E2E_BIG_COUNT, 10), "2000 rows from one folder")
        compare(ex.listing, "ready")
        compare(key(Qt.Key_End), true)
        wait(200)
        compare(ex.current, ex.lastRow())
        compare(ex.rowAt(ex.current).name, "f1999.txt", "End lands on the last name")
        var last = ex.current
        compare(key(Qt.Key_PageUp), true)
        wait(200)
        verify(ex.current < last - 10, "PageUp moves a screenful up: " + ex.current + " from " + last)
        compare(key(Qt.Key_Home), true)
        wait(200)
        compare(ex.current, ex.firstRow())
    }

    function test_16_sort_columns() {
        nav(work)
        // Size column header sits at mainTop - 24, the column starts at x 478
        mouseClick(ex, ex.mainX + 478 + 40, ex.mainTop - 24 + 11)
        wait(250)
        compare(ex.sortBy, "size", "clicking the Size header sorts by size")
        compare(ex.sortAsc, false, "new key starts at the biggest first")
        verify(ex.rowAt(0).size >= ex.rowAt(ex.rowCount - 1).size, "order really is by size")
        mouseClick(ex, ex.mainX + 52 + 40, ex.mainTop - 24 + 11)
        wait(250)
        compare(ex.sortBy, "name", "clicking Name sorts by name")
        compare(ex.sortAsc, true)
        verify(ex.rowAt(0).isDir === true, "folders still lead")
    }

    function test_17_filter_typing() {
        nav(work)
        ex.filterText = "umlaut"
        wait(200)
        compare(ex.rowCount, 1, "one row for the umlaut name")
        ex.filterText = "fill-21"
        wait(200)
        compare(ex.rowCount, 2, "fill-21.txt and fill-210.txt, the only two")
        ex.filterText = "fill-1"
        wait(200)
        compare(ex.rowCount, dirNames(work).filter(function (n) { return n.indexOf("fill-1") === 0 }).length,
                "the filter count matches ls for fill-1")
        ex.filterText = ""
        wait(200)
        compare(ex.rowCount, dirNames(work).filter(function (n) { return n.charAt(0) !== "." }).length,
                "cleared filter restores the listing, as ls says")
    }

    function test_18_search_hits_come_from_the_result_set() {
        test.hits = [{ title: "doc.txt", path: work + "/doc.txt" }]
        ex.filterText = "doc"
        wait(200)
        compare(ex.searchHits().length, 1, "one yuri hit")
        compare(ex.searchHits()[0].path, work + "/doc.txt")
        test.hits = []
        ex.filterText = ""
        wait(150)
        compare(ex.searchHits().length, 0, "no hits without a query")
    }

    // ---- quick look -------------------------------------------------------
    function test_19_quick_look_text_reads_the_file() {
        nav(work)
        clickRow(work + "/doc.txt")
        compare(key(Qt.Key_Space), true)
        compare(ex.quick, true, "space opens quick look")
        verify(waitFor(function () { return ex.previewText.indexOf("uniq-marker-line") >= 0 }, 8000),
                "the preview holds the real file body")
        compare(key(Qt.Key_Space), true)
        compare(ex.quick, false, "space closes it")
    }

    function test_20_quick_look_image() {
        nav(work)
        // pic.png sorts past the visible block; the keyboard reaches it, then
        // scroll it to the top so the row is under the pointer for the look
        ex.current = ex.rowIndex(work + "/pic.png")
        ex.scrollToCurrent()
        wait(200)
        compare(ex.rowAt(ex.current).name, "pic.png")
        compare(ex.rowAt(ex.current).kind, "image", "png is recognised as an image")
        key(Qt.Key_Space)
        compare(ex.quick, true)
        verify(String(ex.rowAt(ex.current).url).indexOf("file://") === 0,
               "quick look has a file url to decode: " + ex.rowAt(ex.current).url)
        key(Qt.Key_Space)
    }

    // ---- host launch ------------------------------------------------------
    function test_21_open_calls_xdg_open_with_the_path() {
        nav(work)
        var p = work + "/doc.txt"
        var i = visibleRow(p)
        verify(i >= 0, "the row is on screen for a double click")
        var pt = ex.listRowPoint(i)
        var before = String(readFile(runDir + "/opened.log"))
        mouseDoubleClickSequence(ex, pt.x, pt.y)
        wait(300)
        var after = String(readFile(runDir + "/opened.log"))
        verify(after.length > before.length, "xdg-open ran")
        var line = after.substring(before.length).trim()
        compare(line, p, "the stub xdg-open got exactly the path")
        verify(test.opened.indexOf(p) >= 0, "fileOpened fired with the path")
        var hit = false
        for (var k = 0; k < test.launched.length; k++)
            if (JSON.stringify(test.launched[k]) === JSON.stringify(["xdg-open", p])) hit = true
        verify(hit, "launch argv was [xdg-open, path]")
    }

    function test_22_middle_click_copies_the_path() {
        nav(work)
        var p = work + "/fill-1.txt"
        var i = visibleRow(p)
        verify(i >= 0, "the row is on screen for a middle click")
        var pt = ex.listRowPoint(i)
        mouseClick(ex, pt.x, pt.y, Qt.MiddleButton)
        wait(300)
        var clip = String(sh(["wl-paste"]).out)
        compare(clip, p, "the clipboard holds the path")
        compare(ex.note, "Copied " + p)
    }

    // ---- Mac place --------------------------------------------------------
    function test_23_mac_place_is_honestly_unreachable() {
        ex.setPlace("mac")
        verify(waitFor(function () { return ex.macState !== "loading" }, 12000),
               "Mac read ended: " + ex.macState)
        compare(e2eMac.reads > 0, true, "a real ssh read was attempted")
        compare(ex.macState, "error", "unreachable Mac is an error state, not a blank list")
        compare(ex.rowCount, 0, "no rows invented for an unreachable host")
        compare(ex.place, "mac")
        ex.setPlace("home")
        wait(300)
    }

    // ---- undo discipline --------------------------------------------------
    function test_25_undo_twice_says_nothing_to_undo() {
        var src = work + "/undo-twice.txt"
        // One entry only: the journal is per run, but the steps before this one
        // left entries behind, and a second undo is allowed to walk back to
        // those. Start from a known stack of exactly one so "nothing left" is
        // the only honest answer to the second undo.
        var j = runDir + "/xdg-state/nexuslink/fileops-journal.jsonl"
        sh(["bash", "-c", ": > \"$1\"", "bash", j])
        nav(work)
        ex.filterText = "undo-twice"
        wait(250)
        compare(ex.rowCount, 1)
        clickRow(src)
        key(Qt.Key_C, Qt.ControlModifier)
        ex.filterText = ""
        nav(out)
        key(Qt.Key_V, Qt.ControlModifier)
        verify(waitFor(function () { return !ops.busy && ops.lastResult !== null }, 20000), "copy finished")
        wait(300)
        compare(exists(out + "/undo-twice.txt"), true, "copied")

        key(Qt.Key_Z, Qt.ControlModifier)
        verify(waitFor(function () { return !ops.busy && ops.lastResult.op === "undo" }, 20000), "first undo")
        wait(300)
        compare(ops.lastResult.ok, true, "first undo removed the copy")
        compare(exists(out + "/undo-twice.txt"), false)

        var j = runDir + "/xdg-state/nexuslink/fileops-journal.jsonl"
        var marks = String(readFile(j)).split('"undone":"').length - 1
        verify(marks > 0, "the first undo left its undone marker in the journal")

        // the same undo pressed twice must not reverse the same journal entry
        key(Qt.Key_Z, Qt.ControlModifier)
        verify(waitFor(function () { return !ops.busy }, 20000), "second undo answered")
        wait(400)
        verify(ex.toast.indexOf("nothing to undo") >= 0,
               "second undo says nothing to undo, got: " + ex.toast
               + " (journal marker written: "
               + (readFile(runDir + "/xdg-state/nexuslink/fileops-journal.jsonl").indexOf("undone") >= 0) + ")")
        compare(String(readFile(j)).split('"undone":"').length - 1, marks,
                "the futile second undo wrote no marker of its own")
    }

    // ---- drag between folders --------------------------------------------
    function test_24_drag_a_file_onto_a_folder() {
        nav(work)
        var p = work + "/doc.txt"
        var src = ex.listRowPoint(ex.rowIndex(p))
        var dst = ex.listRowPoint(ex.rowIndex(work + "/beta"))
        mousePress(ex, src.x, src.y, Qt.LeftButton)
        wait(80)
        mouseMove(ex, dst.x, dst.y, 200)
        wait(120)
        mouseRelease(ex, dst.x, dst.y, Qt.LeftButton)
        wait(600)
        verify(waitFor(function () { return exists(work + "/beta/doc.txt") }, 3000),
               "dragging a file onto a folder moves it there "
               + "(no drag handling in FileExplorer.qml: no Drag, DragHandler or drop target)")
        compare(exists(p), false, "source gone after the drag move")
    }

    // ---- no selection, no operation ----------------------------------------
    // Regression: copy, cut and trash fell back to the row under the keyboard
    // cursor, so Ctrl+C with nothing selected copied a whole folder.
    function test_26_copy_and_cut_need_an_explicit_selection() {
        nav(work)
        ex.clearSel()
        ops.clearClipboard()
        ex.current = ex.rowIndex(work + "/alpha")
        wait(150)
        compare(ex.rowAt(ex.current).name, "alpha", "the cursor sits on a folder")
        compare(ex.selCount, 0, "nothing is selected")

        compare(key(Qt.Key_C, Qt.ControlModifier), true)
        compare(ops.clipboard.mode, "", "Ctrl+C with no selection fills no clipboard")
        compare(ops.clipboard.paths.length, 0)
        verify(ex.toast.indexOf("nothing selected") >= 0, "copy toast: " + ex.toast)

        compare(key(Qt.Key_X, Qt.ControlModifier), true)
        compare(ops.clipboard.mode, "", "Ctrl+X with no selection fills no clipboard")
        verify(ex.toast.indexOf("nothing selected") >= 0, "cut toast: " + ex.toast)

        // a paste right after must not drop that folder anywhere
        nav(out)
        var before = dirNames(out).length
        key(Qt.Key_V, Qt.ControlModifier)
        wait(600)
        compare(dirNames(out).length, before, "nothing was pasted")
        compare(exists(work + "/alpha/nested/deep/deep.txt"), true, "the folder is untouched")

        // stale selection: the selected row is no longer in the listing
        nav(work)
        clickRow(work + "/alpha")
        compare(ex.selCount, 1, "alpha selected")
        ex.filterText = "beta"
        wait(250)
        key(Qt.Key_C, Qt.ControlModifier)
        compare(ops.clipboard.mode, "", "a selection that is no longer listed copies nothing")
        verify(ex.toast.indexOf("nothing selected") >= 0, "stale copy toast: " + ex.toast)
        ex.filterText = ""
        wait(200)
    }

    function test_27_delete_needs_an_explicit_selection() {
        nav(work)
        ex.clearSel()
        ex.current = ex.rowIndex(work + "/beta")
        wait(150)
        compare(ex.rowAt(ex.current).name, "beta", "the cursor sits on a folder")
        var trashBefore = trashNames().length
        var rowsBefore = ex.rowCount

        compare(key(Qt.Key_Delete), true)
        wait(600)
        compare(ex.confirmTrash, 0, "no confirm prompt for an empty selection")
        compare(trashNames().length, trashBefore, "nothing went to the trash")
        compare(ex.rowCount, rowsBefore, "the folder under the cursor is still listed")
        compare(exists(work + "/beta/beta.txt"), true, "and still on disk")
        verify(ex.toast.indexOf("nothing selected") >= 0, "delete toast: " + ex.toast)
    }
}
