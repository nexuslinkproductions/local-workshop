import QtQuick
import Quickshell
import Quickshell.Io

// JobPackShell.qml - the Quickshell Process half of the job popup.
//
// JobDetail.qml (pure QtQuick, so the macOS harness can load it) hands argv to
// this object and gets (code, text) back. One process at a time: a second call
// while running fails with code 1 instead of stacking two pack copies.
//
// The command is always `job-pack <verb> [target] <jobPath>` and the script
// itself decides everything else: it builds the markdown, puts it on the
// clipboard, writes the pack beside the job json and refuses to launch while a
// fullscreen game owns the output. Its single refusal line is what the popup
// shows in amber, so the UI never has to know the game mode rules.
QtObject {
    id: root

    property string script: Qt.resolvedUrl("../tools/job-pack").toString().replace("file://", "")
    // job-pack is cheap, but it shells out to a clipboard tool and maybe a
    // launcher: nice it so a copy never competes with the deck's frame budget.
    property int niceLevel: 10
    readonly property bool running: proc.running

    property var _cb: null
    property int _code: 0
    property string _text: ""

    // argv[0] is the command itself (JobDetail hands `packCommand` first), so the
    // arguments after it are the script's own and job-pack never sees its own
    // name as the verb. A first element with no slash in it cannot be a path, so
    // it is treated as the verb and `script` stays the command: a caller may pass
    // either [cmd, verb, ...] or [verb, ...].
    function run(argv, cb) {
        if (proc.running) {
            if (cb)
                cb(1, "job-pack is already running")
            return
        }
        var list = Array.isArray(argv) ? argv.slice(0) : []
        var head = list.length > 0 ? String(list[0]) : ""
        var cmd = head.indexOf("/") >= 0 ? list.shift() : script
        _cb = cb ? cb : null
        _code = 0
        _text = ""
        proc.command = ["nice", "-n", String(niceLevel), "bash", cmd].concat(list)
        proc.running = true
    }

    // a QtObject has no default property, so the process lives in a property
    property Process proc: Process {
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root._text = text
        }
        stderr: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                if (root._text === "")
                    root._text = text
            }
        }
        onExited: function (exitCode) {
            root._code = exitCode
            // let both collectors finish before the caller reads the text
            Qt.callLater(root._deliver)
        }
    }

    function _deliver() {
        var cb = root._cb
        var code = root._code
        var text = root._text
        root._cb = null
        if (cb)
            cb(code, text)
    }
}
