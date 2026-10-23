import QtQuick
import QtTest

// filmstrip_launcher3.qml - harness stills for the round 7 launcher.
// Full deck grab (the band alone is transparent, so the deck composite is the
// honest frame) at fixed times after a hover entry (0/40/80/160/260/400 ms) and
// after a leave (0/140/300/480 ms, the hold then the 480 ms return ramp), plus
// a 100 percent crop of the band around the hovered tile at peak.
// OUTDIR is substituted by tools/linux/launcher3-film.sh.
TestCase {
    id: test
    name: "Filmstrip"
    when: windowShown
    width: 2560
    height: 1440

    readonly property string outDir: "OUTDIR"
    readonly property int idx: 2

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

    // 100 percent band grab (1380 x 120, no scaling), cropped to the hovered
    // tile afterwards by the film script. grabToImage takes no offset in Qt 6,
    // so grabbing the band itself is the way to get unscaled pixels.
    function grabCrop(name) {
        var got = null
        la.grabToImage(function (res) { got = res }, Qt.size(1380, 120))
        var deadline = Date.now() + 3000
        while (got === null && Date.now() < deadline)
            wait(10)
        if (got === null) {
            console.log("FILM crop failed " + name)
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
        mouseMove(win.contentItem, 30, 1420)
        wait(600)
        grab("rest")

        var c = centreOf(idx)
        var t0 = Date.now()
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        var marks = [0, 40, 80, 160, 260, 400]
        for (var i = 0; i < marks.length; i++) {
            while (Date.now() - t0 < marks[i])
                wait(2)
            grab("in" + ("00" + marks[i]).slice(-3))
        }
        // 100 percent crop of the hovered tile at peak
        grabCrop("peak_crop")

        // leave: hold 140 ms, then the 480 ms return ramp
        var c2 = centreOf(idx)
        var t1 = Date.now()
        mouseMove(win.contentItem, 30, 1420)
        var out = [0, 140, 300, 480]
        for (var j = 0; j < out.length; j++) {
            while (Date.now() - t1 < out[j])
                wait(2)
            grab("out" + ("00" + out[j]).slice(-3))
        }
        wait(600)
        grab("rest_after")
    }
}
