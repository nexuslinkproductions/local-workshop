#!/usr/bin/env bash
# measure-quests-live.sh - idle CPU of the Quests card on macOS.
#
#   tools/mac/measure-quests-live.sh [seconds]
#
# Two runs of the same 2560 x 1440 field with the deck's own 24 Hz tick:
#   0  the card drawn and rotating (at rest: no pointer, no picker)
#   1  the same scene with the card hidden, which is the process floor
# Sampled from the process (ps -o cputime), never from a frame counter the
# scene could flatter. The card's own cost is the difference between the two;
# the absolute number carries the software rasterizer.
#
# HUD_QUICK_BACKEND=software (default) rasterizes on the CPU, so read the delta
# against the floor, not the level. rhi moves the work to Metal.
#
# Card QUESTS-LIVE acceptance: the card's idle cost stays under 0.5 percent of
# one core. Prints one line per run and a RESULT block, exit 0 when both runs
# produced a sample.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
secs=${1:-20}
sample=${HUD_SAMPLE_S:-10}

[ -x "$qt/bin/qml" ] || { echo "error: no qml at $qt/bin/qml (brew install qt)" >&2; exit 2; }
[ -f "$verify/quests-live-perf.qml" ] || { echo "error: no quests-live-perf.qml" >&2; exit 2; }

cputime_s() {
    ps -o cputime= -p "$1" 2>/dev/null | tr -d ' ' | awk -F: '
        NF == 3 { printf "%.2f", $1 * 3600 + $2 * 60 + $3; next }
        NF == 2 { printf "%.2f", $1 * 60 + $2; next }
        { printf "0" }'
}

run() {
    local live=$1 log=/tmp/quests-live-perf-$1.log
    local scene=$verify/_quests-live-perf-$1.qml
    sed -e "s/MODE/$live/" -e "s/QUITMS/$((secs * 1000))/" \
        "$verify/quests-live-perf.qml" > "$scene"
    cd "$verify" || return 1
    env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND="${HUD_QUICK_BACKEND:-software}" \
        QSG_RHI_BACKEND="${HUD_RHI_BACKEND:-metal}" QSG_RENDER_LOOP=basic \
        QML_XHR_ALLOW_FILE_READ=1 PATH="$qt/bin:$PATH" \
        nice -n 19 perl -e 'alarm 180; exec @ARGV' -- \
        "$qt/bin/qml" "$scene" > "$log" 2>&1 &
    local pid=$!
    cd "$here" || return 1
    sleep 4
    local t1 t2
    t1=$(cputime_s "$pid")
    sleep "$sample"
    t2=$(cputime_s "$pid")
    wait "$pid" 2>/dev/null
    rm -f "$scene"
    if [ -z "$t1" ] || [ -z "$t2" ] || [ "$t1" = "" ] || [ "$t2" = "" ]; then
        echo "run live=$live FAILED (no cputime sample)"
        tail -n 5 "$log"
        return 1
    fi
    local mean
    mean=$(echo "scale=2; ($t2 - $t1) / $sample * 100" | bc)
    printf 'run live=%s  %s%% of one core over %s s\n' "$live" "$mean" "$sample"
    echo "live$live=$mean" >> /tmp/quests-live-perf-summary.txt
    return 0
}

: > /tmp/quests-live-perf-summary.txt
fail=0
run 0 || fail=1
run 1 || fail=1
run 2 || fail=1

echo
echo "RESULT"
cat /tmp/quests-live-perf-summary.txt
idle=$(sed -n 's/^live1=//p' /tmp/quests-live-perf-summary.txt)
busy=$(sed -n 's/^live2=//p' /tmp/quests-live-perf-summary.txt)
floor=$(sed -n 's/^live0=//p' /tmp/quests-live-perf-summary.txt)
if [ -n "$idle" ] && [ -n "$busy" ] && [ -n "$floor" ]; then
    idle_d=$(echo "scale=2; $idle - $floor" | bc)
    busy_d=$(echo "scale=2; $busy - $floor" | bc)
    echo "card_idle=${idle_d}% of one core (rest $idle minus floor $floor)"
    echo "card_busy=${busy_d}% of one core (a rotation step every 2 s)"
    echo "gate: idle under 0.5 percent of one core"
    case $(echo "$idle_d < 0.5" | bc) in
        1) echo "GATE PASS" ;;
        *) echo "GATE FAIL"; fail=1 ;;
    esac
fi
echo "note: offscreen software render; the live number needs the compositor attached"
[ "$fail" -eq 0 ] || exit 1
exit 0
