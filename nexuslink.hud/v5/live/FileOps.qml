import QtQuick

// FileOps.qml - file operations for the v5 explorer. No UI, no windows.
//
// Why the shell call: every operation must be safe on move/trash/undo (journals,
// freedesktop trash, protected paths), and that belongs in one testable place.
// feeds/fileops.sh does the work and answers one JSON line per item:
//   {"op":"copy","src":"/a/x","dest":"/b/x","ok":true,"error":null}
//
// Quickshell is deliberately NOT imported here: the QML test harness cannot load
// the Quickshell module, so this file stays pure QtQuick and takes the process
// runner as a seam. feeds/FileOpsShell.qml is that runner (Quickshell Process,
// nice 10). Wiring:
//
//   FileOps {
//       id: ops
//       runner: FileOpsShell {}
//   }
//
// ---------------------------------------------------------------------------
// HOOK POINTS FOR THE EXPLORER (nothing here is wired; FileExplorer.qml owns it)
//
//   context menu on right-click of a row or of empty space:
//       Open        -> host launch (not a file op)
//       Copy        -> ops.copyToClipboard(urls)
//       Cut         -> ops.cut(urls)
//       Paste       -> ops.paste(currentFolder)
//       Rename      -> ops.rename(url, newName)          (inline edit, F2 too)
//       New folder  -> ops.mkdir(currentFolder, "New Folder")
//       Trash       -> confirmTrash(urls) ? dot prompt : ops.trash(urls)
//       Undo        -> ops.undo()
//     enable Paste only when clipboard.mode !== "" and clipboard.paths.length > 0;
//     enable Undo when lastResult is not null (the script answers "nothing to undo").
//
//   keys (FindPill.handleKey already routes to the explorer):
//       Ctrl+C -> ops.copyToClipboard(selection)
//       Ctrl+X -> ops.cut(selection)
//       Ctrl+V -> ops.paste(currentFolder)
//       F2     -> rename the selected row
//       Delete -> ops.trash(selection)
//       Ctrl+Z -> ops.undo()
//
//   small confirm dot-prompt for a big trash (more than 10 items):
//       if (ops.trashNeedsConfirm(sel)) showDotPrompt(sel.length + " items", ...)
//       only then ops.trash(sel). One dot per item would be noise; the prompt
//       takes the count and two dots (confirm, cancel).
//
//   progress: bind a dot or a thin bar to busy; the queue runs one op at a time.
//   after each op: done(op, results) / failed(op, error), plus history for a
//   "last 5 operations" sheet.
// ---------------------------------------------------------------------------
QtObject {
    id: root

    // Absolute path of the worker. Override in tests or when packaging moves it.
    property string script: Qt.resolvedUrl("feeds/fileops.sh").toString().replace("file://", "")

    // runner.run(args, cb): args is the argv after the script path, cb(code, text).
    // Null means every op fails with "no runner" instead of silently doing nothing.
    property var runner: null

    // ---- read-only state for the UI -------------------------------------
    property bool busy: false
    property var lastResult: null      // {op, ok, code, error, results, ts}
    property var history: []           // last 5 results, newest first
    property var queue: []             // pending {op, args}
    // clipboard: {mode: "cut"|"copy"|"", paths: [absolute paths]}
    property var clipboard: ({ mode: "", paths: [] })

    signal done(string op, var results)
    signal failed(string op, string error)

    // ---- public API ------------------------------------------------------
    function copy(urls, destDir) { _enqueue("copy", ["copy"].concat(paths(urls)).concat([path(destDir)])) }

    function move(urls, destDir) { _enqueue("move", ["move"].concat(paths(urls)).concat([path(destDir)])) }

    function rename(url, newName) { _enqueue("rename", ["rename", path(url), String(newName)]) }

    function mkdir(dir, name) { _enqueue("mkdir", ["mkdir", path(dir), String(name)]) }

    function trash(urls) { _enqueue("trash", ["trash"].concat(paths(urls))) }

    function undo() { _enqueue("undo", ["undo"]) }

    // ---- clipboard -------------------------------------------------------
    function copyToClipboard(urls) { clipboard = { mode: "copy", paths: paths(urls) } }
    function cut(urls) { clipboard = { mode: "cut", paths: paths(urls) } }
    function clearClipboard() { clipboard = { mode: "", paths: [] } }

    function paste(destDir) {
        var p = clipboard.paths
        if (!p.length || !clipboard.mode) return false
        if (clipboard.mode === "cut") {
            move(p, destDir)
            clearClipboard()
        } else {
            copy(p, destDir)
        }
        return true
    }

    // true when the caller should ask first (a many-item trash, not one file)
    function trashNeedsConfirm(urls) { return paths(urls).length > 10 }

    // ---- paths and json --------------------------------------------------
    // FolderListModel hands out file:// URLs; the script wants absolute paths.
    function path(u) {
        var s = String(u === undefined || u === null ? "" : u)
        if (s.indexOf("file://") === 0) {
            s = s.slice(7)
            try { s = decodeURIComponent(s) } catch (e) { }
        }
        return s
    }

    function paths(list) {
        var out = []
        for (var i = 0; i < list.length; i++) out.push(path(list[i]))
        return out
    }

    function parse(text) {
        var out = []
        var lines = String(text === undefined || text === null ? "" : text).split("\n")
        for (var i = 0; i < lines.length; i++) {
            var l = lines[i].trim()
            if (!l || l.charAt(0) !== "{") continue
            try { out.push(JSON.parse(l)) } catch (e) { }
        }
        return out
    }

    // ---- queue: one op at a time ----------------------------------------
    function _enqueue(op, args) {
        queue = queue.concat([{ op: op, args: args }])
        _pump()
    }

    function _pump() {
        if (busy || queue.length === 0) return
        var job = queue[0]
        queue = queue.slice(1)
        busy = true
        if (!runner || !runner.run) {
            Qt.callLater(function () { root._finish(job.op, 1, "") })
            return
        }
        runner.run(job.args, function (code, text) { root._finish(job.op, code, text) })
    }

    function _finish(op, code, text) {
        var results = parse(text)
        var err = ""
        if (code !== 0) {
            for (var i = 0; i < results.length; i++) {
                if (!results[i].ok) { err = String(results[i].error || ""); break }
            }
            if (!err) err = "exit " + code
        }
        var rec = {
            op: op,
            ok: code === 0,
            code: code,
            error: err,
            results: results,
            ts: Date.now()
        }
        lastResult = rec
        history = [rec].concat(history).slice(0, 5)
        busy = false
        if (code === 0) root.done(op, results)
        else root.failed(op, err)
        Qt.callLater(function () { root._pump() })
    }
}
