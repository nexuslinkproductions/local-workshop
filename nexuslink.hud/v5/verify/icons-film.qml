import QtQuick
import "../live"
import "../kit"

// icons-film.qml - the 5 frame hover filmstrip for ICONS-COLOUR.
//
// The pulse ring is a pure function of its two ring progresses, so the frames
// are pinned with IconTile.rippleAt instead of being captured from the clock:
// frame k is progress k/4 over the 700 ms ripple (the second ring runs 80 ms
// behind). Every frame is the real IconTile at 400 percent, hovered, with the
// app accent on the ring: azure for Hermes, red for YouTube.
//
// Render:
//   tools/qml-shot.sh nexuslink.hud/v5/verify/icons-film.qml /tmp/film.png 1680 780
Item {
    id: film
    width: 1680
    height: 780

    Image {
        anchors.fill: parent
        source: Qt.resolvedUrl("../../../../../../hud-candidates/comp-r1/s10/s10-rest.png")
        fillMode: Image.PreserveAspectCrop
        visible: status === Image.Ready
    }
    Rectangle { anchors.fill: parent; color: "#06080a"; opacity: 0.76 }

    readonly property var entries: [
        { label: "HERMES   #60a5fa", glyph: "hermes", accent: "#60a5fa", tone: "two" },
        { label: "YOUTUBE   #e83132", glyph: "youtube", accent: "#e83132", tone: "two" }
    ]
    // Ring progress per frame: 0, 0.25, 0.5, 0.75, 1.
    readonly property var frames: [0, 0.25, 0.5, 0.75, 1]

    Text {
        x: 40
        y: 24
        text: "ICONS-R1   hover filmstrip   5 frames of the accent pulse ring, 400 percent, 10 ms after entry to 700 ms"
        color: "#eaf4f8"
        font.family: Tokens.fontFamily
        font.pixelSize: 22
        font.weight: 500
        font.letterSpacing: 1.2
    }

    Repeater {
        model: film.entries.length
        delegate: Item {
            id: band
            required property int index
            readonly property var entry: film.entries[band.index]
            x: 0
            y: 90 + band.index * 340
            width: 1680
            height: 300

            Text {
                x: 40
                y: 100
                text: band.entry.label
                color: band.entry.accent
                font.family: Tokens.fontFamily
                font.pixelSize: 17
                font.weight: 500
                font.letterSpacing: 1.5
            }

            Repeater {
                model: 5
                delegate: Item {
                    id: frameCell
                    required property int index
                    x: 40 + frameCell.index * 320
                    y: 0
                    width: 256
                    height: 300

                    IconTile {
                        scale: 4
                        transformOrigin: Item.TopLeft
                        sourcePx: 512
                        app: band.entry
                        launches: 0
                        clock: 1.0
                        hovered: true
                        rippleAt: film.frames[frameCell.index]
                    }
                    Text {
                        y: 272
                        text: "t = " + (frameCell.index * 175) + " ms"
                        color: "#8fb2c0"
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        font.letterSpacing: 1.2
                    }
                }
            }
        }
    }
}
