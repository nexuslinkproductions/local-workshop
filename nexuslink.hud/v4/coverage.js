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

// Active workspace id of `screenName`, or -1 when it cannot be known.
// -1 is a FAIL-OPEN answer: the caller then counts no window as covering, so a
// deck is never unmapped on a guess.
function activeWorkspaceId(monitors, screenName) {
    if (!monitors || !monitors.length)
        return -1;
    for (var i = 0; i < monitors.length; ++i) {
        var m = monitors[i];
        if (!m || String(m.name) !== String(screenName))
            continue;
        var ws = m.activeWorkspace;
        if (!ws)
            return -1;
        var id = Number(ws.id);
        return isFinite(id) ? id : -1;
    }
    return -1;
}

// Workspace id of one toplevel, newest source first.
//
// `toplevel.workspace` is the live HyprlandWorkspace pointer (updated by
// movewindowv2 and by every refresh), `lastIpcObject.workspace` is the snapshot
// from the last j/clients. -1 when neither can be read.
function windowWorkspaceId(toplevel, ipcObject) {
    var live = toplevel ? toplevel.workspace : null;
    if (live && typeof live === "object") {
        var lid = Number(live.id);
        if (isFinite(lid))
            return lid;
    }
    var snap = (ipcObject && typeof ipcObject === "object") ? ipcObject.workspace : null;
    if (snap && typeof snap === "object") {
        var sid = Number(snap.id);
        if (isFinite(sid))
            return sid;
    }
    return -1;
}

// Mapped, visible clients on the output's ACTIVE workspace, in global layout
// pixels (hyprctl's space, the same as a screen's x/y).
//
// Every unknown is dropped, never guessed: no monitor, no active workspace, a
// toplevel with no lastIpcObject yet (created by openwindow, not fetched), a
// window with no geometry or with a NaN field. The rule is fail open, so a
// dropped entry means the deck stays visible.
//
// ponytail: geometry is read from lastIpcObject, which Hyprland only updates on
// a j/clients fetch, so the caller must refresh before reading. Adding a second
// geometry source would duplicate what a refresh already gives.
function windowsOn(monitors, toplevels, screenName) {
    var out = [];
    var ws = activeWorkspaceId(monitors, screenName);
    if (ws < 0 || !toplevels || !toplevels.length)
        return out;
    for (var i = 0; i < toplevels.length; ++i) {
        var t = toplevels[i];
        if (!t)
            continue;
        var o = null;
        try {
            o = t.lastIpcObject;
        } catch (e) {
            o = null;
        }
        if (!o || typeof o !== "object")
            continue;                       // never fetched: unknown, not covering
        if (o.mapped !== true || o.hidden === true)
            continue;
        if (windowWorkspaceId(t, o) !== ws)
            continue;
        var at = o.at;
        var size = o.size;
        if (!at || !size || at.length < 2 || size.length < 2)
            continue;
        var x = Number(at[0]);
        var y = Number(at[1]);
        var w = Number(size[0]);
        var h = Number(size[1]);
        if (!isFinite(x) || !isFinite(y) || !isFinite(w) || !isFinite(h) || w <= 0 || h <= 0)
            continue;
        out.push({ x: x, y: y, w: w, h: h });
    }
    return out;
}
