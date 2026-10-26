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
// SMOOTHING (round 7, revised round 8): the effective pointer (pointerX) is a
// critically damped spring whose time constant follows pointer speed
// (followTauSlowMs at rest down to followTauFastMs at followSpeedMaxPxS), so a
// pointer sweep across the row moves the bell without stepping. Entry snaps
// (no lag on the first hover, the FIX-HOVER rule: first visible change within
// a frame) and then the magnification ramps on a cubic bezier, 260 ms
// [0.22, 1.0, 0.36, 1.0, 1, 1]. Release is a 480 ms ramp on
// [0.4, 0.0, 0.2, 1.0, 1, 1], and it only starts after the pointer has been
// off the row for 140 ms (hysteresis: a brush past the edge never collapses
// the row; re-entering inside that window cancels the return). Nothing moves
// while the pointer is away: the spring stops itself, hoverWeight rests at 0,
// and the only idle motion is the running dot breath driven by `tick`.
//
// FOLLOW (round 8, revised round 10): the spring integrates the real pointer
// with a real elapsed dt per step, at pointer-event rate: every pointer event
// calls advanceFollow, which steps once with the elapsed real dt (floor
// followMinStepMs 4 ms, cap followMaxStepS 50 ms); the 8 ms timer only keeps
// the bell settling and the row push converging between events (the live
// timers coalesce to the render loop, so a fixed step would under-integrate).
// Pointer speed is a filtered finite difference (speedTauMs 45, the raw
// difference clamped to +-2 * followSpeedMaxPxS); tau(speed) interpolates
// followTauSlowMs 80 to followTauFastMs 25 over 0..2500 px/s, and the aim
// point leads the pointer by followLeadTauFactor 1.8 times tau times speed:
// a critically damped follower lags 2*v*tau at constant speed, so a
// tau-proportional lead cancels ~90 percent of it at every speed where a
// constant lead cannot. A lead that would carry the bell past the target
// while the pointer still moves is clipped, so a stop lands without
// overshoot. Entry amplitude ramps on entryWeight over entryRampMs 170 ms on
// the in-bezier [0.22, 1.0, 0.36, 1.0, 1, 1], multiplying the scale and lift
// amplitudes (the hero's 1.30 base scale is not part of the ramp; the bulge
// the hero gets from the bell is ramped like every other tile); only a fully
// released row re-ramps, re-entry inside the hold or the return keeps the
// weight. One integration step never advances more than 34 ms
// (followStepCapS, about one 30 Hz frame) even when the real elapsed dt is
// longer, and one row slew step never more than 50 ms (rowSlewMaxStepS), so a
// hitch cannot make the bell or the row jump to catch up. A stroke gate
// (followStroke*) separates jitter from deliberate motion: travel since the
// last reversal under followStrokeStartPx keeps the slow speed filter
// (probed jitter is 12 px peak to peak at most); past it the speed estimate
// is the stroke's own travel over the lookback actually achieved, so a fast
// stroke is followed at once on coarse and fine cadences alike, and the
// lead term is multiplied by the stroke weight so jitter never steers the
// aim point. A reversal - and a fresh stroke, which needs the same
// catch-up - arms strokeRevPending; once the new stroke's weight opens,
// the pending flag hands the bell the new stroke velocity
// (followReverseKeep * the stroke's own windowed estimate, clamped to
// vmax) instead of coasting through the turn or ramping from rest. The
// position clip still bounds the bell at the pointer while it moves, but
// nothing snaps: while the pointer moved this step, one step may advance
// at most the pointer's own displacement plus followCatchUpPx, so a
// post-reversal lag is closed at a crawl, not a jump (measured per-step
// excess 0.90 px at every reversal phase). Neighbour push is a state
// vector pushOff driven by pushWeight, a named 170 ms bezier ramp
// decoupled from the scale/lift
// amplitude; rowSlewPxPerSec stays as a uniform safety cap that contracts
// the whole offset vector, so left and right neighbours stay bit-mirrored;
// hoverIndexOverride is a tests-only parking hook that bypasses both.
// The follow timer stops only when the pointer is home, the push vector has
// converged, no ramp is running and the magnification is off.
//
// DEVIATIONS FROM THE CARD DEFAULTS (all measured on this tree):
//   followTauSlowMs 80 (card 90): tighter rest tracking; deterministic
//     settle at 1200 px/s is 8 ms, no settle regression.
//   speedTauMs 45 (new): one-sided speed filter; strokes only ever raise the
//     estimate through the gate, never lower it.
//   stroke gate 16/17/2 px + lookback 8 ms (new): the floor was 13/14 px;
//     raised to 16/17 so +-7 and +-8 px probe wiggles also stay under the
//     gate (they are copied 1:1 once it opens). Below it the gate stays
//     shut - jitter gain measured 0.011 at 30 Hz and 0.036 at 15 Hz for
//     +-3 to +-8 px (ceilings 0.05 / 0.08). The lookback divides travel by
//     the span actually covered, so coarse real-event steps (30-90 ms)
//     read the stroke average instead of a staircase spike or a dt-floored
//     dip.
//   followStepCapS 34 ms (new): one integration step covers at most about
//     one 30 Hz frame of elapsed time.
//   followMinStepMs 4 + followRevPendingS 60 ms (new): the event-rate
//     stepping floor, and the arming window that lets the velocity handoff
//     wait for stroke weight instead of dying on the reversal step itself.
//   push-in curve [0.3, 0.1, 0.7, 0.9] (card used the band in-curve): the
//     band curve's 4.54x peak slope opens a 38 px offset at ~17 px per
//     60 Hz frame, far over the 6 px row budget; this curve peaks at 1.29x
//     and px60 stays under 6.
//   followBrakePerS 1500 (was 200), followReverseKeep 1.0 (was 3), handoff
//     clamp vmax (was 4 * vmax): the bell now reverses with the stroke's
//     own speed instead of overshooting and relying on the clip. The
//     handoff speed is the stroke's windowed estimate (strokeSpeedEst),
//     accurate from the first sample over the gate, where the blended
//     filter still reads the old direction. Phase peaks are now
//     14.31-16.75 px across all 32 (speed, mode, offset) cells at 2500
//     (bound 20) and 15.50-15.51 at 1200 (bound 16).
//   followCatchUpPx 0.9 (new): while the pointer moved this step the bell
//     may gain at most the pointer's own step plus this cap, so the old
//     clip-to-pointer snap (up to ~13 px of excess in one step, jitter
//     gain 0.099 at 15 Hz) is gone; measured max step excess is 0.90 px
//     on all 32 phase cells. A stopped pointer leaves settling uncapped.
//   Lead gated by strokeWt (new): the aim-point lead is multiplied by the
//     stroke weight, so sub-gate jitter chases a pure spring of T and the
//     filtered speed estimate cannot steer Te. This is what brings 15 Hz
//     jitter gain from 0.099 to 0.036.
//   Clip/cap landing re-tells velocity (new): when a bound lands the bell
//     on a position, v1 becomes the realised step rate (x1 - x0) / dtI
//     instead of the filtered sp - the blend can still read the old
//     direction right after a reversal and would park the bell on the
//     target while the pointer walks away (~32 px stall).
//   followTauFastMs stays at the card's 25 - 16 was tried and rejected:
//     the sharper response pushed frame-to-frame scale deltas over the
//     0.06 magnify budget on slow frames.
//   Mechanism deviations added while repairing, beyond the brief's text:
//     - strokeRevPending also arms on a fresh stroke, not only a reversal:
//       a stroke start is the same catch-up case (bell at rest vs pointer
//       at speed); without it the leg-start transient alone is 25-40 px.
//     - the stroke speed estimate divides travel by the lookback actually
//       achieved (time of the interpolated reference sample), so coarse
//       real-event steps (30-90 ms) read the stroke average instead of a
//       dt-floored underestimate or a staircase spike.
//     - advanceFollow covers the elapsed span in followMaxStepS chunks
//       (substeps) and spends the row slew once per advance: one 60-90 ms
//       coalesced frame used to drop the integration tail (63 px of lag
//       on software) or, without the shared slew budget, move the row
//       twice as fast per frame.
//   rowSlewPxPerSec 150 (was 360), rowSlewMaxStepS 50 ms (was one 60 Hz
//     frame): the cap is now a wall-clock rate, so coalesced frames cannot
//     sum steps past the row budget; px60 stays under 6 in S5. The cap,
//     not the 170 ms pushIn curve, bounds how fast a 38 px offset can
//     open - about 253 ms at 150 px/s - see the row-timing measurement.
Item {
    id: root

    property var apps: []
    property real tick: 0
    // false while the deck is paused (game mode): the 8 ms pointer follow loop
    // is the only timer this band owns, and a dark surface has no pointer.
    property bool shown: true
    // true while a focus view owns the deck: the glyph wash drops its own layer
    // (see ToneGlyph.qml), because a layer.effect inside the layered focus stage
    // does not composite on this Qt build and three tiles drew blank.
    property bool flat: false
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

    // Effective pointer x, local. A critically damped spring whose time
    // constant follows pointer speed (80 ms at rest down to 16 ms at
    // 2500 px/s); it is snapped on entry and parked out of range while the
    // pointer is away. hoverX is that centre, kept as a read-only name
    // because tests and probes read it.
    property real pointerX: -10000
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
        onRunningChanged: {
            if (!running)
                root.settleFollow()
        }
    }
    NumberAnimation {
        id: weightOut
        target: root
        property: "hoverWeight"
        to: 0
        duration: root.magOutMs
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.4, 0.0, 0.2, 1.0, 1.0, 1.0]
        onRunningChanged: {
            if (!running)
                root.settleFollow()
        }
        onFinished: {
            if (root.hovered)
                return
            root.magOn = false
            entryIn.stop()
            pushOut.stop()
            root.pushWeight = 0
            root.entryWeight = 0
            root.breathIndex = -1
            root.hoverWeight = 0
            root.settleFollow()
        }
    }
    // Entry amplitude ramp (round 8): scale and lift read
    // hoverWeight * entryWeight (the row push reads pushWeight below), so the
    // bulge grows in over 170 ms on the in-bezier instead of landing at full
    // amplitude.
    NumberAnimation {
        id: entryIn
        target: root
        property: "entryWeight"
        to: 1
        duration: root.entryRampMs
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
        onRunningChanged: {
            if (!running)
                root.settleFollow()
        }
    }
    // Row push amplitude ramp (decoupled from the scale/lift amplitude): the
    // band's in-curve [0.22,1.0,0.36,1.0] peaks at 4.54x the average slope,
    // about 17 px per 60 Hz frame at the start for a 38 px offset, far over
    // the 6 px cap. This curve peaks at 1.29x, so the push opens at
    // 38 * 1.29 / 170 ms * 16.7 ms = 4.8 px per frame.
    property real pushWeight: 0
    NumberAnimation {
        id: pushIn
        target: root
        property: "pushWeight"
        to: 1
        duration: root.entryRampMs
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.3, 0.1, 0.7, 0.9, 1.0, 1.0]
        onRunningChanged: {
            if (!running)
                root.settleFollow()
        }
    }
    NumberAnimation {
        id: pushOut
        target: root
        property: "pushWeight"
        to: 0
        duration: root.magOutMs
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.4, 0.0, 0.2, 1.0, 1.0, 1.0]
        onRunningChanged: {
            if (!running)
                root.settleFollow()
        }
    }
    // Hysteresis: the return ramp is armed on leave and disarmed on re-entry.
    Timer {
        id: leaveHold
        interval: root.magHoldMs
        repeat: false
        onTriggered: {
            weightIn.stop()
            weightOut.restart()
            pushIn.stop()
            pushOut.restart()
        }
    }
    function setHoverWeight(on) {
        if (on) {
            leaveHold.stop()
            pushOut.stop()
            // Fresh entry only: re-entering during the 140 ms hold or the
            // return keeps entryWeight, so the bulge never collapses.
            if (!root.magOn) {
                root.entryWeight = 0
                root.pushWeight = 0
                entryIn.restart()
            }
            // pushIn restarts on every entry: from 0 on a fresh entry and
            // from the current weight on a re-entry, so the row keeps
            // opening instead of freezing mid-ramp.
            pushIn.restart()
            root.magOn = true
            weightOut.stop()
            weightIn.restart()
        } else if (root.magOn) {
            // Do not ramp yet: hold the magnified state, then start the return.
            leaveHold.restart()
        }
    }
    onHoveredChanged: root.setHoverWeight(hovered)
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

    // Pointer smoothing: a critically damped integrator, exact closed form, so
    // it never overshoots and never diverges (Qt's SpringAnimation with a
    // restart per pointer event diverged to -40000 px here, whatever the
    // damping: it is not retargetable in practice). The time constant follows
    // speed: followTauSlowMs at rest down to followTauFastMs at
    // followSpeedMaxPxS.
    // The 8 ms timer runs only while the pointer is moving or settling or the
    // row push is converging, and stops as soon as both are home, so nothing
    // runs at rest.
    readonly property int followTauSlowMs: 80
    readonly property int followTauFastMs: 25
    readonly property real followSpeedMaxPxS: 2500
    readonly property real speedTauMs: 45
    // Lead seconds = factor * tau(speed): a critically damped follower lags
    // 2*v*tau at constant speed, so a constant 0.025 s lead cancels only 62 px
    // at 2500 px/s; the tau-proportional lead cancels ~90 percent at every
    // speed.
    readonly property real followLeadTauFactor: 1.8
    readonly property real followLandPxS: 5
    // Stroke gate: a stroke is the pointer travel since its last reversal
    // (reversal = followStrokeHystPx against the stroke). Below
    // followStrokeStartPx of travel the stroke is jitter and the speed estimate
    // stays on the slow filter (probed jitter is 12 px peak to peak at most);
    // from followStrokeFullPx of travel the speed estimate is the stroke's own
    // average over the last followStrokeWindowS, so a fast stroke is followed
    // at once instead of after the filter ramps up. The speed is only ever
    // raised by the stroke, never lowered.
    readonly property real followStrokeStartPx: 16
    readonly property real followStrokeFullPx: 17
    readonly property real followStrokeHystPx: 2
    readonly property real followStrokeWindowS: 0.008
    // Reversal: when the bell moves away from the target its lead is dropped
    // and its velocity decays at followBrakePerS; on a reversal of a full
    // stroke the bell takes the new stroke velocity (followReverseKeep *
    // the stroke's own windowed estimate) instead of coasting through the
    // turn. Bounded by followSpeedMaxPxS.
    readonly property real followBrakePerS: 1500
    readonly property real followReverseKeep: 1.0
    // Bounded catch-up: while the pointer is moving, one step may advance
    // the bell at most the pointer's own displacement plus this many px, so
    // the bell can never snap onto the pointer from far (the old position
    // clip could jump tens of px in one step). A stopped pointer moves 0,
    // so settling is never capped.
    readonly property real followCatchUpPx: 0.9
    readonly property real followMaxStepS: 0.05
    readonly property real followStepCapS: 0.034
    // Cadence floor: pointer events step the integrator at event rate; a
    // delivery burst under this many real milliseconds adds no extra step.
    readonly property real followMinStepMs: 4
    // Reversal handoff arming window: the handoff may fire any step inside
    // this many stroke-clock seconds after the reversal is detected, once the
    // new stroke has built weight. Needed because the single-step flag misses
    // the window while strokeWt is still 0.
    readonly property real followRevPendingS: 0.06
    readonly property int entryRampMs: 170
    readonly property real rowSlewPxPerSec: 150
    readonly property real rowSlewMaxStepS: 0.05
    readonly property real pointerTau: followTauSlowMs / 1000
    property real pointerTo: -10000
    property real pointerV: 0
    property real pointerLast: -10000
    property real pointerSpeed: 0
    property int strokeDir: 0
    property real strokeExt: 0
    property real strokeExtT: 0
    property real strokeStart: 0
    property real strokeT0: 0
    property real strokeClock: 0
    property real strokeWt: 0
    property real strokeSpeedEst: 0
    property bool strokeRevPending: false
    property real strokeRevClock: 0
    // Stroke history as a ring buffer: two parallel arrays of fixed length,
    // filled once. strokeHistHead indexes the oldest live sample,
    // strokeHistCount the live count; the list is capped at 40 samples.
    property var strokeHistT: new Array(64).fill(0)
    property var strokeHistX: new Array(64).fill(0)
    property int strokeHistHead: 0
    property int strokeHistCount: 0
    property double lastStepMs: 0
    property real entryWeight: 0
    property var pushOff: []
    // Reused target scratch for stepPush: pushOff only ever holds a fresh
    // array (a var property needs a new reference to notify), never this one.
    property var pushScratch: new Array(64)

    Timer {
        id: pointerTimer
        interval: 8
        repeat: true
        running: false
        // Real elapsed dt: the live timers coalesce to the render loop, so a
        // fixed 0.008 under-integrates. The timer only carries settle and
        // push; pointer events step at their own rate through advanceFollow.
        onTriggered: root.advanceFollow()
    }
    // Pause lands mid-follow as well as at rest: the integrator settles in about
    // 300 ms, so a game taking the output stops it here instead of waiting.
    onShownChanged: {
        if (!root.shown)
            pointerTimer.stop()
        else
            root.kickFollow()
    }
    // Tests only: pause evidence (tst_gamemode.qml).
    readonly property bool pointerFollowRunning: pointerTimer.running

    function followTauAt(speed) {
        var s = Math.abs(speed)
        var ms = followTauSlowMs - (followTauSlowMs - followTauFastMs) * s / followSpeedMaxPxS
        return Math.max(followTauFastMs, Math.min(followTauSlowMs, ms)) / 1000
    }
    function startFollow() {
        if (!root.shown || pointerTimer.running)
            return
        root.lastStepMs = Date.now() - 8
        pointerTimer.start()
    }
    // Integrator steps with the real elapsed dt, at pointer-event rate.
    // Called from every pointer event and from the 8 ms timer; below
    // followMinStepMs of real elapsed time it is a no-op. The elapsed span is
    // covered in chunks of at most followMaxStepS so a long-coalesced frame
    // drops no integration time; stepPointer's own dtI cap bounds each step.
    function advanceFollow() {
        var el = Date.now() - root.lastStepMs
        if (el < root.followMinStepMs)
            return
        root.lastStepMs = Date.now()
        var total = el
        var first = true
        while (el > 0) {
            var d = Math.min(el, root.followMaxStepS * 1000)
            // The row slew spends its budget once per advance, on the same
            // capped dt a single step would have used, so substeps cannot
            // move the row faster than the wall-clock rate allows.
            root.stepPointer(Math.max(0.001, d / 1000),
                             first ? Math.max(0.001, Math.min(total, root.followMaxStepS * 1000) / 1000) : 0.0001)
            first = false
            el -= d
        }
    }
    function resetStroke(x) {
        root.strokeDir = 0
        root.strokeExt = x
        root.strokeHistHead = 0
        root.strokeHistCount = 0
        root.strokeWt = 0
        root.strokeSpeedEst = 0
        root.strokeRevPending = false
        root.strokeRevClock = 0
    }
    // Stroke bookkeeping for one step; returns nothing, raises pointerSpeed
    // through the stroke average when the stroke is a full one.
    function stepStroke(T, dt) {
        root.strokeClock += dt
        // Ring-buffer push of (strokeClock, T); the list stays capped at 40.
        var wr = (root.strokeHistHead + root.strokeHistCount) % 64
        root.strokeHistT[wr] = root.strokeClock
        root.strokeHistX[wr] = T
        if (root.strokeHistCount < 40) {
            root.strokeHistCount++
        } else {
            root.strokeHistHead = (root.strokeHistHead + 1) % 64
        }
        var hyst = root.followStrokeHystPx
        if (root.strokeDir === 0) {
            if (Math.abs(T - root.strokeExt) >= hyst) {
                // A new stroke is the same handoff case as a reversal: the
                // bell's old velocity is wrong for the new direction (zero
                // here), so the pending flag arms it until the stroke weight
                // opens or the window expires.
                root.strokeRevPending = true
                root.strokeRevClock = root.strokeClock
                root.strokeDir = T > root.strokeExt ? 1 : -1
                root.strokeStart = root.strokeExt
                root.strokeT0 = root.strokeClock - dt
                root.strokeExt = T
                root.strokeExtT = root.strokeClock
            }
        } else {
            var m = root.strokeDir * (T - root.strokeExt)
            if (m > 0) {
                root.strokeExt = T
                root.strokeExtT = root.strokeClock
            } else if (m < -hyst) {
                root.strokeRevPending = true
                root.strokeRevClock = root.strokeClock
                root.strokeDir = -root.strokeDir
                root.strokeStart = root.strokeExt
                root.strokeT0 = root.strokeExtT
                root.strokeExt = T
                root.strokeExtT = root.strokeClock
            }
        }
        if (root.strokeDir === 0)
            return
        var d0 = root.followStrokeStartPx
        var d = Math.max(0, root.strokeDir * (T - root.strokeStart))
        var wt = Math.max(0, Math.min(1, (d - d0) / Math.max(1e-6, root.followStrokeFullPx - d0)))
        root.strokeWt = wt
        if (wt <= 0)
            return
        var tw0 = Math.max(root.strokeClock - root.followStrokeWindowS, root.strokeT0)
        var tref = root.strokeStart
        var tTime = root.strokeT0
        if (tw0 > root.strokeT0) {
            var head = root.strokeHistHead
            var cnt = root.strokeHistCount
            tref = root.strokeHistX[head]
            tTime = root.strokeHistT[head]
            for (var i = cnt - 1; i > 0; i--) {
                var ip = (head + i - 1) % 64
                if (root.strokeHistT[ip] <= tw0) {
                    var ic = (head + i) % 64
                    tref = root.strokeHistX[ip]
                           + (root.strokeHistX[ic] - root.strokeHistX[ip])
                             * (tw0 - root.strokeHistT[ip])
                             / (root.strokeHistT[ic] - root.strokeHistT[ip])
                    tTime = tw0
                    break
                }
            }
        }
        var vmax2 = 2 * root.followSpeedMaxPxS
        // The speed estimate is the travel over the lookback actually
        // achieved (tTime), divided by that span: on coarse real-event steps
        // the history is sparse, so this reads the average over the samples
        // that exist instead of spiking on the staircase or sinking on a
        // dt-floored span.
        var spw = Math.max(-vmax2, Math.min(vmax2, (T - tref) / Math.max(0.0005, root.strokeClock - tTime)))
        root.strokeSpeedEst = spw
        var sp = root.pointerSpeed
        if (Math.abs(spw) > Math.abs(sp) || spw * sp < 0)
            root.pointerSpeed = sp + wt * (spw - sp)
    }
    function stepPointer(dt, pushDt) {
        var T = root.pointerTo
        var vmax = root.followSpeedMaxPxS
        var dT = T - root.pointerLast
        var raw = Math.max(-2 * vmax, Math.min(2 * vmax, dT / dt))
        root.pointerLast = T
        root.pointerSpeed += (raw - root.pointerSpeed) * (1 - Math.exp(-dt * 1000 / root.speedTauMs))
        root.strokeWt = 0
        root.stepStroke(T, dt)
        var sp = root.pointerSpeed
        var tau = root.followTauAt(sp)
        var w = 1 / tau
        var x0 = root.pointerX
        var v0 = root.pointerV
        // Bell moving away from the target: no lead, and its velocity decays.
        var away = v0 * (T - x0) < 0
        // The lead is gated by the stroke weight as well: sub-gate jitter
        // (strokeWt 0) gets a pure spring chase of T, so the filtered speed
        // estimate cannot steer the aim point while the stroke is unproven.
        var Te = T + (away ? 0 : Math.max(-vmax, Math.min(vmax, sp)) * root.followLeadTauFactor * tau * root.strokeWt)
        // One step never advances more than followStepCapS, so a hitch in the
        // real dt cannot make the bell jump to catch up.
        var dtI = Math.min(dt, root.followStepCapS)
        if (away)
            v0 *= Math.exp(-dtI * root.followBrakePerS)
        if (root.strokeRevPending && root.strokeClock - root.strokeRevClock > root.followRevPendingS)
            root.strokeRevPending = false
        if (root.strokeRevPending && root.strokeWt > 0
                && Math.abs(root.strokeSpeedEst) > 200) {
            // Stroke-scale handoff: the bell takes the new stroke's own
            // windowed estimate (accurate from the first sample over the
            // gate, unlike the blended filter which still holds the old
            // direction). Clamped at vmax: the catch-up cap below bounds
            // every step anyway, so more speed only re-arms the snap.
            v0 = Math.max(-vmax, Math.min(vmax, root.followReverseKeep * root.strokeSpeedEst))
            root.strokeRevPending = false
        }
        var c = v0 + w * (x0 - Te)
        var e = Math.exp(-w * dtI)
        var x1 = Te + (x0 - Te + c * dtI) * e
        var v1 = (v0 - c * w * dtI) * e
        // The bell never leads the pointer: a lead that carries it past the
        // target while the pointer is still moving is clipped, so a stop
        // lands without overshoot.
        var landed = false
        if (sp > 0 && x1 > T) {
            x1 = T
            landed = true
        } else if (sp < 0 && x1 < T) {
            x1 = T
            landed = true
        }
        // Bounded catch-up: while the pointer moved this step (|dT| > 0) the
        // bell may advance at most the pointer's own step plus
        // followCatchUpPx, so catching up a post-reversal lag is a crawl,
        // never a snap. |dT| = 0 with a stopped pointer leaves the settle
        // rate alone.
        var ptrStep = Math.abs(dT)
        if (ptrStep > 0) {
            var dx = x1 - x0
            var mxStep = ptrStep + root.followCatchUpPx
            if (dx > mxStep || dx < -mxStep) {
                x1 = x0 + (dx > 0 ? mxStep : -mxStep)
                landed = true
            }
        }
        // Any landing on a bound re-tells the velocity as the realised step
        // rate: the blended estimate can still read the old direction right
        // after a reversal and would park the bell on the target while the
        // pointer walks away.
        if (landed)
            v1 = (x1 - x0) / dtI
        var land = root.followLandPxS
        var home = Math.abs(x1 - T) < 0.4 && Math.abs(v1) < 10 && Math.abs(sp) < land
        if (home) {
            x1 = T
            v1 = 0
            root.pointerSpeed = 0
        }
        root.pointerX = x1
        root.pointerV = v1
        // The row slew spends the real elapsed dt (already capped at
        // followMaxStepS by the caller, or pushed once per advance), so
        // lim = rowSlewPxPerSec * dt tracks wall time.
        var pushDone = root.stepPush(pushDt === undefined ? dt : pushDt)
        // Stop when the bell is parked on the target, the row push is
        // converged and no ramp can still move the row. Hovering at rest is
        // still idle: the timer must not run just because magOn is engaged.
        var idle = !weightIn.running && !weightOut.running
                   && !entryIn.running && !pushIn.running && !pushOut.running
        if (home && pushDone && idle)
            pointerTimer.stop()
    }
    // Settle check called the moment any ramp finishes: if the pointer is
    // home and every animation is stopped, snap the offsets onto the exact
    // targets and stop the timer on this event, not one tick later.
    function settleFollow() {
        if (!pointerTimer.running)
            return
        if (root.pointerX !== root.pointerTo || root.pointerV !== 0)
            return
        if (weightIn.running || weightOut.running || entryIn.running
            || pushIn.running || pushOut.running)
            return
        if (root.pushGap() !== 0)
            return
        var n = root.count
        var t = new Array(n)
        for (var i = 0; i < n; i++)
            t[i] = root.pushTarget(i)
        root.pushOff = t
        pointerTimer.stop()
    }
    function trackPointer(x) {
        root.pointerTo = x
        root.startFollow()
        root.advanceFollow()
    }
    function snapPointer(x) {
        pointerTimer.stop()
        root.pointerTo = x
        root.pointerX = x
        root.pointerV = 0
        root.pointerLast = x
        root.pointerSpeed = 0
        root.resetStroke(x)
    }

    // Neighbour push: a state vector eased toward the target offsets, capped at
    // rowSlewPxPerSec. The whole vector contracts uniformly each step, so the
    // left and right halves stay mirrored while the row opens or closes.
    // The amplitude is pushWeight, driven by the pushIn/pushOut bezier ramps;
    // the scale and lift amplitudes keep reading hoverWeight * entryWeight.
    function pushTarget(i) {
        if (!root.magOn)
            return 0
        return root.pushWeight * root.shiftAt(root.pitchOf(i))
    }
    function pushGap() {
        var m = 0
        for (var i = 0; i < root.count; i++) {
            var c = i < root.pushOff.length ? root.pushOff[i] : 0
            var d = Math.abs(root.pushTarget(i) - c)
            if (d > m)
                m = d
        }
        return m
    }
    // Amplitude of the push pattern: pushWeight while the magnification is on.
    function pushAmpTarget() {
        return root.magOn ? root.pushWeight : 0
    }
    function stepPush(dt) {
        var n = root.count
        var cur = root.pushOff
        var amp = root.pushAmpTarget()
        // The override is a tests-only parking hook: it bypasses the easing
        // and the slew so a parked bell lands on the target offsets at once.
        var parked = root.hoverIndexOverride >= 0
        var a0 = amp
        var tgt = root.pushScratch
        if (tgt.length < n)
            tgt.length = n
        var mx = 0
        for (var i = 0; i < n; i++) {
            var t = root.magOn ? a0 * root.shiftAt(root.pitchOf(i)) : 0
            tgt[i] = t
            var d = Math.abs(t - (i < cur.length ? cur[i] : 0))
            if (d > mx)
                mx = d
        }
        if (parked) {
            if (mx > 0 || cur.length !== n)
                root.pushOff = tgt.slice(0, n)
            return !(weightIn.running || weightOut.running
                     || entryIn.running || pushIn.running || pushOut.running)
        }
        var lim = root.rowSlewPxPerSec * Math.min(dt, root.rowSlewMaxStepS)
        // Landing writes the exact target, so converged offsets are
        // bit-identical to pushWeight * shiftAt and mirrored neighbours stay
        // mirrored.
        if (mx <= lim) {
            if (mx > 0 || cur.length !== n)
                root.pushOff = tgt.slice(0, n)
            return true
        }
        var lam = lim / mx
        var out = new Array(n)
        for (var k = 0; k < n; k++) {
            var c0 = k < cur.length ? cur[k] : 0
            out[k] = c0 + lam * (tgt[k] - c0)
        }
        root.pushOff = out
        return false
    }
    function kickFollow() {
        if (!root.shown || pointerTimer.running)
            return
        if (root.pushGap() > 0)
            root.startFollow()
    }
    onHoverWeightChanged: root.kickFollow()
    onEntryWeightChanged: root.kickFollow()
    onPushWeightChanged: root.kickFollow()
    onMagOnChanged: root.kickFollow()
    onHoverIndexOverrideChanged: root.kickFollow()
    onCountChanged: {
        root.pushOff = []
        root.kickFollow()
    }

    // Pointer x used for one tile, honouring the hover override (tests park the
    // bell on a slot without moving the pointer).
    function effectivePointer() {
        if (hoverIndexOverride >= 0 && hoverIndexOverride < count)
            return slotX(hoverIndexOverride)
        return pointerX
    }

    function tileScale(i) {
        if (!magOn || hoverWeight <= 0)
            return slotScale(i)
        var m = 1 + hoverWeight * entryWeight * (magAt(pitchOf(i)) - 1)
        return slotScale(i) * m * (1 + 0.012 * breathAt(i))
    }
    function tileX(i) {
        return slotX(i) + (i < pushOff.length ? pushOff[i] : 0)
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
            flat: root.flat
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
            // hoverWeight eases to 0; the next entry snaps to the new spot.
            // The timer then homes and stops by itself once the row push has
            // converged.
            root.pointerTo = root.pointerX
            root.pointerLast = root.pointerX
            root.pointerV = 0
            root.pointerSpeed = 0
            root.resetStroke(root.pointerX)
            root.kickFollow()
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
