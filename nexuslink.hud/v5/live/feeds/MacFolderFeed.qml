import QtQuick
import Quickshell
import Quickshell.Io

// MacFolderFeed.qml - read-only listing of the Mac's ~/NEXUS_AI_CENTER for the
// Explorer's Mac place. One ssh call per read(sub); no timer, nothing runs
// until the explorer asks. Read-only: the remote side only runs echo, cd, ls,
// head, tr, xargs and stat. Nothing writes on the Mac.
//
// Output: the first line is the marker __OK__ (a missing marker means the Mac
// could not be read), then one line per entry: "Type|bytes|mtime|name" where
// Type is stat's %HT (Directory, Regular File, Symbolic Link). Max 500 entries.
// Timeout: 6 s wrapper around ssh; ConnectTimeout 3 s; BatchMode (no prompts).
Item {
    id: root

    // Emitted once per read with the raw stdout ("" when the read failed).
    signal finished(string sub, string text)

    // Diagnostics: ssh reads started since the feed was created.
    property int reads: 0

    function remoteCommand(sub) {
        var cd = sub === "" ? "" : " && cd -- '" + String(sub).replace(/'/g, "'\\''") + "'"
        return "echo __OK__ && cd \"$HOME/NEXUS_AI_CENTER\"" + cd
            + " && ls -1A | head -n 500 | tr '\\n' '\\0' | xargs -0 stat -f '%HT|%z|%m|%N'"
    }

    function argvFor(sub) {
        return ["timeout", "6", "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "mac", remoteCommand(sub)]
    }

    function read(sub) {
        reads++
        proc.sub = sub
        proc.command = argvFor(sub)
        proc.running = true
    }

    width: 0
    height: 0
    visible: false

    Process {
        id: proc
        property string sub: ""
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.finished(proc.sub, text)
        }
    }
}
