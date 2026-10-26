#!/usr/bin/env bash
# fake-storage-utils.sh - the storage-utils contract, without touching the disk.
#
# The real storage-utils is built on the Linux box. The popup is built against
# THIS shape (card MACLINK-STORAGE):
#   storage-utils status           -> {disks:[{mount,usedB,totalB}],
#                                      mem:{totalB,usedB,availB,zramB},
#                                      top:[{name,rssB}]}
#   storage-utils plan <action>    -> {action,freeB,paths[]}
#   storage-utils run <action>     -> {action,freedB,ok,error}
#   storage-utils big              -> {dirs:[{path,sizeB}]}
# actions: caches trash journal uv scratch24h
#
# Nothing here deletes anything: it prints canned numbers so the QML can be run
# end to end before the real script lands. FIXTURE points at the same json the
# render harness reads; FAKE_STORAGE_LOG appends every argv it was called with.
set -u
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
FIXTURE="$here/storage-status.json"
BIG="$here/storage-big.json"

if [ -n "${FAKE_STORAGE_LOG:-}" ]; then
    printf '%s\n' "$*" >> "$FAKE_STORAGE_LOG"
fi

verb=${1:-status}
action=${2:-}

case "$verb" in
    status) cat "$FIXTURE" ;;
    big)    cat "$BIG" ;;
    plan)
        case "$action" in
            caches)     echo '{"action":"caches","freeB":1200000000,"paths":["/home/nexuslink/.cache/pip","/home/nexuslink/.cache/thumbnails"]}' ;;
            trash)      echo '{"action":"trash","freeB":340000000,"paths":["/home/nexuslink/.local/share/Trash"]}' ;;
            journal)    echo '{"action":"journal","freeB":800000000,"paths":["/var/log/journal"]}' ;;
            uv)         echo '{"action":"uv","freeB":18400000000,"paths":["/home/nexuslink/.cache/uv"]}' ;;
            scratch24h) echo '{"action":"scratch24h","freeB":5100000000,"paths":["/home/nexuslink/.cache/scratch"]}' ;;
            *) echo '{"action":"","freeB":0,"paths":[]}'; exit 2 ;;
        esac ;;
    run)
        case "$action" in
            caches)     echo '{"action":"caches","freedB":1180000000,"ok":true,"error":""}' ;;
            trash)      echo '{"action":"trash","freedB":340000000,"ok":true,"error":""}' ;;
            journal)    echo '{"action":"journal","freedB":0,"ok":false,"error":"journald: vacuum needs root"}' ;;
            uv)         echo '{"action":"uv","freedB":18400000000,"ok":true,"error":""}' ;;
            scratch24h) echo '{"action":"scratch24h","freedB":5100000000,"ok":true,"error":""}' ;;
            *) echo '{"action":"","freedB":0,"ok":false,"error":"unknown action"}'; exit 2 ;;
        esac ;;
    *) echo '{"ok":false,"error":"usage: storage-utils status|plan|run|big [action]"}' >&2; exit 2 ;;
esac
exit 0
