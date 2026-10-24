import QtQuick
import QtCore
import "../live"

// knot-m1-still.qml - the still and series render for the M1 knot, 1200 x 1200
// with the mark 1000 px tall, so every frame is pixel comparable with the
// prototype mask (tools/knot-m1/knot-m1-mask1200.png) and with
// hud-candidates/knot-r4.
//
//   tools/knot-m1/render-stills.sh
//
// One process, one frame per time on a 1/24 s grid over 0 .. 14 s, grabbed
// through grabToImage into <temp>/knot-m1-stills/knot-m1-t<ss.ss>.png. The qml
// binary treats every positional argument as a component to load, so the times
// and the output live here, not on the command line. Needs a GPU backend
// (QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=metal): the software scene backend
// draws no ShaderEffect.
//
// The grab target is the fixed 1200 x 1200 item `shot`, never the window
// content item: a macOS window's content is shorter than its frame by the title
// bar, which would move the mark's centre and break the comparison.
Window {
    id: win
    width: 1200
    height: 1200
    visible: true
    color: "#04070f"

    readonly property real tStep: 1.0 / 24.0
    readonly property int tFrames: 336
    property real tNow: 0
    property int frame: 0

    readonly property string outDir: String(StandardPaths.writableLocation(
                                          StandardPaths.TempLocation)).replace("file://", "")
                                      + "/knot-m1-stills"

    Item {
        id: shot
        width: 1200
        height: 1200

        Rectangle {
            anchors.fill: parent
            color: "#04070f"
        }

        KnotSwarm {
            anchors.fill: parent
            width: 1200
            height: 1200
            knotPx: 1000
            t: win.tNow
            running: true
        }
    }

    function outPath(t) {
        var s = t.toFixed(4)
        while (s.length < 7)
            s = "0" + s
        return win.outDir + "/knot-m1-t" + s + ".png"
    }

    function grabNext() {
        if (win.frame >= win.tFrames) {
            console.log("KNOTM1 done " + win.frame + " frames into " + win.outDir)
            Qt.exit(0)
            return
        }
        win.tNow = win.frame * win.tStep
        var path = outPath(win.tNow)
        shot.grabToImage(function (res) {
            res.saveToFile(path)
            if (win.frame === 0)
                console.log("KNOTM1 outdir " + win.outDir + " first " + path
                            + " url " + res.url)
            win.frame += 1
            step.restart()
        })
    }

    // one turn of the event loop between grabs, so the frame with the new t is
    // the frame that gets grabbed
    Timer {
        id: step
        interval: 0
        repeat: false
        onTriggered: win.grabNext()
    }

    Timer {
        interval: 500
        running: true
        repeat: false
        onTriggered: win.grabNext()
    }
}
