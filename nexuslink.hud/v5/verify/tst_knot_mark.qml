import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_knot_mark.qml - the M1 mark-sampled dust knot (live/KnotSwarm.qml and the
// asset tools/knot-m1/build_points_m1.py writes).
//
// Gates:
//   1. the point asset loads and the QML layout constants agree with
//      shaders/knot-m1.meta.json (no silent drift between builder, asset, shader)
//   2. the dot count is the baked count, inside the M1 range, and the asset holds
//      no more texels than the dots plus padding
//   3. the dots decode out of the asset to a centred bounding box (the mark sits
//      on the canvas centroid, so the deck's placement maths is unchanged)
//   4. game mode (kit GameMode, pause_heavy) stops the knot animation and hides
//      it, and resume brings both back
//
// The geometry is read back from the PNG through a Canvas, so a wrong encode in
// the builder fails here, not only in the pixel measurement.
//
// Run: tools/mac/run-qml-tests.sh tst_knot_mark
TestCase {
    id: test
    name: "KnotMark"
    when: windowShown
    width: 1200
    height: 1200

    readonly property string flagOn: JSON.stringify({
        "gaming": true,
        "pause_heavy": true,
        "since": "2026-10-24T00:00:00Z",
        "updated_at": "2026-10-24T00:00:00Z",
        "class": "ArcRaiders"
    })
    readonly property string flagOff: JSON.stringify({
        "gaming": false,
        "pause_heavy": false,
        "since": null,
        "updated_at": "2026-10-24T00:00:00Z",
        "class": ""
    })
    // a clock the flag is fresh against, so the suite never depends on wall time
    readonly property real t0: 1792800000000

    property var meta: null
    // decoded geometry, filled by test_03
    property var geom: null

    function loadJson(url) {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", url, false)
        xhr.send()
        return JSON.parse(xhr.responseText)
    }

    // the bare knot, the deck's copy, and a pixel reader for the asset
    Window {
        id: win
        width: 1200
        height: 1200
        visible: true
        color: "#04070f"

        KnotSwarm {
            id: knot
            anchors.fill: parent
            width: 1200
            height: 1200
            knotPx: 1000
            t: 3.25
            running: true
        }

        Image {
            id: pointImg
            // decoded off screen, the Canvas below is the only consumer
            width: 2048
            height: 106
            sourceSize.width: 2048
            sourceSize.height: 106
            source: Qt.resolvedUrl("../live/shaders/knot-m1.png")
            visible: false
            asynchronous: false
            cache: false
        }

        Canvas {
            id: reader
            width: 2048
            height: 106
            visible: false
            contextType: "2d"

            onPaint: {
                var ctx = getContext("2d")
                ctx.imageSmoothingEnabled = false
                ctx.clearRect(0, 0, width, height)
                if (pointImg.status !== Image.Ready)
                    return
                // no source rect and no dest rect: 1:1, no resampling
                ctx.drawImage(pointImg, 0, 0)
                var d = ctx.getImageData(0, 0, width, height).data
                var stride = knot.texelStride
                var n = knot.pointCount
                var x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9, sx = 0, sy = 0
                var bad = 0
                var zero = 0
                var first = []
                for (var i = 0; i < n; i++) {
                    var b = i * stride * 4
                    var x = (d[b] * 256 + d[b + 1]) / 65535.0 * 1200.0
                    var y = (d[b + 2] * 256 + d[b + 4]) / 65535.0 * 1200.0
                    var rad = d[b + 5] / 255.0 * 2.0
                    if (!(x > 0) || !(y > 0) || x > 1200 || y > 1200) {
                        bad += 1
                        if (first.length < 4)
                            first.push(i + ":" + x.toFixed(1) + "," + y.toFixed(1)
                                       + " b" + b)
                    }
                    if (rad <= 0.0)
                        zero += 1
                    x0 = Math.min(x0, x)
                    x1 = Math.max(x1, x)
                    y0 = Math.min(y0, y)
                    y1 = Math.max(y1, y)
                    sx += x
                    sy += y
                }
                test.geom = {
                    "x0": x0, "x1": x1, "y0": y0, "y1": y1,
                    "cx": sx / n, "cy": sy / n,
                    "h": y1 - y0, "w": x1 - x0,
                    "bad": bad, "zero": zero, "n": n, "first": first
                }
            }
        }
    }

    // the deck, for the game mode gate
    Loader {
        id: deckLoader
        width: 2560
        height: 1440
        source: Qt.resolvedUrl("../live/DeckView.qml")
        onLoaded: {
            item.autoTick = true
            item.shown = true
            item.crew = ({})
        }
    }

    readonly property var deck: deckLoader.item

    function init() {
        GameMode.reset()
        if (deck) {
            deck.view = ""
            deck.findOpen = false
            deck.shown = true
        }
        wait(50)
    }

    // ---- 1. the asset and the constants ----------------------------------
    function test_01_asset_loads() {
        test.meta = loadJson(Qt.resolvedUrl("../live/shaders/knot-m1.meta.json"))
        verify(test.meta !== null, "meta.json parsed")
        tryVerify(function () { return pointImg.status === Image.Ready }, 5000,
                  "point asset loads")
        compare(pointImg.width, 2048, "asset width")
        compare(pointImg.height, 106, "asset rows")
        compare(knot.texWidth, test.meta.tex_width, "QML texWidth == meta")
        compare(knot.texRows, test.meta.tex_rows, "QML texRows == meta")
        compare(knot.texelStride, test.meta.texel_stride, "QML stride == meta")
        compare(knot.pointCount, test.meta.dots, "QML pointCount == meta dots")
        compare(test.meta.variant, "levelled", "the levelled variant is shipped")
        console.log("KNOTMARK asset ok, dots " + knot.pointCount)
    }

    // ---- 2. the dot count ------------------------------------------------
    function test_02_dot_count_in_range() {
        verify(knot.pointCount >= 50000 && knot.pointCount <= 58000,
               "dots in the M1 range, " + knot.pointCount)
        var texels = knot.texWidth * knot.texRows
        var capacity = Math.floor(texels / knot.texelStride)
        verify(capacity >= knot.pointCount, "asset holds every dot, " + capacity)
        verify(capacity - knot.pointCount < 512, "no unexplained padding, "
               + (capacity - knot.pointCount) + " texel slots spare")
        compare(knot.sliceCount, Math.ceil(knot.pointCount / 16000),
               "slabs of the 16 bit index limit")
        verify(knot.sliceSize * 2 * 2 + 2 <= 65535, "one slice fits 16 bit indices")
        console.log("KNOTMARK count ok, capacity " + capacity + " slices " + knot.sliceCount)
    }

    // ---- 3. the geometry decodes to a centred mark -----------------------
    // Qt copies the source image into the canvas context asynchronously: the
    // first paint after Image.Ready can still draw nothing (all zero texels,
    // seen here), so paint until the decode carries the first dot.
    function decodeAsset() {
        for (var k = 0; k < 20; k++) {
            test.geom = null
            reader.requestPaint()
            wait(50)
            if (test.geom && test.geom.x1 > 1)
                return true
        }
        return false
    }

    function test_03_geometry_centred() {
        verify(decodeAsset(), "asset decoded into the canvas")
        var g = test.geom
        compare(g.n, knot.pointCount, "decoded dot count")
        compare(g.bad, 0, "every dot decodes inside the canvas, first bad "
                + JSON.stringify(g.first))
        // the mark is 1000 px tall in the 1200 canvas, centred on its centroid
        verify(Math.abs(g.cy - 600) < 4, "dot centroid y centred, " + g.cy.toFixed(2))
        verify(Math.abs(g.cx - 600) < 4, "dot centroid x centred, " + g.cx.toFixed(2))
        verify(g.h > 990 && g.h < 1010, "mark height 1000 px, " + g.h.toFixed(1))
        verify(g.w > 950 && g.w < 1000, "mark width inside range, " + g.w.toFixed(1))
        var cm = knot.texelStride * 4
        verify(cm === 16, "the shader reads 4 texels per dot")
        console.log("KNOTMARK geometry ok, h " + g.h.toFixed(1) + " centroid "
                    + g.cx.toFixed(2) + "," + g.cy.toFixed(2))
    }

    // ---- 4. game mode pause stops and hides the knot ---------------------
    function test_04_pause_stops_animation() {
        verify(deck !== null, "deck loaded")
        compare(deck.live, true, "live while no game runs")
        verify(deck.knotSwarmItem.running, "knot running while live")
        verify(deck.knotSwarmItem.t > 0, "the deck clock drives the knot")
        var before = deck.knotSwarmItem.t

        GameMode.apply(test.flagOn, test.t0)
        wait(120)
        compare(GameMode.paused, true, "flag pauses")
        compare(deck.live, false, "deck not live while paused")
        compare(deck.knotSwarmItem.running, false, "knot stopped while paused")
        // no slice may stay visible: hidden, not just frozen
        for (var i = 0; i < deck.knotSwarmItem.children.length; i++) {
            var c = deck.knotSwarmItem.children[i]
            if (c.vertexShader !== undefined)
                compare(c.visible, false, "slice " + i + " hidden while paused")
        }
        var frozen = deck.knotSwarmItem.t
        wait(300)
        compare(deck.knotSwarmItem.t, frozen, "the knot clock is frozen while paused")

        GameMode.apply(test.flagOff, test.t0)
        wait(120)
        compare(deck.knotSwarmItem.running, true, "knot back after resume")
        verify(deck.tick > before, "the deck clock advances again")
        console.log("KNOTMARK pause ok, frozen at " + frozen.toFixed(2) + " s")
    }
}
