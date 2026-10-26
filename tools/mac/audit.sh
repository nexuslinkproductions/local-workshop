#!/usr/bin/env bash
# audit.sh [state] - macOS twin of nexuslink.hud/v5/verify/audit.sh: the text
# overlap audit of the deck scene on the software offscreen platform.
# states: rest (default) | crew | storage | find. Prints the AUDIT summary and
# every violation. Reads only verify/deck.qml + verify/audit.qml, so it works
# on any tree that carries those two files.
set -o pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
s=${1:-rest}
view=""; fo=false
case $s in crew) view=crew ;; storage) view=storage ;; find) fo=true ;; esac
[ -x "$qt/bin/qml" ] || { echo "error: no qml at $qt/bin/qml (brew install qt)" >&2; exit 2; }
sed -e "s/VIEWSTATE/$view/" -e "s/FINDSTATE/$fo/g" "$verify/deck.qml" > "$verify/_deck_audit.qml"
( cd "$verify" && perl -e 'alarm 90; exec @ARGV' -- \
    nice -n "${HUD_NICE:-19}" env QT_FORCE_STDERR_LOGGING=1 \
    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic \
    "$qt/bin/qml" "$verify/audit.qml" ) 2>&1 \
    | grep -E "^(qml: )?(AUDIT|OVERLAP|TEXT)" | sed -e 's/^qml: //' \
    | { if [ "${AUDIT_VERBOSE:-0}" = 1 ]; then cat; else grep -E "^(AUDIT|OVERLAP)"; fi; }
rm -f "$verify/_deck_audit.qml"
