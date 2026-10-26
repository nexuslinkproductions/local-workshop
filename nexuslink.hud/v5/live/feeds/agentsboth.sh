#!/usr/bin/env bash
# agentsboth.sh - Hermes Kanban counts from BOTH boards in one JSON line.
#
# Why: the Mac board is where the real work runs (Devin and Hermes workers);
# the local board is this box. One board alone reads as idle. This reads both.
#
#   local board   one sqlite3 read of $AGENTS_LINUX_DB, else the vari8 board,
#                 else ~/.hermes/kanban.db, bounded by timeout 5 where timeout
#                 exists
#   Mac board     ONE ssh attempt per refresh (same pattern as feeds/maclink.sh),
#                 ssh -o ConnectTimeout=4, whole call under timeout 12, result
#                 cached for AGENTS_MAC_REFRESH_S (default 30) and reused, so the
#                 feed's 30 s poll costs one ssh per 30 s and not one per poll.
#                 flock -w 5 keeps concurrent callers down to one refresh on
#                 Linux; flock is Linux-only, so a Mac test box runs unlocked and
#                 a failed attempt (which writes no cache) is retried by the next
#                 caller instead of being remembered.
#
# Load: sqlite3, bash, ssh. No jq, no python, no curl. No row, table or index is
# written on either host: the read connection sets PRAGMA query_only=1, which
# SQLite enforces (a write fails with "attempt to write a readonly database").
# A read does still create -wal/-shm next to a cold WAL board, as any SQLite
# reader does; nothing of the board's content changes. Plain open rather than
# -readonly on purpose: -readonly returns CANTOPEN intermittently while a writer
# checkpoints a WAL board (measured 2026-10-24, 1 of 5 reads), and a count feed
# that blinks is worse than one extra visible read handle.
#
# Blocked window: a blocked card counts only if it was touched in the last
# AGENTS_BLOCKED_DAYS days (default 7), where "touched" is the newest row in
# task_events for the card, else its created_at. Without this the old archive
# of blocked cards owns the number (129 on the Linux board, 15 on the Mac).
#
# Count mapping (kanban status values, hermes_cli/kanban_workflow.py):
#   running                            -> running
#   ready                              -> ready   (and part of waiting)
#   todo, ready, scheduled, triage     -> waiting
#   blocked (recent, see above)        -> blocked
#   done, review, archived             -> not counted
#
# Output, one line, contract of card AGENTS-FEED-BOTH:
#   {"fetchedAt":s,"blockedWindowDays":7,
#    "byHost":{"linux":{"ok":true,"reason":"","fetchedAt":s,"running":n,
#                       "ready":n,"blocked":n,"waiting":n,"lastEventTs":s},
#              "mac":  {...same...}}}
# ok is false when that host failed; the counts are then the last good sample
# from the cache (0 when there is none), so a dead ssh never zeroes the Mac
# number and never touches the local one. Always exit 0: a feed that exits
# nonzero reads as a dead feed.
#
#   agentsboth.sh --self-check     fixture board, asserts, exit 0/1
set -u

DAYS=${AGENTS_BLOCKED_DAYS:-7}
MAC_HOST=${AGENTS_MAC_HOST:-mac}
REFRESH=${AGENTS_MAC_REFRESH_S:-30}
CACHE_DIR=${AGENTS_CACHE_DIR:-${XDG_RUNTIME_DIR:-/tmp}/nexuslink-v5}
mkdir -p "$CACHE_DIR" 2>/dev/null || CACHE_DIR=/tmp/nexuslink-v5
mkdir -p "$CACHE_DIR" 2>/dev/null
MAC_CACHE=$CACHE_DIR/agentsboth-mac.json
LOCK=$CACHE_DIR/agentsboth-ssh.lock
NOW=$(date +%s)

# ---- the one query, identical on both hosts ------------------------------
SQL="SELECT status||'|'||COUNT(*) FROM tasks
       WHERE status IN ('running','ready','blocked','todo','scheduled','triage')
         AND (status <> 'blocked'
              OR COALESCE((SELECT MAX(e.created_at) FROM task_events e
                            WHERE e.task_id = tasks.id), tasks.created_at)
                 >= strftime('%s','now') - $((DAYS * 86400)))
       GROUP BY status;
     SELECT 'last_event|'||COALESCE((SELECT MAX(created_at) FROM task_events),0);"

local_db() {
    if [ -n "${AGENTS_LINUX_DB:-}" ]; then printf '%s' "$AGENTS_LINUX_DB"; return; fi
    local d="$HOME/.hermes/kanban/boards/vari8/kanban.db"
    [ -f "$d" ] || d="$HOME/.hermes/kanban.db"
    printf '%s' "$d"
}

read_board() {  # $1 db path -> "status|count" lines on stdout; nonzero when unreadable
    [ -f "$1" ] || return 1
    bounded 5 sqlite3 -cmd ".timeout 3000" -cmd "PRAGMA query_only=1" "$1" "$SQL" 2>/dev/null
}

# lines -> one JSON object; nonzero when no count line arrived
counts_json() {
    awk '
        { f[1]=""; split($0, f, "|")
          if (f[1] == "") next
          v = f[2] + 0
          if (v < 0) next
          seen++
          if (f[1] == "running") r += v
          else if (f[1] == "ready") { rd += v; w += v }      # ready is also waiting
          else if (f[1] == "blocked") b += v
          else if (f[1] == "todo" || f[1] == "scheduled" || f[1] == "triage") w += v
          else if (f[1] == "last_event") le = v
        }
        END {
            if (!seen) exit 1
            printf "{\"running\":%d,\"ready\":%d,\"blocked\":%d,\"waiting\":%d,\"lastEventTs\":%d}", r, rd, b, w, le
        }'
}

host_json() {  # ok ts counts reason -> the per host object
    printf '{"ok":%s,"reason":"%s","fetchedAt":%d,%s' "$1" "$4" "$2" "${3#\{}"
}

# ---- self-check: fixture board, no network -------------------------------
# Proves the two things that are easy to get wrong: the 7 day blocked window,
# and one dead host not disturbing the other.  agentsboth.sh --self-check
if [ "${1:-}" = "--self-check" ]; then
    T=$(mktemp -d "${TMPDIR:-/tmp}/agentsboth.XXXXXX") || exit 1
    trap 'rm -rf -- "$T"' EXIT
    DB=$T/board.db
    sqlite3 "$DB" "
        CREATE TABLE tasks(id TEXT, status TEXT, created_at INT);
        CREATE TABLE task_events(task_id TEXT, created_at INT);
        INSERT INTO tasks VALUES
          ('a','running',strftime('%s','now')),
          ('b','running',strftime('%s','now')),
          ('c','ready',strftime('%s','now')),
          ('d','todo',strftime('%s','now')),
          ('e','blocked',strftime('%s','now')),
          ('f','blocked',strftime('%s','now')-40*86400),
          ('g','blocked',strftime('%s','now')-40*86400),
          ('h','blocked',strftime('%s','now')-40*86400),
          ('i','done',strftime('%s','now'));
        INSERT INTO task_events VALUES ('f',strftime('%s','now')-40*86400);
        INSERT INTO task_events VALUES ('a',strftime('%s','now'));" || exit 1
    OUT=$(AGENTS_LINUX_DB=$DB AGENTS_CACHE_DIR=$T/cache \
          AGENTS_MAC_HOST=no-such-host.invalid "$0")
    L=$(printf '%s' "$OUT" | sed 's/.*"linux":\({[^}]*}\).*/\1/')
    M=$(printf '%s' "$OUT" | sed 's/.*"mac":\({[^}]*}\).*/\1/')
    fail=0
    ok() { case "$2" in *"$1"*) printf 'ok   %s\n' "$3" ;; *) printf 'FAIL %s\n     want %s in %s\n' "$3" "$1" "$2"; fail=1 ;; esac }
    ok '"running":2'   "$L" "two running tasks counted"
    ok '"ready":1'     "$L" "ready reported on its own"
    ok '"waiting":2'   "$L" "waiting is ready + todo"
    ok '"blocked":1'   "$L" "only the recent blocked card counts (3 old ones out)"
    ok '"ok":true'     "$L" "local board reported ok"
    ok '"ok":false'    "$M" "dead host is not ok"
    ok '"reason":"ssh no-such-host.invalid failed"' "$M" "dead host says why"
    ok '"blocked":0'   "$M" "dead host with no cache carries zero counts"
    # Regression: a cached Mac sample once came out with one extra '}' (greedy sed
    # kept the cache's closing brace), so the whole feed failed JSON.parse and the
    # Agents box read "source error". The output must stay one balanced object.
    C2=$T/cache2; mkdir -p "$C2"
    printf '{"ts":%s,"counts":{"running":3,"ready":1,"blocked":2,"waiting":4,"lastEventTs":5}}\n' "$(date +%s)" > "$C2/agentsboth-mac.json"
    OUT2=$(AGENTS_LINUX_DB=$DB AGENTS_CACHE_DIR=$C2 AGENTS_MAC_HOST=no-such-host.invalid "$0")
    ob=$(printf '%s' "$OUT2" | tr -cd '{' | wc -c); cb=$(printf '%s' "$OUT2" | tr -cd '}' | wc -c)
    if [ "$ob" = "$cb" ] && [ "$ob" -gt 0 ]; then printf 'ok   cached Mac sample gives balanced JSON\n'
    else printf 'FAIL cached Mac sample braces open=%s close=%s\n     %s\n' "$ob" "$cb" "$OUT2"; fail=1; fi
    ok '"running":3'   "$OUT2" "cached Mac counts reach the output"
    [ "$fail" = 0 ] && printf 'self-check PASS\n'
    exit "$fail"
fi

# ---- Mac: one ssh, cached, flocked ---------------------------------------
# The payload goes over stdin (ssh ... bash -s) so the SQL never has to survive
# a second round of quoting. %q is bash quoting, and the far side is bash.
remote_payload=$(cat <<EOF
for D in "\$HOME/.hermes/kanban/boards/vari8/kanban.db" "\$HOME/.hermes/kanban.db"; do
    [ -f "\$D" ] && break
    D=
done
[ -n "\${D:-}" ] || exit 3
exec sqlite3 -cmd '.timeout 3000' -cmd 'PRAGMA query_only=1' "\$D" $(printf '%q' "$SQL")
EOF
)

mac_cache_counts() {  # the cached counts object, on stdout; nonzero when the cache does not parse
    [ -s "$MAC_CACHE" ] || return 1
    local c
    c=$(sed -n 's/.*"counts":\({[^}]*}\)}.*/\1/p' "$MAC_CACHE")
    case "$c" in \{*\}) printf '%s' "$c" ;; *) return 1 ;; esac
}

mac_fresh() {  # cached, young enough, and readable
    [ -f "$MAC_CACHE" ] || return 1
    mac_cache_counts >/dev/null || return 1
    [ $(( $(date +%s) - $(stat -c %Y "$MAC_CACHE" 2>/dev/null || stat -f %m "$MAC_CACHE" 2>/dev/null || echo 0) )) -lt "$REFRESH" ]
}

lock() {  # serialise refreshes where flock exists (Linux). Tests on macOS, no flock: no lock.
    command -v flock >/dev/null 2>&1 || return 0
    flock -w 5 9 || return 1
}

# ponytail: timeout is GNU coreutils, present on the Linux HUD and absent on a bare
# macOS. ssh carries its own ConnectTimeout, so the missing wrapper only costs
# the belt, not the braces.
bounded() {  # $1 seconds, rest: command
    local s=$1; shift
    if command -v timeout >/dev/null 2>&1; then timeout "$s" "$@"; else "$@"; fi
}

if ! mac_fresh; then
    (
        lock || exit 0
        mac_fresh && exit 0
        RAW=$(bounded 12 ssh -T -o BatchMode=yes -o ConnectTimeout=4 "$MAC_HOST" bash -s \
              <<<"$remote_payload" 2>/dev/null) || exit 0
        C=$(printf '%s\n' "$RAW" | counts_json) || exit 0
        printf '{"ts":%s,"counts":%s}\n' "$(date +%s)" "$C" > "$MAC_CACHE.tmp" 2>/dev/null \
            && mv "$MAC_CACHE.tmp" "$MAC_CACHE"
    ) 9>"$LOCK"
fi

# ---- local board ---------------------------------------------------------
L_JSON=""
for _ in 1 2; do     # one retry: a live board can refuse a read mid checkpoint
    L_JSON=$(read_board "$(local_db)" | counts_json) && break
done
if [ -n "$L_JSON" ]; then
    LINUX=$(host_json true "$NOW" "$L_JSON" "")
else
    LINUX=$(host_json false "$NOW" '{"running":0,"ready":0,"blocked":0,"waiting":0,"lastEventTs":0}' "local board unreadable")
fi

# ---- Mac result: live sample, or the last good one marked not ok ---------
# A cache that does not parse is not data: it is reported as not ok with zero
# counts, and mac_fresh already forced a refresh attempt above.
M_JSON=""; M_TS=0
if M_JSON=$(mac_cache_counts); then
    M_TS=$(sed -n 's/.*"ts":\([0-9]*\).*/\1/p' "$MAC_CACHE")
else
    M_JSON='{"running":0,"ready":0,"blocked":0,"waiting":0,"lastEventTs":0}'
    M_TS=0
fi

if mac_fresh; then
    MAC=$(host_json true "$M_TS" "$M_JSON" "")
else
    MAC=$(host_json false "$M_TS" "$M_JSON" "ssh ${MAC_HOST//[^A-Za-z0-9._-]/} failed")
fi

printf '{"fetchedAt":%s,"blockedWindowDays":%s,"byHost":{"linux":%s,"mac":%s}}\n' \
    "$NOW" "$DAYS" "$LINUX" "$MAC"
exit 0
