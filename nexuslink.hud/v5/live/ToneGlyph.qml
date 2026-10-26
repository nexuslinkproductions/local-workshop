import QtQuick
import QtQuick.Effects
import "../kit"
import "AccentMath.js" as Accent

// ToneGlyph.qml - one app glyph in two tones: an ink structure plus ONE accent
// hue, from assets/icons/<glyph>.svg and the two accent layers.
//
// The accent hue is baked into the files at build time (build_icons.py reads
// apps.json), so the run time does no colour work at all: two cached images
// cross fade between the rest tone (55 percent saturation) and the full tone.
// An earlier version colorized a white layer with a MultiEffect per glyph; the
// cost of a second effect per tile showed up as a late first frame in
// tst_corner_controls (opacity still 0.80 one frame after hover) and in
// tst_easing_curves, so the hue moved into the files instead.
//
// Stacking order is accent under, structure over. That is what makes files,
// terminal and YouTube work: their ink detail sits exactly in the accent
// layer's holes.
//
// level (0..1) is the state ramp and the OWNER animates it, so the launcher
// tile and the corner controls each keep their own timing:
//   level 0  rest    accent at 55 percent saturation, structure at 0.80 with a
//                    15 percent ice wash and 10 percent desaturation
//   level 1  active  full accent, structure at 1.0, no wash
//
// baked: the glyph carries its own colours (Google Chrome's four muted hues,
// the Devin Next raster mark). No accent layer, no wash either, only the
// opacity ramp, so those two stay exactly as they look.
Item {
    id: g

    property string glyph: ""
    property string accent: ""
    property bool baked: false
    // 0 rest, 1 active (hover, focus or running). Animated by the owner.
    property real level: 0
    // true while a focus view (a popup, or Find) owns the deck. The FocusDim
    // stage is one layer and its blur one MultiEffect, and an item that carries
    // its own layer.effect cannot be composited inside another layered item on
    // this Qt build: measured 2026-10-26, three of eleven launcher glyphs (and
    // only their structure wash) drew nothing while a popup was open. The wash
    // is invisible under a 26 percent dim and a 10 px blur, so it steps aside
    // instead: no layer, no effect, the plain structure image.
    property bool flat: false
    // SVG raster size in px; the tile renders at 64, the corner controls at 44.
    property int sourcePx: 128
    // Structure opacity at rest and at full level.
    property real restOpacity: 0.80
    // Default accent when the app model has none: Tokens.azure.
    readonly property string fallbackAccent: "#60a5fa"

    readonly property string accentHex: Accent.isHex(g.accent) ? g.accent : g.fallbackAccent
    readonly property color accentFull: Accent.alpha(g.accentHex, 1)
    // The rest tone, for the tile's reports and the tests.
    readonly property color tone: Accent.mix(Accent.muted(g.accentHex, 0.55),
                                             g.accentFull, g.level)
    readonly property real structOpacity: g.restOpacity + (1 - g.restOpacity) * g.level
    readonly property bool ready: accentRestSrc.status === Image.Ready
                                  || structSrc.status === Image.Ready
    readonly property bool accentReady: accentRestSrc.status === Image.Ready
    readonly property string accentSource: !g.baked && g.glyph.length > 0
        ? Qt.resolvedUrl("assets/icons/" + g.glyph + "-accent.svg") : ""
    readonly property string accentRestSource: !g.baked && g.glyph.length > 0
        ? Qt.resolvedUrl("assets/icons/" + g.glyph + "-accent-rest.svg") : ""
    readonly property string structSource: g.glyph.length > 0
        ? Qt.resolvedUrl("assets/icons/" + g.glyph + ".svg") : ""

    implicitWidth: 64
    implicitHeight: 64

    // ---- accent layer, rest tone (under) -----------------------------------
    Image {
        id: accentRestSrc
        anchors.fill: parent
        source: g.accentRestSource
        sourceSize.width: g.sourcePx
        sourceSize.height: g.sourcePx
        fillMode: Image.PreserveAspectFit
        smooth: true
        asynchronous: false
        visible: status === Image.Ready && g.level < 0.999
        opacity: (1 - g.level) * g.structOpacity
    }

    // ---- accent layer, full tone -------------------------------------------
    Image {
        id: accentSrc
        anchors.fill: parent
        source: g.accentSource
        sourceSize.width: g.sourcePx
        sourceSize.height: g.sourcePx
        fillMode: Image.PreserveAspectFit
        smooth: true
        asynchronous: false
        visible: status === Image.Ready && g.level > 0.001
        opacity: g.level * g.structOpacity
    }

    // ---- structure layer (over) --------------------------------------------
    Image {
        id: structSrc
        anchors.fill: parent
        source: g.structSource
        sourceSize.width: g.sourcePx
        sourceSize.height: g.sourcePx
        fillMode: Image.PreserveAspectFit
        smooth: true
        asynchronous: false
        visible: status === Image.Ready
        opacity: g.structOpacity
        layer.enabled: !g.flat
        layer.effect: MultiEffect {
            // The rest wash: 15 percent #cfe4ff and 10 percent desaturated,
            // both gone at level 1. Baked marks get nothing, so their own hues
            // stay their own.
            colorization: g.baked ? 0.0 : 0.15 * (1 - g.level)
            colorizationColor: "#cfe4ff"
            saturation: g.baked ? 0.0 : -0.10 * (1 - g.level)
            autoPaddingEnabled: false
        }
    }
}
