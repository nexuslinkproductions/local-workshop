#!/usr/bin/env bash
# audit.sh [state]: text overlap audit of the deck scene on the software offscreen platform.
# states: rest (default) | crew | storage | find. Prints the AUDIT summary and every violation,
# then AUDIT RESULT: <state> violations=N as the last line. Exits non zero when N > 0
# (and when the audit itself could not run, printed as violations=missing).
#
# Runner: QML_BIN env override wins, then the Linux /usr/lib/qt6/bin/qml, then
# qml on PATH. The 60 s bound is `timeout` where it exists and a perl alarm
# wrapper where it does not (same trick as tools/mac/measure-rest.sh).
set -o pipefail
V=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
s=${1:-rest}
view=""; fo=false
case $s in crew) view=crew ;; storage) view=storage ;; find) fo=true ;; esac
sed -e "s/VIEWSTATE/$view/" -e "s/FINDSTATE/$fo/g" "$V/deck.qml" > "$V/_deck_audit.qml"

QML_BIN=${QML_BIN:-}
if [ -z "$QML_BIN" ]; then
    if [ -x /usr/lib/qt6/bin/qml ]; then
        QML_BIN=/usr/lib/qt6/bin/qml
    else
        QML_BIN=qml
    fi
fi
if ! command -v "$QML_BIN" >/dev/null 2>&1 && [ ! -x "$QML_BIN" ]; then
    echo "error: no qml runner found (set QML_BIN=/path/to/qml)" >&2
    rm -f "$V/_deck_audit.qml"
    echo "AUDIT RESULT: $s violations=missing"
    exit 2
fi

if command -v timeout >/dev/null 2>&1; then
    bounded=(timeout 60)
else
    bounded=(perl -e 'alarm 60; exec @ARGV' --)
fi

out=$(QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
      nice -n 19 "${bounded[@]}" "$QML_BIN" "$V/audit.qml" 2>&1)
rc=$?
printf '%s\n' "$out" | grep -E "^(qml: )?(AUDIT|OVERLAP|TEXT)" | sed -e 's/^qml: //' \
    | { if [ "${AUDIT_VERBOSE:-0}" = 1 ]; then cat; else grep -E "^(AUDIT|OVERLAP)"; fi; }
viol=$(printf '%s\n' "$out" | sed -n -e 's/^qml: //' -e 's/^OVERLAP_CHECK violations=//p' | tail -n 1)
rm -f "$V/_deck_audit.qml"
if [ -z "$viol" ]; then
    echo "AUDIT RESULT: $s violations=missing (qml rc=$rc)"
    exit 2
fi
echo "AUDIT RESULT: $s violations=$viol"
[ "$viol" -eq 0 ]
