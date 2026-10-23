import QtQuick
import "live"

// S10 knot timeline template (FIX-KNOT3): black field, the knot alone, 700 x 700.
// render_times.sh replaces TVALUE with the time in seconds.
Item {
    width: 700
    height: 700

    Rectangle {
        anchors.fill: parent
        color: "black"
    }

    KnotSwarm {
        anchors.centerIn: parent
        width: 700
        height: 700
        knotPx: 540
        t: TVALUE
        running: true
    }
}
