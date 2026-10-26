#!/usr/bin/env bash
# find-home-gate.sh - FIND-OVERVIEW acceptance on the REAL home directory.
#
#   tools/linux/find-home-gate.sh [plugin-dir]
#
# Two checks, both from verify/probe_find_home.qml run offscreen:
#   1 closed Find owns no item: no FileExplorer, so no FolderListModel and no
#     timer is instantiated while the search is shut (the loader is inactive).
#   2 open with an empty query lists the same rows as `ls -1` of $HOME:
#     folder names, files, nothing invented, nothing missing. Compared with the
#     shell's own listing, not with a second QML model.
#
# Exit 0 PASS, 1 FAIL, 2 setup error.
set -u

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
plugin=${1:-$root/nexuslink.hud}
verify=$plugin/v5/verify
qtr=${QMLTESTRUNNER:-/usr/lib/qt6/bin/qmltestrunner}
[ -f "$verify/probe_find_home.qml" ] || { echo "find-home-gate: no probe under $verify" >&2; exit 2; }
[ -x "$qtr" ] || { echo "find-home-gate: no qmltestrunner at $qtr" >&2; exit 2; }

log=$(mktemp "${TMPDIR:-/tmp}/find-home.XXXXXX.log")
( cd "$verify" && flock /tmp/hudlive-render.lock env QML_XHR_ALLOW_FILE_READ=1 \
    QSG_RENDER_LOOP=basic QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
    nice -n 19 ionice -c3 "$qtr" -input probe_find_home.qml ) >"$log" 2>&1
rc=$?
if [ $rc -ne 0 ]; then
    echo "find-home-gate: FAIL, probe exited $rc"
    grep -E 'FAIL!|Actual|Expected|error' "$log" | head -10
    echo "log: $log"
    exit 1
fi

closed=$(sed -n 's/.*FINDCLOSED \([a-z]*\).*/\1/p' "$log" | head -1)
path=$(sed -n 's/.*FINDHOMEPATH \(.*\)$/\1/p' "$log" | head -1)
rows=$(sed -n 's/.*FINDROWS [0-9]* \(.*\)$/\1/p' "$log" | head -1)
if [ -z "$path" ] || [ -z "$rows" ]; then
    echo "find-home-gate: FAIL, the probe printed no listing"
    echo "log: $log"
    exit 1
fi

fail=0
if [ "$closed" = "ok" ]; then
    echo "PASS  closed Find: explorer null, no FolderListModel, no timer"
else
    echo "FAIL  closed Find still owns an item ($closed)"
    fail=1
fi

# The shell's own listing, no dotfiles: Find hides them by default.
ls -1 "$path" | LC_ALL=C sort > "$log.ls"
python3 - "$rows" "$log.ls" "$path" <<'PY'
import json, sys
rows = sorted(json.loads(sys.argv[1]))
ls = [l.rstrip("\n") for l in open(sys.argv[2], encoding="utf-8", errors="replace") if l.strip()]
missing = [n for n in ls if n not in rows]
extra = [n for n in rows if n not in ls]
print("probe rows %d, ls %d" % (len(rows), len(ls)))
if missing:
    print("FAIL  in ls but not drawn: %s" % ", ".join(missing[:8]))
if extra:
    print("FAIL  drawn but not in ls: %s" % ", ".join(extra[:8]))
if not missing and not extra:
    print("PASS  open-empty rows equal ls of %s" % sys.argv[3])
sys.exit(0 if not missing and not extra else 1)
PY
[ $? -ne 0 ] && fail=1

rm -f "$log" "$log.ls"
[ $fail -eq 0 ] && echo "find-home-gate: PASS" || echo "find-home-gate: FAIL"
exit $fail
