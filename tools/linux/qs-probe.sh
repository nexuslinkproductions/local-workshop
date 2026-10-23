#!/usr/bin/env bash
# qs-probe.sh - MANDATORY pre-install gate: run the real Quickshell shell against
# the plugin tree OFFSCREEN and fail on any QML load/assign warning.
#
#   tools/linux/qs-probe.sh [plugin-dir] [seconds=16]
#
# Why: qmltestrunner constructs its own components, so defects that only the
# live engine hits survive a green suite. Measured 2026-10-24: 16 animation
# sites named `Easing.BezierCurve` / `Easing.Bezier`, neither exists in Qt 6.12
# (the enum is Easing.BezierSpline). Setting bezierCurve still switches the type
# to BezierSpline, so those sites kept their curve; the harm was the warning
# `Unable to assign [undefined] to QQmlEasing::Type` and a 4-number curve that
# Qt rejects (corner controls ran with an empty curve). Only this probe prints it.
#
# What it does: copies the plugin to a throwaway dir, drops shell.qml (probe/
# shell.qml) next to v5/ so ShellRoot loads the real DeckV5 plus WindowsFeed,
# ExplorerFeeds and FileOps, then runs `qs -p` under QT_QPA_PLATFORM=offscreen
# with private XDG dirs (nothing is shown, the live config/state is untouched),
# for `seconds`, then TERM. stderr+stdout are grepped.
#
# Exit: 0 PASS (no hit), 1 FAIL (hits listed), 2 usage/setup error.
set -u

PAT='load failed|Cannot assign|Unable to assign|undefined to|Property value|TypeError|ReferenceError|binding loop|Binding loop|is not a type|not installed'

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
plugin=${1:-$root/nexuslink.hud}
secs=${2:-16}
[ -f "$plugin/v5/live/DeckV5.qml" ] || { echo "qs-probe: no v5/live/DeckV5.qml under $plugin" >&2; exit 2; }
[ -f "$here/probe/shell.qml" ] || { echo "qs-probe: missing $here/probe/shell.qml" >&2; exit 2; }
command -v qs >/dev/null || { echo "qs-probe: qs not on PATH" >&2; exit 2; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/qs-probe.XXXXXX") || exit 2
log=$tmp/probe.log
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT
cp -a "$plugin/." "$tmp/" || exit 2
cp "$here/probe/shell.qml" "$tmp/shell.qml" || exit 2
mkdir -p "$tmp/xdg/config" "$tmp/xdg/cache" "$tmp/xdg/data" "$tmp/xdg/state" "$tmp/xdg/run" "$tmp/ops"
chmod 700 "$tmp/xdg/run"

# ponytail: fixed 16 s wall clock, the three probe timers fire at 3/6/9 s
timeout -s TERM "$secs" env \
    XDG_CONFIG_HOME="$tmp/xdg/config" XDG_CACHE_HOME="$tmp/xdg/cache" \
    XDG_DATA_HOME="$tmp/xdg/data" XDG_STATE_HOME="$tmp/xdg/state" \
    XDG_RUNTIME_DIR="$tmp/xdg/run" HUD_PROBE_OPS="$tmp/ops" \
    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QSG_RHI_BACKEND=software \
    qs -p "$tmp/shell.qml" >"$log" 2>&1
rc=$?
# 124 = timeout fired, which is the normal end of the run

echo "qs-probe: $(basename "$plugin") $(du -sh "$plugin" | cut -f1), ${secs}s offscreen, rc=$rc"
if ! grep -q 'PROBE deck loaded' "$log"; then
    echo "qs-probe: FAIL, the deck never reported loaded"
    grep -E 'PROBE|error|Error' "$log" | head -20
    exit 1
fi
hits=$(grep -E -- "$PAT" "$log" || true)
if [ -n "$hits" ]; then
    echo "qs-probe: FAIL, $(printf '%s\n' "$hits" | wc -l) warning line(s):"
    printf '%s\n' "$hits" | head -40
    exit 1
fi
grep -E 'PROBE' "$log" | head -12
echo "qs-probe: PASS, 0 hits of: $PAT"
exit 0
