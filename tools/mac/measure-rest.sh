#!/usr/bin/env bash
# measure-rest.sh [seconds] [row ...] - idle CPU of the deck AT REST on macOS.
#
#   tools/mac/measure-rest.sh            # every row, 30 s each
#   tools/mac/measure-rest.sh 20 rest    # one row
#
# Rows are ablations of the same scene (verify/rest-perf.qml):
#   rest            shipped deck: 24 Hz ambient tick, real crew and jobs fixtures
#   rest-nofeeds    same tick, empty feeds (isolates feed binding and poll cost)
#   notick          frozen deck, real fixtures (isolates the tick itself)
#   notick-nofeeds  frozen deck, empty feeds (the floor: layout and glyph cache)
#
# CPU is read from the process (ps cputime, sampled every 2 s and differenced),
# never from a frame counter the scene could flatter. Mean is the average of the
# samples after a 6 s warmup; peak is the largest single sample, which is how a
# once-per-10-s refresh shows up against a steady 24 Hz tick.
#
# Read the DELTAS between rows, not the level: the offscreen backend on macOS
# rasterizes 2560x1440 on the CPU, so the absolute number is the rasterizer's.
# The live figure needs the Linux box with the compositor attached.
# HUD_QUICK_BACKEND=rhi moves drawing to Metal and is the fairer read of the QML
# cost when the question is "what in the scene costs" rather than "what does a
# full software repaint cost".
#
# Exit 0 when every requested row produced samples.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
step=${HUD_REST_STEP:-2}

[ -x "$qt/bin/qml" ] || { echo "error: no qml at $qt/bin/qml (brew install qt)" >&2; exit 2; }
[ -f "$verify/rest-perf.qml" ] || { echo "error: no rest-perf.qml" >&2; exit 2; }

secs=${1:-30}
shift || true
rows=("$@")
[ ${#rows[@]} -eq 0 ] && rows=(rest rest-nofeeds notick notick-nofeeds)

# cputime_s: macOS ps prints MM:SS.cc, or HH:MM:SS when long.
cputime_s() {
    ps -o cputime= -p "$1" 2>/dev/null | tr -d ' ' | awk -F: '
        NF == 3 { printf "%.2f", $1 * 3600 + $2 * 60 + $3; next }
        NF == 2 { printf "%.2f", $1 * 60 + $2; next }
        { printf "0" }'
}

row_flags() {
    case $1 in
        rest)           echo "1 1" ;;
        rest-nofeeds)   echo "1 0" ;;
        notick)         echo "0 1" ;;
        notick-nofeeds) echo "0 0" ;;
        *) return 1 ;;
    esac
}

run_row() {
    local name=$1 autotick feeds log scene pid i t prev dt mean peak acc n
    read -r autotick feeds <<<"$(row_flags "$name")" || { echo "$name	FAIL	unknown row" >&2; return 1; }
    log=/tmp/rest-perf-$name.log
    scene=$verify/_rest-perf-$name.qml
    sed -e "s/AUTOTICK/$autotick/" -e "s/FEEDS/$feeds/" \
        -e "s/QUITMS/$(( (secs + 8) * 1000 ))/" "$verify/rest-perf.qml" > "$scene"
    cd "$verify" || return 1
    env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND="${HUD_QUICK_BACKEND:-software}" \
        QSG_RHI_BACKEND="${HUD_RHI_BACKEND:-metal}" QSG_RENDER_LOOP=basic \
        QML_XHR_ALLOW_FILE_READ=1 PATH="$qt/bin:$PATH" \
        nice -n 19 perl -e 'alarm 300; exec @ARGV' -- \
        "$qt/bin/qml" "$scene" > "$log" 2>&1 &
    pid=$!
    cd "$here" || return 1
    prev=""
    acc=0
    n=0
    peak=0
    # warmup 6 s, then one sample per step seconds
    for ((i = 0; i < secs / step + 3; i++)); do
        sleep "$step"
        t=$(cputime_s "$pid")
        [ -z "$t" ] && break
        if [ -n "$prev" ] && [ "$i" -ge 3 ]; then
            dt=$(echo "scale=4; $t - $prev" | bc)
            acc=$(echo "scale=4; $acc + $dt" | bc)
            n=$((n + 1))
            peak=$(echo "if ($dt > $peak) $dt else $peak" | bc)
        fi
        prev=$t
    done
    wait "$pid" 2>/dev/null
    rm -f "$scene"
    if [ "$n" -eq 0 ]; then
        echo -e "$name\tFAIL\tno samples (log $log)"
        return 1
    fi
    mean=$(echo "scale=1; $acc / ($n * $step) * 100" | bc)
    peak=$(echo "scale=1; $peak / $step * 100" | bc)
    printf '%s\t%s%% mean\t%s%% peak\t%d samples\n' "$name" "$mean" "$peak" "$n"
    echo "$name=$mean" >> /tmp/rest-perf-summary.txt
    return 0
}

: > /tmp/rest-perf-summary.txt
echo "deck at rest: qt=$("$qt/bin/qmake" -query QT_VERSION 2>/dev/null || echo unknown) backend=${HUD_QUICK_BACKEND:-software} window=${secs}s step=${step}s"
echo
fail=0
for r in "${rows[@]}"; do
    run_row "$r" || fail=1
done

echo
echo "RESULT"
cat /tmp/rest-perf-summary.txt
echo "note: offscreen ${HUD_QUICK_BACKEND:-software} raster; read deltas, the live number needs Linux"
[ "$fail" -eq 0 ] || exit 1
exit 0
