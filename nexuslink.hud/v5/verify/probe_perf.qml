import QtQuick
import QtTest

// probe_perf.qml - harness idle cost and hover frame time for the launcher.
//   IDLE: loads the deck at 2560x1440 and does nothing for 8 s (CPU is sampled
//         from outside, on this process, by tools/linux/launcher2-perf.sh).
//   HOVER: hovers the centre tile and records frameSwapped intervals for 2 s.
TestCase {
    id: test
    name: "Perf"
    when: windowShown
    width: 2560
    height: 1440

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true
        Rectangle { anchors.fill: parent; color: "#06080a" }

        property var marks: []
        onFrameSwapped: {
            var t = Date.now()
            if (marks.length > 0)
                intervals.push(t - marks[marks.length - 1])
            marks.push(t)
        }
        property var intervals: []

        Loader {
            id: deckLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("../live/DeckView.qml")
            onLoaded: {
                item.autoTick = true
                item.shown = true
                item.apps = [
                    { id: "hermes", name: "Hermes", glyph: "hermes", launches: 3, running: true },
                    { id: "devin", name: "Devin", glyph: "devin", launches: 8, running: false },
                    { id: "files", name: "Files", glyph: "files", launches: 2, running: false },
                    { id: "terminal", name: "Terminal", glyph: "terminal", launches: 0, running: false },
                    { id: "chromium", name: "Chromium", glyph: "chrome", launches: 0, running: false },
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

    function median(a) {
        var b = a.slice().sort(function (x, y) { return x - y })
        return b.length ? b[Math.floor(b.length / 2)] : -1
    }

    function test_idle_then_hover() {
        wait(2000)          // layout, glyphs, feeds
        win.intervals = []
        var idleFrames0 = win.marks.length
        console.log("PERF_IDLE_START")
        wait(8000)          // sampled from outside
        console.log("PERF_IDLE_END idle_frames=" + (win.marks.length - idleFrames0))
        var t = la.tileAt(2)
        var c = t.mapToItem(win.contentItem, 32, 32)
        win.intervals = []
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(2000)
        var iv = win.intervals
        console.log("PERF_HOVER frames=" + iv.length
                    + " median=" + median(iv) + " max=" + Math.max.apply(null, iv))
        // Sweep during hover, same metric.
        win.intervals = []
        var from = Math.round(la.tileAt(1).mapToItem(win.contentItem, 32, 32).x)
        var to = Math.round(la.tileAt(la.count - 2).mapToItem(win.contentItem, 32, 32).x)
        var y = Math.round(la.tileAt(1).mapToItem(win.contentItem, 32, 32).y)
        var t0 = Date.now()
        var i = 0
        while (Date.now() - t0 < 2000) {
            i++
            mouseMove(win.contentItem, Math.round(from + (to - from) * (i % 40) / 40), y)
            wait(16)
        }
        console.log("PERF_SWEEP frames=" + win.intervals.length
                    + " median=" + median(win.intervals) + " max=" + Math.max.apply(null, win.intervals))
    }
}
