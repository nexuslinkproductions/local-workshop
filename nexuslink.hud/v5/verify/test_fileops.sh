#!/usr/bin/env bash
# test_fileops.sh - behavioural tests for feeds/fileops.sh.
#
# Everything happens in a throwaway tree under the scratch zone:
#   ~/.hermes/cache/scratch/fileops-test/run-<pid>/
# Created, used and removed by this script. HOME, XDG_STATE_HOME and
# XDG_DATA_HOME are redirected into that tree, so the journal and the trash of
# this run never reach the real ones. The only contact with real paths is the
# protected-path block, which runs with --dry-run and touches nothing.
#
#   bash v5/verify/test_fileops.sh        # PASS/FAIL lines + summary
#   bash v5/verify/test_fileops.sh -v     # also print script stderr
set -uo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../live/feeds/fileops.sh"
REAL_HOME="$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f6)"
# macOS has no getent: fall back to the login shell's HOME.
[ -n "$REAL_HOME" ] || REAL_HOME="$HOME"
SCRATCH="$REAL_HOME/.hermes/cache/scratch"
ROOT="$SCRATCH/fileops-test/run-$$"
VERBOSE=0
[ "${1:-}" = "-v" ] && VERBOSE=1

PASS=0
FAIL=0
SKIP=0

cleanup() { rm -rf -- "$ROOT"; }
trap cleanup EXIT

rm -rf -- "$SCRATCH/fileops-test"
mkdir -p "$ROOT"

# Isolated HOME, two levels down: a top-level dir of HOME is protected by
# design and that rule has its own test below.
export HOME="$ROOT/home"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_DATA_HOME="$HOME/.local/share"
mkdir -p "$XDG_STATE_HOME" "$XDG_DATA_HOME"
JOURNAL="$XDG_STATE_HOME/nexuslink/fileops-journal.jsonl"

ok() { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$1"; }
no() {
    FAIL=$((FAIL + 1))
    printf 'FAIL  %s\n' "$1"
    [ -n "${2:-}" ] && printf '      %s\n' "$2"
    return 0
}
skip() { SKIP=$((SKIP + 1)); printf 'SKIP  %s\n' "$1"; }

OUT=""
CODE=0
run() {
    OUT="$(bash "$SCRIPT" "$@" 2>"$ROOT/stderr")"
    CODE=$?
    if [ "$VERBOSE" = 1 ] && [ -s "$ROOT/stderr" ]; then sed 's/^/      err: /' "$ROOT/stderr"; fi
    return 0
}
# Same, but against the real HOME. Used only with --dry-run.
run_real() {
    OUT="$(HOME="$REAL_HOME" bash "$SCRIPT" "$@" 2>/dev/null)"
    CODE=$?
    return 0
}

has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }
mk() {
    mkdir -p "$(dirname -- "$1")"
    printf '%s' "${2:-x}" >"$1"
}

F="$HOME/files"
D="$F/work"
mkdir -p "$D/sub/deep" "$F/other"
mk "$D/a.txt" "alpha"
mk "$D/b.txt" "beta"
mk "$F/other/c.txt" "gamma"
chmod 640 "$D/a.txt"
touch -d '2020-01-02 03:04:05' "$D/a.txt"

# ---- 1 copy -----------------------------------------------------------------
run copy "$D/a.txt" "$F/other"
if [ "$CODE" = 0 ] && has '"op":"copy"' && has '"ok":true' && [ -f "$F/other/a.txt" ]; then
    if [ "$(stat -c %Y "$F/other/a.txt")" = "$(stat -c %Y "$D/a.txt")" ] &&
        [ "$(stat -c %a "$F/other/a.txt")" = "640" ]; then
        ok "copy file keeps mtime and mode"
    else
        no "copy file keeps mtime and mode" "mtime or mode changed"
    fi
else
    no "copy file keeps mtime and mode" "$OUT"
fi

run copy "$D/sub" "$F/other"
[ "$CODE" = 0 ] && [ -d "$F/other/sub/deep" ] && ok "copy dir recursively" || no "copy dir recursively" "$OUT"

# ---- 2 collision suffix -----------------------------------------------------
run copy "$D/a.txt" "$F/other"
if [ "$CODE" = 0 ] && has "$F/other/a.txt (copy 1)" && [ -f "$F/other/a.txt (copy 1)" ]; then
    ok "collision appends (copy 1)"
else
    no "collision appends (copy 1)" "$OUT"
fi
run copy "$D/a.txt" "$F/other"
if has "$F/other/a.txt (copy 2)" && [ -f "$F/other/a.txt (copy 2)" ]; then
    ok "second collision appends (copy 2)"
else
    no "second collision appends (copy 2)" "$OUT"
fi
[ "$(cat "$F/other/a.txt")" = alpha ] && ok "collision never overwrites" || no "collision never overwrites"

# ---- 3 move -----------------------------------------------------------------
run move "$D/b.txt" "$F/other"
if [ "$CODE" = 0 ] && [ -f "$F/other/b.txt" ] && [ ! -e "$D/b.txt" ]; then
    ok "move file"
else
    no "move file" "$OUT code=$CODE"
fi
run move "$D/b.txt" "$F/other"
[ "$CODE" = 1 ] && has 'no such path' && ok "move of a missing source fails cleanly" ||
    no "move of a missing source fails cleanly" "$OUT"

run move "$D/sub" "$F/other"
[ -d "$F/other/sub/deep" ] && [ ! -e "$D/sub" ] && ok "move dir" || no "move dir" "$OUT"

# ---- 4 move into itself refused --------------------------------------------
mkdir -p "$D/self/inner"
run move "$D/self" "$D/self/inner"
if [ "$CODE" = 1 ] && has 'inside itself' && [ -d "$D/self/inner" ] && [ -d "$D/self" ]; then
    ok "moving a dir into itself refused"
else
    no "moving a dir into itself refused" "$OUT"
fi
run copy "$D/self" "$D/self/inner"
[ "$CODE" = 1 ] && has 'inside itself' && ok "copying a dir into itself refused" ||
    no "copying a dir into itself refused" "$OUT"

# ---- 5 rename ---------------------------------------------------------------
mk "$D/r1.txt" one
run rename "$D/r1.txt" r2.txt
[ "$CODE" = 0 ] && [ -f "$D/r2.txt" ] && [ ! -e "$D/r1.txt" ] && ok "rename within dir" ||
    no "rename within dir" "$OUT"
mk "$D/taken.txt" taken
run rename "$D/r2.txt" taken.txt
[ "$CODE" = 1 ] && has 'dest exists' && [ -f "$D/r2.txt" ] && ok "rename collision refused" ||
    no "rename collision refused" "$OUT"
run rename "$D/r2.txt" "../escape"
[ "$CODE" = 1 ] && has 'bad name' && ok "rename refuses a slash in the name" ||
    no "rename refuses a slash in the name" "$OUT"

# ---- 6 mkdir ----------------------------------------------------------------
run mkdir "$D" "New Folder"
[ "$CODE" = 0 ] && [ -d "$D/New Folder" ] && ok "mkdir" || no "mkdir" "$OUT"
run mkdir "$D" "New Folder"
[ "$CODE" = 1 ] && has 'dest exists' && ok "mkdir refuses an existing name" ||
    no "mkdir refuses an existing name" "$OUT"
run mkdir "$D" "bad/name"
[ "$CODE" = 1 ] && has 'bad name' && ok "mkdir refuses a slash in the name" ||
    no "mkdir refuses a slash in the name" "$OUT"

# ---- 7 trash, confirm in trash, undo restores ------------------------------
mk "$D/to-trash.txt" bye
run trash "$D/to-trash.txt"
[ "$CODE" = 0 ] && [ ! -e "$D/to-trash.txt" ] && has '"ok":true' && ok "trash removes the original" ||
    no "trash removes the original" "$OUT"
if grep -qs 'to-trash.txt' "$XDG_DATA_HOME/Trash/info/"*.trashinfo; then
    ok "trashed item is listed in the freedesktop trash"
else
    no "trashed item is listed in the freedesktop trash" "$(ls "$XDG_DATA_HOME/Trash/info" 2>&1)"
fi
run undo
[ "$CODE" = 0 ] && [ -f "$D/to-trash.txt" ] && [ "$(cat "$D/to-trash.txt")" = bye ] &&
    ok "undo of trash restores the file" || no "undo of trash restores the file" "$OUT code=$CODE"

run trash "$D/to-trash.txt" "$D/New Folder"
[ "$CODE" = 0 ] && [ ! -e "$D/to-trash.txt" ] && [ ! -e "$D/New Folder" ] && ok "trash several items" ||
    no "trash several items" "$OUT"
run undo
[ -f "$D/to-trash.txt" ] && [ -d "$D/New Folder" ] && ok "undo restores several trashed items" ||
    no "undo restores several trashed items" "$OUT"

# ---- 8 undo of a move, of a copy, then an empty backlog --------------------
mk "$D/u1.txt" u1
run move "$D/u1.txt" "$F/other"
run undo
[ -f "$D/u1.txt" ] && [ ! -e "$F/other/u1.txt" ] && ok "undo of move puts it back" ||
    no "undo of move puts it back" "$OUT"
run copy "$D/a.txt" "$F/other"
N=$(ls "$F/other" | grep -c '^a\.txt (copy')
run undo
M=$(ls "$F/other" | grep -c '^a\.txt (copy')
[ "$M" -eq $((N - 1)) ] && ok "undo of copy trashes the copy ($N -> $M)" ||
    no "undo of copy trashes the copy" "$N -> $M"
SAVED="$ROOT/journal.keep"
cp "$JOURNAL" "$SAVED"
: >"$JOURNAL"
run undo
if [ "$CODE" = 1 ] && has 'nothing to undo' && [ ! -s "$JOURNAL" ]; then
    ok "undo on an empty journal says nothing to undo"
else
    no "undo on an empty journal says nothing to undo" "$OUT code=$CODE"
fi
cp "$SAVED" "$JOURNAL"
# a failed op is not journaled at all (undo must not burn a step on it)
run move "$D/definitely-missing.txt" "$F/other"
[ "$(grep -c 'definitely-missing' "$JOURNAL")" = 0 ] && ok "a failed op writes no journal entry" ||
    no "a failed op writes no journal entry" "$(grep -c 'definitely-missing' "$JOURNAL")"

# ---- 8b undo twice: the marker lands, each undo consumes one entry ---------
# Regression: the undo record carries no "ok" field, so the journal guard for
# failed ops dropped it and a second Ctrl+Z reversed the same entry again,
# answering "gone already" instead of stepping back or saying nothing is left.
: >"$JOURNAL"
mk "$D/u2.txt" u2
run move "$D/u2.txt" "$F/other"
mk "$D/u3.txt" u3
run copy "$D/u3.txt" "$F/other"
run undo
if grep -q '"op":"undo"' "$JOURNAL" && [ "$(grep -c '"undone":"' "$JOURNAL")" = 1 ]; then
    ok "a successful undo writes its marker line"
else
    no "a successful undo writes its marker line" "$(cat "$JOURNAL")"
fi
if [ ! -e "$F/other/u3.txt" ] && [ -e "$F/other/u2.txt" ] && [ ! -e "$D/u2.txt" ]; then
    ok "the first undo reversed the newest entry only"
else
    no "the first undo reversed the newest entry only" "$OUT"
fi
run undo
if [ "$CODE" = 0 ] && [ ! -e "$F/other/u2.txt" ] && [ -f "$D/u2.txt" ] &&
    [ "$(grep -c '"undone":"' "$JOURNAL")" = 2 ]; then
    ok "the second undo steps back to the entry before it"
else
    no "the second undo steps back to the entry before it" "code=$CODE $(cat "$JOURNAL")"
fi
run undo
MARKERS="$(grep -c '"undone":"' "$JOURNAL")"
if [ "$CODE" = 1 ] && has 'nothing to undo' && [ "$MARKERS" = 2 ]; then
    ok "an undo with nothing left says nothing to undo and writes no marker"
else
    no "an undo with nothing left says nothing to undo and writes no marker" "code=$CODE markers=$MARKERS $OUT"
fi

# ---- 9 protected paths ------------------------------------------------------
export FILEOPS_PROTECT_EXTRA="$F/keepout"
mk "$F/keepout/keep.txt" keep
run --dry-run trash "$F/keepout/keep.txt"
if [ "$CODE" = 1 ] && has 'protected (extra)' && [ -f "$F/keepout/keep.txt" ]; then
    ok "protected: FILEOPS_PROTECT_EXTRA file refused, untouched"
else
    no "protected: FILEOPS_PROTECT_EXTRA file refused, untouched" "$OUT"
fi
run --dry-run move "$F/keepout" "$F/other"
[ "$CODE" = 1 ] && has 'protected (extra)' && [ -d "$F/keepout" ] &&
    ok "protected: FILEOPS_PROTECT_EXTRA tree itself refused" ||
    no "protected: FILEOPS_PROTECT_EXTRA tree itself refused" "$OUT"
unset FILEOPS_PROTECT_EXTRA

run_real --dry-run trash "$REAL_HOME/.ssh"
[ "$CODE" = 1 ] && has 'protected: .ssh' && ok "protected: real \$HOME/.ssh refused, dry-run" ||
    no "protected: real \$HOME/.ssh refused, dry-run" "$OUT"
run_real --dry-run trash "$REAL_HOME/.config/hypr"
[ "$CODE" = 1 ] && has 'protected: .config' && ok "protected: real \$HOME/.config subtree refused" ||
    no "protected: real \$HOME/.config subtree refused" "$OUT"
run_real --dry-run trash "$REAL_HOME/.hermes/plugins"
[ "$CODE" = 1 ] && has 'protected: .hermes' && ok "protected: real \$HOME/.hermes refused" ||
    no "protected: real \$HOME/.hermes refused" "$OUT"
run_real --dry-run trash "$REAL_HOME"
[ "$CODE" = 1 ] && has 'HOME itself' && ok "protected: \$HOME itself refused" ||
    no "protected: \$HOME itself refused" "$OUT"
run_real --dry-run copy "$REAL_HOME/Documents" "$REAL_HOME/NEXUS_AI_CENTER/04_PROJECTS"
[ "$CODE" = 1 ] && has 'top-level dir of HOME' && ok "protected: top-level dir of \$HOME refused" ||
    no "protected: top-level dir of \$HOME refused" "$OUT"
run_real --dry-run trash "$REAL_HOME/NEXUS_AI_CENTER"
[ "$CODE" = 1 ] && has 'workspace root' && ok "protected: workspace root refused" ||
    no "protected: workspace root refused" "$OUT"
run_real --dry-run trash /etc/passwd
[ "$CODE" = 1 ] && has 'outside HOME' && ok "refuses a path outside HOME and /run/media" ||
    no "refuses a path outside HOME and /run/media" "$OUT"

# ---- 10 spaces, quotes, unicode --------------------------------------------
W="$D/weird"
mkdir -p "$W"
mk "$W/spaced name.txt" spaced
mk "$W/quote'and\"dq.txt" quote
UNI="umlaut-äöü-中文.txt"
mk "$W/$UNI" unicode
run copy "$W/spaced name.txt" "$F/other"
[ -f "$F/other/spaced name.txt" ] && ok "path with spaces" || no "path with spaces" "$OUT"
run move "$W/quote'and\"dq.txt" "$F/other"
[ -f "$F/other/quote'and\"dq.txt" ] && [ ! -e "$W/quote'and\"dq.txt" ] &&
    ok "path with quote characters" || no "path with quote characters" "$OUT"
run copy "$W/$UNI" "$F/other"
[ -f "$F/other/$UNI" ] && ok "path with unicode" || no "path with unicode" "$OUT"
printf '%s\n' "$OUT" | grep -q '"ok":true' && ok "json line stays well formed for unicode names" ||
    no "json line stays well formed for unicode names" "$OUT"
run copy "$F/other/$UNI" "$F/other"
has "$F/other/$UNI (copy 1)" && [ -f "$F/other/$UNI (copy 1)" ] && ok "unicode collision suffix" ||
    no "unicode collision suffix" "$OUT"

# ---- 11 symlinks ------------------------------------------------------------
mk "$D/target.txt" target
ln -s target.txt "$D/link.txt"
run copy "$D/link.txt" "$F/other"
if [ -L "$F/other/link.txt" ] && [ "$(readlink "$F/other/link.txt")" = target.txt ]; then
    ok "copy preserves a symlink as a link"
else
    no "copy preserves a symlink as a link" "$(ls -l "$F/other" 2>&1)"
fi

# ---- 12 dry-run really is dry ----------------------------------------------
mk "$D/dry.txt" dry
run --dry-run move "$D/dry.txt" "$F/other"
if [ "$CODE" = 0 ] && [ -f "$D/dry.txt" ] && [ ! -e "$F/other/dry.txt" ] && has '"ok":true'; then
    ok "dry-run prints the plan and moves nothing"
else
    no "dry-run prints the plan and moves nothing" "$OUT"
fi
BEFORE=$(wc -l <"$JOURNAL")
run --dry-run copy "$D/dry.txt" "$F/other"
AFTER=$(wc -l <"$JOURNAL")
[ "$BEFORE" = "$AFTER" ] && ok "dry-run writes no journal entry" || no "dry-run writes no journal entry" "$BEFORE -> $AFTER"
run --dry-run trash "$D/dry.txt"
[ -f "$D/dry.txt" ] && ok "dry-run trash keeps the file" || no "dry-run trash keeps the file" "$OUT"

# ---- 13 journal cap ---------------------------------------------------------
for i in $(seq 1 210); do
    mk "$D/cap.txt" "$i"
    bash "$SCRIPT" copy "$D/cap.txt" "$F/other" >/dev/null 2>&1 || true
done
LINES=$(wc -l <"$JOURNAL")
[ "$LINES" -le 200 ] && ok "journal stays at 200 entries ($LINES)" || no "journal stays at 200 entries" "$LINES"

# ---- 14 cross-filesystem move ----------------------------------------------
# Real cross-device move only: another mount under /run/media/$USER. Skipped
# when none is writable, because those are the only allowed roots besides HOME.
MEDIA="/run/media/$(id -un)"
XF=""
for cand in "$MEDIA"/*; do
    [ -d "$cand" ] || continue
    [ -w "$cand" ] || continue
    [ "$(stat -c %d "$cand")" = "$(stat -c %d "$HOME")" ] && continue
    XF="$cand"
    break
done
XD=""
if [ -n "$XF" ]; then
    XD="$XF/.fileops-test-$$"
    mkdir -p "$XD" 2>/dev/null || XD=""
fi
if [ -n "$XD" ]; then
    mk "$D/xdev.txt" "cross"
    touch -d '2021-05-06 07:08:09' "$D/xdev.txt"
    XM="$(stat -c %Y "$D/xdev.txt")"
    SRC_DEV="$(stat -c %d "$D")"
    DST_DEV="$(stat -c %d "$XD")"
    run move "$D/xdev.txt" "$XD"
    if [ "$CODE" = 0 ] && [ -f "$XD/xdev.txt" ] && [ ! -e "$D/xdev.txt" ]; then
        ok "cross-filesystem move, devices $SRC_DEV -> $DST_DEV"
        if [ "$(stat -c %Y "$XD/xdev.txt")" = "$XM" ]; then
            ok "cross-filesystem move keeps mtime"
        else
            no "cross-filesystem move keeps mtime" "$(stat -c %Y "$XD/xdev.txt") != $XM"
        fi
    else
        no "cross-filesystem move, devices $SRC_DEV -> $DST_DEV" "$OUT"
    fi
    run move "$XD/xdev.txt" "$D"
    [ -f "$D/xdev.txt" ] && ok "cross-filesystem move back" || no "cross-filesystem move back" "$OUT"
    rm -rf -- "$XD"
else
    skip "cross-filesystem move (no writable second filesystem under $MEDIA)"
fi

# ---- 15 json shape ----------------------------------------------------------
run copy "$D/a.txt" "$F/other"
LINE=$(printf '%s\n' "$OUT" | head -1)
case "$LINE" in
    '{"op":"copy","src":'*'"dest":'*'"ok":true,"error":null}') ok "json line has op/src/dest/ok/error" ;;
    *) no "json line has op/src/dest/ok/error" "$LINE" ;;
esac
printf '%s\n' "$OUT" | grep -q '^$' && no "no blank lines on stdout" || ok "no blank lines on stdout"
run bogus
[ "$CODE" = 1 ] && has '"op":"bogus"' && ok "unknown subcommand answers in json" ||
    no "unknown subcommand answers in json" "$OUT"

printf '\n%s passed, %s failed, %s skipped\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" = 0 ]
