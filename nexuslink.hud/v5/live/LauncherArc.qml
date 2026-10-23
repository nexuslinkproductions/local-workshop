pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// LauncherArc.qml - the v5 launcher band, 1380 x 120.
//
// SYMMETRY (round 3, Marcel: "the app icons are not spaced equally, arc
// raiders is further on the side ... two elements on the left and three on
// the right"). The band is laid out about one centre slot:
//   * the hero (the app whose size is "feature", base scale 1.3) sits at the
//     exact centre slot, deck x 1280;
//   * the first half of the other apps goes to its left, the second half to
//     its right, list order kept;
//   * equal pitch 116 px between every pair of neighbouring tile centres;
//   * N apps each side: 2N + 1 slots, so every slot has a mirror twin.
// An odd number of non hero apps leaves one out (floor(n/2) per side) and
// warns once by name; the group is never unbalanced.
//
// DECK PLACEMENT: DeckView puts this item at x = 1280 - width/2, so the local
// centre line (width/2) is deck x 1280. slotX() is local; deckX() adds the
// item's own x. Keep those two in step if the item is ever nested deeper.
//
// The smile: y_i = 78 - 48 k^2 with k = (deck x_i - 1280) / 560, so the arc is
// centred on the same line and ends higher.
//
// MAGNIFICATION (round 6, Marcel: "I dont like the very large zoom they do
// and how neighbouring apps increase so much too ... behave more like the app
// navigation panel from macOS, super smooth"). macOS dock model, continuous
// in the pointer, no slot snapping:
//   m(d) = 1 + A cos^2(pi d / 2R) for |d| < R, else 1, d in pitches,
//   A = 0.30 (peak 1.30 under the pointer, was 1.9), R = 2.2 pitches.
//   Numeric: d=0 1.300, d=1 1.171, d=2 1.006, d>=2.2 1.000.
// Neighbour layout: each tile shifts outward by the integral of (m-1) from the
// pointer, mirrored by sign, so the row parts around the pointer instead of
// scaling in place: 0 px under it, 29.5 px one pitch out, 38 px beyond R.
// Arc lift: 3 px per 0.1 of magnification on a tile (30 * (m-1)), 9 px on the
// hovered one, so the peak reads as lifted off its neighbours.
//
// SMOOTHING: the effective pointer (pointerX) is a critically damped spring,
// time constant 60 ms (spring 278, damping 1.0, mass 1), so a pointer sweep
// across the row moves the bell without stepping. Entry snaps (no lag on the
// first hover, the FIX-HOVER rule: first visible change within a frame) and
// release eases the whole magnification back OutCubic over 220 ms. Nothing
// moves while the pointer is away: the spring stops itself, hoverWeight rests
// at 0, and the only idle motion is the running dot breath driven by `tick`.
Item {
    id: root

    property var apps: []
    property real tick: 0
    signal launchRequested(var app)
    // Tests only: forces the hovered tile index and freezes it there.
    property int hoverIndexOverride: -1
    // Optional live window feed: an object with stateFor(app) ->
    // { running, focused, attention } and a `windows` property. feeds/
    // WindowsFeed.qml is that object; null in the pure QML harness, where the
    // app model's own running/focused flags are used instead.
    property var runningApps: null
    // Bumped when the feed's window list changes, so the per tiles state
    // bindings re-run. A function call body is not tracked by the binding
    // engine, hence the explicit epoch read.
    property int stateEpoch: 0

    readonly property int pitch: 116
    readonly property real heroScale: 1.3
    readonly property real arcCentreX: 1280
    readonly property real arcSpan: 560
    // Dock magnification constants (defaults, see the header).
    readonly property real magA: 0.30
    readonly property real magR: 2.2
    readonly property real launchSeconds: 2.5

    width: 1380
    height: 120

    // ---- layout (pure functions, no state) --------------------------------
    function appList(src) {
        return src && src.length !== undefined ? src : []
    }
    // Index of the hero in the source list, -1 when no app is size "feature".
    function heroIndexOf(src) {
        var a = appList(src)
        for (var i = 0; i < a.length; i++) {
            if (a[i] && String(a[i].size) === "feature")
                return i
        }
        return -1
    }
    function othersOf(src) {
        var a = appList(src)
        var h = heroIndexOf(a)
        var out = []
        for (var i = 0; i < a.length; i++) {
            if (i !== h)
                out.push(a[i])
        }
        return out
    }
    // Display order: first half of the others, the hero, the second half.
    function layoutOrder(src) {
        var a = appList(src)
        var h = heroIndexOf(a)
        var others = othersOf(a)
        if (h < 0)
            return others
        var m = Math.floor(others.length / 2)
        var out = []
        for (var l = 0; l < m; l++)
            out.push(others[l])
        out.push(a[h])
        for (var r = m; r < 2 * m; r++)
            out.push(others[r])
        return out
    }
    // The app left out when the others count is odd, else null.
    function droppedApp(src) {
        if (heroIndexOf(src) < 0)
            return null
        var others = othersOf(src)
        if (others.length % 2 === 0)
            return null
        return others[others.length - 1]
    }

    readonly property var list: appList(apps)
    readonly property var ordered: layoutOrder(list)
    readonly property int count: ordered.length
    readonly property int centreIndex: Math.floor(ordered.length / 2)
    // The hero's slot in the laid out (display) order; equals centreIndex.
    readonly property int heroIndexInList: heroIndexOf(ordered)
    // Named app that could not be placed; logged once per apps change.
    readonly property var dropped: droppedApp(list)

    onAppsChanged: {
        var d = droppedApp(apps)
        if (d)
            console.warn("LauncherArc: odd non hero count, dropped " + String(d.name))
    }

    // Local centre x of display slot i.
    function slotX(i) {
        return width / 2 + pitch * (i - centreIndex)
    }
    // Deck x of display slot i (the item sits directly in deck coordinates).
    function deckX(i) {
        return root.x + slotX(i)
    }
    function slotScale(i) {
        return i === heroIndexInList ? heroScale : 1
    }
    function arcY(i) {
        var k = (deckX(i) - arcCentreX) / arcSpan
        return 78 - 48 * k * k
    }
    // Idle drift 1 to 2 px; phase from the distance to the centre slot so
    // mirrored tiles drift in step.
    function driftY(i) {
        return 1.5 + 0.5 * Math.sin(tick * 0.8 + Math.abs(i - centreIndex) * 0.6)
    }

    // ---- magnification -----------------------------------------------------
    // m(d): 1.30 under the pointer, 1.171 one pitch out, 1.006 at two, 1.0
    // beyond 2.2 pitches. d is in pitches.
    function magAt(d) {
        var a = Math.abs(d)
        if (!(a < root.magR))
            return 1
        var c = Math.cos(Math.PI * a / (2 * root.magR))
        return 1 + root.magA * c * c
    }
    // Outward shift in px: integral of (m-1) from the pointer outwards, sign
    // mirrored. 0 under the pointer, 29.5 px at d=1, 38 px beyond R.
    function shiftAt(d) {
        if (!(Math.abs(d) > 0))
            return 0
        var a = Math.abs(d)
        var s
        if (a >= root.magR)
            s = root.magR / 2
        else
            s = a / 2 + root.magR / (2 * Math.PI) * Math.sin(Math.PI * a / root.magR)
        s = s * root.magA * root.pitch
        return d < 0 ? -s : s
    }
    // Distance of slot i from the effective pointer, in pitches. The override
    // parks the bell on a slot without moving the real pointer.
    function pitchOf(i) {
        return (slotX(i) - effectivePointer()) / pitch
    }

    readonly property bool hovered: area.containsMouse || hoverIndexOverride >= 0
    property int hoveredIndex: -1
    readonly property int hoverIndex: hoverIndexOverride >= 0 ? hoverIndexOverride : hoveredIndex

    // Effective pointer x, local. A critically damped spring (spring 278,
    // damping 1.0, mass 1) gives a 60 ms time constant; it is snapped on entry
    // and parked out of range while the pointer is away. hoverX is that
    // centre, kept as a read-only name because tests and probes read it.
    property real pointerX: -10000
    property bool pointerSeen: false
    property real hoverAt: 0
    readonly property real hoverX: pointerX

    // 0 at rest, 1 fully magnified. 90 ms OutCubic in, 220 ms OutCubic out.
    // Driven by an explicit animation, not a Behavior: a Behavior's duration
    // binding is read at start, before the hovered change lands, so an entry
    // would run on the release duration (measured 145 ms instead of 60).
    property real hoverWeight: 0
    NumberAnimation {
        id: weightAnim
        target: root
        property: "hoverWeight"
        easing.type: Easing.OutCubic
    }
    function setHoverWeight(on) {
        weightAnim.stop()
        weightAnim.duration = on ? 90 : 220
        weightAnim.to = on ? 1 : 0
        weightAnim.start()
    }
    onHoveredChanged: root.setHoverWeight(hovered)
    onHoverIndexChanged: {
        root.hoverAt = root.tick
        // One hairline ring per entry, on the tile the pointer just entered.
        var t = root.tileAt(root.hoverIndex)
        if (t)
            t.ring()
    }

    // Pointer smoothing: a critically damped integrator, exact closed form, so
    // it never overshoots and never diverges (Qt's SpringAnimation with a
    // restart per pointer event diverged to -40000 px here, whatever the
    // damping: it is not retargetable in practice). Time constant 60 ms.
    // The 8 ms timer runs only while the pointer is moving or settling and
    // stops as soon as it is home, so nothing runs at rest.
    readonly property real pointerTau: 0.060
    property real pointerTo: -10000
    property real pointerV: 0

    Timer {
        id: pointerTimer
        interval: 8
        repeat: true
        running: false
        onTriggered: root.stepPointer(pointerTimer.interval / 1000)
    }

    function stepPointer(dt) {
        var w = 1 / root.pointerTau
        var x0 = root.pointerX
        var v0 = root.pointerV
        var T = root.pointerTo
        var c = v0 + w * (x0 - T)
        var e = Math.exp(-w * dt)
        root.pointerX = T + (x0 - T + c * dt) * e
        root.pointerV = (v0 - c * w * dt) * e
        if (Math.abs(root.pointerX - T) < 0.4 && Math.abs(root.pointerV) < 10) {
            root.pointerX = T
            root.pointerV = 0
            pointerTimer.stop()
        }
    }
    function trackPointer(x) {
        root.pointerTo = x
        if (!pointerTimer.running)
            pointerTimer.start()
    }
    function snapPointer(x) {
        pointerTimer.stop()
        root.pointerTo = x
        root.pointerX = x
        root.pointerV = 0
    }

    // Pointer x used for one tile, honouring the hover override (tests park the
    // bell on a slot without moving the pointer).
    function effectivePointer() {
        if (hoverIndexOverride >= 0 && hoverIndexOverride < count)
            return slotX(hoverIndexOverride)
        return pointerX
    }

    function tileScale(i) {
        if (!hovered || hoverWeight <= 0)
            return slotScale(i)
        var m = 1 + hoverWeight * (magAt(pitchOf(i)) - 1)
        return slotScale(i) * m * (1 + 0.012 * breathAt(i))
    }
    function tileX(i) {
        if (!hovered || hoverWeight <= 0)
            return slotX(i)
        return slotX(i) + hoverWeight * shiftAt(pitchOf(i))
    }
    // Arc y without the launch hop: arc, idle drift, and the magnification lift
    // of 3 px per 0.1 of scale.
    function tileRestY(i) {
        if (!hovered || hoverWeight <= 0)
            return arcY(i) + driftY(i)
        var lift = 30 * hoverWeight * (magAt(pitchOf(i)) - 1)
        return arcY(i) + driftY(i) - lift
    }
    function tileY(i) {
        return tileRestY(i) + hopAt(i)
    }

    // Gentle breath on the hovered tile only, starting 0.3 s after the pointer
    // arrives (the magnification has settled by then). Pure function of tick:
    // no timer, nothing runs while the pointer is away.
    function breathAt(i) {
        if (hoverIndexOverride >= 0)
            return 0
        if (!hovered || hoverIndex !== i)
            return 0
        var age = root.tick - root.hoverAt
        if (!(age > 0.30))
            return 0
        return Math.sin((age - 0.30) * 2 * Math.PI / 2.4)
    }

    // ---- launching ---------------------------------------------------------
    property int launchIndex: -1
    property real launchAt: -1
    readonly property bool launching: launchIndex >= 0 && launchAt >= 0 && (tick - launchAt) < launchSeconds
    // Dock hop: two hops of 7 px over 900 ms, each 450 ms, OutQuad up and
    // InQuad down. Pure function of tick, so it stops on its own.
    function hopAt(i) {
        if (i !== root.launchIndex || root.launchAt < 0 || !root.launching)
            return 0
        var e = root.tick - root.launchAt
        if (e < 0 || e >= 0.9)
            return 0
        var p = (e % 0.45) / 0.45
        if (p < 0.5) {
            var u = p / 0.5
            return -7 * (1 - (1 - u) * (1 - u))
        }
        var v = (p - 0.5) / 0.5
        return -7 * (1 - v * v)
    }
    function launchFadeAt(i) {
        if (i !== root.launchIndex || root.launchAt < 0)
            return 0
        return Math.max(0, Math.min(1, (root.tick - root.launchAt) / 0.2))
    }

    // per app window state: the live feed when one is wired, the app model's
    // own flags otherwise (the harness and apps.json path).
    function stateOf(app) {
        var e = root.stateEpoch
        if (root.runningApps && typeof root.runningApps.stateFor === "function") {
            var st = root.runningApps.stateFor(app)
            if (st)
                return st
        }
        return {
            running: !!(app && app.running === true),
            focused: !!(app && app.focused === true),
            attention: !!(app && app.urgent === true)
        }
    }
    Connections {
        target: root.runningApps
        function onWindowsChanged() { root.stateEpoch++ }
    }

    function nearestIndex(mx) {
        var best = -1
        var bd = 1e9
        for (var i = 0; i < count; i++) {
            var d = Math.abs(mx - slotX(i))
            if (d < bd) {
                bd = d
                best = i
            }
        }
        return best
    }
    // Test handle: the IconTile at display slot i, or null.
    function tileAt(i) {
        for (var c = 0; c < children.length; c++) {
            var it = children[c]
            if (it && it.index === i && it.app !== undefined)
                return it
        }
        return null
    }

    Repeater {
        model: root.count
        delegate: IconTile {
            id: tile
            required property int index
            // One epoch read per binding, so a feed update re-evaluates them.
            readonly property var st: {
                var e = root.stateEpoch
                return root.stateOf(root.ordered[tile.index])
            }
            app: root.ordered[index]
            launches: app && app.launches ? app.launches : 0
            clock: root.tick
            running: st.running
            focused: st.focused
            attention: st.attention
            launching: root.launching && root.launchIndex === tile.index && !st.running
            launchFade: root.launchFadeAt(tile.index)
            breath: root.breathAt(tile.index)
            x: root.tileX(index) - 32
            y: root.tileY(index) - 32
            scale: root.tileScale(index) * pressVis
        }
    }

    // Name of the hovered app, under its tile, uppercase label. Fades in at
    // 120 ms (was 160) and follows the lifted tile.
    Text {
        id: hoverLabel
        visible: opacity > 0.01
        opacity: root.hovered && root.hoverIndex >= 0 && root.hoverIndex < root.count ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
        text: root.hoverIndex >= 0 && root.hoverIndex < root.count ? String(root.ordered[root.hoverIndex].name).toUpperCase() : ""
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.sizeLabel
        font.weight: 500
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeLabel
        x: Math.max(4, Math.min(root.width - width - 4, root.slotX(root.hoverIndex) - width / 2))
        y: root.tileRestY(root.hoverIndex) + 64
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        onPositionChanged: (mouse) => {
            root.hoveredIndex = root.nearestIndex(mouse.x)
            // Entry snaps (no lag on the first hover); within-hover moves run
            // through the damped integrator.
            if (!root.pointerSeen || root.pointerX < -9000)
                root.snapPointer(mouse.x)
            else
                root.trackPointer(mouse.x)
            root.pointerSeen = true
        }
        onExited: {
            root.hoveredIndex = -1
            root.pointerSeen = false
            // Keep the pointer where it left so the bell fades in place while
            // hoverWeight eases to 0; the next entry snaps to the new spot.
            pointerTimer.stop()
            root.pointerV = 0
        }
        onPressed: (mouse) => {
            var i = root.nearestIndex(mouse.x)
            root.hoveredIndex = i
            var t = root.tileAt(i)
            if (t) {
                t.dip()
                t.ring()
            }
        }
        onClicked: {
            if (root.hoverIndex >= 0 && root.hoverIndex < root.count) {
                root.launchIndex = root.hoverIndex
                root.launchAt = root.tick
                root.launchRequested(root.ordered[root.hoverIndex])
            }
        }
    }
}
