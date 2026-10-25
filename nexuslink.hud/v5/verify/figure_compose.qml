import QtQuick

// figure_compose.qml - lane D filmstrip compositor for LAUNCHER-FOLLOW.
// Takes the per-mark scene grabs (each a full 2560 x 250 band strip) and
// lays them side by side over one shared crop window, one column per mark,
// labelled with the ACTUAL elapsed ms at freeze and the nominal mark.
// Identical crop box and scale for both rows, so before and after differ
// only in the launcher code that ran.
//
// Config: /tmp/hud-follow-figure.json =
//   {"mode":"strip","out":"...","tag":"BEFORE","title":"...",
//    "crop":{"x":490,"y":0,"w":1580,"h":250},"scale":0.5,
//    "srcW":2560,"srcH":250,
//    "frames":[{"src":"file:///f0.png","nom":0,"act":31}, ...]}
// Grabs the composed stage to cfg.out. Run by tools/mac/follow-figures.sh.
Window {
    id: win
    visible: true
    color: "#0b0e11"

    property var cfg: ({})
    property var pending: null

    function readCfg() {
        var c = {}
        try {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", "file:///tmp/hud-follow-figure.json", false)
            xhr.send()
            c = JSON.parse(String(xhr.responseText))
        } catch (e) {
            console.log("FIGCOMPOSE error cfg " + e)
        }
        return c
    }

    Item {
        id: stage
        x: 0
        y: 0
        width: win.width
        height: win.height

        Text {
            id: head
            x: 16
            y: 10
            color: "#cfd6dc"
            font.pixelSize: 18
            font.family: "Menlo"
            text: (win.cfg.title || "")
        }

        Row {
            id: stripRow
            x: 16
            y: 44
            spacing: 6
            Repeater {
                model: win.cfg.frames || []
                delegate: Column {
                    spacing: 4
                    property var fr: modelData
                    Item {
                        width: win.cfg.crop.w * win.cfg.scale
                        height: win.cfg.crop.h * win.cfg.scale
                        clip: true
                        Image {
                            source: fr.src
                            width: win.cfg.srcW * win.cfg.scale
                            height: win.cfg.srcH * win.cfg.scale
                            x: -win.cfg.crop.x * win.cfg.scale
                            y: -win.cfg.crop.y * win.cfg.scale
                            smooth: true
                            fillMode: Image.Stretch
                        }
                    }
                    Text {
                        color: "#aeb6bd"
                        font.pixelSize: 13
                        font.family: "Menlo"
                        text: fr.act + " ms (nom " + fr.nom + ")"
                    }
                }
            }
        }
    }

    function countUnready() {
        var bad = 0
        var fr = cfg.frames || []
        for (var i = 0; i < fr.length; i++) {
            var it = stripRow.children[i]
            if (it && it.children[0].children[0].status !== Image.Ready)
                bad++
        }
        return bad
    }

    Timer {
        interval: 80
        repeat: true
        running: true
        onTriggered: {
            if (win.countUnready() > 0)
                return
            running = false
            settle.start()
        }
    }

    Timer {
        id: settle
        interval: 250
        repeat: false
        onTriggered: stage.grabToImage(function (res) { win.pending = res })
    }

    Timer {
        interval: 60
        repeat: true
        running: true
        onTriggered: {
            if (win.pending === null)
                return
            win.pending.saveToFile(win.cfg.out)
            console.log("FIGCOMPOSE wrote " + win.cfg.out)
            Qt.exit(0)
        }
    }

    Component.onCompleted: {
        cfg = readCfg()
        var cellW = cfg.crop.w * cfg.scale
        win.width = 32 + (cfg.frames.length * cellW) + ((cfg.frames.length - 1) * 6)
        win.height = 44 + cfg.crop.h * cfg.scale + 26 + 12
    }
}
