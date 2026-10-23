#!/usr/bin/env bash
# launcher2-perf.sh <v5 dir> [label] - harness idle CPU and hover frame time
# for the launcher band, measured on the offscreen GPU path.
#
#   tools/linux/launcher2-perf.sh nexuslink.hud/v5 before
#
# Idle: the deck is loaded at 2560 x 1440 and left alone for 8 s; the CPU of
# the renderer (utime + stime over the window / CLK_TCK) is printed. Hover and
# sweep frame intervals come from the same run (Window.frameSwapped).
# Everything runs under the shared render lock at low priority. Run the two
# trees back to back: a number without its pair proves nothing.
set -o pipefail
v5=$(cd -- "${1:?usage: launcher2-perf.sh <v5 dir> [label]}" && pwd -P)
label=${2:-run}
log=$(mktemp "${TMPDIR:-/tmp}/launcher2-perf.XXXXXX")

flock /tmp/hudlive-render.lock env DISPLAY=:0 QT_QPA_PLATFORM=offscreen \
    QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl QML_XHR_ALLOW_FILE_READ=1 \
    nice -n 19 ionice -c3 /usr/lib/qt6/bin/qmltestrunner \
    -input "$v5/verify/probe_perf.qml" >"$log" 2>&1 &
held=$!

# The flock wrapper forks, so find the renderer itself by its unique input.
pid=""
for _ in $(seq 1 600); do
    pid=$(pgrep -x qmltestrunner | head -n 1)
    if [ -n "$pid" ] && grep -q PERF_IDLE_START "$log"; then break; fi
    sleep 0.1
done
hz=$(getconf CLK_TCK)
t0=$(awk '{print $14 + $15}' "/proc/$pid/stat" 2>/dev/null)
sleep 8
t1=$(awk '{print $14 + $15}' "/proc/$pid/stat" 2>/dev/null)
wait "$held"
echo "launcher2-perf $label idle_cpu_pct=$(awk -v a="${t0:-0}" -v b="${t1:-0}" -v h="$hz" \
    'BEGIN{printf "%.2f", (b-a)/h/8*100}') (ticks ${t0:-?} -> ${t1:-?} over 8 s)"
grep -E "PERF_HOVER|PERF_SWEEP|PERF_IDLE_END" "$log" | sed -e 's/^.*qml: //'
rm -f -- "$log"
