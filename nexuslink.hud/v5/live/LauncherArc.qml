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
// SMOOTHING (round 7): entry snaps (no lag on the first hover, the FIX-HOVER
// rule: first visible change within a frame) and then the magnification ramps
// on a cubic bezier, 260 ms [0.22, 1.0, 0.36, 1.0, 1, 1]. Release is a 480 ms
// ramp on [0.4, 0.0, 0.2, 1.0, 1, 1], and it only starts after the pointer has
// been off the row for 140 ms (hysteresis: a brush past the edge never
// collapses the row; re-entering inside that window cancels the return).
// Nothing moves while the pointer is away: the follow stops itself,
// hoverWeight rests at 0, and the only idle motion is the running dot breath
// driven by `tick`.
//
// FOLLOW (round 8, velocity aware): pointerX is a FIRST ORDER lag, exact per
// step, x += (T - x) * (1 - exp(-dt / tau)), with no velocity state. The old
// critically damped spring carried a velocity, so it lagged 2 * v * tau at a
// constant speed and coasted through a pointer reversal: measured 207 px peak
// at 2500 px/s on the deterministic probe, and no tau can fix a reversal.
//   tau(speed) = clamp(followTauSlowMs - (followTauSlowMs - followTauFastMs)
//     * speed / followSpeedMaxPxS, followTauFastMs, followTauSlowMs) / 1000
//   90 ms at rest down to 25 ms at 2500 px/s. Speed is the pointer delta over
//   the real step dt (the live timers coalesce to the render loop, so a fixed
//   step would under-integrate), clamped to 2 * followSpeedMaxPxS, with an
//   instant attack and a speedTauMs 60 release (the max of the two): a fast
//   sweep is stiff from its first tick, a decelerating one does not go soft
//   mid stroke. While the pointer is stationary the last moving tau is held
//   until the bell lands, so it lands at the speed it was travelling. The
//   90 ms rest tau would make the last 0.4 px take 200 ms (measured).
//   lead: for one step of dt the target must lead by
//     v * dt * exp(-dt/tau) / (1 - exp(-dt/tau))   (~ v * (tau - dt/2))
//   so the bell arrives exactly on the pointer. A fixed 0.025 s lead is that
//   value only at the 25 ms floor; at 1200 px/s it leaves 40 px and the settle
//   target cannot be met (measured 256 ms). followTrailPx 2 is subtracted so
//   the bell trails the pointer by 2 px while moving: the peak never covers the
//   cursor and the snap test cannot fire mid stroke. At rest the lead is zero
//   and the bell lands on the pointer. Measured on the deterministic probe:
//   2 px peak lag at 2500 px/s, 96 ms settle95, 0 percent overshoot, 0 jitter
//   at a paused pointer, timer stopped at home.
//
// SHAPE FILTER (round 8): the magnification shape (magAt, push, lift) reads a
// second pointer, shapeX, which is pointerX through shapeTauMs 6. The follow
// stays tight (2 px lag) while the bell cannot step a whole pointer event in
// one frame: a 34 px pointer step moves the shape 0.75 of the way in 8 ms, so
// the 0.06 scale delta per frame rule holds. Steady lag of the shape is 15 px
// at 2500 px/s.
//
// ENTRY RAMP (round 8): entryWeight ramps 0 to 1 over entryRampMs 170 on the
// in-bezier [0.22, 1.0, 0.36, 1.0, 1, 1], started on a fresh hover entry (not
// on a re-entry inside the hold or the return, so the bulge never collapses).
// It multiplies the magnification AMPLITUDE only: m_eff = 1 + hoverWeight *
// entryWeight * (magAt(d) - 1), the push term in tileX, and the arc lift in
// tileRestY. The hero's base scale 1.30 never ramps. Exit rides hoverWeight
// down over 480 ms, so the row closes smoothly instead of snapping.
//
// ROW SLEW (round 8): rowSlewPxPerSec 360 (6 px per 60 Hz frame), per second
// so it is frame rate independent (a step is capped at rowSlewMaxStepS 1/60
// so a long frame cannot spend a burst). ONE scalar gain rowGain in 0..1
// multiplies every tile's push, so left and right stay exactly mirrored. Each
// step the gain takes the largest value that keeps every tile offset within
// the slew budget of its previous rendered offset; where a tile's push crosses
// zero under it (the pointer over its slot, a mirror hover) no gain can help,
// so a per tile clamp carries that offset across at the same rate. The clamp
// is symmetric, so mirror pairs stay mirrored. The hover override (tests, no
// pointer at all) lands the shape at once: there is no sweep to smooth. The
// follow timer keeps running while the gain, the clamp or the entry ramp is
// still easing after pointerX is home, and only then stops.
Item {
    id: root

    property var apps: []
    property real tick: 0
    // false while the deck is paused (game mode): the 8 ms pointer follow loop
    // is the only timer this band owns, and a dark surface has no pointer.
    property bool shown: true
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
    // Motion timing (defaults). Ramp in 260 ms, return 480 ms, both on cubic
    // beziers; the return waits magHoldMs after the pointer leaves the row.
    readonly property int magInMs: 260
    readonly property int magOutMs: 480
    readonly property int magHoldMs: 140
    // Velocity aware follow (round 8, defaults, see the header). tau falls
    // from followTauSlowMs at rest to followTauFastMs at followSpeedMaxPxS;
    // speedTauMs is the release of the speed estimate; leadSeconds is the
    // nominal feed forward at the fast tau (the step exact lead is used);
    // followTrailPx is the standing trail while moving.
    readonly property int followTauSlowMs: 90
    readonly property int followTauFastMs: 25
    readonly property real followSpeedMaxPxS: 2500
    readonly property real speedTauMs: 60
    readonly property real leadSeconds: 0.025
    readonly property real followTrailPx: 2
    // Magnification shape filter: the bell SHAPE (magAt, push, lift) follows
    // the follow pointer through a 6 ms lag, so a pointer that arrives in
    // steps cannot jump the magnification by a whole step in one frame. It is
    // short enough that the shape still sits on the pointer (15 px at
    // 2500 px/s), long enough for the 0.06 scale delta per frame rule.
    readonly property real shapeTauMs: 6
    // Below this the pointer counts as stationary and the landing tau is held.
    readonly property real followRestSpeedPxS: 5
    // Longest real dt one step integrates (a stalled event loop must not
    // teleport the bell); the follow timer also runs at the render rate here.
    readonly property real followMaxStepS: 0.05
    // Entry amplitude ramp (round 8): 170 ms on the in-bezier, amplitude only.
    readonly property int entryRampMs: 170
    // Row slew limit (round 8): 360 px/s, one scalar gain on every push.
    readonly property real rowSlewPxPerSec: 360
    readonly property real rowSlewMaxStepS: 1 / 60
    // Qt warns "Unable to assign [undefined] to QQmlEasing::Type" when a
    // Behavior's inner animation names Easing.BezierSpline inline (it resolves,
    // but logs). Reading the enum from a property is clean and identical.
    readonly property int bezierType: Easing.BezierSpline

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

    // Effective pointer x, local. A velocity aware first order lag (see the
    // header); it is snapped on entry and parked out of range while the pointer
    // is away. hoverX is that centre, kept as a read-only name because tests
    // and probes read it.
    property real pointerX: -10000
    // Shape pointer: pointerX through shapeTauMs. The magnification reads this,
    // the follow metrics and hoverX read pointerX.
    property real shapeX: -10000
    property bool pointerSeen: false
    property real hoverAt: 0
    readonly property real hoverX: pointerX

    // 0 at rest, 1 fully magnified. In: 260 ms bezier [0.22,1.0,0.36,1.0,1,1].
    // Out: 480 ms bezier [0.4,0.0,0.2,1.0,1,1]. Two explicit animations, not a
    // Behavior: a Behavior's duration and easing bindings are read at start,
    // before the hovered change lands (measured in round 6: entry ran on the
    // release curve).
    property real hoverWeight: 0
    // Magnification latch: true from hover entry until the return ramp lands.
    // Everything that follows the magnification (scale, neighbour shift, arc
    // lift) rides this flag plus hoverWeight, so leaving the row holds the
    // magnified state for magHoldMs before anything moves back.
    property bool magOn: false
    // Entry amplitude ramp (round 8): 0 at a fresh entry, 1 once the bulge is
    // fully open. Multiplies the magnification amplitude only (see the header).
    property real entryWeight: 0
    // Row slew gain (round 8): one scalar in 0..1 on every tile's push, stepped
    // by the follow timer so left and right stay exactly mirrored.
    property real rowGain: 1
    // Rendered push per tile (rowGain * push, per tile clamped). tileX reads
    // this, never the live push, so the slew budget is measured against what
    // was actually on screen last step.
    property var rowOff: []
    // A hover or override change has been asked for but the row has not seen a
    // non zero push yet. The timer may not stop before that, or a fresh entry
    // whose ramp has not produced a frame yet would freeze the row closed.
    property bool rowPending: false
    // Tile whose breath continues through the hold (hoverIndex is -1 while the
    // pointer is off the row).
    property int breathIndex: -1

    NumberAnimation {
        id: weightIn
        target: root
        property: "hoverWeight"
        to: 1
        duration: root.magInMs
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
    }
    NumberAnimation {
        id: weightOut
        target: root
        property: "hoverWeight"
        to: 0
        duration: root.magOutMs
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.4, 0.0, 0.2, 1.0, 1.0, 1.0]
        onFinished: {
            if (root.hovered)
                return
            root.magOn = false
            root.breathIndex = -1
            root.hoverWeight = 0
            root.entryWeight = 0
        }
    }
    // Entry amplitude ramp: 170 ms on the in-bezier, started on a fresh entry
    // only. The hero's base scale never ramps; only the magnification does.
    NumberAnimation {
        id: entryIn
        target: root
        property: "entryWeight"
        to: 1
        duration: root.entryRampMs
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
    }
    // Hysteresis: the return ramp is armed on leave and disarmed on re-entry.
    Timer {
        id: leaveHold
        interval: root.magHoldMs
        repeat: false
        onTriggered: {
            weightIn.stop()
            weightOut.restart()
        }
    }
    function setHoverWeight(on) {
        // The row gain and the entry ramp are stepped by the follow timer, so
        // it has to run through any hover change, not only pointer motion.
        root.rowPending = true
        root.kickFollow()
        if (on) {
            leaveHold.stop()
            // Fresh entry only: re-entering during the hold or the return keeps
            // entryWeight, so the bulge never collapses and re-ramps.
            if (!root.magOn) {
                root.entryWeight = 0
                entryIn.restart()
            }
            root.magOn = true
            weightOut.stop()
            weightIn.restart()
        } else if (root.magOn) {
            // Do not ramp yet: hold the magnified state, then start the return.
            leaveHold.restart()
        }
    }
    onHoveredChanged: root.setHoverWeight(hovered)
    // The override parks the bell without pointer motion; the row still has to
    // slew to the new shape, so it needs the follow timer as well.
    onHoverIndexOverrideChanged: {
        root.rowPending = true
        root.kickFollow()
    }
    onHoverIndexChanged: {
        root.hoverAt = root.tick
        if (root.hoverIndex >= 0)
            root.breathIndex = root.hoverIndex
        // Two hairline ripple rings per entry, on the tile the pointer just
        // entered.
        var t = root.tileAt(root.hoverIndex)
        if (t)
            t.ring()
    }

    // Pointer follow (round 8). First order, exact per step, no velocity state:
    // it cannot overshoot a fixed target and it turns with the pointer instead
    // of coasting through a reversal. tau follows speed; the lead cancels the
    // lag of the step about to be taken (see the header). The 8 ms timer runs
    // while the pointer moves or settles or the row is still easing, and stops
    // only when all three are home, so nothing runs at rest.
    readonly property real pointerTau: followTauSlowMs / 1000
    property real pointerTo: -10000
    property real pointerV: 0
    property real pointerLast: -10000
    property real pointerSpeed: 0
    property real pointerTauHeld: followTauSlowMs / 1000
    property double lastStepMs: 0

    Timer {
        id: pointerTimer
        interval: 8
        repeat: true
        running: false
        // Real elapsed dt: the live timers coalesce to the render loop here
        // (~30 ms), so a fixed 8 ms step would run the follow four times slow
        // and turn a 150 ms landing into 600 ms. One timer tick is one rendered
        // frame, so the row slew budget is spent once per frame.
        onTriggered: root.advanceFollow(true)
    }
    // Pause lands mid-follow as well as at rest: a game taking the output stops
    // the follow here instead of waiting for it to settle.
    onShownChanged: {
        if (!root.shown)
            pointerTimer.stop()
    }
    // Tests only: pause evidence (tst_gamemode.qml).
    readonly property bool pointerFollowRunning: pointerTimer.running

    function followTauAt(speed) {
        var s = Math.abs(speed)
        var ms = root.followTauSlowMs
                 - (root.followTauSlowMs - root.followTauFastMs) * s / root.followSpeedMaxPxS
        return Math.max(root.followTauFastMs, Math.min(root.followTauSlowMs, ms)) / 1000
    }
    // Lead in px for one step: the distance the first order lag falls behind
    // over dt at this speed. ~ v * (tau - dt/2); equals v * leadSeconds at the
    // 25 ms floor. The trail is subtracted so the bell never covers the cursor.
    function followLeadAt(speed, tau, dt) {
        if (!(Math.abs(speed) > 0))
            return 0
        var lead
        if (dt > 0.0005) {
            var e = Math.exp(-dt / tau)
            lead = speed * dt * e / (1 - e)
        } else {
            lead = speed * Math.max(root.leadSeconds, tau)
        }
        return lead - (speed > 0 ? root.followTrailPx : -root.followTrailPx)
    }
    // One step with the real elapsed dt. Called from the pointer events (so the
    // bell keeps up at event rate, ~250 Hz, not at the ~30 ms render rate) and
    // from pointerTimer. The row gain is stepped only on the timer tick, i.e.
    // once per rendered frame, so its 6 px per frame budget is spent once.
    function advanceFollow(frameTick) {
        if (!root.shown)
            return
        var now = Date.now()
        var dt = (now - root.lastStepMs) / 1000
        // Same millisecond: do not step. A floor here would hand every queued
        // event a fresh budget and the row would out-run its px/s limit.
        if (!(dt > 0.0005))
            return
        root.lastStepMs = now
        if (dt > root.followMaxStepS)
            dt = root.followMaxStepS
        var home = root.stepPointer(dt)
        if (!frameTick)
            return
        var rowDone = root.stepRow(dt)
        // The timer also carries the row: it may not stop while any ramp is
        // still easing, or the gain would freeze mid open or mid close.
        var steady = !entryIn.running && !weightIn.running && !weightOut.running && !leaveHold.running
        if (home && rowDone && steady && !root.rowPending)
            pointerTimer.stop()
    }
    // Returns true when the bell is home (at the pointer, at rest).
    function stepPointer(dt) {
        var vmax = root.followSpeedMaxPxS
        var raw = (root.pointerTo - root.pointerLast) / dt
        raw = Math.max(-2 * vmax, Math.min(2 * vmax, raw))
        root.pointerLast = root.pointerTo
        // Speed: instant attack, speedTauMs release, so a fast sweep is stiff
        // from its first tick and a decelerating one does not go soft mid stroke.
        var a = 1 - Math.exp(-dt * 1000 / root.speedTauMs)
        root.pointerSpeed += (raw - root.pointerSpeed) * a
        var speed = Math.max(Math.abs(raw), Math.abs(root.pointerSpeed))
        var tauNow = root.followTauAt(speed)
        var moving = Math.abs(raw) > root.followRestSpeedPxS
        if (moving)
            root.pointerTauHeld = tauNow
        // Stationary: hold the last moving tau until the bell lands, so it
        // lands at the speed it was travelling instead of the 90 ms rest tau.
        var tau = moving ? tauNow : root.pointerTauHeld
        var T = root.pointerTo
        if (moving)
            T += root.followLeadAt(raw, tau, dt)
        var k = 1 - Math.exp(-dt / tau)
        root.pointerX += (T - root.pointerX) * k
        root.pointerV = (T - root.pointerX) / tau
        var home = Math.abs(root.pointerX - T) < 0.4 && Math.abs(root.pointerV) < 10 && !moving
        if (home) {
            root.pointerX = T
            root.pointerV = 0
            root.pointerSpeed = 0
        }
        // Shape pointer: a short first order lag on the follow pointer, so the
        // magnification cannot step a whole pointer event in one frame.
        var sk = 1 - Math.exp(-dt / (root.shapeTauMs / 1000))
        if (root.shapeX < -9000) {
            root.shapeX = root.pointerX
        } else {
            root.shapeX += (root.pointerX - root.shapeX) * sk
            if (Math.abs(root.pointerX - root.shapeX) < 0.02)
                root.shapeX = root.pointerX
        }
        home = home && Math.abs(root.shapeX - root.pointerX) < 0.05
        return home
    }
    // One scalar gain on every tile's push, stepped so no tile offset moves
    // faster than rowSlewPxPerSec. Returns true when the row is done easing.
    function stepRow(dt) {
        var n = root.count
        var p = []
        var maxAbs = 0
        for (var i = 0; i < n; i++) {
            var v = root.pushAt(i)
            p.push(v)
            maxAbs = Math.max(maxAbs, Math.abs(v))
        }
        if (maxAbs > 0.000001 || !root.magOn)
            root.rowPending = false
        if (!(maxAbs > 0.000001)) {
            root.rowGain = 1
            root.rowOff = []
            return true
        }
        // The hover override parks the bell with no pointer at all (tests):
        // there is no sweep to smooth, so the shape lands at once. A real
        // pointer always has a coordinate and spends the slew budget.
        var lim = root.pointerX < -9000 ? 1e9
                                          : root.rowSlewPxPerSec * Math.min(dt, root.rowSlewMaxStepS)
        // Largest gain in [0, 1] whose every tile stays within lim of its last
        // rendered offset. The feasible set is an interval per tile; intersect.
        var lo = 0
        var hi = 1
        var q = root.rowOff
        for (var j = 0; j < n; j++) {
            var pj = p[j]
            var qj = j < q.length ? q[j] : 0
            if (!(Math.abs(pj) > 0.000001))
                continue
            var a = (qj - lim) / pj
            var b = (qj + lim) / pj
            if (a > b) {
                var t = a
                a = b
                b = t
            }
            lo = Math.max(lo, a)
            hi = Math.min(hi, b)
        }
        // Infeasible means the push crossed zero under a tile (a mirror hover,
        // a fast sweep): no gain can satisfy every tile, so take the full new
        // shape and let the per tile clamp below carry each offset across at
        // the slew rate. A midpoint gain would collapse the row toward zero.
        root.rowGain = lo <= hi ? Math.max(0, Math.min(1, hi)) : 1
        // Hard bound: a tile whose push passes through zero (the pointer over
        // its slot) cannot be scaled to zero by the gain, so every rendered
        // offset also steps at most lim from where it was. The clamp is
        // symmetric, so mirror pairs stay mirrored.
        var off = []
        for (var k = 0; k < n; k++) {
            var prev = k < q.length ? q[k] : 0
            off.push(Math.max(prev - lim, Math.min(prev + lim, root.rowGain * p[k])))
        }
        root.rowOff = off
        var lagMax = 0
        for (var m = 0; m < n; m++)
            lagMax = Math.max(lagMax, Math.abs(off[m] - root.rowGain * p[m]))
        return root.rowGain >= 0.999 && lagMax < 0.01
    }
    function kickFollow() {
        if (!root.shown || pointerTimer.running)
            return
        pointerTimer.start()
    }
    function trackPointer(x) {
        root.pointerTo = x
        if (!root.shown)
            return
        root.kickFollow()
        root.advanceFollow(false)
    }
    function snapPointer(x) {
        pointerTimer.stop()
        root.pointerTo = x
        root.pointerX = x
        root.pointerV = 0
        root.pointerLast = x
        root.shapeX = x
        root.pointerSpeed = 0
        root.pointerTauHeld = root.followTauSlowMs / 1000
        root.lastStepMs = Date.now()
    }

    // Pointer x used for one tile: the shape pointer, or the override slot when
    // tests park the bell without moving the pointer.
    function effectivePointer() {
        if (hoverIndexOverride >= 0 && hoverIndexOverride < count)
            return slotX(hoverIndexOverride)
        return shapeX
    }

    // Target outward push for slot i before the row slew gain: the dock model's
    // shift, scaled by the hover and entry ramps. Zero at rest.
    function pushAt(i) {
        if (!magOn || hoverWeight <= 0 || entryWeight <= 0)
            return 0
        return hoverWeight * entryWeight * shiftAt(pitchOf(i))
    }
    function tileScale(i) {
        if (!magOn || hoverWeight <= 0)
            return slotScale(i)
        var m = 1 + hoverWeight * entryWeight * (magAt(pitchOf(i)) - 1)
        return slotScale(i) * m * (1 + 0.012 * breathAt(i))
    }
    function tileX(i) {
        if (!magOn || hoverWeight <= 0 || entryWeight <= 0)
            return slotX(i)
        return slotX(i) + (i < rowOff.length ? rowOff[i] : 0)
    }
    // Arc y without the launch hop: arc, idle drift, and the magnification lift
    // of 3 px per 0.1 of scale.
    function tileRestY(i) {
        if (!magOn || hoverWeight <= 0)
            return arcY(i) + driftY(i)
        var lift = 30 * hoverWeight * entryWeight * (magAt(pitchOf(i)) - 1)
        return arcY(i) + driftY(i) - lift
    }
    function tileY(i) {
        return tileRestY(i) + hopAt(i)
    }

    // Gentle breath on the hovered tile only, starting 0.3 s after the pointer
    // arrives (the magnification has settled by then). It rides breathIndex, so
    // it continues through the release hold instead of stepping to zero when
    // the pointer leaves. Pure function of tick: no timer, nothing runs while
    // the pointer is away.
    function breathAt(i) {
        if (hoverIndexOverride >= 0)
            return 0
        if (!magOn || breathIndex !== i)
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
    // Dock hop: two hops of 9 px over 1100 ms, each 550 ms, on the in-bezier up
    // and the out-bezier down. Pure function of tick, so it stops on its own.
    function hopAt(i) {
        if (i !== root.launchIndex || root.launchAt < 0 || !root.launching)
            return 0
        var e = root.tick - root.launchAt
        if (e < 0 || e >= 1.1)
            return 0
        var p = (e % 0.55) / 0.55
        if (p < 0.5) {
            var u = p / 0.5
            return -9 * (1 - (1 - u) * (1 - u))
        }
        var v = (p - 0.5) / 0.5
        return -9 * (1 - v * v)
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
            hovered: root.hovered && root.hoverIndex === tile.index
            x: root.tileX(index) - 32
            y: root.tileY(index) - 32
            scale: root.tileScale(index) * pressVis
        }
    }

    // Name of the hovered app, under its tile, uppercase label. Fades in over
    // 180 ms on the in-bezier and rises 6 px with the fade (the y binding reads
    // its own opacity, so the rise rides the opacity animation and needs no
    // second one).
    Text {
        id: hoverLabel
        visible: opacity > 0.01
        opacity: root.hovered && root.hoverIndex >= 0 && root.hoverIndex < root.count ? 1 : 0
        Behavior on opacity {
            NumberAnimation {
                duration: 180
                easing.type: root.bezierType
                easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
            }
        }
        text: root.hoverIndex >= 0 && root.hoverIndex < root.count ? String(root.ordered[root.hoverIndex].name).toUpperCase() : ""
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.sizeLabel
        font.weight: 500
        font.letterSpacing: Tokens.trackLabel * Tokens.sizeLabel
        x: Math.max(4, Math.min(root.width - width - 4, root.slotX(root.hoverIndex) - width / 2))
        y: root.tileRestY(root.hoverIndex) + 64 + 6 * (1 - hoverLabel.opacity)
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
            // hoverWeight eases to 0. The follow timer keeps stepping until the
            // pointer, the entry ramp and the row gain are all home, then stops.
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
