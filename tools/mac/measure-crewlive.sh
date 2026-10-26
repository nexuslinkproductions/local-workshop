#!/usr/bin/env bash
# measure-crewlive.sh - idle CPU of the crew list and its popup on macOS.
#
#   tools/mac/measure-crewlive.sh [seconds]
#
# Three runs of the same deck with its real 24 Hz tick, sampled from the process
# (ps -o %cpu), never from a frame counter the scene could flatter:
#   0  deck at rest, crew panel closed
#   1  crew list open
#   2  crew list open with a job detail in front of it
# The deck asks for frames by itself; the scene forces no repaint.
# HUD_QUICK_BACKEND=software (default) rasterizes the whole 2560x1440 deck on the
# CPU, so the absolute numbers are the rasterizer's, not this widget's: read the
# delta between runs, not the level. HUD_QUICK_BACKEND=rhi moves the knot shader
# to Metal and is the fairer figure of the QML cost. Either way the live number
# needs the Linux box with the compositor attached.
#
# Prints one line per run and a RESULT block. Exit 0 when every run produced a
# sample.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
secs=${1:-30}

[ -x "$qt/bin/qml" ] || { echo "error: no qml at $qt/bin/qml (brew install qt)" >&2; exit 2; }
[ -f "$verify/crewlive-perf.qml" ] || { echo "error: no crewlive-perf.qml" >&2; exit 2; }

# cputime_to_seconds: macOS ps prints MM:SS.cc, or HH:MM:SS when long.
cputime_s() {
    ps -o cputime= -p "$1" 2>/dev/null | tr -d ' ' | awk -F: '
        NF == 3 { printf "%.2f", $1 * 3600 + $2 * 60 + $3; next }
        NF == 2 { printf "%.2f", $1 * 60 + $2; next }
        { printf "0" }'
}

run() {
    local open=$1 log=/tmp/crewlive-perf-$1.log
    local scene=$verify/_crewlive-perf-$1.qml
    sed -e "s/OPENPANEL/$open/" -e "s/QUITMS/$((secs * 1000))/" \
        "$verify/crewlive-perf.qml" > "$scene"
    # run qml directly, not through a subshell: $! has to be the process whose
    # cputime we sample, or every reading is the wrapper's
    cd "$verify" || return 1
    env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND="${HUD_QUICK_BACKEND:-software}" \
        QSG_RHI_BACKEND="${HUD_RHI_BACKEND:-metal}" QSG_RENDER_LOOP=basic \
        QML_XHR_ALLOW_FILE_READ=1 PATH="$qt/bin:$PATH" \
        nice -n 19 perl -e 'alarm 180; exec @ARGV' -- \
        "$qt/bin/qml" "$scene" > "$log" 2>&1 &
    local pid=$!
    cd "$here" || return 1
    # ps %cpu on macOS is a lifetime average, which is why this samples cputime
    # twice and divides by the wall gap: an interval figure, not a startup ratio
    sleep 6
    local t1 t2
    t1=$(cputime_s "$pid")
    sleep 10
    t2=$(cputime_s "$pid")
    wait "$pid" 2>/dev/null
    rm -f "$scene"
    if [ -z "$t1" ] || [ -z "$t2" ] || [ "$t1" = "" ] || [ "$t2" = "" ]; then
        echo "run open=$open FAILED (no cputime sample)"
        tail -5 "$log"
        return 1
    fi
    local mean
    mean=$(echo "scale=1; ($t2 - $t1) / 10 * 100" | bc)
    printf 'run open=%s  %s%% of one core over 10 s\n' "$open" "$mean"
    echo "run$open=$mean" >> /tmp/crewlive-perf-summary.txt
    return 0
}

: > /tmp/crewlive-perf-summary.txt
fail=0
run 0 || fail=1
run 1 || fail=1
run 2 || fail=1

echo
echo "RESULT"
cat /tmp/crewlive-perf-summary.txt
echo "note: offscreen software render; the live number needs the Linux box"
[ "$fail" -eq 0 ] || exit 1
exit 0
