pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// IconTile.qml - one launcher glyph, 64 px box, no outline and no box.
// Solid ink glyph from assets/icons/<glyph>.svg, a running dot, and an optional
// ring of tiny dots for a real launch count (one dot per launch, capped at 12).
//
// State in (all driven by LauncherArc, this file holds no timers):
//   running, focused, attention  window state (live feed or the app model)
//   launching, launchFade        dock hop window after a click
//   breath                       -1..1 hover breath (-1.2 to +1.2 percent scale,
//                                4 percent brightness, 2.4 s sine from the deck
//                                tick; 0 whenever the tile is not the hovered one)
//   pressVis                     1 at rest, 0.90 at the press dip
// Microanimations:
//   ring()   one hairline ice ring, 1 px, no glow and no fill, expanding from
//            the tile edge by 14 percent while fading out over 520 ms OutQuad.
//            Once per call; the launcher calls it on hover entry and on press.
//   dip()    press: 0.90 in 70 ms OutQuad, back with a small OutBack overshoot
//            in 260 ms.
Item {
    id: tile

    property var app: ({})
    property int launches: 0
    property real clock: 0
    property bool running: false
    property bool focused: false
    property bool attention: false
    property bool launching: false
    property real launchFade: 0
    property real breath: 0
    property real pressVis: 1
    property int ringPulse: 0

    implicitWidth: 64
    implicitHeight: 64
    width: 64
    height: 64

    readonly property string glyph: app && app.glyph ? String(app.glyph) : ""
    readonly property int ringCount: Math.max(0, Math.min(launches, 12))
    // Idle 0.82 (s10 sheet), brighter while running, full while focused, and
    // +/-4 percent on the hover breath. Opacity over the dark field is the only
    // brightness lever without an effect layer, which is deliberately not used.
    readonly property real glyphOpacity: {
        var base = tile.focused ? 1.0 : (tile.running ? 0.95 : 0.82)
        return Math.max(0, Math.min(1, base * (1 + 0.04 * tile.breath)))
    }

    // Launch-count ring: small ink dots, one per real launch, max 12.
    Repeater {
        model: tile.ringCount
        delegate: Rectangle {
            required property int index
            width: 3.4
            height: 3.4
            radius: 1.7
            color: Tokens.ink
            opacity: 0.62
            x: 32 + 37 * Math.cos((-90 + 360 * index / tile.ringCount) * Math.PI / 180) - width / 2
            y: 32 + 37 * Math.sin((-90 + 360 * index / tile.ringCount) * Math.PI / 180) - height / 2
        }
    }

    Image {
        id: glyphImage
        anchors.fill: parent
        source: tile.glyph.length > 0 ? Qt.resolvedUrl("assets/icons/" + tile.glyph + ".svg") : ""
        sourceSize.width: 128
        sourceSize.height: 128
        fillMode: Image.PreserveAspectFit
        smooth: true
        asynchronous: false
        visible: status === Image.Ready
        opacity: tile.glyphOpacity
    }

    // Neutral fallback: a missing glyph (empty name, or an asset that does not
    // load) draws one soft ink dot, never a box and never a binding error.
    Rectangle {
        visible: !glyphImage.visible
        width: 18
        height: 18
        radius: 9
        color: Tokens.ink
        opacity: 0.3
        anchors.centerIn: parent
    }

    // Hairline hover/press ring. One pixel at any scale (border width is divided
    // by the item scale), ice white, no glow, no fill.
    Rectangle {
        id: ringItem
        property real ringProgress: 1
        visible: ringItem.ringProgress < 0.999
        width: 64
        height: 64
        radius: 32
        anchors.centerIn: parent
        color: "transparent"
        border.color: Tokens.ice
        border.width: 1 / Math.max(0.01, ringItem.scale)
        opacity: 0.9 * (1 - ringItem.ringProgress)
        scale: 1 + 0.14 * ringItem.ringProgress
    }

    SequentialAnimation {
        id: ringAnim
        NumberAnimation {
            target: ringItem
            property: "ringProgress"
            from: 0
            to: 1
            duration: 520
            easing.type: Easing.OutQuad
        }
        ScriptAction { script: ringItem.ringProgress = 1 }
    }

    function ring() {
        tile.ringPulse++
        ringAnim.restart()
    }

    SequentialAnimation {
        id: pressAnim
        NumberAnimation {
            target: tile
            property: "pressVis"
            to: 0.90
            duration: 70
            easing.type: Easing.OutQuad
        }
        NumberAnimation {
            target: tile
            property: "pressVis"
            to: 1.0
            duration: 260
            easing.type: Easing.OutBack
            easing.overshoot: 1.6
        }
    }

    function dip() {
        pressAnim.restart()
    }

    // Running / launching / focused dot: 4 px acid, under the glyph. The
    // opacity breathes 0.55 to 1.0 over 2.8 s from the deck tick (no timer of
    // its own); focused is solid, attention is amber.
    Rectangle {
        visible: tile.running || tile.launching
        width: 4
        height: 4
        radius: 2
        color: tile.attention ? Tokens.amber : Tokens.acid
        x: 30
        y: 58
        opacity: {
            if (tile.launching)
                return tile.launchFade
            if (tile.focused)
                return 1
            return 0.55 + 0.45 * (0.5 + 0.5 * Math.sin(tile.clock * 2 * Math.PI / 2.8))
        }
    }
}
