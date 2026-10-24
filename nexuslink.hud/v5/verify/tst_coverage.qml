import QtQuick
import QtTest
import "../../v4/coverage.js" as Coverage

// tst_coverage.qml - the occlusion rule that pauses the ambient.
//
// HudV4 unmaps the HUD surface when a window covers the output; this suite pins
// the rule with fixtures, so a change to the threshold or the intersect maths is
// caught without a compositor. Cases use the real DP-2 geometry: 2560 x 1440 at
// 0,0, plus this desktop's maximised window at 12,38 2536x1390.
TestCase {
    id: test
    name: "Coverage"

    function covered(windows) {
        return Coverage.isCovered(0, 0, 2560, 1440, windows)
    }

    function test_fullscreenWindow() {
        var _w = ([{ x: 0, y: 0, w: 2560, h: 1440 }])
        compare(Coverage.largestShare(0, 0, 2560, 1440, _w), 1.0)
        verify(covered(_w), "a full screen window must count as covered")
    }

    function test_maximisedWithGaps() {
        // the live case: chromium on DP-2 at 12,38 2536x1390 = 0.956 of the output
        var _w = ([{ x: 12, y: 38, w: 2536, h: 1390 }])
        verify(Coverage.largestShare(0, 0, 2560, 1440, _w) > 0.95, "share " + Coverage.largestShare(0, 0, 2560, 1440, _w))
        verify(covered(_w), "a maximised window must count as covered")
    }

    function test_halfScreen() {
        var _w = ([{ x: 0, y: 0, w: 1280, h: 1440 }])
        verify(!covered(_w), "half the output must not pause the ambient")
    }

    function test_empty() {
        var _w = ([])
        compare(Coverage.largestShare(0, 0, 2560, 1440, _w), 0.0)
        verify(!covered(_w), "no window means the deck is visible")
    }

    function test_otherOutput() {
        // a window on the HDMI output (x -1920) never covers DP-2
        var _w = ([{ x: -1920, y: 0, w: 1920, h: 1200 }])
        verify(!covered(_w), "a window on another output must not count")
    }

    function test_thresholdBoundary() {
        // 2304 x 1440 = exactly 0.9 of 2560 x 1440
        var _w = ([{ x: 0, y: 0, w: 2304, h: 1440 }])
        verify(covered(_w), "exactly coverShare counts as covered")
    }

    function test_twoTiledWindows() {
        // ponytail: the rule is one window, not a union; two tiled halves keep
        // the deck visible between them and must not pause it
        var _w = ([{ x: 0, y: 0, w: 1280, h: 1440 }, { x: 1280, y: 0, w: 1280, h: 1440 }])
        verify(!covered(_w), "tiled windows leave the deck visible")
    }

    // ---- windowsOn: the mocked Hyprland state machine (2026-10-24) ----------
    //
    // Every case below is a transition the live deck got WRONG before the fix:
    // the pre-fix block read a stale lastIpcObject and only re-evaluated when a
    // toplevel was inserted or removed, so a covered output stayed unmapped.
    // The fixtures are plain objects shaped like the Hyprland models.

    property var dp1: ({ name: "DP-1", x: 2560, y: 0, width: 1920, height: 1200,
                         activeWorkspace: { id: 7 } })
    property var dp2: ({ name: "DP-2", x: 0, y: 0, width: 2560, height: 1440,
                         activeWorkspace: { id: 4 } })
    property var hdmi: ({ name: "HDMI-A-5", x: -1920, y: 0, width: 1920, height: 1200,
                          activeWorkspace: { id: 1 } })

    // a toplevel as Quickshell presents it: live workspace pointer plus the
    // j/clients snapshot
    function tl(wsId, x, y, w, h, opts) {
        var o = opts || {}
        var ipc = {}
        if (o.noIpc !== true) {
            ipc = { mapped: o.mapped === undefined ? true : o.mapped,
                    hidden: o.hidden === true, at: [x, y], size: [w, h],
                    workspace: { id: wsId } }
        }
        return { workspace: (o.liveWs === undefined ? { id: wsId } : o.liveWs),
                 lastIpcObject: ipc }
    }

    // the real maximised window on DP-2 (12,38 2536x1390 = 0.956 of the output)
    function maximised() { return tl(4, 12, 38, 2536, 1390) }

    function coverOf(monitors, toplevels, name) {
        var m = name === "DP-1" ? dp1 : name === "HDMI-A-5" ? hdmi : dp2
        return Coverage.isCovered(m.x, m.y, m.width, m.height,
                                  Coverage.windowsOn(monitors, toplevels, name))
    }

    function test_coveredBaseline() {
        verify(coverOf([dp1, dp2, hdmi], [maximised()], "DP-2"),
               "a maximised window on the active workspace covers DP-2")
        verify(!coverOf([dp1, dp2, hdmi], [maximised()], "HDMI-A-5"),
               "the same window must not cover a different output")
    }

    function test_windowMovesToAnotherWorkspace() {
        // the window is still open, so the model does not change at all
        verify(coverOf([dp1, dp2, hdmi], [maximised()], "DP-2"), "starts covered")
        var moved = tl(2, 12, 38, 2536, 1390)
        verify(!coverOf([dp1, dp2, hdmi], [moved], "DP-2"),
               "a window on workspace 2 must not cover workspace 4")
    }

    function test_windowMovesAndSnapshotIsStale() {
        // live pointer says workspace 2, the j/clients snapshot still says 4:
        // the live pointer wins, so the deck is visible
        var t = tl(2, 12, 38, 2536, 1390)
        t.lastIpcObject.workspace = { id: 4 }
        verify(!coverOf([dp1, dp2, hdmi], [t], "DP-2"),
               "the live workspace pointer wins over the snapshot")
    }

    function test_windowCloses() {
        verify(!coverOf([dp1, dp2, hdmi], [], "DP-2"), "no toplevel means visible")
    }

    function test_windowUnMaximised() {
        var small = tl(4, 12, 38, 1280, 720)
        verify(!coverOf([dp1, dp2, hdmi], [small], "DP-2"),
               "a window dropped below coverShare must not keep the deck unmapped")
    }

    function test_workspaceSwitchesToEmpty() {
        var empty = { name: "DP-2", x: 0, y: 0, width: 2560, height: 1440,
                      activeWorkspace: { id: 5 } }
        verify(!coverOf([dp1, empty, hdmi], [maximised()], "DP-2"),
               "switching to an empty workspace reveals the deck")
    }

    function test_twoOutputsIndependent() {
        var big = tl(7, 2572, 38, 1896, 1150)      // Hermes on DP-1
        var monitors = [dp1, dp2, hdmi]
        verify(coverOf(monitors, [big], "DP-1"), "DP-1 is covered by its own window")
        verify(!coverOf(monitors, [big], "DP-2"), "DP-2 is not covered by it")
        verify(!coverOf(monitors, [big], "HDMI-A-5"), "HDMI-A-5 is not covered by it")
    }

    function test_monitorHotplugFailsOpen() {
        // the output is gone from j/monitors: its active workspace is unknown
        var big = tl(1, -1908, 38, 1896, 1150)
        verify(!coverOf([dp1, dp2], [big], "HDMI-A-5"),
               "an unknown output must never be treated as covered")
    }

    function test_missingActiveWorkspaceFailsOpen() {
        var noWs = { name: "DP-2", x: 0, y: 0, width: 2560, height: 1440,
                     activeWorkspace: null }
        verify(!coverOf([dp1, noWs, hdmi], [maximised()], "DP-2"),
               "no active workspace means no unmapping")
        compare(Coverage.activeWorkspaceId([dp1, noWs, hdmi], "DP-2"), -1)
        compare(Coverage.activeWorkspaceId([dp1, noWs, hdmi], "DP-9"), -1)
        compare(Coverage.activeWorkspaceId([], "DP-2"), -1)
    }

    function test_missingLastIpcObjectFailsOpen() {
        // openwindow creates the toplevel before any j/clients entry exists
        var fresh = { workspace: null, lastIpcObject: {} }
        verify(!coverOf([dp1, dp2, hdmi], [fresh], "DP-2"),
               "an unfetched toplevel is unknown, not covering")
    }

    function test_unmappedOrHiddenFailsOpen() {
        verify(!coverOf([dp1, dp2, hdmi], [tl(4, 12, 38, 2536, 1390, { mapped: false })], "DP-2"),
               "an unmapped window cannot cover anything")
        verify(!coverOf([dp1, dp2, hdmi], [tl(4, 12, 38, 2536, 1390, { hidden: true })], "DP-2"),
               "a hidden window cannot cover anything")
    }

    function test_unknownWorkspaceOfWindowFailsOpen() {
        var t = { workspace: null, lastIpcObject: { mapped: true, hidden: false,
                  at: [12, 38], size: [2536, 1390] } }
        verify(!coverOf([dp1, dp2, hdmi], [t], "DP-2"),
               "a window whose workspace is unknown must not count")
    }

    function test_badGeometryFailsOpen() {
        var t = { workspace: { id: 4 },
                  lastIpcObject: { mapped: true, hidden: false, at: [0, 0], size: [0, 0] } }
        verify(!coverOf([dp1, dp2, hdmi], [t], "DP-2"), "a zero-sized window is not coverage")
        var nan = { workspace: { id: 4 },
                    lastIpcObject: { mapped: true, hidden: false, at: [0, 0], size: [NaN, 1440] } }
        verify(!coverOf([dp1, dp2, hdmi], [nan], "DP-2"), "NaN geometry is not coverage")
        var noRect = { workspace: { id: 4 }, lastIpcObject: { mapped: true, hidden: false } }
        verify(!coverOf([dp1, dp2, hdmi], [noRect], "DP-2"), "missing geometry is not coverage")
    }

    function test_nullEntriesSurvive() {
        verify(!coverOf([dp1, dp2, hdmi], [null, undefined], "DP-2"),
               "a null model entry must not throw")
        verify(!coverOf([dp1, dp2, hdmi], null, "DP-2"), "a null model must not throw")
    }
}
