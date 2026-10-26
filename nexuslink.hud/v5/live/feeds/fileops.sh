#!/usr/bin/env bash
# fileops.sh - safe file operations behind the v5 HUD explorer.
#
# Usage:
#   fileops.sh [--dry-run] copy  SRC... DEST_DIR
#   fileops.sh [--dry-run] move  SRC... DEST_DIR
#   fileops.sh [--dry-run] rename SRC NEWNAME
#   fileops.sh [--dry-run] mkdir DIR NAME
#   fileops.sh [--dry-run] trash SRC...
#   fileops.sh undo
#
# One JSON object per line on stdout, one line per item:
#   {"op":"copy","src":"/a/x","dest":"/b/x","ok":true,"error":null}
# Exit 0 when every item succeeded, 1 when any item failed.
#
# --dry-run validates everything and prints the plan (dest names, collisions
# resolved) without touching a single file and without writing the journal.
#
# Safety, enforced here and not in the caller:
#  - sources and destinations must sit under $HOME or /run/media/$USER
#  - refuse $HOME itself, any top-level dir of $HOME, ~/NEXUS_AI_CENTER,
#    ~/.hermes, ~/.ssh, ~/.config and any dir named 01_CREDENTIALS
#    (deliberate carve-out: ~/.hermes/cache/scratch is the disposable test zone)
#  - never overwrite: an existing destination gets " (copy N)" appended
#  - refuse moving or copying a directory into itself
#  - trash goes through gio (freedesktop trash, restorable), never rm
#  - copy uses cp -a --reflink=auto (mtime and symlinks preserved)
#  - journal: append-only ~/.local/state/nexuslink/fileops-journal.jsonl,
#    last 200 entries kept; undo reverses the newest entry only
set -euo pipefail

HOME_DIR="${HOME:?HOME is not set}"
ME="$(id -un)"
MEDIA="/run/media/$ME"
STATE="${XDG_STATE_HOME:-$HOME_DIR/.local/state}/nexuslink"
JOURNAL="$STATE/fileops-journal.jsonl"
JOURNAL_MAX=200
SCRATCH="$HOME_DIR/.hermes/cache/scratch"
PROTECT_EXTRA="${FILEOPS_PROTECT_EXTRA:-}"
DRY=0

mkdir -p "$STATE"

# ---- json -------------------------------------------------------------------
jesc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    printf '%s' "$s"
}

emit() { # emit OP SRC DEST OK ERROR
    local err="null"
    [ -n "$5" ] && err="\"$(jesc "$5")\""
    printf '{"op":"%s","src":"%s","dest":"%s","ok":%s,"error":%s}\n' \
        "$(jesc "$1")" "$(jesc "$2")" "$(jesc "$3")" "$4" "$err"
}

die_usage() {
    emit "${1:-usage}" "" "" false "$2"
    exit 1
}

# ---- paths ------------------------------------------------------------------
realp() { realpath -m -- "$1"; }

under() { # under PATH ROOT  (ROOT itself counts)
    case "$1" in "$2" | "$2"/*) return 0 ;; esac
    return 1
}

allowed() {
    under "$1" "$HOME_DIR" && return 0
    under "$1" "$MEDIA" && return 0
    return 1
}

# Prints the reason a path is protected, empty when it is fine.
protected() {
    local p="$1" extra d
    # disposable test zone: never protected (documented carve-out)
    under "$p" "$SCRATCH" && return 0
    if [ "$p" = "$HOME_DIR" ]; then echo "refused, \$HOME itself"; return 0; fi
    if [ "$p" = "$HOME_DIR/NEXUS_AI_CENTER" ]; then echo "refused, workspace root"; return 0; fi
    for d in "$HOME_DIR/.hermes" "$HOME_DIR/.ssh" "$HOME_DIR/.config"; do
        if under "$p" "$d"; then echo "refused, protected: ${d#"$HOME_DIR"/}"; return 0; fi
    done
    if [ "$(dirname -- "$p")" = "$HOME_DIR" ]; then echo "refused, top-level dir of HOME"; return 0; fi
    case "/${p#"$HOME_DIR"/}/" in *"/01_CREDENTIALS/"*) echo "protected: 01_CREDENTIALS"; return 0 ;; esac
    if [ -n "$PROTECT_EXTRA" ]; then
        local IFS=':'
        for d in $PROTECT_EXTRA; do
            [ -n "$d" ] || continue
            if under "$p" "$(realp "$d")"; then echo "protected (extra)"; return 0; fi
        done
    fi
    return 0
}

# Free destination name: "name (copy 1)", "name (copy 2)", ...
unique_dest() {
    local dest="$1" n=1
    [ -e "$dest" ] || [ -L "$dest" ] || { printf '%s' "$dest"; return 0; }
    while [ -e "$dest (copy $n)" ] || [ -L "$dest (copy $n)" ]; do
        n=$((n + 1))
    done
    printf '%s (copy %s)' "$dest" "$n"
}

# ---- journal ----------------------------------------------------------------
# One append per op. Lines: {"id":..,"ts":..,"op":..,"items":[..]}
journal_append() { # journal_append OP ITEMS_JSON [force]
    # an op where every item failed is not worth a step to undo. An undo record
    # is bookkeeping, not an outcome: it carries no "ok" and must always land,
    # or the same entry is reversed again on the next Ctrl+Z.
    if [ "${3:-}" != "force" ]; then
        case "$2" in *'"ok":true'*) : ;; *) return 0 ;; esac
    fi
    local ts id
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    id="$(date +%s%N)"
    (
        flock -w 5 9 || exit 0
        printf '{"id":"%s","ts":"%s","op":"%s","items":%s}\n' \
            "$id" "$ts" "$(jesc "$1")" "$2" >>"$JOURNAL"
        if [ "$(wc -l <"$JOURNAL")" -le "$JOURNAL_MAX" ]; then exit 0; fi
        tail -n "$JOURNAL_MAX" "$JOURNAL" >"$JOURNAL.tmp" && mv "$JOURNAL.tmp" "$JOURNAL"
    ) 9>"$STATE/journal.lock" || true
}

# ---- trash ------------------------------------------------------------------
uid="$(id -u)"
trash_bases() {
    printf '%s\n' "${XDG_DATA_HOME:-$HOME_DIR/.local/share}/Trash"
    local d
    for d in /run/media/*/.Trash-"$uid"; do [ -d "$d" ] && printf '%s\n' "$d"; done
    return 0
}

urldecode() {
    local s="$1" out="" c
    while [ -n "$s" ]; do
        if [ "${s:0:1}" = "%" ] && [ "${#s}" -ge 3 ]; then
            c="${s:1:2}"
            out+="$(printf "\\x$c")"
            s="${s:3}"
        else
            out+="${s:0:1}"
            s="${s:1}"
        fi
    done
    printf '%s' "$out"
}

uri_escape() {
    local s="$1" out="" i c
    local LC_ALL=C
    for ((i = 0; i < ${#s}; i++)); do
        c="${s:i:1}"
        case "$c" in
            [A-Za-z0-9._~/-]) out+="$c" ;;
            *) out+="$(printf '%%%02X' "'$c")" ;;
        esac
    done
    printf '%s' "$out"
}

# Restore ORIGINAL, found through the trashinfo Path= line. gio only restores
# from the home trash and only by trash:/// URI; mount-level trash dirs are
# moved back directly.
untrash() {
    local orig="$1" base f name path
    base="${XDG_DATA_HOME:-$HOME_DIR/.local/share}/Trash"
    if [ -d "$base/info" ]; then
        for f in "$base"/info/*.trashinfo; do
            [ -e "$f" ] || continue
            path="$(sed -n 's/^Path=//p' "$f")"
            [ "$path" = "$orig" ] || [ "$(urldecode "$path")" = "$orig" ] || continue
            name="$(basename "$f" .trashinfo)"
            gio trash --restore "trash:///$(uri_escape "$name")" 2>/dev/null && return 0
            [ -e "$base/files/$name" ] && mv -n -- "$base/files/$name" "$orig" 2>/dev/null && return 0
        done
    fi
    for base in /run/media/*/.Trash-"$uid"; do
        [ -d "$base/info" ] || continue
        for f in "$base"/info/*.trashinfo; do
            [ -e "$f" ] || continue
            path="$(sed -n 's/^Path=//p' "$f")"
            [ "$path" = "$orig" ] || [ "$(urldecode "$path")" = "$orig" ] || continue
            name="$(basename "$f" .trashinfo)"
            mkdir -p -- "$(dirname -- "$orig")"
            mv -n -- "$base/files/$name" "$orig" 2>/dev/null && return 0
        done
    done
    return 1
}

# ---- operations -------------------------------------------------------------
validate_src() { # validate_src SRC -> prints canonical path, or a reason on stdout
    local s="$1" r why
    if [ ! -e "$s" ] && [ ! -L "$s" ]; then echo "no such path"; return 1; fi
    # canonical parent, leaf kept as-is: realpath on the leaf would dereference
    # a symlink and a copy would then duplicate the target instead of the link
    r="$(realp "$(dirname -- "$s")")/$(basename -- "$s")"
    if ! allowed "$r"; then echo "outside HOME and $MEDIA"; return 1; fi
    why="$(protected "$r")"
    if [ -n "$why" ]; then echo "refused, $why"; return 1; fi
    printf '%s' "$r"
}

check_overlap() { # check_overlap SRC_R DEST -> refuses dir into itself
    local s="$1" d="$2"
    if under "$d" "$s"; then echo "cannot put a directory inside itself"; return 1; fi
    return 0
}

cmd_copy() {
    [ $# -ge 2 ] || die_usage copy "copy needs SRC... DEST_DIR"
    local destdir="${*: -1}"
    local srcs=("${@:1:$# -1}")
    local d r dest why rc=0
    d="$(realp "$destdir")"
    if [ ! -d "$d" ]; then emit copy "$destdir" "" false "dest is not a directory"; exit 1; fi
    if ! allowed "$d"; then emit copy "$destdir" "" false "outside HOME and $MEDIA"; exit 1; fi
    why="$(protected "$d")"
    if [ -n "$why" ]; then emit copy "$destdir" "" false "refused, $why"; exit 1; fi
    local items=""
    for src in "${srcs[@]}"; do
        if ! r="$(validate_src "$src")"; then
            emit copy "$src" "" false "$r"; rc=1
            items+="${items:+,}{\"src\":\"$(jesc "$src")\",\"dest\":\"\",\"ok\":false}"
            continue
        fi
        dest="$(unique_dest "$d/$(basename -- "$r")")"
        if ! why="$(check_overlap "$r" "$dest")"; then
            emit copy "$r" "$dest" false "$why"; rc=1
            items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"\",\"ok\":false}"
            continue
        fi
        if [ "$DRY" = 1 ]; then
            emit copy "$r" "$dest" true ""; items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"$(jesc "$dest")\",\"ok\":true}"
            continue
        fi
        if cp -a --reflink=auto -- "$r" "$dest" 2>/dev/null; then
            emit copy "$r" "$dest" true ""; items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"$(jesc "$dest")\",\"ok\":true}"
        else
            emit copy "$r" "$dest" false "copy failed"; rc=1
            items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"\",\"ok\":false}"
        fi
    done
    [ "$DRY" = 1 ] || journal_append copy "[${items}]"
    return "$rc"
}

cmd_move() {
    [ $# -ge 2 ] || die_usage move "move needs SRC... DEST_DIR"
    local destdir="${*: -1}"
    local srcs=("${@:1:$# -1}")
    local d r dest why rc=0
    d="$(realp "$destdir")"
    if [ ! -d "$d" ]; then emit move "$destdir" "" false "dest is not a directory"; exit 1; fi
    if ! allowed "$d"; then emit move "$destdir" "" false "outside HOME and $MEDIA"; exit 1; fi
    why="$(protected "$d")"
    if [ -n "$why" ]; then emit move "$destdir" "" false "refused, $why"; exit 1; fi
    local items=""
    for src in "${srcs[@]}"; do
        if ! r="$(validate_src "$src")"; then
            emit move "$src" "" false "$r"; rc=1
            items+="${items:+,}{\"src\":\"$(jesc "$src")\",\"dest\":\"\",\"ok\":false}"
            continue
        fi
        dest="$(unique_dest "$d/$(basename -- "$r")")"
        if ! why="$(check_overlap "$r" "$dest")"; then
            emit move "$r" "$dest" false "$why"; rc=1
            items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"\",\"ok\":false}"
            continue
        fi
        if [ "$DRY" = 1 ]; then
            emit move "$r" "$dest" true ""; items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"$(jesc "$dest")\",\"ok\":true}"
            continue
        fi
        if mv -n -- "$r" "$dest" 2>/dev/null && [ ! -e "$r" ]; then
            emit move "$r" "$dest" true ""; items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"$(jesc "$dest")\",\"ok\":true}"
        else
            emit move "$r" "$dest" false "move failed"; rc=1
            items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"\",\"ok\":false}"
        fi
    done
    [ "$DRY" = 1 ] || journal_append move "[${items}]"
    return "$rc"
}

cmd_rename() {
    [ $# -eq 2 ] || die_usage rename "rename needs SRC NEWNAME"
    local src="$1" name="$2" r dest why
    case "$name" in */*|.|..) emit rename "$src" "" false "bad name"; exit 1 ;; esac
    if ! r="$(validate_src "$src")"; then emit rename "$src" "" false "$r"; exit 1; fi
    dest="$(dirname -- "$r")/$name"
    if [ -e "$dest" ] || [ -L "$dest" ]; then emit rename "$r" "$dest" false "dest exists"; exit 1; fi
    why="$(protected "$dest")"
    if [ -n "$why" ]; then emit rename "$r" "$dest" false "refused, $why"; exit 1; fi
    if [ "$DRY" = 1 ]; then
        emit rename "$r" "$dest" true ""
        return 0
    fi
    if mv -n -- "$r" "$dest" 2>/dev/null && [ ! -e "$r" ]; then
        emit rename "$r" "$dest" true ""
        journal_append rename "[{\"src\":\"$(jesc "$r")\",\"dest\":\"$(jesc "$dest")\",\"ok\":true}]"
    else
        emit rename "$r" "$dest" false "rename failed"
        exit 1
    fi
}

cmd_mkdir() {
    [ $# -eq 2 ] || die_usage mkdir "mkdir needs DIR NAME"
    local dir="$1" name="$2" d dest why
    case "$name" in */*|.|..) emit mkdir "$dir" "" false "bad name"; exit 1 ;; esac
    d="$(realp "$dir")"
    if [ ! -d "$d" ]; then emit mkdir "$dir" "" false "not a directory"; exit 1; fi
    if ! allowed "$d"; then emit mkdir "$dir" "" false "outside HOME and $MEDIA"; exit 1; fi
    why="$(protected "$d")"
    if [ -n "$why" ]; then emit mkdir "$dir" "" false "refused, $why"; exit 1; fi
    dest="$d/$name"
    if [ -e "$dest" ] || [ -L "$dest" ]; then emit mkdir "$d" "$dest" false "dest exists"; exit 1; fi
    if [ "$DRY" = 1 ]; then emit mkdir "$d" "$dest" true ""; return 0; fi
    mkdir -- "$dest"
    emit mkdir "$d" "$dest" true ""
    journal_append mkdir "[{\"src\":\"$(jesc "$d")\",\"dest\":\"$(jesc "$dest")\",\"ok\":true}]"
}

cmd_trash() {
    [ $# -ge 1 ] || die_usage trash "trash needs SRC..."
    local src r rc=0 items=""
    for src in "$@"; do
        if ! r="$(validate_src "$src")"; then
            emit trash "$src" "" false "$r"; rc=1
            items+="${items:+,}{\"src\":\"$(jesc "$src")\",\"dest\":\"\",\"ok\":false}"
            continue
        fi
        if [ "$DRY" = 1 ]; then
            emit trash "$r" "" true ""; items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"\",\"ok\":true}"
            continue
        fi
        if gio trash -- "$r" 2>/dev/null; then
            emit trash "$r" "" true ""; items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"\",\"ok\":true}"
        else
            emit trash "$r" "" false "trash failed"; rc=1
            items+="${items:+,}{\"src\":\"$(jesc "$r")\",\"dest\":\"\",\"ok\":false}"
        fi
    done
    [ "$DRY" = 1 ] || journal_append trash "[${items}]"
    return "$rc"
}

# Reverses the newest op in the journal, once. Items are reversed in reverse
# order; a failed reverse leaves the other items done (no rollback).
cmd_undo() {
    [ "$DRY" = 0 ] || { emit undo "" "" false "undo cannot be dry-run"; exit 1; }
    [ -s "$JOURNAL" ] || { emit undo "" "" false "nothing to undo"; exit 1; }
    local line="" id="" op items rc=0 cand cid
    # newest op line whose id is not already named by an undo line
    while IFS= read -r cand; do
        [ -n "$cand" ] || continue
        cid="$(printf '%s' "$cand" | sed -n 's/^{"id":"\([^"]*\)".*/\1/p')"
        if [ -n "$cid" ] && grep -qF "\"undone\":\"$cid\"" "$JOURNAL"; then continue; fi
        line="$cand"; id="$cid"; break
    done < <(tac "$JOURNAL" | grep '"op":' | grep -v '"op":"undo"' | grep . || true)
    [ -n "$line" ] || { emit undo "" "" false "nothing to undo"; exit 1; }
    op="$(printf '%s' "$line" | sed -n 's/.*"op":"\([^"]*\)".*/\1/p')"
    items="$(printf '%s' "$line" | sed -n 's/.*"items":\(\[.*\]\)}$/\1/p')"

    # items split on "}{" (a comma inside an item would break a "," split)
    local objs=() src dest ok
    mapfile -t objs < <(printf '%s' "$items" | grep -o '{[^{}]*}')

    # reversed: the last item is undone first
    local n i
    n=${#objs[@]}
    for ((i = n - 1; i >= 0; i--)); do
        item="${objs[i]}"
        ok="$(printf '%s' "$item" | sed -n 's/.*"ok":\(true\|false\).*/\1/p')"
        [ "$ok" = true ] || continue
        src="$(printf '%s' "$item" | sed -n 's/.*"src":"\(\([^"\\]\|\\.\)*\)".*/\1/p')"
        dest="$(printf '%s' "$item" | sed -n 's/.*"dest":"\(\([^"\\]\|\\.\)*\)".*/\1/p')"
        case "$op" in
            copy | mkdir)
                if [ -e "$dest" ] || [ -L "$dest" ]; then
                    if gio trash -- "$dest" 2>/dev/null; then
                        emit undo "$dest" "" true ""
                    else
                        emit undo "$dest" "" false "untrash failed"; rc=1
                    fi
                else
                    emit undo "$dest" "" false "gone already"; rc=1
                fi
                ;;
            move | rename)
                if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
                    emit undo "$dest" "$src" false "moved item is gone"; rc=1
                elif [ -e "$src" ] || [ -L "$src" ]; then
                    emit undo "$dest" "$src" false "original path is occupied"; rc=1
                elif mv -n -- "$dest" "$src" 2>/dev/null; then
                    emit undo "$dest" "$src" true ""
                else
                    emit undo "$dest" "$src" false "move back failed"; rc=1
                fi
                ;;
            trash)
                if [ -e "$src" ]; then
                    emit undo "$src" "" false "path already exists"; rc=1
                elif untrash "$src"; then
                    emit undo "$src" "" true ""
                else
                    emit undo "$src" "" false "not in trash"; rc=1
                fi
                ;;
            *)
                emit undo "" "" false "cannot undo op $op"; rc=1
                ;;
        esac
    done

    journal_append undo "[{\"undone\":\"$(jesc "$id")\"}]" force
    return "$rc"
}

# ---- dispatch ---------------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY=1; shift ;;
        --) shift; break ;;
        -*) die_usage "${1}" "unknown flag" ;;
        *) break ;;
    esac
done

[ $# -ge 1 ] || die_usage usage "expected a subcommand"
sub="$1"; shift
case "$sub" in
    copy) cmd_copy "$@" ;;
    move) cmd_move "$@" ;;
    rename) cmd_rename "$@" ;;
    mkdir) cmd_mkdir "$@" ;;
    trash) cmd_trash "$@" ;;
    undo) cmd_undo ;;
    *) die_usage "$sub" "unknown subcommand" ;;
esac
