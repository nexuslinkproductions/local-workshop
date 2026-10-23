#!/usr/bin/env bash
# probe-gamemode.sh - frame, render-time and CPU numbers for the game mode pause.
#
#   tools/mac/probe-gamemode.sh [out dir]
#
# Runs nexuslink.hud/v5/verify/probe_gamemode.qml (6 s live, 6 s paused, 6 s live
# on one deck scene, the pause driven through kit GameMode exactly like DeckV5
# does) with QSG_RENDER_TIMING=1, and samples that process's CPU time every
# 0.25 s in parallel. Per phase it reports: frames delivered, frames per second,
# frames actually rendered, the mean frame time from Qt's own renderloop line,
# the mean draw share of it, and the CPU share the process used.
#
# The offscreen QPA never presents a window, so on macOS it renders no frame at
# all (measured: renders=0 in every phase). cocoa is the default there; the
# window is up for the length of the probe. Linux defaults to offscreen.
#
# Nothing outside the out dir is written. Exit 0 when the probe produced three
# PHASE lines.
#
# Environment: HUD_QT_PREFIX, HUD_QPA_PLATFORM, HUD_RHI (metal|opengl), HUD_NICE.
set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
out=${1:-${TMPDIR:-/tmp}/hud-gamemode-probe}
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
[ -x "$qt/bin/qmltestrunner" ] || qt=/usr/lib/qt6
runner=$qt/bin/qmltestrunner
case $(uname -s) in
    Darwin) default_platform=cocoa; default_rhi=metal ;;
    *)      default_platform=offscreen; default_rhi=opengl ;;
esac
platform=${HUD_QPA_PLATFORM:-$default_platform}
rhi=${HUD_RHI:-$default_rhi}

if [ ! -x "$runner" ]; then
    echo "error: no qmltestrunner under $qt" >&2
    exit 2
fi
if [ ! -f "$verify/probe_gamemode.qml" ]; then
    echo "error: no probe_gamemode.qml in $verify" >&2
    exit 2
fi
mkdir -p "$out" || exit 2
out=$(cd -- "$out" && pwd -P)
log=$out/probe-gamemode.log
samples=$out/probe-gamemode-cpu.txt
: > "$samples"

cpu_seconds() {     # cumulative CPU time of a pid, seconds (BSD and GNU ps)
    local t
    t=$(ps -o time= -p "$1" 2>/dev/null | tr -d ' ')
    [ -z "$t" ] && return
    awk -F'[:.]' '{ if (NF == 3) print $1 * 60 + $2 "." $3; else print $1 "." $2 }' <<<"$t"
}

echo "probe: $verify/probe_gamemode.qml"
echo "qt=$($qt/bin/qmake -query QT_VERSION 2>/dev/null || echo unknown) platform=$platform rhi=$rhi nice=${HUD_NICE:-19}"
env QT_QPA_PLATFORM="$platform" QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND="$rhi" \
    QSG_RENDER_TIMING=1 QSG_RENDER_LOOP=basic \
    QML_XHR_ALLOW_FILE_READ=1 PATH="$qt/bin:$PATH" \
    nice -n "${HUD_NICE:-19}" "$runner" -input "$verify/probe_gamemode.qml" > "$log" 2>&1 &
pid=$!
while kill -0 "$pid" 2>/dev/null; do
    c=$(cpu_seconds "$pid")
    [ -n "$c" ] && printf '%s %s\n' "$(date +%s.%N)" "$c" >> "$samples"
    sleep 0.25
done
wait "$pid"
rc=$?

echo
grep -E '^QDEBUG.*PHASE|^Totals:' "$log" | sed 's/^QDEBUG : [a-zA-Z]*::[a-zA-Z]*() qml: //'
if ! grep -q 'PHASE epoch=' "$log"; then
    echo "error: probe produced no PHASE lines (rc=$rc), log: $log" >&2
    tail -n 20 "$log" >&2
    exit 1
fi

python3 - "$log" "$samples" <<'PY'
import re
import statistics
import sys

log, samples = sys.argv[1], sys.argv[2]
frame_re = re.compile(r"frame rendered in ([0-9.]+)ms.*?render=([0-9.]+)")

phases = []           # one dict per PHASE line
alldraw, alltotal = [], []
current = None
for line in open(log, encoding="utf-8", errors="replace"):
    if "PHASE epoch=" in line:
        get = lambda k: re.search(k + r"=([0-9.]+)", line)
        name = re.search(r"name=([a-z0-9]+)", line)
        epoch, frames, secs = get("epoch"), get("frames"), get("secs")
        if not (name and epoch and frames and secs):
            continue
        current = {"name": name.group(1), "start": float(epoch.group(1)) / 1000.0,
                   "frames": int(frames.group(1)), "secs": float(secs.group(1))}
        phases.append(current)
        continue
    m = frame_re.search(line)
    if m:
        # Qt logs these from the render thread, so they land a phase late in the
        # log. Reported as one run-wide summary instead of a false per-phase split.
        alldraw.append(float(m.group(2)))
        alltotal.append(float(m.group(1)))

rows = []
with open(samples, encoding="utf-8", errors="replace") as fh:
    for line in fh:
        parts = line.split()
        if len(parts) == 2:
            rows.append((float(parts[0]), float(parts[1])))
rows.sort()

print()
print("%-8s %7s %6s %6s" % ("phase", "frames", "fps", "cpu%"))
if alltotal:
    print("renderloop: %d frames, mean %.1f ms per frame, %.1f ms drawing (whole run)"
          % (len(alltotal), statistics.mean(alltotal), statistics.mean(alldraw)))
for p in phases:
    stop = p["start"] + p["secs"]
    inside = [(t, c) for t, c in rows if p["start"] + 0.3 <= t <= stop - 0.3]
    cpu = wall = 0.0
    for a, b in zip(inside, inside[1:]):
        dc, dt = b[1] - a[1], b[0] - a[0]
        if dc < 0 or dt <= 0:
            continue                        # pid restarted or clock skew
        cpu += dc
        wall += dt
    share = (100.0 * cpu / wall) if wall > 0 else float("nan")
    fps = p["frames"] / p["secs"] if p["secs"] else 0.0
    print("%-8s %7d %6.1f %6.1f" % (p["name"], p["frames"], fps, share))
PY

echo
echo "log: $log"
echo "cpu samples: $samples"
exit 0
