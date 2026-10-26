import QtQuick
import QtQuick.Window

// stills-run.qml - offscreen 1:1 grab of the real deck in one state.
//   qml -platform offscreen stills-run.qml <out.png>
// The state comes from the file name, exactly as tools/mac/polish-stills.sh
// drives verify/polish-stills.qml (rest, crew, agents, mac, storage, find).
Window {
    id: win
    width: 2560
    height: 1440
    visible: true
    color: "#05070e"

    readonly property string outPath: {
        var a = Qt.application.arguments
        for (var i = a.length - 1; i >= 0; i--)
            if (a[i].indexOf(".png") > 0)
                return String(a[i])
        return "/tmp/still.png"
    }

    Loader {
        id: scene
        anchors.fill: parent
        source: "polish-stills.qml"
    }

    Timer {
        interval: 1600
        running: true
        onTriggered: {
            var img = win.contentItem.grabToImage(function (res) {
                console.log("STILL save=" + res.saveToFile(win.outPath) + " path=" + win.outPath)
                Qt.exit(0)
            }, Qt.size(2560, 1440))
            if (!img)
                Qt.exit(2)
        }
    }
}
