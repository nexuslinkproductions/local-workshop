import QtQuick
import "../live"

// corners-grab.qml - self-grabbing rest frame for the corner check, used when the
// compiled shot harness cannot build (rhi headers absent on this box).
//   DISPLAY=:0 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl \
//   /usr/lib/qt6/bin/qml v5/verify/corners-grab.qml <out.png>
// The output path is the last .png argument; a .qml path is never written.
Window {
    id: win
    width: 2560
    height: 1440
    visible: true
    color: "#06080a"

    DeckView {
        anchors.fill: parent
        autoTick: false
        tick: 12.3
        now: new Date(2026, 9, 23, 1, 2, 0)
    }

    readonly property string outPath: {
        var a = Qt.application.arguments
        for (var i = a.length - 1; i >= 0; i--) {
            if (a[i].length > 4 && a[i].substr(a[i].length - 4) === ".png")
                return a[i]
        }
        return "/tmp/corners-rest.png"
    }

    Timer {
        interval: 1400
        running: true
        repeat: false
        onTriggered: {
            win.contentItem.grabToImage(function (res) {
                if (res.width < 100) {
                    console.log("CORNERS grab failed, image " + res.width + "x" + res.height)
                    Qt.exit(1)
                    return
                }
                res.saveToFile(win.outPath)
                console.log("CORNERS grab " + win.outPath + " " + res.width + "x" + res.height)
                Qt.exit(0)
            })
        }
    }
}
