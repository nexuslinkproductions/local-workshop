pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import "../kit"

// IconTile.qml - one launcher glyph, 64 px box, no outline and no box.
// Solid ink glyph from assets/icons/<glyph>.svg, a running dot, and an optional
// ring of tiny dots for a real launch count (one dot per launch, capped at 12).
//
// State in (all driven by LauncherArc, this file holds no timers):
//   running, focused, attention  window state (live feed or the app model)
//   hovered                      the pointer is on this tile
//   launching, launchFade        dock hop window after a click
//   breath                       -1..1 hover breath (-1.2 to +1.2 percent scale,
//                                4 percent brightness, 2.4 s sine from the deck
//                                tick; 0 whenever the tile is not the hovered one)
//   pressVis                     1 at rest, 0.90 at the press dip
// Microanimations (round 7, every one on a bezier, none linear):
//   brightness() at rest the glyph is deliberately quiet: 0.80 opacity with an
//            ice wash (colorize 15 percent of #cfe4ff, 10 percent desaturated),
//            rising to full on hover, focus or running over 220 ms on the in
//            bezier [0.22,1.0,0.36,1.0,1,1]. The wash is one MultiEffect on the
//            glyph's own layer: static at rest, so it caches; only the 220 ms
//            state change re-renders it. No per frame JS.
//   ring()   a coloured ripple per entry: two concentric hairline rings (1 px at
//            any scale), expanding 18 and 34 percent with an 80 ms stagger,
//            fading over 700 ms on the in bezier, azure #5aa9ff at 60 percent
//            with an ice edge, plus a soft wash inside the first ring at 5.5
//            percent. No glow, no boxes.
//   dip()    press: 0.90 in 90 ms, back with a 4 percent overshoot in 320 ms.
Item {
    id: tile

    property var app: ({})
    property int launches: 0
    property real clock: 0
    property bool running: false
    property bool focused: false
    property bool attention: false
    property bool hovered: false
    property bool launching: false
    property real launchFade: 0
    property real breath: 0
    property real pressVis: 1
    property int ringPulse: 0
    // Two rings per ripple, read by the tests.
    readonly property int rippleRingCount: 2
    // Qt warns "Unable to assign [undefined] to QQmlEasing::Type" when a
    // Behavior's inner animation names Easing.BezierSpline inline. Reading the
    // enum from a property is clean and identical.
    readonly property int bezierType: Easing.BezierSpline

    implicitWidth: 64
    implicitHeight: 64
    width: 64
    height: 64

    readonly property string glyph: app && app.glyph ? String(app.glyph) : ""
    readonly property int ringCount: Math.max(0, Math.min(launches, 12))
    // Brightness target: 0.80 at rest, 1.0 while hovered, focused or running.
    // Animated on its own property so the breath multiply below does not fight
    // the Behavior.
    property real brightness: (tile.focused || tile.running || tile.hovered) ? 1.0 : 0.80
    // Ice wash on the glyph at rest, removed over the same 220 ms.
    property real tint: (tile.focused || tile.running || tile.hovered) ? 0.0 : 0.15
    readonly property real glyphOpacity: Math.max(0, Math.min(1,
        tile.brightness * (1 + 0.04 * tile.breath)))
    // Ripple progress of the two rings, read by the tests.
    readonly property real rippleProgressA: ripple.p0
    readonly property real rippleProgressB: ripple.p1

    Behavior on brightness {
        NumberAnimation {
            duration: 220
            easing.type: tile.bezierType
            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
        }
    }
    Behavior on tint {
        NumberAnimation {
            duration: 220
            easing.type: tile.bezierType
            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
        }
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
        layer.enabled: true
        layer.effect: MultiEffect {
            colorization: tile.tint
            colorizationColor: "#cfe4ff"
            saturation: -0.10
            autoPaddingEnabled: false
        }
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

    // ---- hover / press ripple ------------------------------------------------
    // Two hairline rings, colours azure with an ice edge. One pixel at any scale
    // (border widths divide by the tile scale). progress 0 -> 1 per ring, the
    // second ring starting 80 ms after the first.
    Item {
        id: ripple
        anchors.centerIn: parent
        width: 64
        height: 64
        property real p0: 1
        property real p1: 1
        visible: p0 < 0.999 || p1 < 0.999

        // Soft fill inside the first ring only, 5.5 percent, fades with it.
        Rectangle {
            anchors.centerIn: parent
            width: 64 * (1 + 0.18 * ripple.p0)
            height: width
            radius: width / 2
            color: Qt.rgba(0.353, 0.663, 1.0, 0.055 * (1 - ripple.p0))
            visible: ripple.p0 < 0.999
        }

        Repeater {
            model: tile.rippleRingCount
            delegate: Rectangle {
                required property int index
                readonly property real p: index === 0 ? ripple.p0 : ripple.p1
                anchors.centerIn: parent
                width: 64 * (1 + (index === 0 ? 0.18 : 0.34) * p)
                height: width
                radius: width / 2
                color: "transparent"
                visible: p < 0.999
                border.width: 1 / Math.max(0.01, tile.scale)
                border.color: Qt.rgba(0.353, 0.663, 1.0, 0.6 * (1 - p))
                // Ice edge: a colder hairline just outside the azure one.
                Rectangle {
                    anchors.fill: parent
                    radius: parent.radius
                    color: "transparent"
                    border.width: 1 / Math.max(0.01, tile.scale)
                    border.color: Qt.rgba(0.561, 0.847, 0.910, 0.35 * (1 - parent.p))
                }
            }
        }
    }

    SequentialAnimation {
        id: rippleA
        NumberAnimation {
            target: ripple
            property: "p0"
            from: 0
            to: 1
            duration: 700
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
        }
    }
    SequentialAnimation {
        id: rippleB
        PauseAnimation { duration: 80 }
        NumberAnimation {
            target: ripple
            property: "p1"
            from: 0
            to: 1
            duration: 700
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
        }
    }

    function ring() {
        tile.ringPulse++
        ripple.p0 = 0
        ripple.p1 = 1
        rippleA.restart()
        rippleB.restart()
    }

    SequentialAnimation {
        id: pressAnim
        NumberAnimation {
            target: tile
            property: "pressVis"
            to: 0.90
            duration: 90
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.4, 0.0, 0.2, 1.0, 1.0, 1.0]
        }
        NumberAnimation {
            target: tile
            property: "pressVis"
            to: 1.0
            duration: 320
            easing.type: Easing.OutBack
            easing.overshoot: 0.68
        }
    }

    function dip() {
        pressAnim.restart()
    }

    // Running / launching / focused dot: 4 px acid, under the glyph. The
    // opacity breathes 0.55 to 1.0 over 3.2 s from the deck tick (no timer of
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
            return 0.55 + 0.45 * (0.5 + 0.5 * Math.sin(tile.clock * 2 * Math.PI / 3.2))
        }
    }
}
