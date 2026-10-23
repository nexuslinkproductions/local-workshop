import QtQuick
import Quickshell
import Quickshell.Io

// FileOpsShell.qml - the Quickshell Process half of FileOps.
//
// FileOps.qml holds the queue, the clipboard and the JSON parsing and cannot
// import Quickshell (the QML test harness cannot load the module). This object
// is the injected runner:
//
//   FileOps { id: ops; runner: FileOpsShell {} }
//
// run(args, cb) starts feeds/fileops.sh at nice 10 and answers cb(code, text)
// once the process has exited and its stdout is complete. One process at a
// time: the caller (FileOps) queues, so a second run() while running fails the
// call instead of stacking two mutations on the same tree.
QtObject {
    id: root

    property string script: Qt.resolvedUrl("fileops.sh").toString().replace("file://", "")
    property int niceLevel: 10
    readonly property bool running: proc.running

    property var _cb: null
    property int _code: 0
    property string _text: ""

    function run(args, cb) {
        if (proc.running) {
            if (cb) cb(1, "")
            return
        }
        _cb = cb ? cb : null
        _code = 0
        _text = ""
        proc.command = ["nice", "-n", String(niceLevel), "bash", script].concat(args)
        proc.running = true
    }

    // a QtObject has no default property, so the process lives in a property
    property Process proc: Process {
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root._text = text
        }
        onExited: function (exitCode) {
            root._code = exitCode
            // let the stdout collector finish before the caller reads results
            Qt.callLater(root._deliver)
        }
    }

    function _deliver() {
        var cb = root._cb
        var code = root._code
        var text = root._text
        root._cb = null
        if (cb) cb(code, text)
    }
}
