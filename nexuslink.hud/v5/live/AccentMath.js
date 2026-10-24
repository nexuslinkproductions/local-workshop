.pragma library

// AccentMath.js - the accent colour maths, in one place.
//
// The accent hues live in apps.json (and in CornerControls for the corner
// controls). Everything else is derived here, so the glyph, its pulse ring and
// the icon sheet can never disagree:
//
//   muted(hex, 0.55)  the rest tone: the hue at 55 percent of its saturation
//   mix(a, b, t)      linear blend, used to ramp rest tone to full tone
//   alpha(hex, a)     the same hue with an alpha, for the pulse rings
//
// .pragma library: one instance shared by every caller, pure functions only, no
// state and no QML items, so nothing re-runs at idle.

function isHex(c) {
    return typeof c === "string" && /^#[0-9a-fA-F]{6}$/.test(c)
}

// "#rrggbb" -> [r, g, b] in 0..1, or null.
function rgb(hex) {
    if (!isHex(hex))
        return null
    var h = hex.substring(1)
    return [parseInt(h.substring(0, 2), 16) / 255,
            parseInt(h.substring(2, 4), 16) / 255,
            parseInt(h.substring(4, 6), 16) / 255]
}

// HSL of a hex hue. Returns [h, s, l] in 0..1.
function hsl(hex) {
    var c = rgb(hex)
    if (c === null)
        return [0, 0, 0]
    var mx = Math.max(c[0], c[1], c[2])
    var mn = Math.min(c[0], c[1], c[2])
    var l = (mx + mn) / 2
    var h = 0
    var s = 0
    if (mx !== mn) {
        var d = mx - mn
        s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        if (mx === c[0])
            h = ((c[1] - c[2]) / d + (c[1] < c[2] ? 6 : 0)) / 6
        else if (mx === c[1])
            h = ((c[2] - c[0]) / d + 2) / 6
        else
            h = ((c[0] - c[1]) / d + 4) / 6
    }
    return [h, s, l]
}

// The same hue with its saturation multiplied by factor (1 = unchanged).
function muted(hex, factor) {
    var c = hsl(hex)
    return Qt.hsla(c[0], Math.max(0, Math.min(1, c[1] * factor)), c[2], 1)
}

// Linear blend of two colours, t = 0 gives a, t = 1 gives b.
function mix(a, b, t) {
    var u = Math.max(0, Math.min(1, t))
    return Qt.rgba(a.r + (b.r - a.r) * u,
                   a.g + (b.g - a.g) * u,
                   a.b + (b.b - a.b) * u,
                   a.a + (b.a - a.a) * u)
}

// Hex hue with an alpha, for hairline rings.
function alpha(hex, a) {
    var c = rgb(hex)
    if (c === null)
        return Qt.rgba(1, 1, 1, a)
    return Qt.rgba(c[0], c[1], c[2], a)
}
