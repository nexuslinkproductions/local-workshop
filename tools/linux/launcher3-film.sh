#!/usr/bin/env bash
# launcher3-film.sh - stills for the round 7 launcher (fb 18).
#
#   tools/linux/launcher3-film.sh [outdir]
#
# Renders nexuslink.hud/v5/verify/filmstrip_launcher3.qml offscreen on the GPU
# path (MultiEffect and the bezier ring need it), under the shared render lock
# at the lowest priority. Writes the deck frames and one unscaled band crop.
set -o pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
out=${1:-${TMPDIR:-/tmp}/launcher3-film}
mkdir -p -- "$out" || exit 2
out=$(cd -- "$out" && pwd -P)

src=$root/nexuslink.hud/v5/verify/filmstrip_launcher3.qml
# The copy has to sit next to the original: DeckView.qml is loaded through a
# URL relative to the test file, so a copy in /tmp resolves to /tmp/live.
tmp=$root/nexuslink.hud/v5/verify/.film_launcher3_run.qml
trap 'rm -f -- "$tmp"' EXIT
sed "s#OUTDIR#$out#" "$src" > "$tmp" || exit 2

cd "$root/nexuslink.hud/v5/verify" || exit 2
flock /tmp/hudlive-render.lock env DISPLAY=:0 QT_QPA_PLATFORM=offscreen \
    QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl QML_XHR_ALLOW_FILE_READ=1 \
    nice -n 19 ionice -c3 /usr/lib/qt6/bin/qmltestrunner \
    -input "$tmp" 2>&1 | grep -E "FILM|FAIL|Totals"

# 100 percent crop of the hovered tile (slot 2) from the unscaled band grab.
if [ -f "$out/peak_crop.png" ]; then
    magick "$out/peak_crop.png" -crop 320x120+370+0 +repage "$out/peak_crop_tile.png" \
        && rm -f -- "$out/peak_crop.png"
fi
echo "film: $out"
