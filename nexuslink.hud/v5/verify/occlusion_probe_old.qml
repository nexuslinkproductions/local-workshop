import QtQuick
import Quickshell
import Quickshell.Hyprland
import "v4/coverage.js" as Coverage

// occlusion_probe_old.qml - the PRE-FIX HudV4 occlusion block, copied verbatim
// from HudV4.qml at 70db2b8, for tools/linux/occlusion-mock.py to reproduce the
// latch offscreen (a PanelWindow never finishes loading under QPA offscreen, so
// the block is reproduced on a QtObject here; the rule it calls is the same
// coverage.js the deck uses).
//
// Reproduces: valuesChanged only fires on model insert/remove, and
// lastIpcObject is a snapshot Hyprland does not update for a move or a resize,
// so a covered output stays covered after its window leaves.
ShellRoot {
    id: root

    Component.onCompleted: console.log("READY old")

    component OldBlock: QtObject {
        id: blk
        required property string screenName
        required property real outX
        required property real outY
        required property real outW
        required property real outH

        property int coverTick: 0
        property Connections toplevelWatch: Connections {
            target: Hyprland.toplevels
            function onValuesChanged() { blk.coverTick++ }
        }
        property Connections workspaceWatch: Connections {
            target: Hyprland.workspaces
            function onValuesChanged() { blk.coverTick++ }
        }
        readonly property var hyprMonitor: {
            blk.coverTick
            var ms = (Hyprland.monitors && Hyprland.monitors.values) ? Hyprland.monitors.values : []
            for (var i = 0; i < ms.length; ++i)
                if (String(ms[i].name) === blk.screenName)
                    return ms[i]
            return null
        }
        readonly property var coverWindows: {
            blk.coverTick
            var out = []
            var ws = (blk.hyprMonitor && blk.hyprMonitor.activeWorkspace)
                     ? blk.hyprMonitor.activeWorkspace.id : -1
            var ts = (Hyprland.toplevels && Hyprland.toplevels.values) ? Hyprland.toplevels.values : []
            for (var i = 0; i < ts.length; ++i) {
                var o = ts[i].lastIpcObject
                if (!o || o.mapped !== true || o.hidden === true)
                    continue
                if (ws >= 0 && o.workspace && o.workspace.id !== ws)
                    continue
                if (!o.at || !o.size)
                    continue
                out.push({ x: Number(o.at[0]), y: Number(o.at[1]),
                           w: Number(o.size[0]), h: Number(o.size[1]) })
            }
            return out
        }
        readonly property bool ambientVisible: !Coverage.isCovered(
            blk.outX, blk.outY, blk.outW, blk.outH, blk.coverWindows)
        property bool lastCovered: false
        onAmbientVisibleChanged: console.log("VERDICT " + blk.screenName + " "
            + (!blk.ambientVisible ? 1 : 0) + " " + Date.now())
        Component.onCompleted: console.log("VERDICT " + blk.screenName + " "
            + (!blk.ambientVisible ? 1 : 0) + " " + Date.now())
    }

    OldBlock { screenName: "DP-1"; outX: 2560; outY: 0; outW: 1920; outH: 1200 }
    OldBlock { screenName: "DP-2"; outX: 0; outY: 0; outW: 2560; outH: 1440 }
    OldBlock { screenName: "HDMI-A-5"; outX: -1920; outY: 0; outW: 1920; outH: 1200 }
}
