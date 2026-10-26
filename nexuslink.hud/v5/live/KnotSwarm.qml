pragma ComponentBehavior: Bound
import QtQuick

// KnotSwarm: the knot as the logo's own sampled dust (M1 "mark-sampled dust",
// LEVELLED, picked by Marcel from hud-candidates/knot-r4/sheet.jpg top middle).
//
// The mark is ground truth: every dot is sampled inside the strokes of the
// 4096 px raster of the untouched logo, on a jittered hex lattice, with size
// and luma from the signed distance field. Nothing here shapes the mark, only
// how it is lit can change. The lever that writes the asset is
// tools/knot-m1/build_points_m1.py; the two motion terms are at the top of
// shaders/knot.vert.
//
// Portable component: imports QtQuick only, reads its data through
// Qt.resolvedUrl (copy the whole folder anywhere), no Timer, no Canvas, no per
// frame JS, no kit or Tokens, no Quickshell.
//
// Interface (keep these names, DeckView and verify/knot.qml use them):
//   t            real, seconds, written by the deck at 24 to 30 Hz (the only clock)
//   running      bool, false hides the effect and costs nothing (default true).
//                DeckView feeds it root.live, so a fullscreen game (kit
//                GameMode, pause_heavy) stops the knot and hides it.
//   knotPx       real, height of the mark in px (default 540)
//   width        real, item size, the mark is centred in it (default 700)
//   height       real, item size (default 700)
//   pointsSource url, the point asset (default shaders/knot-m1.png: 2048 x 106
//                RGB, 4 texels per dot, 54068 dots, nearest, no mipmap; the
//                counts below and knot-m1.meta.json must agree)
//   pointCount   int, read only, 54068
//
// Mesh: one GridMesh of 2 x sliceSize columns per slice. A single GridMesh of
// all 54068 dots would need 108138 vertices, above the 65535 limit of the 16
// bit index buffer, so the dots are drawn in slices of at most 16000 (a
// Repeater of ShaderEffect items, each with uOffset = first dot of the slice).
// That is four draw calls of one program: Qt Quick's ShaderEffect has no
// instancing, so this is the fewest a mesh path can do.
Item {
    id: root

    // seconds, written by the deck
    property real t: 0
    // when false the shader is hidden and costs nothing
    property bool running: true
    // height of the mark in pixels
    property real knotPx: 540
    // point data, see the header. A scene may swap the whole point set here.
    property url pointsSource: Qt.resolvedUrl("shaders/knot-m1.png")

    readonly property int pointCount: 54068
    // texture layout, keep in sync with the constants at the top of
    // shaders/knot.vert and with shaders/knot-m1.meta.json
    readonly property int texelStride: 4
    readonly property int texRows: 106
    readonly property int texWidth: 2048

    // slices of at most 16000 dots each (vertex limit of one GridMesh)
    readonly property int sliceCount: Math.ceil(pointCount / 16000)
    readonly property int sliceSize: Math.ceil(pointCount / sliceCount)

    width: 700
    height: 700

    // point data, one dot per 4 texels, see shaders/knot.vert for the fields
    Image {
        id: points
        width: root.texWidth
        height: root.texRows
        smooth: false
        mipmap: false
        cache: true
        sourceSize.width: root.texWidth
        sourceSize.height: root.texRows
        source: root.pointsSource
        asynchronous: false
    }

    // static data, so the source renders once (live: false) and never again.
    // That one-shot capture is the knot's weak point: a layer texture released
    // while the surface is unmapped (occlusion pause, game mode) or purged by
    // the driver comes back BLANK, and a blank point texture makes every dot's
    // radius 0 (knot.vert reads radius and luma from the asset), so the whole
    // knot disappears while the rest of the deck keeps painting. Nothing
    // re-renders it on its own, so refreshPoints() is the only way back.
    // Measured live 2026-10-26: DP-2 knot box 0 lit px, every other widget
    // lit and animating, no Qt warning in the journal.
    ShaderEffectSource {
        id: pointTexture
        sourceItem: points
        hideSource: true
        visible: false
        live: false
        recursive: false
        smooth: false
        mipmap: false
        width: root.texWidth
        height: root.texRows
        textureSize: Qt.size(root.texWidth, root.texRows)
    }

    // Re-grab the point texture. Called by DeckView on a remap, on a resume and
    // by its 10 s heal; grabbing it needs no state, it just re-renders the
    // 2048 x 106 asset into a fresh texture.
    function refreshPoints() {
        pointTexture.scheduleUpdate()
        root.pointsGrabs++
    }

    // Evidence for the remap gate (tst_knot_remap.qml): counts every re-grab
    // this item asked for. The deck starts at 1 from the load-time grab.
    property int pointsGrabs: 0

    // The shader time is wrapped to the common period of the two motion terms:
    // breath 5.5 s, sweep 30 s, so 330 s. `t` itself grows with the wall clock
    // and the uniform is a float32; at 6 h the phase is still exact (measured),
    // at 11.5 days the sweep has drifted 4.7 percent of the lit area, and it
    // only gets worse. Wrapping makes the phase exact forever.
    readonly property real timeWrap: 330
    readonly property real tw: t - Math.floor(t / timeWrap) * timeWrap

    Component.onCompleted: root.refreshPoints()

    Repeater {
        model: root.sliceCount

        ShaderEffect {
            required property int index
            anchors.fill: parent
            visible: root.running
            blending: true

            vertexShader: Qt.resolvedUrl("shaders/knot.vert.qsb")
            fragmentShader: Qt.resolvedUrl("shaders/knot.frag.qsb")

            mesh: GridMesh {
                resolution: Qt.size(root.sliceSize * 2, 1)
            }

            property Item src: pointTexture
            // dots in this slice, and the index of its first dot
            property real uN: root.sliceSize
            property real uOffset: index * root.sliceSize
            property real uWidth: root.texWidth
            property real uRows: root.texRows
            property real t: root.tw
            property real knotPx: root.knotPx
            property real uW: root.width
            property real uH: root.height
        }
    }
}
