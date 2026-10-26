pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// QuestsPicker.qml - the transition picker, compact, inside the card.
//
// Marcel 2026-10-26: "make it customisable with a little settings button on
// what transitions i want". So: the eight digital transitions in two columns
// of four, and a header strip with the three switches. Slide is not offered:
// card QUESTS-LIVE asks for the eight, and its pack is still baked.
// It fits in the 420 x 154 slot, so it opens no window and covers no neighbour
// widget.
//
// Every name previews live: hovering one runs the seam for a second on the card
// underneath. The preview clock is the deck tick (property `tick`), not a
// Timer, so an open picker still starts nothing on its own and the widget's
// idle scan stays clean.
//
// One tap picks, two taps add or drop the name from the cycle set (the acid
// rail marks the set, the ice rail marks the pick). No dots: the cycle set is
// a short bar under the name, and the pick is a rail at the left edge.
//
// Pure QtQuick, no Quickshell: the config object is injected.
Item {
    id: root

    // ---- in -------------------------------------------------------------
    property var config: null
    property real tick: 0
    readonly property var names: root.config ? root.config.names : []

    // ---- out ------------------------------------------------------------
    // The name under the pointer, or "" when it left. The widget runs the seam.
    signal previewRequested(string name)
    signal picked(string name)

    implicitWidth: 420
    implicitHeight: 154

    readonly property int cols: 2
    readonly property int rowH: 21
    // Eight names in two columns of four: no scrolling, no clipping.
    readonly property int gridTop: 34

    component Chip: Rectangle {
        id: chip
        property string label: ""
        property bool lit: false
        signal tapped()

        width: chipText.width + 14
        height: 20
        color: chip.lit ? "#1b2a30" : "transparent"
        border.color: chip.lit ? Tokens.acid : Tokens.textDim
        border.width: 1
        opacity: chip.lit ? 1.0 : 0.66

        Text {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            color: chip.lit ? Tokens.acid : Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightBold
            font.letterSpacing: 16 * 0.06
        }
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onClicked: chip.tapped()
        }
    }

    // Opaque on purpose: a translucent panel lets the card's own text ghost
    // through the list, which reads as a rendering fault, not as depth.
    Rectangle {
        anchors.fill: parent
        color: "#0a1013"
        border.color: Tokens.ice
        border.width: 1
    }

    Text {
        x: 10
        y: 8
        text: "TRANSITION"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightBold
        font.letterSpacing: 16 * 0.24
    }

    // Three switches on the header line. A chip reads its own state, so the
    // picker needs no legend.
    Row {
        anchors.right: parent.right
        anchors.rightMargin: 10
        y: 6
        spacing: 6

        Chip {
            label: root.config && root.config.speed === "normal" ? "NORMAL" : "SLOW"
            lit: root.config && root.config.speed === "normal"
            onTapped: if (root.config)
                          root.config.setSpeed(root.config.speed === "normal" ? "slow" : "normal")
        }
        Chip {
            label: "CYCLE"
            lit: root.config ? root.config.cycle : false
            onTapped: if (root.config) {
                          root.config.cycle = !root.config.cycle
                          root.config.save()
                      }
        }
        Chip {
            label: "SHUFFLE"
            lit: root.config ? root.config.shuffle : false
            onTapped: if (root.config) {
                          root.config.shuffle = !root.config.shuffle
                          root.config.save()
                      }
        }
    }

    Repeater {
        model: root.names.length

        delegate: Item {
            id: cell
            required property int index
            readonly property string name: root.names[index]
            readonly property bool isPick: root.config
                                            ? root.config.transition === cell.name : false
            readonly property bool inSet: root.config
                                          ? root.config.picks.indexOf(cell.name) >= 0 : false
            x: 10 + (cell.index % root.cols) * 200
            y: root.gridTop + Math.floor(cell.index / root.cols) * root.rowH
            width: 192
            height: root.rowH - 1

            Rectangle {
                x: -6
                y: 2
                width: 2
                height: parent.height - 4
                visible: cell.isPick
                color: Tokens.ice
            }
            Rectangle {
                x: -4
                y: parent.height - 4
                width: 18
                height: 2
                visible: cell.inSet && !cell.isPick
                color: Tokens.acid
                opacity: 0.85
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: cell.name
                color: cell.isPick ? Tokens.acid : Tokens.textLabel
                opacity: cell.isPick ? 1.0 : (cell.inSet ? 0.92 : 0.66)
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: cell.isPick ? Tokens.weightBold : Tokens.weightMedium
            }
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                // Enter only. A leave signal fired after the next row's enter
                // (Qt delivers it that way when the pointer crosses a cell
                // boundary), and the empty name cancelled the preview the user
                // had just started. The widget times the preview out instead.
                onContainsMouseChanged: if (containsMouse) root.previewRequested(cell.name)
                onClicked: {
                    if (!root.config)
                        return
                    root.config.setTransition(cell.name)
                    root.picked(cell.name)
                }
                onDoubleClicked: if (root.config) root.config.togglePick(cell.name)
            }
        }
    }
}
