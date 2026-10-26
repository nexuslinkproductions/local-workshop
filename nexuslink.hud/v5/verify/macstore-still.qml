pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import "../kit"
import "../live"

// macstore-still.qml - 1:1 stills of the MAC and STORAGE popups for the visual
// gate (card t_9a46cf68). Both are the real components at their real size
// (1100 x 760) over the deck field colour, with the card's fixtures.
//
//   OUTDIR is substituted by tools/mac/film-macstore.sh.
//
// The runner below is the fake storage-utils and the fake maclink.sh mem, in JS:
// no Process, no Quickshell, so the same scene runs on macOS.
TestCase {
    id: test
    name: "MacStoreStill"
    when: windowShown

    readonly property string outDir: "OUTDIR"

    property var macFeed: ({})
    property var statusFeed: ({})
    property var bigFeed: ({})
    // the deck's tick, so the panel's clock moves like it does live
    property real stillTick: 0
    Timer { interval: 200; repeat: true; running: true; onTriggered: test.stillTick++ }

    readonly property var deckDisks: [
        { "label": "ROOT", "fs": "btrfs", "mount": "/", "usedPct": 41.2,
          "sizeBytes": 1.0e12, "usedBytes": 4.12e11, "freeBytes": 5.88e11 },
        { "label": "T7", "fs": "exfat", "mount": "/run/media/nexuslink/T7", "usedPct": 81,
          "sizeBytes": 1.0e12, "usedBytes": 8.1e11, "freeBytes": 1.9e11 },
        { "label": "KINGSTON", "fs": "ntfs3", "mount": "/run/media/nexuslink/KINGSTON", "usedPct": 72,
          "sizeBytes": 1.0e12, "usedBytes": 7.2e11, "freeBytes": 2.8e11 }
    ]

    function loadJson(path) {
        var xhr = new XMLHttpRequest()
        try {
            xhr.open("GET", path, false)
            xhr.send()
        } catch (e) {
            return null
        }
        try {
            return JSON.parse(xhr.responseText)
        } catch (e) {
            return null
        }
    }

    function fakeRunner(argv, cb) {
        if (!cb)
            return
        var verb = argv.length > 1 ? String(argv[1]) : ""
        var action = argv.length > 2 ? String(argv[2]) : ""
        if (verb === "mem")
            cb(0, JSON.stringify({ "ts": Date.now() / 1000,
                                   "mem": test.macFeed.mac.mem, "disk": test.macFeed.mac.disk }))
        else if (verb === "status")
            cb(0, JSON.stringify(test.statusFeed))
        else if (verb === "big")
            cb(0, JSON.stringify(test.bigFeed))
        else if (verb === "plan") {
            var f = { "caches": 1200000000, "trash": 340000000, "journal": 800000000,
                      "uv": 18400000000, "scratch24h": 5100000000 }
            cb(0, JSON.stringify({ "action": action, "freeB": f[action] || 0, "paths": [] }))
        } else if (verb === "run")
            cb(0, JSON.stringify({ "action": action, "freedB": 1180000000, "ok": true, "error": "" }))
        else
            cb(2, "")
    }

    function grab(name, w, h) {
        var got = null
        win.contentItem.grabToImage(function (res) { got = res }, Qt.size(w, h))
        var deadline = Date.now() + 5000
        while (got === null && Date.now() < deadline)
            wait(10)
        if (got === null) {
            console.log("STILL grab failed for " + name)
            return false
        }
        got.saveToFile((test.outDir + "/" + name + ".png").replace("file://", ""))
        console.log("STILL saved " + test.outDir + "/" + name + ".png " + w + "x" + h)
        return true
    }

    function test_stills() {
        var f = test.loadJson("fixtures/maclink.json")
        test.statusFeed = test.loadJson("fixtures/storage-status.json")
        test.bigFeed = test.loadJson("fixtures/storage-big.json")
        verify(f && f.rtt_ms, "mac fixture missing")
        verify(test.statusFeed && test.statusFeed.mem, "status fixture missing")
        // A frozen fixture reads as old the moment it is written, and a mutated
        // object does not notify the panel: stamp a copy, then hand it over.
        f.ts = Date.now() / 1000
        test.macFeed = f

        var dl = Date.now() + 4000
        while (!win.visible && Date.now() < dl)
            wait(20)
        wait(300)
        test.grab("mac-popup-1to1", win.width, win.height)

        macPanel.visible = false
        storePanel.disks = test.deckDisks
        storePanel.visible = true
        wait(600)
        test.grab("storage-popup-1to1", win.width, win.height)

        storePanel.analyzeButtonRef.press()
        wait(300)
        test.grab("storage-popup-analyze", win.width, win.height)
        storePanel.visible = false
        macPanel.visible = true
        wait(100)
    }

    Window {
        id: win
        width: 1140
        height: 800
        visible: true
        color: "#06080a"

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }

        Rectangle { anchors.fill: parent; color: "#06080a" }

        MacExpanded {
            id: macPanel
            x: 20
            y: 20
            link: test.macFeed
            tick: test.stillTick
            runner: test.fakeRunner
            memCommand: "maclink.sh"
        }

        StorageExpanded {
            id: storePanel
            x: 20
            y: 20
            visible: false
            disks: []
            runner: test.fakeRunner
        }
    }
}
