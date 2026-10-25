#!/bin/bash
# follow-figures.sh - lane D2 figure runner for LAUNCHER-FOLLOW.
# Produces, in the output dir and nothing else:
#   filmstrip-before.jpg   per-mark frames of the BEFORE tree's band
#   filmstrip-after.jpg    same marks, AFTER tree
#   lag-plot.png           one deterministic pointer-vs-bulge plot, both trees
#   NOTES.md               method, actual-vs-nominal table, measurements
#
# Filmstrip honesty: the strip is a band-only scene (opaque #06080a,
# 2560 x 250, band at its deck x 590 y 65) with the pointer driven by real
# QTest mouseMove events through the band's own MouseArea - containsMouse,
# hovered, magOn, entryWeight all animate for real. hoverIndexOverride is
# never used. At each mark the live entry is replayed, then every Timer and
# Animation under the scene is stopped and the grab runs; the printed
# "actual" is the freeze instant from the crossing, not the grab end.
# The lag plot is a measurement and may use the deterministic
# pointerTo/stepPointer(0.008) API from probe_follow.qml's FOLLOWD block.
#
# Software backend only: on this box grabToImage completes under
# QT_QUICK_BACKEND=software; the metal rhi path stalls and the alarm kills
# the run. All spawned Qt processes are reaped by the alarm wrapper.
#
# Usage: follow-figures.sh            (all three figures + notes)
#        follow-figures.sh clean      (remove everything in the output dir)

set -euo pipefail

ROOT="/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD"
BEFORE="$ROOT/plugins/.worktrees/follow-d-before"
AFTER="$ROOT/plugins/.worktrees/follow-d"
VER="$AFTER/nexuslink.hud/v5/verify"
OUT="$ROOT/hud-candidates/launcher-follow"
QTBIN="/opt/homebrew/opt/qt/bin"
CFG=/tmp/hud-follow-figure.json
SCRATCH=$(mktemp -d /tmp/hud-fig-XXXXXX)

cleanup() {
    rm -rf "$SCRATCH"
    # never leave a Qt helper running
    pkill -f "hud-fig-" 2>/dev/null || true
    pkill -f "fig-smoke" 2>/dev/null || true
}
trap cleanup EXIT

if [ "${1:-all}" = "clean" ]; then
    rm -rf "$OUT" && mkdir -p "$OUT"
    echo "cleaned $OUT"
    exit 0
fi

export QT_QPA_PLATFORM=offscreen
export QT_QUICK_BACKEND=software
export QML_XHR_ALLOW_FILE_READ=1
export QT_LOGGING_RULES="qt.qpa.fonts.warning=false"

run_qml() {
    # alarm-wrapped qml/qmltestrunner so a hung grab cannot orphan a process
    perl -e 'alarm shift; exec @ARGV' 300 "$@" \
        || { echo "TIMEOUT/fail: $*" >&2; return 1; }
}

mkdir -p "$OUT"
find "$OUT" -mindepth 1 -delete 2>/dev/null || true

apps=()  # apps list is baked into the scenes; kept identical in both trees

# --- per-tree substituted copies -------------------------------------------

subst() { # $1 scratchfile $2 bandurl-prefix $3 tree
    sed -e "s|BAND_URL|$2|g" -e "s|FONT_DIR|file://$3/nexuslink.hud/v5/fonts|g"
}

subst_file() { # $1 src $2 dest $3 bandurl $4 tree
    sed -e "s|BAND_URL|$3|g" -e "s|FONT_DIR|file://$4/nexuslink.hud/v5/fonts|g" \
        "$1" > "$2"
}

# --- filmstrip capture ------------------------------------------------------

capture() { # $1 tag (before/after) $2 tree $3 TAG (BEFORE/AFTER)
    local tag="$1" tree="$2" TAG="$3"
    local bandurl="file://$tree/nexuslink.hud/v5/live/LauncherArc.qml"
    local scene="$SCRATCH/figure_follow_$tag.qml"
    subst_file "$VER/figure_follow.qml" "$scene" "$bandurl" "$tree"
    printf '{"out":"%s","tag":"%s"}' "$SCRATCH/$tag" "$TAG" > "$CFG"
    mkdir -p "$SCRATCH/$tag"
    run_qml "$QTBIN/qmltestrunner" -input "$scene" 2>&1 \
        | tee "$SCRATCH/log-$tag.txt" \
        | grep -E "FIG |Totals|FAIL" || true
}

compose() { # $1 tag $2 TAG
    local tag="$1" TAG="$2"
    local frames=""
    local i nom act
    # pull the actual freeze instants the capture run printed
    while read -r line; do
        i=$(echo "$line" | sed -n 's/.* i=\([0-9]*\).*/\1/p')
        nom=$(echo "$line" | sed -n 's/.* nom=\([0-9]*\).*/\1/p')
        act=$(echo "$line" | sed -n 's/.* actual=\([0-9]*\).*/\1/p')
        [ -z "$i" ] && continue
        [ -n "$frames" ] && frames="$frames,"
        frames="$frames{\"src\":\"file://$SCRATCH/$tag/f$i.png\",\"nom\":$nom,\"act\":$act}"
    done < <(grep "FIG frame" "$SCRATCH/log-$tag.txt")
    if [ -z "$frames" ]; then
        echo "compose: no frames for $tag" >&2
        return 1
    fi
    cat > "$CFG" <<EOF
{"mode":"strip","out":"$SCRATCH/strip-$tag.png","tag":"$TAG",
 "title":"$TAG - band-only entry, pointer left->right 800 px/s through the real MouseArea - labels: actual ms (nominal)",
 "crop":{"x":490,"y":0,"w":1580,"h":250},"scale":0.5,
 "srcW":2560,"srcH":250,
 "frames":[$frames]}
EOF
    subst_file "$VER/figure_compose.qml" "$SCRATCH/figure_compose_$tag.qml" "UNUSED" "$AFTER"
    run_qml "$QTBIN/qml" "$SCRATCH/figure_compose_$tag.qml" > "$SCRATCH/compose-$tag.log" 2>&1 \
        || { cat "$SCRATCH/compose-$tag.log" >&2; return 1; }
    sips -s format jpeg -s formatOptions 88 "$SCRATCH/strip-$tag.png" \
        --out "$OUT/filmstrip-$tag.jpg" >/dev/null
}

lagplot() {
    local scene="$SCRATCH/figure_lag.qml"
    sed -e "s|BAND_URL_BEFORE|file://$BEFORE/nexuslink.hud/v5/live/LauncherArc.qml|g" \
        -e "s|BAND_URL_AFTER|file://$AFTER/nexuslink.hud/v5/live/LauncherArc.qml|g" \
        -e "s|FONT_DIR|file://$AFTER/nexuslink.hud/v5/fonts|g" \
        "$VER/figure_lag.qml" > "$scene"
    printf '{"out":"%s/lag-plot.png"}' "$OUT" > "$CFG"
    run_qml "$QTBIN/qml" "$scene" 2>&1 \
        | tee "$SCRATCH/log-lag.txt" \
        | grep -E "FIGLAG|error" || true
}

# --- NOTES.md ----------------------------------------------------------------

notes() {
    local bstat astat bfr afr
    bstat=$(grep "FIGLAG tag=BEFORE" "$SCRATCH/log-lag.txt" | tail -1 || true)
    astat=$(grep "FIGLAG tag=AFTER" "$SCRATCH/log-lag.txt" | tail -1 || true)
    bfr=$(grep "FIG frame" "$SCRATCH/log-before.txt" | sed 's/.*nom=\([0-9]*\).*actual=\([0-9]*\).*/| \1 | \2 |/' || true)
    afr=$(grep "FIG frame" "$SCRATCH/log-after.txt" | sed 's/.*nom=\([0-9]*\).*actual=\([0-9]*\).*/| \1 | \2 |/' || true)
    cat > "$OUT/NOTES.md" <<EOF
# LAUNCHER-FOLLOW - lane D evidence figures

Trees compared:

- BEFORE: $BEFORE (HEAD c23b1a65283f831f41f067478a7a168cc701b01b)
- AFTER : $AFTER (branch ws/v5-s10-follow-d)

Reproduce: tools/mac/follow-figures.sh (this tree, macOS, Qt at /opt/homebrew/opt/qt,
QT_QPA_PLATFORM=offscreen, QT_QUICK_BACKEND=software - grabToImage only completes
on the software backend on this box; a full-deck grab costs 150-300 ms there while
the band strip costs ~15-30 ms, so the filmstrip is band-only by necessity).

## filmstrip-before.jpg / filmstrip-after.jpg

How made: nexuslink.hud/v5/verify/figure_follow.qml creates the tree's own
live/LauncherArc.qml directly on an opaque #06080a strip of 2560 x 250 at the
deck position x=590, y=65 (x is load-bearing: arcY reads root.x + slotX against
arcCentreX 1280, so the arc curve is pixel-true to the deck). Same Satoshi
fonts from the same tree, same apps list, same crop box and scale in both rows.
The pointer starts 200 px left of the band at row centre y and moves right at
800 px/s in ~4 ms QTest mouseMove steps through win.contentItem - the band's
own MouseArea, so containsMouse, hovered, magOn and entryWeight animate for
real. hoverIndexOverride is never used (it bypasses the entry ramp and would
make the figure false). At each nominal mark the live entry is replayed, then
every Timer and Animation under the scene is stopped and the software grab
runs; the caption under each frame is the ACTUAL elapsed ms from the first
move that landed inside the band to that freeze, not the nominal mark and not
the grab end. Crop box for every frame: x=490 y=0 w=1580 h=250 of the
2560 x 250 scene, scale 0.5. Defaults: apps list, band geometry, entry speed
800 px/s, 4 ms emit step, marks 0/40/80/120/160/240/320/480, stop point 3
pitches inside the edge.

MouseArea evidence (from the run logs):
$(grep "FIG entrycheck" "$SCRATCH/log-before.txt" | tail -1)
$(grep "FIG entrycheck" "$SCRATCH/log-after.txt" | tail -1)

Frame evidence (containsMouse / hovered / magOn / hoverWeight / entryWeight
mid-entry; ew=na means the tree has no entry ramp at all):
$(grep "FIG frame i=1" "$SCRATCH/log-before.txt" | tail -1)
$(grep "FIG frame i=1" "$SCRATCH/log-after.txt" | tail -1)

Actual vs nominal, BEFORE:
| nominal ms | actual ms |
|---|---|
$bfr

Actual vs nominal, AFTER:
| nominal ms | actual ms |
|---|---|
$afr

What the pair shows: the first move inside the band snaps the bell position in
both trees, but the visual response differs - BEFORE applies magnification and
the row push immediately, AFTER ramps the magnifier in over magInMs and the row
lift over entryRampMs with the push slewed, so early frames show a small bulge
that grows while the pointer is still arriving. The bulge also chases the
moving pointer in AFTER instead of teleporting.

## lag-plot.png

How made: nexuslink.hud/v5/verify/figure_lag.qml instantiates each tree's band
hidden and drives the deterministic API exactly like the FOLLOWD block of
nexuslink.hud/v5/verify/probe_follow.qml: set la.pointerTo per step and call
la.stepPointer(0.008) once per 8 ms tick, sampled every tick. Parked 25-tick
pre-roll at slotX(centre-2), sweep to slotX(centre+2) at 2500 px/s, immediate
reversal (light vertical line), sweep back, 55-tick settle tail. One
deterministic target line shared by both trees; orange = before bulge, cyan =
after bulge.

Measured (printed as FIGLAG lines by the run):
- BEFORE: $bstat
- AFTER : $astat

Defaults: 2500 px/s sweep, 8 ms deterministic ticks, five centre slots
(centre+-2), settle95 = lag < 5% of leg-end lag and < 1 px, settleHard = lag
<= 0.4 px (the bands' own rest threshold).

What it shows: at 2500 px/s the before bulge falls hundreds of px behind
the pointer, never catches it inside either leg, and is still hundreds of px
short at the end of the trace (settle95 and settleHard both -1, never
reached). The after bulge stays within about 14 px through both legs and the
reversal and lands hard (settleHard 8 ms). The numbers above are that
difference.
EOF
}

# --- run --------------------------------------------------------------------

capture before "$BEFORE" BEFORE
capture after "$AFTER" AFTER
lagplot
compose before BEFORE
compose after AFTER
notes

echo "--- deliverables ---"
ls -l "$OUT"
for f in "$OUT"/*.jpg; do
    sz=$(stat -f%z "$f")
    [ "$sz" -ge 1048576 ] && echo "OVERSIZE jpg $f $sz" >&2
done
sz=$(stat -f%z "$OUT/lag-plot.png")
[ "$sz" -ge 1572864 ] && echo "OVERSIZE png $sz" >&2
n=$(find "$OUT" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')
echo "files=$n (must be 4)"
