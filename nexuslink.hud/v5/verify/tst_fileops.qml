import QtQuick
import QtTest
import "../live"

// tst_fileops.qml - FileOps.qml offscreen, no Quickshell, no shell.
//
// The worker is stubbed: a fake runner records the argv FileOps builds and
// answers with canned json like feeds/fileops.sh prints. What is proven here is
// the QML half: argv shape, url to path conversion, one-op-at-a-time queueing,
// json parsing, done/failed, history cap, clipboard and the trash threshold.
// The shell half is proven by tst_fileops.sh against a real tree.
//
// Run:
//   cd v5/verify && DISPLAY=:0 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi \
//     QSG_RHI_BACKEND=opengl flock /tmp/hudlive-render.lock nice -n 19 ionice -c3 \
//     /usr/lib/qt6/bin/qmltestrunner -maxwarnings 0 -input tst_fileops.qml
TestCase {
    id: test
    name: "FileOps"
    when: windowShown

    // ---- fake runner ------------------------------------------------------
    // calls: [{args:[...], cb:fn}] in start order. answer(i, code, text) replies.
    Item {
        id: fake
        property var calls: []
        property int active: 0
        property int maxActive: 0
        property int finished: 0

        function run(args, cb) {
            active++
            if (active > maxActive) maxActive = active
            calls = calls.concat([{ args: args, cb: cb }])
        }

        function answer(index, code, text) {
            var c = calls[index]
            active--
            finished++
            c.cb(code, text)
        }

        function lastArgs() { return calls[calls.length - 1].args }
        function reset() { calls = []; active = 0; maxActive = 0; finished = 0 }
    }

    FileOps {
        id: ops
        runner: fake
    }

    property var doneSigs: []
    property var failSigs: []

    SignalSpy {
        id: spyDone
        target: ops
        signalName: "done"
    }
    SignalSpy {
        id: spyFail
        target: ops
        signalName: "failed"
    }

    function line(op, src, dest, ok, err) {
        return JSON.stringify({ op: op, src: src, dest: dest, ok: ok, error: err })
    }

    function cleanup() {
        fake.reset()
        ops.queue = []
        ops.busy = false
        ops.history = []
        ops.lastResult = null
        ops.clearClipboard()
        ops.script = Qt.resolvedUrl("../live/feeds/fileops.sh").toString().replace("file://", "")
        spyDone.clear()
        spyFail.clear()
    }

    // ---- argv shape -------------------------------------------------------
    function test_argv_copy() {
        ops.copy(["file:///home/x/a.txt", "/home/x/b.txt"], "file:///home/y")
        verify(fake.calls.length === 1)
        compare(fake.lastArgs(), ["copy", "/home/x/a.txt", "/home/x/b.txt", "/home/y"])
    }

    function test_argv_move_rename_mkdir_trash_undo() {
        ops.move(["/home/x/a.txt"], "/home/y")
        compare(fake.lastArgs(), ["move", "/home/x/a.txt", "/home/y"])

        fake.reset(); ops.queue = []; ops.busy = false
        ops.rename("/home/x/a.txt", "b.txt")
        compare(fake.lastArgs(), ["rename", "/home/x/a.txt", "b.txt"])

        fake.reset(); ops.queue = []; ops.busy = false
        ops.mkdir("/home/x", "New Folder")
        compare(fake.lastArgs(), ["mkdir", "/home/x", "New Folder"])

        fake.reset(); ops.queue = []; ops.busy = false
        ops.trash(["/home/x/a.txt", "/home/x/b.txt"])
        compare(fake.lastArgs(), ["trash", "/home/x/a.txt", "/home/x/b.txt"])

        fake.reset(); ops.queue = []; ops.busy = false
        ops.undo()
        compare(fake.lastArgs(), ["undo"])
    }

    // ---- url to path ------------------------------------------------------
    function test_path_decodes_urls() {
        compare(ops.path("file:///home/x/a%20b.txt"), "/home/x/a b.txt")
        compare(ops.path("/home/x/a.txt"), "/home/x/a.txt")
        compare(ops.path("file:///home/x/quote'and%22dq.txt"), "/home/x/quote'and\"dq.txt")
        compare(ops.path(undefined), "")
    }

    // ---- queue: one op at a time -----------------------------------------
    function test_queue_runs_one_at_a_time() {
        ops.copy(["/home/x/a.txt"], "/home/y")
        ops.trash(["/home/x/b.txt"])
        compare(fake.calls.length, 1)        // second waits
        compare(ops.queue.length, 1)
        verify(ops.busy)

        fake.answer(0, 0, line("copy", "/home/x/a.txt", "/home/y/a.txt", true, null))
        tryVerify(function () { return fake.calls.length === 2 }, 1000)  // second started after the first
        compare(fake.maxActive, 1)
        verify(ops.busy)
        fake.answer(1, 0, line("trash", "/home/x/b.txt", "", true, null))
        tryCompare(ops, "busy", false, 1000)
        compare(fake.finished, 2)
    }

    // ---- results, signals, history ---------------------------------------
    function test_done_parses_results() {
        ops.copy(["/home/x/a.txt"], "/home/y")
        fake.answer(0, 0,
                    line("copy", "/home/x/a.txt", "/home/y/a.txt", true, null) + "\n" +
                    line("copy", "/home/x/b.txt", "/home/y/b.txt (copy 1)", true, null))
        tryCompare(spyDone, "count", 1)
        var results = spyDone.signalArguments[0][1]
        compare(results.length, 2)
        compare(results[1].dest, "/home/y/b.txt (copy 1)")
        verify(ops.lastResult.ok)
        compare(ops.lastResult.op, "copy")
        compare(ops.history.length, 1)
    }

    function test_failed_reports_item_error() {
        ops.trash(["/home/nonexistent"])
        fake.answer(0, 1, line("trash", "/home/nonexistent", "", false, "no such path"))
        tryCompare(spyFail, "count", 1)
        compare(spyFail.signalArguments[0][0], "trash")
        compare(spyFail.signalArguments[0][1], "no such path")
        verify(!ops.lastResult.ok)
        compare(ops.history.length, 1)
    }

    function test_history_keeps_five() {
        for (var i = 0; i < 7; i++) {
            ops.copy(["/home/x/a" + i + ".txt"], "/home/y")
            fake.answer(i, 0, line("copy", "/home/x/a" + i + ".txt", "/home/y/a" + i + ".txt", true, null))
            wait(10)
        }
        compare(ops.history.length, 5)
        compare(ops.history[0].results[0].src, "/home/x/a6.txt")
    }

    function test_garbage_stdout_is_not_a_crash() {
        ops.undo()
        fake.answer(0, 0, "not json at all\n\n{bad json\n")
        tryCompare(spyDone, "count", 1)
        compare(ops.lastResult.results.length, 0)
    }

    function test_no_runner_fails_loudly() {
        var saved = ops.runner
        ops.runner = null
        ops.undo()
        tryCompare(spyFail, "count", 1)
        compare(ops.lastResult.error, "exit 1")
        ops.runner = saved
    }

    // ---- clipboard -------------------------------------------------------
    function test_clipboard_copy_paste() {
        ops.copyToClipboard(["file:///home/x/a.txt"])
        compare(ops.clipboard.mode, "copy")
        compare(ops.clipboard.paths, ["/home/x/a.txt"])
        verify(ops.paste("/home/y"))
        compare(fake.lastArgs(), ["copy", "/home/x/a.txt", "/home/y"])
        compare(ops.clipboard.mode, "copy")   // copy keeps the clipboard
    }

    function test_clipboard_cut_paste_clears() {
        ops.cut(["/home/x/a.txt"])
        compare(ops.clipboard.mode, "cut")
        verify(ops.paste("/home/y"))
        compare(fake.lastArgs(), ["move", "/home/x/a.txt", "/home/y"])
        compare(ops.clipboard.mode, "")        // cut consumes the clipboard
        verify(!ops.paste("/home/y"))          // nothing left to paste
    }

    function test_clipboard_empty_paste_is_a_noop() {
        verify(!ops.paste("/home/y"))
        compare(fake.calls.length, 0)
    }

    // ---- trash confirm threshold ----------------------------------------
    function test_trash_needs_confirm_over_ten() {
        var ten = []
        for (var i = 0; i < 10; i++) ten.push("/home/x/" + i + ".txt")
        verify(!ops.trashNeedsConfirm(ten))
        ten.push("/home/x/ten.txt")
        verify(ops.trashNeedsConfirm(ten))
        verify(ops.trashNeedsConfirm(["file:///a", "file:///b", "file:///c", "file:///d", "file:///e",
                                      "file:///f", "file:///g", "file:///h", "file:///i", "file:///j",
                                      "file:///k"]))
    }

    // ---- script path is real ---------------------------------------------
    function test_script_path_exists() {
        verify(ops.script.length > 0)
        verify(ops.script.indexOf("feeds/fileops.sh") > 0)
    }
}
