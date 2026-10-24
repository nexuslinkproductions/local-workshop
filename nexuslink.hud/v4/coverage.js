.pragma library

// coverage.js - occlusion rule for the ambient pause. Pure functions, no state.
//
// The HUD is a wlr BACKGROUND layer surface, so any window on the output's
// active workspace draws over it. When one window covers (nearly) the whole
// output the deck cannot be seen and HudV4 unmaps the surface: the same zero
// cost as the game mode pause (measured 2026-10-24: that window's render thread
// 34.6 to 0 percent of a core, shell 62 to 12.7 percent).
//
// HudV4 reads the Hyprland state and calls isCovered; this file only holds the
// decision, so the rule is testable without a compositor
// (verify/tst_coverage.qml).
//
// A plain .js file, not a QML type: the v4 module has a qmldir, and a new type
// there has to be registered and resolved by every loader that touches it. A
// library import has no such contract.

// Share of the output one window must cover before the ambient stops.
// 0.90 is a default (invented, not measured): this desktop keeps the
// compositor gaps and the bar strip around a maximised window (12 px sides and
// a 38 px top strip on DP-2 = 0.956 of the output), and every deck element sits
// inside that rim.
var COVER_SHARE = 0.90;

// Largest share of the output area covered by a single window, 0..1.
// ponytail: one window must cover it, not the union of tiled windows. Two
// windows side by side leave the deck visible between them, so the union is not
// the interesting case; add it if a tiled layout ever hides the deck.
function largestShare(outX, outY, outW, outH, windows) {
    if (!outW || !outH || outW <= 0 || outH <= 0 || !windows)
        return 0;
    var area = outW * outH;
    var best = 0;
    for (var i = 0; i < windows.length; ++i) {
        var w = windows[i];
        if (!w)
            continue;
        var ix = Math.min(outX + outW, w.x + w.w) - Math.max(outX, w.x);
        var iy = Math.min(outY + outH, w.y + w.h) - Math.max(outY, w.y);
        if (ix <= 0 || iy <= 0)
            continue;
        var share = (ix * iy) / area;
        if (share > best)
            best = share;
    }
    return best;
}

// True when a window hides (almost) this whole output.
function isCovered(outX, outY, outW, outH, windows, share) {
    var s = (share === undefined) ? COVER_SHARE : share;
    return largestShare(outX, outY, outW, outH, windows) >= s;
}
