#!/usr/bin/env bash
# film-macstore.sh - 1:1 stills of the MAC and STORAGE popups (card t_9a46cf68).
#
#   tools/mac/film-macstore.sh [outdir]
#
# Renders verify/macstore-still.qml offscreen: the real MacExpanded and the real
# StorageExpanded at 1100 x 760, fed by the card fixtures through a JS fake of
# maclink.sh mem and storage-utils. Nothing is hand painted, nothing is installed.
# Default outdir is the HUD stills folder. No window appears on any display.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
out=${1:-/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD/stills/macstore}

[ -x "$qt/bin/qmltestrunner" ] || { echo "error: no qmltestrunner (brew install qt)" >&2; exit 2; }
[ -f "$verify/macstore-still.qml" ] || { echo "error: no macstore-still.qml" >&2; exit 2; }
mkdir -p "$out" || exit 2

frames=$(mktemp -d "${TMPDIR:-/tmp}/macstore-still.XXXXXX") || exit 2
trap 'rm -rf -- "$frames"' EXIT

scene=$verify/_macstore-still-run.qml
sed "s#OUTDIR#$frames#" "$verify/macstore-still.qml" > "$scene" || exit 2

( cd "$verify" && env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
      QSG_RENDER_LOOP=basic QML_XHR_ALLOW_FILE_READ=1 PATH="$qt/bin:$PATH" \
      nice -n 19 perl -e 'alarm 180; exec @ARGV' -- \
      "$qt/bin/qmltestrunner" -input "$scene" ) > "${TMPDIR:-/tmp}/macstore-still.log" 2>&1
rc=$?
rm -f "$scene"

fail=0
for name in mac-popup-1to1 storage-popup-1to1 storage-popup-analyze; do
    png=$frames/$name.png
    if [ ! -s "$png" ]; then
        echo "error: no $name (rc=$rc), see ${TMPDIR:-/tmp}/macstore-still.log" >&2
        fail=1
        continue
    fi
    cp "$png" "$out/$name.png"
    printf 'still: %s/%s.png %s bytes\n' "$out" "$name" "$(wc -c < "$png" | tr -d ' ')"
done

if [ "$fail" -ne 0 ]; then
    tail -20 "${TMPDIR:-/tmp}/macstore-still.log" >&2
    exit 1
fi
exit 0
