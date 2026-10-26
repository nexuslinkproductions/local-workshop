import QtQuick
import "../kit"
import "../live"

// W1 verify scene: clock, mac link (live and empty). The LOCAL box retired with
// card POPUP-POLISH, so its cases are gone with the widget.
Window {
    id: root
    width: 1240
    height: 760
    visible: true
    color: Tokens.field

    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Black.ttf") }

    property real tick: 12.3

    property var sampleLink: ({
        "route": "direct",
        "tunnel": "active",
        "rtt_ms": {
            "median": 7.5,
            "last": 5,
            "min": 5,
            "max": 92,
            "samples": [8, 7, 7, 11, 5, 92, 11, 6, 8, 7, 7, 7, 71, 8, 6, 5, 9, 9, 17, 62, 5, 8, 6, 5]
        },
        "mac": { "load": [3.94, 4.45, 4.81], "batt": 100, "state": "charged", "rem": "0:00", "up_min": 13 }
    })

    ClockWidget {
        x: 270
        y: 40
        width: 700
        height: 130
        tick: root.tick
        now: new Date(2026, 9, 23, 23, 47, 0)
    }

    MacWidget {
        x: 60
        y: 230
        width: 360
        height: 220
        tick: root.tick
        link: root.sampleLink
    }

    // Empty state row
    MacWidget {
        x: 60
        y: 500
        width: 360
        height: 220
        tick: root.tick
        link: null
    }

    Timer {
        interval: 900
        running: true
        onTriggered: root.contentItem.grabToImage(function(r) {
            r.saveToFile("/home/nexuslink/.hermes/cache/scratch/hud-live/work/W1/w1-widgets.png")
            Qt.quit()
        })
    }
}
