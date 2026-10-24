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
}
