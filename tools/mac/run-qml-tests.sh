#!/usr/bin/env bash
# run-qml-tests.sh - run the v5 QML suites on macOS.
#
#   tools/mac/run-qml-tests.sh [suite ...]      no argument = every suite
#
# Qt comes from Homebrew (qt formula, Qt 6.12). Nothing is installed and no
# file outside the log dir is written. Quickshell is Wayland/X11 only and is
# never loaded: these suites drive plain QtQuick with stubbed runners.
#
# Environment knobs (all optional):
#   HUD_QT_PREFIX   Qt prefix (default /opt/homebrew/opt/qt)
#   HUD_QUICK_BACKEND  rhi (default, Metal) or software
#   HUD_LOG_DIR     log and timing dir (default <root>/.mac-test-logs)
#   HUD_NICE        nice level (default 19; 0 disables the wrapper)
#   HUD_SKIP_PY     1 = do not run the python token self-checks
#
# Exit code 0 only when every suite that can run on macOS is green.
# tools/mac/NOTES.md lists the suites that cannot run here and why.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
tokens=$root/nexuslink.hud/tokens

qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
qtrunner=$qt/bin/qmltestrunner
if [ ! -x "$qtrunner" ]; then
    echo "error: no qmltestrunner at $qtrunner (brew install qt)" >&2
    exit 2
fi
if [ ! -d "$verify" ]; then
    echo "error: no verify dir at $verify" >&2
    exit 2
fi

default_backend=${HUD_QUICK_BACKEND:-software}
rhi=metal
logs=${HUD_LOG_DIR:-${TMPDIR:-/tmp}/hud-mac-test-logs}
mkdir -p "$logs" || exit 2

nicecmd=()
if [ "${HUD_NICE:-19}" != 0 ]; then
    nicecmd=(nice -n "${HUD_NICE:-19}")
fi

# Detected once: the shell half of FileOps is Linux only (SKIP below on macOS).
platform_os=$(uname -s)

# Offscreen platform, no windows. Suites that assert animation timing need the
# GPU backend (rhi + Metal); the rest match the backend their own header names,
# which on Linux is software. The offscreen platform has no vsync source, so Qt's
# basic render loop animates on a coarse timer: measured 55 to 90 ms per frame
# here against 16.7 ms on Linux. The two suites that sample "after one frame"
# count frames instead of wall clock (waitFrames in tst_corner_controls.qml and
# tst_launcher_magnify.qml).
# Verification stills from tst_explorer go to the platform temp dir.
mkdir -p "${TMPDIR:-/tmp}/explorer2-stills" || exit 2



# tst_launcher_symmetry imports a generated module HudLauncherSut, exactly like
# tools/linux/measure/run-launcher-test.sh: the adapter is a file, the test
# never names a deck.
gen=$(mktemp -d "${TMPDIR:-/tmp}/hud-launcher-sut.XXXXXX") || exit 2
trap 'rm -rf -- "$gen"' EXIT
adapter=$verify/launcher/AdapterDeckA.qml
mkdir -p "$gen/HudLauncherSut"
printf 'module HudLauncherSut\nLauncherSut 1.0 LauncherSut.qml\n' > "$gen/HudLauncherSut/qmldir"
printf 'import "file://%s"\n%s {\n}\n' "$(dirname -- "$adapter")" "$(basename -- "$adapter" .qml)" \
    > "$gen/HudLauncherSut/LauncherSut.qml"

# tst_crew_list runs on the cocoa platform (see gui_suites) so the keyboard path
# of the compact list is real; it needs no GPU, so it stays on the software backend.
#
# tst_crew_expanded retired with the s12 token panel it described (card
# t_73c2dc9f): the crew view is now the v3 list, held by tst_crew_list, and the
# popup it opens is the shared component held by tst_job_detail.
suites=(tst_input_clicks tst_popup_stable tst_explorer tst_crew_list tst_crew_keys tst_job_detail tst_launcher_hover
        tst_launcher_magnify tst_launcher_symmetry tst_fileops tst_corner_controls
        tst_gamemode tst_knot_mark tst_mac_popup tst_storage_popup
        tst_caption_clearance)
[ "$#" -gt 0 ] && suites=("$@")

rows=()
failed=0

run_suite() {
    local name=$1 extra=$2 backend=${3:-$default_backend} platform=${4:-offscreen}
    local log=$logs/$name.log
    local start end secs totals rc
    envs=(QT_QPA_PLATFORM="$platform" QT_QUICK_BACKEND="$backend"
          QML_XHR_ALLOW_FILE_READ=1 PATH="$qt/bin:$PATH")
    [ "$platform" = offscreen ] && envs+=(QSG_RENDER_LOOP=basic)
    [ "$backend" = rhi ] && envs+=(QSG_RHI_BACKEND="$rhi")
    start=$(date +%s)
    cd "$verify" || return 2
    # shellcheck disable=SC2086
    "${nicecmd[@]}" env "${envs[@]}" "$qtrunner" $extra -input "$name.qml" \
        > "$log" 2>&1
    rc=$?
    end=$(date +%s)
    secs=$((end - start))
    totals=$(grep -E '^Totals: ' "$log" | tail -n 1 | sed 's/^Totals: //')
    [ -z "$totals" ] && totals="no totals line (rc=$rc)"
    if [ $rc -ne 0 ]; then
        failed=$((failed + 1))
        printf '%s\tFAIL\t%s\t%ss\t%s\n' "$name" "$totals" "$secs" "$backend"
        grep -E '^(FAIL!|   Loc)' "$log" | head -n 6
    else
        printf '%s\tok\t%s\t%ss\t%s\n' "$name" "$totals" "$secs" "$backend"
    fi
    rows+=("$name|$totals|${secs}s|$backend|$([ $rc -eq 0 ] && echo ok || echo FAIL)")
}

# Suites whose header demands a real GPU path (animation timing, magnification).
gpu_suites=(tst_launcher_hover tst_launcher_magnify tst_corner_controls)
# The explorer suite drives keys, clicks and wheel through the list layout. On
# the offscreen platform six of its cases see delegate layout a frame late and
# fail; on the cocoa platform it matches the Linux run exactly (35/35). It maps
# real windows for the length of the run, which is the one visible cost here.
# tst_crew_list joined it for the same reason: the offscreen platform never
# grants active focus, so a key click reaches no item and the compact crew list
# could not be driven with the keyboard in a test (measured 2026-10-26).
gui_suites=(tst_explorer tst_crew_list tst_crew_keys)

echo "mac qml suites: qt=$("$qt/bin/qmake" -query QT_VERSION 2>/dev/null || echo unknown)"
echo "default backend=$default_backend platform=offscreen loop=basic nice=${HUD_NICE:-19}"
echo

for s in "${suites[@]}"; do
    b=$default_backend
    p=offscreen
    for g in "${gpu_suites[@]}"; do
        [ "$g" = "$s" ] && b=rhi
    done
    for g in "${gui_suites[@]}"; do
        [ "$g" = "$s" ] && { p=cocoa; b=software; }
    done
    case $s in
        tst_launcher_symmetry) run_suite "$s" "-import $gen" "$b" "$p" ;;
        *) run_suite "$s" "" "$b" "$p" ;;
    esac
done

# ---- non QML suites: the shell half of FileOps and the token self-checks ----
if [ "$#" -eq 0 ]; then
    echo
    name=test_fileops_sh
    if [ "$platform_os" = "Darwin" ]; then
        # The shell half of FileOps cannot run on macOS (tools/mac/NOTES.md):
        # it needs gio trash and undo-of-trash, GNU stat -c and flock for the
        # copy/mtime/mode and collision cases, the XDG ~/.config protected-path
        # layout, and GNU cp (live/feeds/fileops.sh calls cp -a --reflink=auto,
        # which BSD cp rejects with rc 64); the unicode and path-quoting cases
        # build fixtures through the same worker. The row stays visible as SKIP
        # and is not counted as a failure; the QML half (tst_fileops) still runs
        # and counts. On Linux the suite runs normally below.
        reason="linux only: gio trash, GNU stat -c, flock, XDG layout, GNU cp --reflink=auto"
        printf '%s\tSKIP\t%s\n' "$name" "$reason"
        rows+=("$name|SKIP: $reason|-|n/a|SKIP")
    else
        log=$logs/$name.log
        start=$(date +%s)
        ( cd "$verify" && PATH="$here/shim:$qt/bin:$PATH" bash test_fileops.sh ) > "$log" 2>&1
        rc=$?
        secs=$(( $(date +%s) - start ))
        okn=$(grep -cE '^(ok|PASS)' "$log")
        if [ $rc -eq 0 ]; then
            printf '%s\tok\t%d cases\t%ss\n' "$name" "$okn" "$secs"
            rows+=("$name|$(tail -n 1 "$log")|${secs}s|ok")
        else
            failed=$((failed + 1))
            printf '%s\tFAIL\t%d ok, rc=%d\t%ss\n' "$name" "$okn" "$rc" "$secs"
            rows+=("$name|rc=$rc|${secs}s|FAIL")
        fi
    fi

    if [ "${HUD_SKIP_PY:-0}" != 1 ] && [ -f "$tokens/test_gauges.py" ]; then
        name=tokens_test_gauges_py
        log=$logs/$name.log
        start=$(date +%s)
        ( cd "$tokens" && python3 test_gauges.py ) > "$log" 2>&1
        rc=$?
        secs=$(( $(date +%s) - start ))
        if [ $rc -eq 0 ]; then
            printf '%s\tok\tasserts pass\t%ss\n' "$name" "$secs"
            rows+=("$name|asserts pass|${secs}s|ok")
        else
            failed=$((failed + 1))
            printf '%s\tFAIL\trc=%d\t%ss\n' "$name" "$rc" "$secs"
            rows+=("$name|rc=$rc|${secs}s|FAIL")
        fi
    fi
fi

echo
echo "suite|totals|time|backend|state"
for r in "${rows[@]}"; do echo "  $r"; done
echo
echo "logs: $logs"
if [ $failed -ne 0 ]; then
    echo "RESULT: FAIL ($failed suite(s))"
    exit 1
fi
echo "RESULT: PASS"
