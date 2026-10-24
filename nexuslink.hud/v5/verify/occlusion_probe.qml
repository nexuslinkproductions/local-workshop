import QtQuick
import Quickshell
import "v4" as V4

// occlusion_probe.qml - the REAL v4/OcclusionTracker, composed offscreen.
//
// tools/linux/occlusion-mock.py copies this to <plugin>/shell.qml (so imports
// stay inside the config root) and drives it from a mocked Hyprland. Every
// verdict line is "VERDICT <output> <1 covered | 0 visible> <ms>", printed only
// when the verdict changes, so the driver measures the un-cover latency.
//
// The geometry is this desktop's real one (hyprctl monitors -j, 2026-10-24).
ShellRoot {
    id: root

    Component.onCompleted: console.log("READY")

    V4.OcclusionTracker {
        screenName: "DP-1"
        outX: 2560; outY: 0; outW: 1920; outH: 1200
        onCoveredChanged: console.log("VERDICT DP-1 " + (covered ? 1 : 0) + " " + Date.now())
        Component.onCompleted: console.log("VERDICT DP-1 " + (covered ? 1 : 0) + " " + Date.now())
    }
    V4.OcclusionTracker {
        screenName: "DP-2"
        outX: 0; outY: 0; outW: 2560; outH: 1440
        onCoveredChanged: console.log("VERDICT DP-2 " + (covered ? 1 : 0) + " " + Date.now())
        Component.onCompleted: console.log("VERDICT DP-2 " + (covered ? 1 : 0) + " " + Date.now())
    }
    V4.OcclusionTracker {
        screenName: "HDMI-A-5"
        outX: -1920; outY: 0; outW: 1920; outH: 1200
        onCoveredChanged: console.log("VERDICT HDMI-A-5 " + (covered ? 1 : 0) + " " + Date.now())
        Component.onCompleted: console.log("VERDICT HDMI-A-5 " + (covered ? 1 : 0) + " " + Date.now())
    }
}
