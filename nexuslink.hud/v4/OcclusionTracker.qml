import QtQuick
import Quickshell.Hyprland
import "coverage.js" as Coverage

// OcclusionTracker.qml - does a window hide this output, and when to re-decide.
//
// The HUD is a wlr BACKGROUND layer surface, so any window on the output's
// active workspace draws over it, and unmapping the surface is the same zero
// cost as the game mode pause (measured 2026-10-24: render thread 34.6 to 0
// percent of a core). The rule lives in coverage.js (isCovered / windowsOn);
// this file owns the triggers and the fail-open contract.
//
// WHY THIS IS NOT A BINDING ON THE MODELS (the 2026-10-24 blank background):
//  1. ObjectModel.valuesChanged fires on insert/remove/reorder ONLY (core/
//     model.hpp emits it in insertObject/removeAt), so a window moving to
//     another workspace, an output's active workspace changing or a window
//     shrinking never nudged the pre-fix block.
//  2. Toplevel.lastIpcObject is a SNAPSHOT. Quickshell's own doc: it "is *not*
//     updated unless the toplevel object is fetched again from Hyprland"
//     (hyprland_toplevel.hpp). The pre-fix block read at/size/mapped from it
//     forever, so a window that had closed, moved workspace or been
//     un-maximised still counted as covering the output it used to cover, and
//     every output it had ever covered stayed unmapped. That is the measured
//     "my background is blank" state, and restarting the shell was the only
//     cure.
// So: every Hyprland event that can change the answer re-reads, with one 50 ms
// debounce, and refreshToplevels/refreshWorkspaces run BEFORE the read so
// lastIpcObject is fresh.
//
// FAIL OPEN, always: an unknown monitor, an unknown active workspace, a
// toplevel with no lastIpcObject yet, a missing field or an evaluation error
// all mean "not covered", so the deck stays VISIBLE. Only a positive, fresh
// reading of a covering window on THIS output's ACTIVE workspace unmaps it.
QtObject {
    id: tracker

    // output identity, as hyprctl names it (DP-2, HDMI-A-5, ...)
    required property string screenName
    property real outX: 0
    property real outY: 0
    property real outW: 0
    property real outH: 0

    // Bumped after every re-read. Both bindings below read it, so a nudge
    // re-evaluates them even when no property they touched has changed.
    property int tick: 0

    readonly property var coverWindows: {
        tracker.tick
        try {
            return Coverage.windowsOn(
                (Hyprland.monitors && Hyprland.monitors.values) ? Hyprland.monitors.values : [],
                (Hyprland.toplevels && Hyprland.toplevels.values) ? Hyprland.toplevels.values : [],
                tracker.screenName)
        } catch (e) {
            return []                       // unknown state: nothing covers
        }
    }

    readonly property bool covered: {
        tracker.tick
        try {
            return Coverage.isCovered(tracker.outX, tracker.outY,
                                      tracker.outW, tracker.outH,
                                      tracker.coverWindows)
        } catch (e) {
            return false                    // fail open: the deck stays visible
        }
    }

    // Only events that can change what covers this output, or which workspace
    // is active on it. A busy compositor then costs one string compare each.
    readonly property var coverEvents: [
        "openwindow", "closewindow", "movewindow", "movewindowv2",
        "workspace", "workspacev2", "focusedmon", "fullscreen",
        "moveworkspace", "moveworkspacev2", "createworkspacev2",
        "destroyworkspacev2", "monitoradded", "monitoraddedv2",
        "monitorremoved", "minimize", "changefloatingmode", "configreloaded"
    ]

    property Connections hyprEvents: Connections {
        target: Hyprland
        // rawEvent(HyprlandEvent*) is the only per-event trigger the socket
        // gives us for a move; the event object is reused by the reader, so
        // read `name` here and nothing later.
        function onRawEvent(event) {
            var n = event ? String(event.name) : ""
            for (var i = 0; i < tracker.coverEvents.length; ++i) {
                if (tracker.coverEvents[i] === n) {
                    tracker.debounce.restart()
                    return
                }
            }
        }
    }

    // Belt: if an event is missed the models still nudge on insert/remove.
    property Connections toplevelWatch: Connections {
        target: Hyprland.toplevels
        function onValuesChanged() { tracker.tick++ }
    }
    property Connections workspaceWatch: Connections {
        target: Hyprland.workspaces
        function onValuesChanged() { tracker.tick++ }
    }

    // One-shot debounce: a burst of events costs one refresh, not one each.
    property Timer debounce: Timer {
        interval: 50
        repeat: false
        onTriggered: tracker.refresh()
    }

    // Self-heal, and the one deliberate departure from "event driven only": an
    // interactive resize (dragging an edge, un-maximising a window Hyprland did
    // not maximise itself) emits NO Hyprland event at all, so nothing above
    // would ever fire for it. This runs ONLY while the deck is already unmapped
    // (where it costs one j/clients per 3 s and no rendering) and stops the
    // moment the deck is visible again.
    property Timer heal: Timer {
        interval: 3000
        repeat: true
        running: tracker.covered
        onTriggered: tracker.refresh()
    }

    // Re-read the compositor, then nudge every binding that depends on it. The
    // replies land as lastIpcObjectChanged and re-evaluate the bindings again,
    // so a verdict here is a pending one; the fresh one follows within ms.
    function refresh() {
        Hyprland.refreshToplevels()
        Hyprland.refreshWorkspaces()
        tracker.tick++
    }
}
