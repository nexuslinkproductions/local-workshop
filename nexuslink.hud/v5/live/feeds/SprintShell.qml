pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// SprintShell.qml - the disk half of the quests sprint actions (card
// QUESTS-OPS WIRE), mirroring feeds/QuestsConfigShell.qml.
//
// The sprint verbs (job-pack sprint-copy|sprint-open|sprint-file) all read
// one expanded sprint json, and the deck is pure QtQuick so it cannot write
// it. write(path, text, cb) mkdir -p's the parent, writes a temp file beside
// the target and renames over it - a kill mid write leaves the old file,
// never a truncated one - then calls cb(code, text). The document travels
// as $3 in argv, never through a shell string, so no quoting hazard.
QtObject {
    id: root

    readonly property string dir: Quickshell.env("HOME") + "/.local/state/nexuslink"

    property var _cb: null
    property int _code: 0
    property string _text: ""

    // path is the resolved sprint-<id>.json target (the deck never invents
    // it); the parent is taken off the path, so an injected dir needs no
    // second setting. One write at a time, the same rule as JobPackShell: a
    // second call while running fails with code 1 instead of interleaving
    // two documents on the one temp file.
    function write(path, text, cb) {
        if (proc.running) {
            if (cb)
                cb(1, "sprint write already in flight")
            return false
        }
        var p = String(path)
        var slash = p.lastIndexOf("/")
        var dir = slash > 0 ? p.substring(0, slash) : root.dir
        root._cb = cb ? cb : null
        root._code = 0
        root._text = ""
        proc.command = ["bash", "-c",
                        'mkdir -p "$1" && printf %s "$3" > "$2.tmp" '
                        + '&& mv -f "$2.tmp" "$2"', "_", dir, p, String(text)]
        proc.running = true
        return true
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
