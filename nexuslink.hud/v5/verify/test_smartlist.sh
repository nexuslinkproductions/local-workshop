#!/usr/bin/env bash
# test_smartlist.sh - the real bounded scan behind the explorer's smart sets.
#
# The QML tests stand in for this scan (see tst_explorer.qml); this script runs
# the actual fd pipeline that feeds/smartFilterArgs + feeds/smartList build, on a
# scratch tree, so a filter that silently matches nothing is caught here.
#
# The filter arguments are duplicated from ExplorerFeeds.qml on purpose: one is
# QML, the other is shell, and a shared source would need a generator for six
# lines. ponytail: if a seventh filter lands, generate both from one table.
#
# Run: bash verify/test_smartlist.sh
# Needs: fd, stat. Writes only under ~/.hermes/cache/scratch.
set -uo pipefail

ROOT="${HOME}/.hermes/cache/scratch/explorer3-smart"
PASS=0
FAIL=0

ok() { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1"; }
check() { if [ "$2" = "$3" ]; then ok "$1 ($2)"; else bad "$1: want $3, got $2"; fi; }

rm -rf "$ROOT"
mkdir -p "$ROOT"/{Downloads,Pictures,Videos,Documents,Desktop} "$ROOT"/NEXUS/04_PROJECTS

printf 'x' > "$ROOT/Downloads/a.pdf"
printf 'x' > "$ROOT/Downloads/b.zip"
magick -size 8x6 xc:'#0af' "png:$ROOT/Pictures/p1.png" 2>/dev/null || printf 'x' > "$ROOT/Pictures/p1.png"
printf 'x' > "$ROOT/Pictures/p2.jpg"
printf 'x' > "$ROOT/Pictures/p3.webp"
printf 'x' > "$ROOT/Videos/v1.mp4"
printf 'x' > "$ROOT/Videos/v2.mkv"
printf 'x' > "$ROOT/Documents/d.txt"
printf 'x' > "$ROOT/Desktop/t.md"
printf 'x' > "$ROOT/NEXUS/04_PROJECTS/n.pdf"
# sparse, so the tree stays tiny on disk
truncate -s 120M "$ROOT/Videos/big.mp4"
# deterministic mtimes: everything 10 minutes back, the big file now
find "$ROOT" -type f -exec touch -d '10 minutes ago' {} +
touch "$ROOT/Videos/big.mp4"
# recent-but-not-today: two days back
touch -d '2 days ago' "$ROOT/Documents/d.txt"
# and the zip outside the 7 day window, so recent and today differ from "all"
touch -d '20 days ago' "$ROOT/Downloads/b.zip"

scan() { # scan KEY [OFFSET] -> "mtime|size|path" lines, newest first
    local key="$1" offset="${2:-0}" args=""
    case "$key" in
        recent) args="--changed-within 7d" ;;
        today)  args="--changed-within 1d" ;;
        large)  args="--size +100m" ;;
        images) args="-e png -e jpg -e jpeg -e webp -e avif -e gif -e bmp" ;;
        videos) args="-e mp4 -e mkv -e webm -e mov -e avi -e m4v" ;;
        pdfs)   args="-e pdf" ;;
        *) return 1 ;;
    esac
    fd --type f --exclude .git $args . "$ROOT" -0 2>/dev/null \
        | xargs -0 -r stat --printf '%Y|%s|%n\n' 2>/dev/null \
        | sort -t'|' -k1,1nr -k3,3 | tail -n +$((offset + 1)) | head -n 501
}
count() { scan "$1" | wc -l; }

# ---- every smart set has hits on this tree --------------------------------
check "images lists the three pictures" "$(count images)" 3
check "videos lists every video" "$(count videos)" 3
check "pdfs lists both pdfs" "$(count pdfs)" 2
check "large lists the sparse 120M file" "$(count large)" 1
check "today lists every fresh file" "$(count today)" 9
check "recent keeps the 20 day old zip out" "$(count recent)" 10

# ---- newest first ---------------------------------------------------------
first="$(scan recent | head -n 1 | cut -d'|' -f3)"
case "$first" in
    *"/Videos/big.mp4") ok "newest first: $first" ;;
    *) bad "newest first: got $first" ;;
esac

# ---- paging ---------------------------------------------------------------
mkdir -p "$ROOT/Documents/many"
for i in $(seq 1 520); do printf 'x' > "$ROOT/Documents/many/g$i.txt"; done
check "page one caps at 500" "$(count recent)" 501
second="$(scan recent 500 | wc -l)"
check "page two answers the rest" "$second" 30
scan recent > "$ROOT/../explorer3-p1.txt"
scan recent 500 > "$ROOT/../explorer3-p2.txt"
ov="$(tail -n 1 "$ROOT/../explorer3-p1.txt" | cut -d'|' -f3)"
nv="$(head -n 1 "$ROOT/../explorer3-p2.txt" | cut -d'|' -f3)"
if [ "$ov" = "$nv" ]; then ok "page two continues page one with no gap"; else bad "page boundary: last of p1=$ov first of p2=$nv"; fi
rm -f "$ROOT/../explorer3-p1.txt" "$ROOT/../explorer3-p2.txt"

# ---- metadata commands (lazily, per visible item) -------------------------
dims="$(identify -format '%wx%h' "$ROOT/Pictures/p1.png" 2>/dev/null | head -n1)"
case "$dims" in
    [0-9]*x[0-9]*) ok "identify reports dimensions: $dims" ;;
    *) bad "identify dimensions: got '$dims'" ;;
esac
pages="$(pdfinfo "$ROOT/Downloads/a.pdf" 2>/dev/null | awk '/^Pages:/{print $2}')"
check "pdfinfo on a non-pdf yields nothing" "$pages" ""
dur="$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$ROOT/Videos/big.mp4" 2>/dev/null | head -n1)"
check "ffprobe on a non-video yields nothing" "$dur" ""

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
rm -rf "$ROOT"
[ "$FAIL" -eq 0 ]
