import QtQuick
import QtTest

// filmstrip_launcher2.qml - harness stills for the round 6 launcher.
// Grabs the launcher band (1380 x 120, 100 percent) at fixed times after a
// hover entry, and five frames of a pointer sweep, into OUTDIR.
// OUTDIR is substituted by tools/linux/launcher2-film.sh.
TestCase {
    id: test
    name: "Filmstrip"
    when: windowShown
    width: 2560
    height: 1440

    readonly property string outDir: "OUTDIR"

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true
        Rectangle { anchors.fill: parent; color: "#06080a" }
        Loader {
            id: deckLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.autoTick = true
                item.shown = true
                item.apps = [
                    { id: "hermes", name: "Hermes", glyph: "hermes", launches: 3, running: true },
                    { id: "devin", name: "Devin", glyph: "devin", launches: 8, running: true },
                    { id: "files", name: "Files", glyph: "files", launches: 2, running: false },
                    { id: "terminal", name: "Terminal", glyph: "terminal", launches: 0, running: false },
                    { id: "chromium", name: "Chromium", glyph: "chrome", launches: 0, running: true },
                    { id: "discord", name: "Discord", glyph: "discord", launches: 3, running: false },
                    { id: "x", name: "X", glyph: "x", launches: 0, running: false },
                    { id: "youtube", name: "YouTube", glyph: "youtube", launches: 0, running: false },
                    { id: "whatsapp", name: "WhatsApp", glyph: "whatsapp", launches: 0, running: false },
                    { id: "obs", name: "OBS Studio", glyph: "obs", launches: 1, running: false },
                    { id: "arc-raiders", name: "ARC Raiders", glyph: "arc-raiders", launches: 0, running: false }
                ]
            }
        }
    }

    readonly property var la: deckLoader.item ? deckLoader.item.launcherBand : null

    function grab(name) {
        var got = null
        deckLoader.item.grabToImage(function (res) { got = res }, Qt.size(2560, 1440))
        var deadline = Date.now() + 3000
        while (got === null && Date.now() < deadline)
            wait(10)
        if (got === null) {
            console.log("FILM grab failed " + name)
            return
        }
        got.saveToFile(outDir + "/" + name + ".png")
        console.log("FILM " + name)
    }

    function centreOf(i) {
        var t = la.tileAt(i)
        return t.mapToItem(win.contentItem, 32, 32)
    }

    function test_filmstrip() {
        // rest
        mouseMove(win.contentItem, 30, 1420)
        wait(500)
        grab("rest")

        // hover entry on slot 2, frames at 0 / 40 / 80 / 120 / 200 / 400 ms
        var c = centreOf(2)
        var t0 = Date.now()
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        var marks = [0, 40, 80, 120, 200, 400]
        for (var i = 0; i < marks.length; i++) {
            while (Date.now() - t0 < marks[i])
                wait(2)
            grab("t" + ("00" + marks[i]).slice(-3))
        }

        // press
        var c2 = centreOf(2)
        mousePress(win.contentItem, Math.round(c2.x), Math.round(c2.y), Qt.LeftButton)
        wait(70)
        grab("press")
        mouseRelease(win.contentItem, Math.round(c2.x), Math.round(c2.y), Qt.LeftButton)
        wait(120)
        grab("hop120")
        wait(100)
        grab("hop220")

        // pointer sweep: five positions across the row
        mouseMove(win.contentItem, 30, 1420)
        wait(700)
        var y = Math.round(centreOf(1).y)
        var from = Math.round(centreOf(1).x)
        var to = Math.round(centreOf(la.count - 2).x)
        for (var s = 0; s < 5; s++) {
            var x = from + (to - from) * s / 4
            mouseMove(win.contentItem, Math.round(x), y)
            wait(220)
            grab("sweep" + s)
        }
    }
}
