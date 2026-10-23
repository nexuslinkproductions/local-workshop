import QtQuick
import Quickshell
import "v5/live" as Live
import "v5/live/feeds" as Feeds

// PROBE shell: loads the Quickshell-only surface of the v5 deck in a throwaway
// offscreen quickshell so Qt 6 API errors surface BEFORE the install. Each
// surface is instantiated directly, so an error names its file.
ShellRoot {
    id: root

    // whole Quickshell wrapper (feeds + DeckView wiring), the real entry the
    // live shell loads when ~/.config/nexuslink/hud-v5 exists
    Item {
        width: 2560
        height: 1440
        Loader {
            id: deckLoader
            anchors.fill: parent
            source: "v5/live/DeckV5.qml"
            onStatusChanged: console.log("PROBE deck status=" + status)
            onLoaded: console.log("PROBE deck loaded, width=" + item.width + " height=" + item.height)
        }
    }

    Feeds.WindowsFeed {
        id: winFeed
        Component.onCompleted: console.log("PROBE windows stateFor(devin-desktop-next)="
            + JSON.stringify(root.stateFor("devin-desktop-next")))
    }

    Feeds.ExplorerFeeds {
        id: exFeeds
        onSmartListDone: function (k, off, text) {
            console.log("PROBE smartList " + k + " offset=" + off + " bytes=" + text.length)
        }
        onTextDone: function (p, text) { console.log("PROBE text " + p + " bytes=" + text.length) }
        onMetaDone: function (k, text) { console.log("PROBE meta " + k + " = " + text) }
    }

    Live.FileOps {
        id: findOps
        runner: Feeds.FileOpsShell { }
        onDone: function (op, results) { console.log("PROBE fileops " + op + " results=" + JSON.stringify(results)) }
        onFailed: function (op, error) { console.log("PROBE fileops FAILED " + op + " " + error) }
    }

    property string opsRoot: Quickshell.env("HUD_PROBE_OPS")
    function stateFor(cls) {
        return winFeed.stateFor({ cls: cls })
    }

    // a real Hyprland read, then the explorer processes, then one FileOps op
    Timer {
        interval: 3000
        running: true
        repeat: false
        onTriggered: {
            console.log("PROBE windows count=" + winFeed.count)
            exFeeds.smartList([Quickshell.env("HOME")], "recent", 0)
            exFeeds.textRead("/etc/hostname")
            exFeeds.metaMake("probe", "/etc/hostname", "file")
        }
    }
    Timer {
        interval: 6000
        running: true
        repeat: false
        onTriggered: findOps.mkdir(opsRoot, "probe-dir")
    }
    Timer {
        interval: 9000
        running: true
        repeat: false
        onTriggered: console.log("PROBE alive at 9 s, deck=" + (deckLoader.item ? "loaded" : "missing"))
    }
}
