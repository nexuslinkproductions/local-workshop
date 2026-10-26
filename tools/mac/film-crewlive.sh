#!/usr/bin/env bash
# film-crewlive.sh - the crew list transform strip (rest -> list -> detail).
#
#   tools/mac/film-crewlive.sh [outdir]
#
# Renders 10 frames from verify/crewlive-film.qml and tiles them into one PNG,
# then a JPEG under 1 MB. Frame k is the real panel at the progress the shipped
# curve gives it (Easing.BezierSpline [0.65, 0, 0.35, 1], 600 ms), so the strip
# is the code's own transform and cannot drift from it.
#
# Default outdir is the card's deliverable folder. No window appears: the
# offscreen platform maps nothing.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
verify=$root/nexuslink.hud/v5/verify
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
out=${1:-/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD/hud-candidates/crew-live}

[ -x "$qt/bin/qmltestrunner" ] || { echo "error: no qmltestrunner (brew install qt)" >&2; exit 2; }
[ -f "$verify/crewlive-film.qml" ] || { echo "error: no crewlive-film.qml" >&2; exit 2; }
mkdir -p "$out" || exit 2

frames=$(mktemp -d "${TMPDIR:-/tmp}/crewlive-film.XXXXXX") || exit 2
trap 'rm -rf -- "$frames"' EXIT

scene=$verify/_crewlive-film-run.qml
sed "s#OUTDIR#$frames#" "$verify/crewlive-film.qml" > "$scene" || exit 2

( cd "$verify" && env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
      QSG_RENDER_LOOP=basic QML_XHR_ALLOW_FILE_READ=1 PATH="$qt/bin:$PATH" \
      nice -n 19 perl -e 'alarm 180; exec @ARGV' -- \
      "$qt/bin/qmltestrunner" -input "$scene" ) > /tmp/crewlive-film.log 2>&1
rc=$?
rm -f "$scene"

png=$frames/crew-live-transform.png
if [ ! -s "$png" ]; then
    echo "error: no strip produced (rc=$rc), see /tmp/crewlive-film.log" >&2
    tail -5 /tmp/crewlive-film.log >&2
    exit 1
fi

cp "$png" "$out/crew-live-transform.png"
# 10 frames of 18 px text on near black: quality is walked down only as far as
# the 1 MB cap needs, so the strip stays as readable as the cap allows
for q in 72 64 56 48; do
    sips -s format jpeg -s formatOptions "$q" "$png" --out "$out/crew-live-transform.jpg" \
        >/dev/null 2>&1 || { echo "error: sips failed" >&2; exit 1; }
    bytes=$(wc -c < "$out/crew-live-transform.jpg" | tr -d ' ')
    [ "$bytes" -lt 1048576 ] && break
done
printf 'strip: %s/crew-live-transform.jpg  %s bytes  frames %s\n' \
    "$out" "$bytes" "$(ls "$frames"/crewlive-frame-*.png 2>/dev/null | wc -l | tr -d ' ')"
[ "$bytes" -lt 1048576 ] || { echo "error: jpeg over 1 MB" >&2; exit 1; }
exit 0
