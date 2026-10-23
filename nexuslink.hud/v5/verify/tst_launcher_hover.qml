import QtQuick
import QtTest

// tst_launcher_hover.qml - hover reaction of the live launcher arc (LauncherArc.qml).
//
// Real synthetic pointer events (mouseMove on the window content) into the
// composed DeckView. Asserts:
//   1. the hovered index flips within one event loop turn of the mouse move;
//   2. the bell centre (hoverX) is on the hovered tile at once, not glided in
//      from the parked value (the old -10000 sentinel cost about 120 ms);
//   3. the tile scale reaches 95 percent of its hover target within 110 ms.
// Timing (3) is only meaningful on the GPU backend: run it with
//   QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl DISPLAY=:0 under the render lock.
// Software frames take about 60 ms and make the bound fail for rendering reasons.
TestCase {
    id: test
    name: "LauncherHover"
    when: windowShown
    width: 2560
    height: 1440

    readonly property int idx: 2
    readonly property int reactMs: 110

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

    function tileCentre(tile) {
        return tile.mapToItem(win.contentItem, 32, 32)
    }

    function leaveBand() {
        mouseMove(win.contentItem, 30, 1420)
        wait(900)
    }

    function init() {
        leaveBand()
    }

    function test_flip_within_one_turn() {
        verify(la !== null, "launcher band loaded")
        var tile = la.tileAt(idx)
        verify(tile !== null, "tile " + idx + " exists")
        var c = tileCentre(tile)
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(0)
        compare(la.hoverIndex, idx, "hover index flips within one event loop turn")
    }

    function test_bell_not_glided() {
        var tile = la.tileAt(idx)
        var c = tileCentre(tile)
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(0)
        compare(la.hoverX, la.slotX(idx), "bell centre on the hovered tile at once")
    }

    function test_scale_95_by_110ms() {
        var tile = la.tileAt(idx)
        var c = tileCentre(tile)
        var base = tile.scale
        var t0 = Date.now()
        mouseMove(win.contentItem, Math.round(c.x), Math.round(c.y))
        wait(0)
        verify(la.hoverIndex === idx, "hover flipped before timing starts")
        // Bell peak at the hovered slot (LauncherArc tileScale: 1 + 0.9). Not read
        // from tileScale(), which still sees the parked bell centre on this turn.
        var target = la.slotScale(idx) * 1.9
        var goal = base + 0.95 * (target - base)
        var hit = -1
        while (Date.now() - t0 < 400 && hit < 0) {
            wait(1)
            if (target > base ? tile.scale >= goal : tile.scale <= goal)
                hit = Date.now() - t0
        }
        console.log("LAUNCHER_HOVER 95pct_ms=" + hit + " target=" + target.toFixed(3) + " base=" + base)
        verify(hit >= 0, "tile reached 95 percent of target")
        verify(hit <= reactMs, "95 percent of hover target within " + reactMs + " ms, got " + hit)
    }
}
