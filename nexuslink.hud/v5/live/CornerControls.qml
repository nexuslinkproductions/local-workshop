import QtQuick
import QtQuick.Shapes
import "../kit"

// CornerControls.qml - the two bottom-corner control clusters of the approved
// s10 mockup (hud-candidates/comp-r1/s10/src/build_s10.py:98-102, boxes in
// s10-spacing.json corners_l / corners_r).
//
//   left  y 1290, x 96  chief (waveform in a ring)   x 172 all apps (3 x 3 dots)
//   right y 1288, x 2268 capture  x 2344 OCR  x 2420 power
//
// Each is a 44 px glyph at 0.8 ice, rising to 1.0 on hover, one 16 px label
// above it, no boxes. Press: 90 ms dip then a spring back with 4 percent
// overshoot, plus a soft hairline ripple. The power glyph is destructive, so it
// arms a ring that fills over 600 ms and only fires when the hold completes.
//
// Pure QtQuick: no Quickshell import. The argv runner is injected (DeckV5
// passes Quickshell.execDetached), so the offline harness records calls.
Item {
    id: root
    width: 2560
    height: 1440

    property bool shown: true
    // Injected argv runner. DeckV5 wires Quickshell.execDetached.
    property var run: function (argv) { }

    // No shell-side chief toggle exists yet: the button emits, the wrapper logs.
    signal chiefRequested()

    component Ctl: Item {
        id: ctl
        width: 44
        height: 44

        property string glyph: ""
        property string label: ""
        // hold to confirm instead of one click (destructive actions)
        property bool hold: false
        // 0 to 1, fills while the pointer holds
        property real holdP: 0
        // hover amount: 0 rest, 1 hover. One frame after the pointer enters the
        // binding below has already moved it, the Behavior only shapes the look.
        property real hoverT: (area.containsMouse && ctl.enabled) ? 1 : 0
        readonly property bool hovered: area.containsMouse
        readonly property real glyphOpacity: 0.8 + 0.2 * ctl.hoverT

        signal fired()

        function fire() {
            ctl.fired()
        }

        Behavior on hoverT {
            NumberAnimation {
                // in 240 ms [0.22,1,0.36,1], out 420 ms [0.4,0,0.2,1]
                duration: ctl.hovered ? 240 : 420
                easing.type: Easing.BezierSpline
                easing.bezierCurve: ctl.hovered ? [0.22, 1, 0.36, 1, 1, 1] : [0.4, 0, 0.2, 1, 1, 1]
            }
        }

        Image {
            id: img
            anchors.fill: parent
            source: ctl.glyph.length > 0 ? Qt.resolvedUrl("assets/icons/" + ctl.glyph + ".svg") : ""
            sourceSize.width: 176
            sourceSize.height: 176
            fillMode: Image.PreserveAspectFit
            smooth: true
            asynchronous: false
            opacity: ctl.glyphOpacity
        }

        // One 16 px label, fades in 180 ms, never a box.
        Text {
            id: cap
            width: 180
            x: 22 - width / 2
            y: -22
            text: ctl.hold && area.pressed ? "hold to confirm" : ctl.label
            color: Tokens.textLabel
            opacity: ctl.hoverT
            horizontalAlignment: Text.AlignHCenter
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.sizeCaption
            font.weight: Tokens.weightMedium
            Behavior on opacity {
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.22, 1, 0.36, 1, 1, 1]
                }
            }
        }

        // Soft hairline ripple on press: no fill, no glow.
        Rectangle {
            id: ripple
            anchors.centerIn: parent
            width: 44
            height: 44
            radius: 22
            color: "transparent"
            border.color: Tokens.ice
            border.width: 1
            opacity: 0
            scale: 0.5
        }

        // Confirm ring: fills over the 600 ms hold, destroys on an early release.
        Shape {
            id: ring
            width: 52
            height: 52
            anchors.centerIn: parent
            visible: ctl.holdP > 0.001
            ShapePath {
                strokeColor: Tokens.ice
                strokeWidth: 2
                fillColor: "transparent"
                capStyle: ShapePath.FlatCap
                PathAngleArc {
                    centerX: 26
                    centerY: 26
                    radiusX: 24
                    radiusY: 24
                    startAngle: -90
                    sweepAngle: 360 * ctl.holdP
                }
            }
        }

        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            preventStealing: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (!ctl.hold) ctl.fire()
            onPressedChanged: {
                if (ctl.hold) {
                    if (pressed) {
                        ctl.holdP = 0
                        holdFill.start()
                    } else {
                        holdFill.stop()
                        holdBack.start()
                    }
                }
                if (pressed)
                    dip.restart()
            }
        }

        // press: 90 ms dip, then 300 ms spring back at 4 percent overshoot
        SequentialAnimation {
            id: dip
            NumberAnimation {
                target: ctl
                property: "scale"
                to: 0.96
                duration: 90
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.4, 0, 0.7, 0.2, 1, 1]
            }
            SpringAnimation {
                target: ctl
                property: "scale"
                to: 1.0
                // Motion.growSpring is calibrated on this Qt build; damping 0.33
                // sits at zeta 0.72, 4 percent overshoot, about 300 ms.
                spring: Motion.growSpring
                damping: 0.33
                epsilon: 0.0005
            }
        }

        SequentialAnimation {
            id: rippleAnim
            ParallelAnimation {
                NumberAnimation { target: ripple; property: "scale"; from: 0.5; to: 1.9; duration: 420; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.4, 0, 0.2, 1, 1, 1] }
                NumberAnimation { target: ripple; property: "opacity"; from: 0.5; to: 0; duration: 420; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.4, 0, 0.2, 1, 1, 1] }
            }
        }
        onFired: {
            ripple.scale = 0.5
            ripple.opacity = 0
            rippleAnim.restart()
        }

        NumberAnimation {
            id: holdFill
            target: ctl
            property: "holdP"
            from: 0
            to: 1
            duration: 600
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.4, 0, 0.2, 1, 1, 1]
            onFinished: ctl.fire()
        }
        NumberAnimation {
            id: holdBack
            target: ctl
            property: "holdP"
            to: 0
            duration: 240
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.4, 0, 0.2, 1, 1, 1]
        }
    }

    // ---- left cluster (s10 corners_l) -------------------------------------
    Ctl {
        id: chiefCtl
        x: 96
        y: 1290
        glyph: "chief"
        label: "Chief"
        visible: root.shown
        onFired: root.chiefRequested()
    }

    Ctl {
        id: appsCtl
        x: 172
        y: 1290
        glyph: "all-apps"
        label: "All apps"
        visible: root.shown
        onFired: root.run(["omarchy-menu", "toggle", "apps"])
    }

    // ---- right cluster (s10 corners_r) ------------------------------------
    Ctl {
        id: captureCtl
        x: 2268
        y: 1288
        glyph: "capture"
        label: "Capture"
        visible: root.shown
        onFired: root.run(["omarchy-capture-screenshot"])
    }

    Ctl {
        id: ocrCtl
        x: 2344
        y: 1288
        glyph: "ocr"
        label: "OCR"
        visible: root.shown
        onFired: root.run(["omarchy-capture-text"])
    }

    // Destructive: opens the session menu, and only after a 600 ms hold.
    Ctl {
        id: powerCtl
        x: 2420
        y: 1288
        glyph: "power"
        label: "Power"
        hold: true
        visible: root.shown
        onFired: root.run(["omarchy-menu", "toggle", "system"])
    }

    // Handles for tests and the deck (never written by the deck itself).
    readonly property Item chiefControl: chiefCtl
    readonly property Item appsControl: appsCtl
    readonly property Item captureControl: captureCtl
    readonly property Item ocrControl: ocrCtl
    readonly property Item powerControl: powerCtl
}
