import QtQuick
import "../live"

// icons-rest.qml - all 11 launcher glyphs in their REST state, at the real
// 64 px, on a flat field, for tools/mac/icons-rest.sh.
//
// The accents come from assets/apps.json, read at run time, so this page can
// never drift from the model. The grid is fixed: tile i sits at
// (8 + 72 i, 12) and is 64 x 64, which is what the shell script measures.
Item {
    id: probe
    width: 8 + 72 * 11 + 8
    height: 88

    property var apps: []
    property string error: ""

    Component.onCompleted: {
        var xhr = new XMLHttpRequest()
        try {
            xhr.open("GET", Qt.resolvedUrl("../live/assets/apps.json"), false)
            xhr.send()
            probe.apps = JSON.parse(String(xhr.responseText)).apps
        } catch (e) {
            probe.error = String(e)
            console.log("ICONS_REST error: " + probe.error)
        }
        console.log("ICONS_REST " + probe.apps.length + " tiles")
    }

    Rectangle { anchors.fill: parent; color: "#06080a" }

    Repeater {
        model: probe.apps
        delegate: IconTile {
            required property var modelData
            required property int index
            x: 8 + index * 72
            y: 12
            app: modelData
            launches: 0
            clock: 1.0
            hovered: false
            running: false
            sourcePx: 128
        }
    }
}
