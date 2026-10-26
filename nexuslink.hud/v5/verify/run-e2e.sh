#!/usr/bin/env bash
# run-e2e.sh - real-filesystem end-to-end gate for the v5 HUD explorer.
#
# Builds a throwaway tree under ~/.hermes/cache/scratch/e2e-files/<ts>/, stubs
# xdg-open / wl-copy / wl-paste / ssh on PATH, starts the command bridge (the
# QML harness has no process API), runs tst_explorer_e2e.qml and prints one
# row per step.
#
# Usage:
#   verify/run-e2e.sh              headless (QT_QPA_PLATFORM=offscreen)
#   E2E_VISIBLE=1 verify/run-e2e.sh  on screen, so a human can watch
#   E2E_KEEP=1 verify/run-e2e.sh     keep the old runs (default: last 5 kept)
#
# Nothing outside the scratch run dir is written: XDG_DATA_HOME and
# XDG_STATE_HOME point inside it, so the freedesktop trash and the undo journal
# are per-run and disposable.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
V5="$(dirname "$HERE")"
SCRATCH="$HOME/.hermes/cache/scratch/e2e-files"
TS="$(date +%Y%m%d-%H%M%S)"
RUN="$SCRATCH/$TS"
TREE="$RUN/tree"
WORK="$TREE/work"

case "$RUN" in
    "$SCRATCH"/*) : ;;
    *) echo "refusing to build outside $SCRATCH: $RUN" >&2; exit 2 ;;
esac

mkdir -p "$SCRATCH" "$RUN/stub" "$WORK"/{alpha/nested/deep,beta,out,big} || exit 2
ln -sfn "$RUN" "$SCRATCH/current"

# ---- the tree ---------------------------------------------------------------
# Space, umlaut, quote, hidden, symlink, zero byte, no read permission, a long
# name, two names differing only by case, one dir with 2000 entries.
printf 'alpha two\n'        > "$WORK/alpha/two.txt"
printf 'deep text\n'        > "$WORK/alpha/nested/deep/deep.txt"
printf 'beta\n'             > "$WORK/beta/beta.txt"
printf 'copy me please\n'   > "$WORK/name with spaces.txt"
UML=$'umlaut \xc3\xa4\xc3\xb6\xc3\xbc \xc3\x9f.txt'
printf 'gruesse\n'          > "$WORK/$UML"
printf 'quoted\n'           > "$WORK/quote \"and\" more.txt"
printf 'hidden note\n'      > "$WORK/.hidden-note"
printf 'lower\n'            > "$WORK/case.txt"
printf 'upper\n'            > "$WORK/Case.txt"
: > "$WORK/zero.bin"
printf 'no read for you\n'  > "$WORK/noperm.txt"
chmod 000 "$WORK/noperm.txt"
printf 'text body line one\ntext body line two\nuniq-marker-line\n' > "$WORK/doc.txt"
ln -sfn alpha/two.txt "$WORK/link.txt"
LONG="$(printf 'long-%0.s0123456789%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)end.txt"
printf 'long name\n'        > "$WORK/$LONG"
# a real 1x1 PNG, so the image quick look has something to decode
printf '\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89\x00\x00\x00\nIDATx\x9cc\x00\x01\x00\x00\x05\x00\x01\x0d\n-\xb4\x00\x00\x00\x00IEND\xaeB`\x82' > "$WORK/pic.png"
for i in $(seq 1 210); do printf 'filler %s\n' "$i" > "$WORK/fill-$i.txt"; done
for i in $(seq 0 1999); do printf '%s\n' "$i" > "$WORK/big/f$(printf '%04d' "$i").txt"; done
printf 'already here\n' > "$WORK/out/doc.txt"
printf 'cut me\n'      > "$WORK/cutme.txt"
printf 'undo twice\n'  > "$WORK/undo-twice.txt"
for i in $(seq 1 14); do printf 'trash %s\n' "$i" > "$WORK/trash-$i.txt"; done

# ---- stubs on PATH ----------------------------------------------------------
cat > "$RUN/stub/xdg-open" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$E2E_PLACES"
exit 0
STUB
cat > "$RUN/stub/wl-copy" <<'STUB'
#!/usr/bin/env bash
printf '%s' "${1:-}" > "$E2E_CLIP"
STUB
cat > "$RUN/stub/wl-paste" <<'STUB'
#!/usr/bin/env bash
cat "$E2E_CLIP" 2>/dev/null
STUB
# the Mac read is a real ssh call; with no reachable host it must end in the
# explorer's honest unreachable state, not a blank panel
cat > "$RUN/stub/ssh" <<'STUB'
#!/usr/bin/env bash
echo "ssh: connect to host mac port 22: No route to host" >&2
exit 255
STUB
chmod +x "$RUN/stub/"*

# ---- manifest before --------------------------------------------------------
( cd "$TREE" && find . -mindepth 1 -printf '%y %m %p\n' | LC_ALL=C sort ) > "$RUN/manifest.before"

# counts the QML test asserts against, measured with ls/find, never typed in
E2E_WORK_COUNT=$(find "$WORK" -mindepth 1 -maxdepth 1 ! -name '.*' | wc -l)
E2E_BIG_COUNT=$(find "$WORK/big" -mindepth 1 | wc -l)
E2E_SCRIPT="$V5/live/feeds/fileops.sh"
export E2E_WORK_COUNT E2E_BIG_COUNT E2E_SCRIPT

# ---- bridge -----------------------------------------------------------------
export E2E_RUN="$RUN" E2E_STUB_BIN="$RUN/stub" E2E_TREE="$TREE"
python3 "$HERE/e2e/bridge.py" > "$RUN/bridge.log" 2>&1 &
BRIDGE_PID=$!
trap 'kill "$BRIDGE_PID" 2>/dev/null' EXIT
for _ in $(seq 1 100); do [ -s "$RUN/env.json" ] && break; sleep 0.1; done
if [ ! -s "$RUN/env.json" ]; then echo "bridge failed to start" >&2; cat "$RUN/bridge.log" >&2; exit 2; fi

# ---- run --------------------------------------------------------------------
if [ "${E2E_VISIBLE:-0}" = "1" ]; then
    PLATFORM="xcb"
else
    PLATFORM="offscreen"
fi
QML_LOG="$RUN/qml.log"
nice -n 19 ionice -c3 env \
    QML_XHR_ALLOW_FILE_READ=1 \
    QT_QPA_PLATFORM="$PLATFORM" \
    QT_QUICK_BACKEND=software \
    QSG_RENDER_LOOP=basic \
    /usr/lib/qt6/bin/qmltestrunner -input "$HERE/tst_explorer_e2e.qml" \
    > "$QML_LOG" 2>&1
RC=$?
kill "$BRIDGE_PID" 2>/dev/null
wait "$BRIDGE_PID" 2>/dev/null

( cd "$TREE" && find . -mindepth 1 -printf '%y %m %p\n' | LC_ALL=C sort ) > "$RUN/manifest.after"

# ---- table ------------------------------------------------------------------
printf '\nstep                                  result\n'
printf -- '-------------------------------------  ------\n'
grep -oE '(PASS|FAIL|SKIP)   : qmltestrunner::[A-Za-z0-9_]+::(test_[a-z0-9_]+)' "$QML_LOG" \
| sed -E 's/^(PASS|FAIL|SKIP)   : qmltestrunner::[A-Za-z0-9_]+::(.*)$/\2 \1/' \
| awk '{printf "%-37s  %s\n", $1, $2}'

PASSES=$(grep -cE '^PASS   : qmltestrunner::[A-Za-z0-9_]+::test_' "$QML_LOG" || true)
FAILS=$(grep -cE '^FAIL!  : qmltestrunner::[A-Za-z0-9_]+::test_' "$QML_LOG" || true)
printf -- '---------------------------------------------  ------\n'
printf '%-37s  %s\n' "total" "$PASSES pass, $FAILS fail (runner exit $RC)"
printf 'run dir: %s\n' "$RUN"

# ---- evidence on failure ----------------------------------------------------
if [ "$FAILS" -gt 0 ] || [ "$RC" -ne 0 ]; then
    echo
    echo "===== FAIL detail ====="
    awk '/^FAIL!/{p=1} p&&/^(PASS|Totals|\*+)/{p=0} p' "$QML_LOG"
    echo
    echo "===== fileops journal (last 12) ====="
    tail -n 12 "$RUN/xdg-state/nexuslink/fileops-journal.jsonl" 2>/dev/null || echo "(no journal)"
    echo
    echo "===== disk delta (tree before vs after) ====="
    diff "$RUN/manifest.before" "$RUN/manifest.after" | sed -n '1,80p' || true
    echo
    echo "===== commands the UI ran (non fileops, last 20) ====="
    grep -v fileops.sh "$RUN/calls.jsonl" 2>/dev/null | tail -n 20
    echo
    echo "===== trash ====="
    ls -1 "$RUN/xdg-data/Trash/files" 2>/dev/null | head -20 || echo "(empty)"
fi

if [ "${E2E_KEEP:-0}" != "1" ]; then
    ls -1dt "$SCRATCH"/*/ 2>/dev/null | grep -v '/current/' | tail -n +6 | while read -r d; do
        [ "$(readlink -f "$d")" = "$(readlink -f "$RUN")" ] || rm -rf -- "$d"
    done
fi
exit "$RC"
