#!/usr/bin/env bash
# measure-follow.sh - lane H follow harness: run the trace probe, then the
# assertions, print both transcripts and a RESULT line.
#
#   tools/mac/measure-follow.sh
#
# Winning environment (lane H bakeoff, 2026-10-25, this machine):
#   QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=metal
#   QSG_RENDER_LOOP=basic
# Measured frame period here: med 29-33 ms, p95 69-80 ms across runs - coarse,
# but the only configuration that both runs and produces every metric. cocoa (both
# software and rhi/metal) cannot expose the test window in this session, so
# windowShown never fires and the suite hangs. offscreen + software renders
# at ~154 ms/frame and starves the settle/steady polls.
#
# The sweep is scheduled on wall clock inside the QML, so the coarse frame
# period does not corrupt the speeds; per-frame metrics are normalised to
# 16.7 ms (px60) using the measured median.
#
# Exit 0 only when the probe ran to completion. The assertion suite's exit
# code is reported in RESULT but is not fatal here: it is expected to fail
# on the unfixed code, and the builder lanes need the baseline visible.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify

qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
qtrunner=$qt/bin/qmltestrunner
if [ ! -x "$qtrunner" ]; then
    echo "error: no qmltestrunner at $qtrunner (brew install qt)" >&2
    exit 2
fi

envfile=/tmp/hud-follow-env.txt
label="platform=offscreen backend=rhi rhi=metal loop=basic"
printf '%s\n' "$label" > "$envfile" || exit 2

run_one() {
    local name=$1 log=$2
    ( cd "$verify" && env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi \
          QSG_RHI_BACKEND=metal QSG_RENDER_LOOP=basic \
          QML_XHR_ALLOW_FILE_READ=1 PATH="$qt/bin:$PATH" \
          "$qtrunner" -input "$name" ) > "$log" 2>&1
    return $?
}

logs=${HUD_LOG_DIR:-${TMPDIR:-/tmp}/hud-follow-logs}
mkdir -p "$logs" || exit 2
plog=$logs/probe_follow.log
tlog=$logs/tst_launcher_follow.log

echo "== probe_follow.qml ($label) =="
run_one probe_follow.qml "$plog"
probe_rc=$?
cat "$plog"
echo
echo "probe exit code: $probe_rc"
echo

echo "== tst_launcher_follow.qml ($label) =="
run_one tst_launcher_follow.qml "$tlog"
test_rc=$?
cat "$tlog"
echo
echo "test exit code: $test_rc (expected non-zero on the unfixed code)"
echo

echo "== FOLLOWD deterministic cases =="
followd_probe=$(grep -c 'FOLLOWD ' "$plog" 2>/dev/null || true)
followd_test=$(grep -c 'FOLLOWD ' "$tlog" 2>/dev/null || true)
grep -o 'FOLLOWD .*' "$plog" 2>/dev/null || true
echo
echo "FOLLOWD lines: probe=$followd_probe test=$followd_test"
echo

if [ $probe_rc -ne 0 ]; then
    echo "RESULT: probe failed rc=$probe_rc test_rc=$test_rc"
    exit 1
fi
echo "RESULT: probe ok, test_rc=$test_rc followd=$followd_probe logs=$logs"
exit 0
