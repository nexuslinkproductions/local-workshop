#!/usr/bin/env bash
# jobs.sh - the open Hermes Kanban cards as Crew job rows, one JSON line.
#
# Why this feed exists: the HUD draws job rows and a job detail popup, and it
# never reads the board and never writes a file. This script owns both halves.
# It makes one sqlite3 read of the board and it is the only place that writes
# the job packs, so QML only ever receives a path.
#
# Source tables, ~/.hermes/kanban.db, opened read only (PRAGMA query_only=1):
#   tasks         id, title, body, status, started_at, created_at,
#                 workspace_path, branch_name, last_failure_error
#   task_events   task_id, kind, payload, created_at
#                 the payload column is payload on this board and payload_json
#                 on newer ones; the column is detected per board, never assumed
#   task_runs     not read here, the pack tool reads it
#
# Board: $JOBS_DB, else ~/.hermes/kanban/boards/vari8/kanban.db, else
# ~/.hermes/kanban.db. The read is bounded by timeout 5 where timeout exists
# (GNU coreutils; a bare macOS runs it plain) and retried once, because a live
# WAL board can refuse a read mid checkpoint. Always exit 0 on the read path:
# a feed that exits nonzero reads as a dead feed.
#
# Open cards only: running, blocked, todo, ready, scheduled, triage.
# State mapping:
#   running                            -> running
#   blocked                            -> blocked
#   todo, ready, scheduled, triage     -> waiting
#   done, review, archived             -> not listed
# Blocked window: a blocked card is listed only when it was touched in the last
# 7 days, where touched is the newest task_events.created_at for the card, else
# its created_at. Without that the old blocked archive owns the list.
# Order: running by started_at desc, then blocked, then waiting, newest first
# inside each group.
#
# age_s is now minus started_at for a running card, otherwise now minus the
# newest event, else created_at. sub is one clause: "blocked: <reason cut>",
# "started 10m ago", "todo, not started". next is the newest blocked event
# reason, else last_failure_error, else "". branch falls back to the workspace's
# current git branch, commits are the last 3 at HEAD, acceptance and files come
# out of tasks.body.
#
# The one write: ${XDG_STATE_HOME:-$HOME/.local/state}/nexuslink/packs/ID.job.json
# written with tmp plus mv so a reader never sees half a pack. Cards that run on
# the other box get one too (card MACJOB-PACK): their row carries origin_path,
# the folder as that board has it, and the pack says so in its first line. A row
# without a usable id or a title gets no pack and no path. Packs older than 24 h
# whose card is on neither board are pruned in the --host both run, one bounded
# pass per run; that is the only read that sees both boards, so a pack written by
# a host this run did not read is left alone rather than guessed at.
#
# Load: sqlite3, bash, awk, sed, git. No jq, no python.
# Output, one line:
#   {"fetchedAt":s,"host":"mac","packs":"DIR","jobs":[{...job...},...]}
#
#   jobs.sh [--host mac|linux]      one JSON line, exit 0
#   jobs.sh --self-check            fixture board, asserts, exit 0/1
set -u

SEP=$(printf '\037')
NOW=$(date +%s)
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# $0 is bare when the file is run as `bash jobs.sh ...`, which no PATH resolves:
# the self-check re-execs itself, so it needs a path that exists.
SELF="$HERE/$(basename -- "${BASH_SOURCE[0]}")"

# ---- args ----------------------------------------------------------------
HOSTARG=""
while [ $# -gt 0 ]; do
    case "$1" in
        --host) HOSTARG=${2:-}; shift 2 ;;
        --host=*) HOSTARG=${1#--host=}; shift ;;
        --self-check) SELFCHECK=1; shift ;;
        *) shift ;;
    esac
done
SELFCHECK=${SELFCHECK:-0}

[ -n "$HOSTARG" ] || { if [ -d /Users ]; then HOSTARG=mac; else HOSTARG=linux; fi; }
# both: this host's board AND the other one's, merged into one line. The live
# deck runs on the Linux box, where the other host is the Mac (the deck's own
# board is idle there, so one board alone read as a dead popup). On a Mac the
# other host has no default alias: set JOBS_OTHER_HOST or only the local board
# is read. JOBS_REMOTE_CMD is the test seam: a command that prints the same
# T/E/B rows the ssh payload prints, so a suite can prove the merge with no
# network and no second machine.
OWN=""
case "$HOSTARG" in
    both)        if [ -d /Users ]; then OWN=mac; else OWN=linux; fi ;;
    linux|Linux) OWN=linux; HOSTARG=linux ;;
    *)           OWN=mac; HOSTARG=mac ;;
esac
# HOSTW is only the word a row carries. HOSTARG is the mode and must survive:
# resetting it to linux here is what made --host both read this box's idle
# board alone on Linux, because the merge below gates on HOSTARG=both and the
# Mac took the other branch (OWN=mac never reached this line).
case "$OWN" in
    mac)   HOSTW=Mac ;;
    *)     HOSTW=Linux ;;
esac
if [ "$OWN" = mac ]; then
    OTHER=${JOBS_OTHER_HOST:-}
    OTHERW=Linux
else
    OTHER=${JOBS_OTHER_HOST:-mac}
    OTHERW=Mac
fi

PACKS="${XDG_STATE_HOME:-$HOME/.local/state}/nexuslink/packs"

board_db() {
    if [ -n "${JOBS_DB:-}" ]; then printf '%s' "$JOBS_DB"; return; fi
    local d="$HOME/.hermes/kanban/boards/vari8/kanban.db"
    [ -f "$d" ] || d="$HOME/.hermes/kanban.db"
    printf '%s' "$d"
}

# ponytail: timeout is GNU coreutils, absent on a bare macOS. The wrapper only
# costs the belt there, sqlite3 already runs with a 3 s busy timeout.
bounded() {
    local s=$1; shift
    if command -v timeout >/dev/null 2>&1; then timeout "$s" "$@"; else "$@"; fi
}

# ---- the query -----------------------------------------------------------
# Payload column: payload on this board, payload_json on newer ones.
ev_col() {
    local c
    c=$(bounded 5 sqlite3 -cmd "PRAGMA query_only=1" "$1" \
        "SELECT name FROM pragma_table_info('task_events')
          WHERE name IN ('payload','payload_json')
          ORDER BY name='payload' DESC LIMIT 1;" 2>/dev/null)
    [ -n "$c" ] || c=payload
    printf '%s' "$c"
}

build_sql() {  # $1 payload column -> SQL on stdout
    cat <<SQL
WITH o AS (
  SELECT t.id, t.status, COALESCE(t.title,'') AS title,
         COALESCE(t.started_at,0) AS started_at, COALESCE(t.created_at,0) AS created_at,
         COALESCE(t.workspace_path,'') AS workspace_path,
         COALESCE(t.branch_name,'') AS branch_name,
         COALESCE(t.last_failure_error,'') AS last_failure_error,
         COALESCE(t.assignee,'') AS assignee,
         COALESCE((SELECT MAX(e.created_at) FROM task_events e WHERE e.task_id = t.id),
                  COALESCE(t.created_at,0)) AS touched
  FROM tasks t
  WHERE t.status IN ('running','blocked','todo','ready','scheduled','triage')
)
SELECT 'T', id, status, replace(replace(title,char(10),' '),char(13),' '),
       started_at, created_at, workspace_path, branch_name,
       replace(replace(last_failure_error,char(10),' '),char(13),' '),
       touched,
       replace(replace(COALESCE((SELECT e.$1 FROM task_events e
                                  WHERE e.task_id = o.id AND e.kind = 'blocked'
                                  ORDER BY e.created_at DESC, e.id DESC LIMIT 1),''),char(10),' '),char(13),' '),
       assignee
FROM o
WHERE status <> 'blocked' OR touched >= strftime('%s','now') - 604800
ORDER BY CASE status WHEN 'running' THEN 0 WHEN 'blocked' THEN 1 ELSE 2 END,
         CASE WHEN status = 'running' THEN -started_at ELSE -touched END;

-- body as one row per line: the CLI escapes control bytes, so a char(1)
-- newline marker never reaches awk. Split here, join in awk.
WITH RECURSIVE split(id, rest, ln) AS (
  SELECT id, COALESCE(body,'') || char(10), 1 FROM tasks
   WHERE status IN ('running','blocked','todo','ready','scheduled','triage')
  UNION ALL
  SELECT id, substr(rest, instr(rest, char(10)) + 1), ln + 1
    FROM split WHERE instr(rest, char(10)) > 0
)
SELECT 'B', id, ln, substr(rest, 1, instr(rest, char(10)) - 1)
  FROM split WHERE instr(rest, char(10)) > 0
 ORDER BY id, ln;

SELECT 'E', task_id, created_at, kind,
       replace(replace(COALESCE($1,''),char(10),' '),char(13),' ')
FROM (SELECT e.task_id, e.created_at, e.kind, e.$1,
             ROW_NUMBER() OVER (PARTITION BY e.task_id
                                ORDER BY e.created_at DESC, e.id DESC) AS rn
      FROM task_events e)
WHERE rn <= 5
ORDER BY task_id, created_at DESC;
SQL
}

read_board() {  # $1 db -> rows on stdout; nonzero when unreadable
    [ -f "$1" ] || return 1
    local col out
    col=$(ev_col "$1")
    [ -n "$col" ] || return 1
    out=$(bounded 5 sqlite3 -separator "$SEP" -cmd ".timeout 3000" \
          -cmd "PRAGMA query_only=1" "$1" "$(build_sql "$col")" 2>/dev/null) || return 1
    printf '%s\n' "$out"
}

# ---- the other host's payload (--host both) ------------------------------
# The same balance of work as the local read: T rows, up to 5 events per card
# and the body lines. The SQL travels base64 encoded so the two levels of
# quoting (this shell, then the remote bash) cannot eat each other, and the
# payload column is detected on the far side because older boards name it
# payload_json.
REMOTE_PAYLOAD=$(cat <<EOF
D=
for C in "\$HOME/.hermes/kanban/boards/vari8/kanban.db" "\$HOME/.hermes/kanban.db"; do
    [ -f "\$C" ] && { D=\$C; break; }
done
[ -n "\$D" ] || exit 3
COL=\$(sqlite3 -cmd 'PRAGMA query_only=1' "\$D" "SELECT name FROM pragma_table_info('task_events') WHERE name IN ('payload','payload_json') ORDER BY name='payload' DESC LIMIT 1;" 2>/dev/null)
[ -n "\$COL" ] || COL=payload
SEP=\$(printf '\037')
SQL=\$(printf '%s' '$(build_sql __PAYLOAD__ | base64 | tr -d '\n')' | base64 -d)
SQL=\${SQL//__PAYLOAD__/\$COL}
exec sqlite3 -separator "\$SEP" -cmd '.timeout 3000' -cmd 'PRAGMA query_only=1' "\$D" "\$SQL"
EOF
)

# ---- the row builder -----------------------------------------------------
# Reads T and E rows on stdin, writes the job objects (one per line) to $2 and
# the single feed line to $3. $1 is a work dir holding branch/commits maps.
rows_to_json() {
    # Board rows in, job objects and the feed line out. The JSON itself is built
    # in jobs_emit.py: shell string concatenation double-escapes the moment a
    # reason or an event payload carries a quote, and one bad escape reads on
    # the deck as a dead feed (measured 2026-10-26). Python is already a
    # dependency of this box (tokens/crew.py) and stdlib only here.
    # $1 work dir, $2 jobs out, $3 feed line out, $4 host word, $5 packs dir,
    # $6 "far" for the other host's rows (they get a pack here too, because the
    # deck's buttons must work for a card that runs on the Mac).
    local work=$1 jobs=$2 final=$3 hostw=${4:-$HOSTW} packs=${5:-$PACKS} far=${6:-}
    : > "$jobs"
    python3 "$HERE/jobs_emit.py" "$SEP" "$work" "$jobs" "$final" \
        "$NOW" "$hostw" "$packs" "$HOSTARG" "$far" || : > "$final"
    if [ ! -s "$final" ]; then
        printf '{"fetchedAt":%s,"host":"%s","packs":"%s","jobs":[]}\n' \
            "$NOW" "$HOSTARG" "$packs" > "$final"
    fi
}

# ---- self-check ----------------------------------------------------------
# Fixture board: one running card on a real temp git repo, one recent blocked
# with a reason, one blocked outside the window, one todo. jobs.sh --self-check
if [ "$SELFCHECK" = 1 ]; then
    T=$(mktemp -d "${TMPDIR:-/tmp}/jobs.XXXXXX") || exit 1
    trap 'rm -rf -- "$T"' EXIT
    DB=$T/board.db
    REPO=$T/repo
    mkdir -p "$REPO" || exit 1
    git -C "$REPO" init -q -b main >/dev/null 2>&1 || exit 1
    : > "$REPO/a.txt"
    git -C "$REPO" add a.txt >/dev/null 2>&1
    git -C "$REPO" -c user.email=a@b -c user.name=c commit -q -m "fixture commit" >/dev/null 2>&1 || exit 1

    sqlite3 "$DB" "
        CREATE TABLE tasks(id TEXT PRIMARY KEY, title TEXT, body TEXT, status TEXT,
                           created_at INTEGER, started_at INTEGER, workspace_path TEXT,
                           branch_name TEXT, last_failure_error TEXT, assignee TEXT);
        CREATE TABLE task_events(id INTEGER PRIMARY KEY AUTOINCREMENT, task_id TEXT,
                                 kind TEXT, payload TEXT, created_at INTEGER);
        INSERT INTO tasks VALUES
          ('t_run','Fixture running card',
           '# Job' || char(10) || char(10) ||
           'Touch nexuslink.hud/v5/live/CrewExpanded.qml and jobs.sh only.' || char(10) ||
           '## Acceptance' || char(10) ||
           'branch + sha, tests green, frame strip' || char(10) ||
           '## Notes' || char(10) || 'not this line',
           'running', strftime('%s','now')-900, strftime('%s','now')-600, '$REPO', NULL, NULL, 'levi'),
          ('../t_local_bad','A local id that is not a board id','', 'todo',
           strftime('%s','now')-90, NULL, '', '', '', 'ibiki'),
          ('t_no_title','','', 'todo',
           strftime('%s','now')-80, NULL, '', '', '', 'yamato'),
          ('t_blk','Fixture blocked card','', 'blocked',
           strftime('%s','now')-3600, NULL, '', '', '', 'neji'),
          ('t_old','Fixture old blocked card','', 'blocked',
           strftime('%s','now')-40*86400, NULL, '', '', '', 'ibiki'),
          ('t_todo','Fixture todo card','', 'todo',
           strftime('%s','now')-100, NULL, '', '', '', 'yamato');
        INSERT INTO task_events(task_id,kind,payload,created_at) VALUES
          ('t_run','claimed','{\"who\":\"mac\"}', strftime('%s','now')-600),
          ('t_blk','blocked','{\"reason\": \"waiting on the verifier verdict\"}', strftime('%s','now')-300),
          ('t_old','blocked','{\"reason\": \"long gone\"}', strftime('%s','now')-40*86400);
    " || exit 1

    OUT=$(JOBS_DB=$DB XDG_STATE_HOME=$T/state "$SELF" --host mac)
    RC=$?
    PK=$T/state/nexuslink/packs
    fail=0
    ok() { case "$2" in *"$1"*) printf 'ok   %s\n' "$3" ;; *) printf 'FAIL %s\n     want %s in %s\n' "$3" "$1" "$2"; fail=1 ;; esac }
    nok() { case "$2" in *"$1"*) printf 'FAIL %s\n     did not want %s in %s\n' "$3" "$1" "$2"; fail=1 ;; *) printf 'ok   %s\n' "$3" ;; esac }

    cnt=$(printf '%s' "$OUT" | grep -o '"id":"' | wc -l | tr -d ' ')
    if [ "$cnt" = 5 ]; then printf 'ok   five open cards listed (old blocked card out)\n'
    else printf 'FAIL job count is %s, want 5\n     %s\n' "$cnt" "$OUT"; fail=1; fi
    ok '"state":"running"' "$OUT" "running maps to running"
    ok '"state":"blocked"' "$OUT" "blocked maps to blocked"
    ok '"state":"waiting"' "$OUT" "todo maps to waiting"
    nok '"state":"idle"' "$OUT" "no idle rows"
    first=$(printf '%s' "$OUT" | sed -n 's/.*"jobs":\[{"id":"\([^"]*\)".*/\1/p')
    if [ "$first" = t_run ]; then printf 'ok   running card sorts first\n'
    else printf 'FAIL first job is %s, want t_run\n' "$first"; fail=1; fi
    ok '"next":"waiting on the verifier verdict"' "$OUT" "blocked reason reaches next"
    ok '"sub":"blocked: waiting on the verifier verdict"' "$OUT" "blocked sub carries the reason"
    ok '"acceptance":"branch + sha, tests green, frame strip"' "$OUT" "acceptance parsed from body"
    ok '"files":["nexuslink.hud/v5/live/CrewExpanded.qml"]' "$OUT" "files parsed from body"
    ok '"commits":[{"sha":"' "$OUT" "commits read from the workspace HEAD"
    ok '"branch":"main"' "$OUT" "branch falls back to the workspace git branch"
    ok '"host":"Mac"' "$OUT" "host is the word Mac"

    F=$PK/t_run.job.json
    if [ -f "$F" ]; then printf 'ok   pack file written\n'
    else printf 'FAIL pack file missing at %s\n' "$F"; fail=1; fi
    if [ -f "$F" ] && head -c 1 "$F" | grep -q '{' && tail -c 2 "$F" | grep -q '}' \
       && [ "$(tr -cd '{' < "$F" | wc -c | tr -d ' ')" = "$(tr -cd '}' < "$F" | wc -c | tr -d ' ')" ] \
       && grep -q '"id":"t_run"' "$F" && grep -q '"jobPath":"'"$PK"'/t_run.job.json"' "$F"; then
        printf 'ok   pack file is balanced JSON with the right id and path\n'
    else printf 'FAIL pack file does not parse as the t_run job\n'; fail=1; fi

    # a local row with an id that is not a board id, and a row with no title, get
    # no package path and no pack file: the id rule lives in one place
    for bad in '../t_local_bad' 't_no_title'; do
        line=$(printf '%s' "$OUT" | tr '}' '\n' | grep "\"id\":\"$bad\"")
        case $line in
            *'"jobPath":""'*) printf 'ok   %s gets no package path\n' "$bad" ;;
            *) printf 'FAIL %s carries a path\n     %s\n' "$bad" "$line"; fail=1 ;;
        esac
    done
    if [ -f "$PK/t_local_bad.job.json" ] || [ -f "$T/t_local_bad.job.json" ] || [ -f "$PK/t_no_title.job.json" ]; then
        printf 'FAIL a pack was written for a row with no usable id or title\n'; fail=1
    else printf 'ok   no pack written for a local row with no usable id or title\n'; fi

    DOUT=$(JOBS_DB=$T/no-such.db XDG_STATE_HOME=$T/state2 "$SELF" --host mac)
    DRC=$?
    if [ "$DRC" = 0 ]; then printf 'ok   dead board exits 0\n'
    else printf 'FAIL dead board exited %s\n' "$DRC"; fail=1; fi
    ok '"jobs":[]' "$DOUT" "dead board prints an empty jobs list"
    ok '"fetchedAt":' "$DOUT" "dead board still prints a full feed line"

    # ---- --host both: two boards, one list (card POPUP-POLISH) ------------
    # The remote half is the test seam JOBS_REMOTE_CMD, so this proves the merge
    # with no ssh and no second machine: same row contract, other host word, and
    # (card MACJOB-PACK) a package path for the far rows too, because nearly
    # every running card lives on the Mac.
    DB2=$T/board2.db
    sqlite3 "$DB2" "
        CREATE TABLE tasks(id TEXT PRIMARY KEY, title TEXT, body TEXT, status TEXT,
                           created_at INTEGER, started_at INTEGER, workspace_path TEXT,
                           branch_name TEXT, last_failure_error TEXT, assignee TEXT);
        CREATE TABLE task_events(id INTEGER PRIMARY KEY AUTOINCREMENT, task_id TEXT,
                                 kind TEXT, payload TEXT, created_at INTEGER);
        INSERT INTO tasks VALUES ('t_far','Mac side card','','running',
            strftime('%s','now')-300, strftime('%s','now')-200,
            '/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD',
            'ws/v5-s10-macjob-pack','','levi');
        INSERT INTO tasks VALUES ('t_far_evil','Hostile \$(touch $T/PWNED) \"q\" \`id\` card','','todo',
            strftime('%s','now')-200, NULL,
            '/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD','','','neji');
        INSERT INTO tasks VALUES ('../t_far_bad','Not a board id','','todo',
            strftime('%s','now')-100, NULL,'','','','ibiki');
        INSERT INTO tasks VALUES ('t_far_old','Far old blocked','','blocked',
            strftime('%s','now')-40*86400, NULL, '','','','ibiki');" || exit 1
    REMOTE="sqlite3 -separator '$SEP' '$DB2' \"SELECT 'T', id, status, title, started_at, created_at, workspace_path, branch_name, last_failure_error, COALESCE((SELECT MAX(e.created_at) FROM task_events e WHERE e.task_id = tasks.id), COALESCE(created_at,0)), '', assignee FROM tasks WHERE status IN ('running','blocked','todo','ready','scheduled','triage') AND (status <> 'blocked' OR COALESCE((SELECT MAX(e.created_at) FROM task_events e WHERE e.task_id = tasks.id), created_at) >= strftime('%s','now') - 604800);\""
    # packs left over from earlier runs: one whose card is gone, one live. Both
    # written by this host, or the prune leaves them alone by design.
    mkdir -p "$T/state3/nexuslink/packs"
    printf '{"id":"t_gone","host":"%s"}' "$HOSTW" > "$T/state3/nexuslink/packs/t_gone.job.json"
    printf '{"id":"t_far_evil","host":"%s"}' "$OTHERW" > "$T/state3/nexuslink/packs/t_far_evil.job.json"
    printf '{"id":"t_other_box","host":"%s","origin_path":"/Users/x/NEXUS_AI_CENTER/y"}' "$OTHERW" \
        > "$T/state3/nexuslink/packs/t_other_box.job.json"
    touch -t 202001010000 "$T/state3/nexuslink/packs/t_gone.job.json" \
        "$T/state3/nexuslink/packs/t_far_evil.job.json" \
        "$T/state3/nexuslink/packs/t_other_box.job.json"
    BOUT=$(JOBS_DB=$DB JOBS_OTHER_HOST=otherbox JOBS_REMOTE_CMD="$REMOTE" \
           XDG_STATE_HOME=$T/state3 "$SELF" --host both)
    BRC=$?
    if [ "$BRC" = 0 ]; then printf 'ok   --host both exits 0\n'
    else printf 'FAIL --host both exited %s\n' "$BRC"; fail=1; fi
    ok '"host":"both"' "$BOUT" "both mode says both"
    bcnt=$(printf '%s' "$BOUT" | grep -o '"id":"' | wc -l | tr -d ' ')
    if [ "$bcnt" = 8 ]; then printf 'ok   eight rows: five local plus three far (old blocked out)\n'
    else printf 'FAIL both mode has %s rows, want 8\n     %s\n' "$bcnt" "$BOUT"; fail=1; fi
    ok '"id":"t_far"' "$BOUT" "a card from the other board appears"
    nok '"id":"t_far_old"' "$BOUT" "the other board's 40 day old blocked card stays out"
    # The words follow the box the suite runs on: the far row is the OTHER host,
    # which is Linux on a Mac and Mac on the Linux deck. Hardcoding Linux here
    # made the suite pass only where it was written.
    ok "\"id\":\"t_far\",\"title\":\"Mac side card\",\"state\":\"running\",\"host\":\"$OTHERW\"" "$BOUT" \
       "the far row carries the other host's word ($OTHERW)"
    # Regression ws/v5-s10-jobsfix: on Linux the merge never ran because HOSTARG
    # was reset to linux before the gate, so --host both returned this box's
    # rows alone. Both words must be in the list, one per board actually read.
    ok "\"host\":\"$HOSTW\"" "$BOUT" "the local rows carry this box's word ($HOSTW)"
    ok "\"host\":\"$OTHERW\"" "$BOUT" "the far rows carry the other box's word ($OTHERW)"
    # Card MACJOB-PACK: the far row hands the popup a package this host can open
    PK3=$T/state3/nexuslink/packs
    FP=$PK3/t_far.job.json
    EP=$PK3/t_far_evil.job.json
    farline=$(printf '%s' "$BOUT" | tr '}' '\n' | grep '"id":"t_far"')
    case $farline in
        *"\"jobPath\":\"$FP\""*) printf 'ok   the far row carries its package path\n' ;;
        *) printf 'FAIL far row jobPath wrong\n     %s\n' "$farline"; fail=1 ;;
    esac
    nok '"why":' "$BOUT" "no far row explains itself away"
    if [ -f "$FP" ]; then printf 'ok   a pack is written for a far card\n'
    else printf 'FAIL no pack for the far card at %s\n' "$FP"; fail=1; fi
    ok '"origin_path":"/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD"' "$(cat "$FP" 2>/dev/null)" \
       "the far pack names the Mac work folder"
    ok "\"host\":\"$OTHERW\"" "$(cat "$FP" 2>/dev/null)" "the far pack carries the other host's word"
    ok '"jobPath":"'"$FP"'"' "$(cat "$FP" 2>/dev/null)" "the far pack's jobPath is its own file"
    # hostile inputs: an id that is not a board id gets no path and no pack, a
    # title full of shell text is text in a pack that still parses
    badline=$(printf '%s' "$BOUT" | tr '}' '\n' | grep '"id":"../t_far_bad"')
    case $badline in
        *'"jobPath":""'*) printf 'ok   a row with an unusable id gets no package path\n' ;;
        *) printf 'FAIL bad id row carries a path\n     %s\n' "$badline"; fail=1 ;;
    esac
    if [ -f "$PK3/t_far_bad.job.json" ] || [ -f "$PK3/..t_far_bad.job.json" ] || [ -f "$T/t_far_bad.job.json" ]; then
        printf 'FAIL a pack was written for an unusable id\n'; fail=1
    else printf 'ok   no pack written for an unusable id\n'; fi
    if [ -f "$EP" ] && grep -q 'touch' "$EP" \
       && [ "$(tr -cd '{' < "$EP" | wc -c | tr -d ' ')" = "$(tr -cd '}' < "$EP" | wc -c | tr -d ' ')" ] \
       && grep -q '"id":"t_far_evil"' "$EP"; then
        printf 'ok   a hostile title is data in a pack that still parses\n'
    else printf 'FAIL hostile title broke the far pack\n'; fail=1; fi
    if [ -e "$T/PWNED" ]; then printf 'FAIL a card title was executed\n'; fail=1
    else printf 'ok   no card title was executed\n'; fi
    # the prune: one day old and on neither board goes, a live card's pack stays,
    # and a pack the other host wrote is not touched when this run did not read
    # that board (its ids can never be in this run's set)
    if [ -f "$PK3/t_gone.job.json" ]; then printf 'FAIL a dead pack survived the prune\n'; fail=1
    else printf 'ok   a pack for a card on neither board is pruned after a day\n'; fi
    if [ -f "$EP" ]; then printf 'ok   a live card keeps its pack\n'
    else printf 'FAIL the prune ate a live pack\n'; fail=1; fi
    if [ -f "$PK3/t_other_box.job.json" ]; then printf 'ok   a pack from the other host survives a prune it cannot see\n'
    else printf 'FAIL the prune deleted a pack it could not judge\n'; fail=1; fi
    # the local card keeps its package, and it is on disk
    case "$BOUT" in
        *'"id":"t_run"'*) printf 'ok   the local card is still listed\n' ;;
        *) printf 'FAIL both mode dropped the local card\n'; fail=1 ;;
    esac
    case "$BOUT" in
        *"$T/state3/nexuslink/packs/t_run.job.json"*) printf 'ok   the local card keeps its package path\n' ;;
        *) printf 'FAIL local row lost jobPath\n'; fail=1 ;;
    esac
    if [ -f "$T/state3/nexuslink/packs/t_run.job.json" ]; then printf 'ok   both mode still writes the local pack\n'
    else printf 'FAIL both mode wrote no local pack\n'; fail=1; fi
    ob=$(printf '%s' "$BOUT" | tr -cd '{' | wc -c); cb=$(printf '%s' "$BOUT" | tr -cd '}' | wc -c)
    if [ "$ob" = "$cb" ] && [ "$ob" -gt 0 ]; then printf 'ok   both mode JSON is balanced\n'
    else printf 'FAIL both mode JSON open=%s close=%s\n' "$ob" "$cb"; fail=1; fi

    [ "$fail" = 0 ] && printf 'self-check PASS\n'
    exit "$fail"
fi

# ---- read path -----------------------------------------------------------
WORK=$(mktemp -d "${TMPDIR:-/tmp}/jobs.XXXXXX") || exit 1
trap 'rm -rf -- "$WORK"' EXIT

# branch and commits for every workspace the rows name: read here, on the host
# that owns those folders, never over the wire
git_maps() {  # $1 raw rows, $2 work dir
    : > "$2/branch"
    : > "$2/commits"
    [ -n "$1" ] || return 0
    printf '%s\n' "$1" | awk -F"$SEP" '$1=="T" && $7!="" {print $7}' | sort -u |
    while IFS= read -r w; do
        [ -d "$w" ] || continue
        git -C "$w" rev-parse --git-dir >/dev/null 2>&1 || continue
        printf '%s\037%s\n' "$w" "$(git -C "$w" rev-parse --abbrev-ref HEAD 2>/dev/null)" >> "$2/branch"
        git -C "$w" log -3 --pretty='%h|%s' 2>/dev/null | while IFS= read -r c; do
            printf '%s\037%s\037%s\n' "$w" "${c%%|*}" "${c#*|}" >> "$2/commits"
        done
    done
}

# this host's board, read twice at most (a live WAL board can refuse a read
# mid checkpoint)
RAW=""
DB=$(board_db)
for _ in 1 2; do
    RAW=$(read_board "$DB") && break
    RAW=""
done
mkdir -p "$WORK/local"
git_maps "$RAW" "$WORK/local"
printf '%s\n' "$RAW" | rows_to_json "$WORK/local" "$WORK/local/jobs.ndjson" \
    "$WORK/local/final.json" "$HOSTW" "$PACKS"

# the other host's rows, for --host both only: ONE ssh (or the test seam),
# bounded, read only, and never at rest (the feed runs only while a popup is
# open). No branch and no commits from there: those live on that host. But the
# pack is written HERE (card MACJOB-PACK): nearly every running card is on the
# Mac, and a row without a package path made all three buttons refuse it.
if [ "$HOSTARG" = both ] && [ -n "$OTHER" ]; then
    mkdir -p "$WORK/other"
    : > "$WORK/other/rows"
    if [ -n "${JOBS_REMOTE_CMD:-}" ]; then
        eval "$JOBS_REMOTE_CMD" > "$WORK/other/rows" 2>/dev/null || : > "$WORK/other/rows"
    else
        bounded 12 ssh -T -o BatchMode=yes -o ConnectTimeout=4 "${OTHER//[^A-Za-z0-9._-]/}" \
            bash -s <<<"$REMOTE_PAYLOAD" > "$WORK/other/rows" 2>/dev/null || : > "$WORK/other/rows"
    fi
    git_maps "" "$WORK/other"
    rows_to_json "$WORK/other" "$WORK/other/jobs.ndjson" "$WORK/other/final.json" \
        "$OTHERW" "$PACKS" far < "$WORK/other/rows"
fi

# ---- output --------------------------------------------------------------
# The pack write lives in jobs_emit.py and nowhere else: it is the one place
# that decides whether a row may have a path at all, so a row with an unusable
# id, no id or no title can never make a file name here (card MACJOB-PACK: this
# function used to write $PACKS/$id.job.json from whatever the row said).
if [ "$HOSTARG" != both ]; then
    cat "$WORK/local/final.json"
    exit 0
fi

# both: one list, running first, then blocked, then waiting, newest first inside
# a group, de-duplicated by card id (a card can be on one board only, but a
# stale pack must never shadow a live row) and capped at 40 rows. Both halves
# now carry a pack path (card MACJOB-PACK): the far rows' packs are written by
# their own rows_to_json run above, in this host's packs dir, so every button
# works whichever box the card runs on.
python3 - "$WORK" "$NOW" "$PACKS" "$HOSTW" <<'PY'
import json
import os
import sys

work, now, packs, ownword = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
rank = {"running": 0, "blocked": 1, "waiting": 2}
rows = []
for name in ("local", "other"):
    path = os.path.join(work, name, "jobs.ndjson")
    if not os.path.isfile(path):
        continue
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                job = json.loads(line)
            except ValueError:
                continue
            rows.append(job)

rows.sort(key=lambda j: (rank.get(j.get("state"), 3), -(j.get("age_s") or 0)))
seen = set()
out = []
for job in rows:
    key = job.get("id") or job.get("title")
    if key in seen:
        continue
    seen.add(key)
    out.append(job)
out = out[:40]

with open(os.path.join(work, "both.json"), "w", encoding="utf-8") as fh:
    fh.write(json.dumps({"fetchedAt": now, "host": "both", "packs": packs, "jobs": out},
                        ensure_ascii=False, separators=(",", ":")) + "\n")

# One bounded prune pass per feed run (card MACJOB-PACK): a pack older than a day
# whose card is on neither board is dead weight, and the packs dir would grow
# forever now that far rows write there too. Only a sample of the dir is read,
# only 60 files go per run, an id in this run's rows is never touched, and a pack
# the other host wrote is left alone when that board was not read this run (on a
# Mac the far read is off by default, so those ids are not in `live` and deleting
# them would be a guess).
live = set(j.get("id") for j in rows if j.get("id"))
cut = now - 86400
removed = 0
try:
    names = sorted(os.listdir(packs))[:200]
except OSError:
    names = []
for name in names:
    if removed >= 60 or not name.endswith(".job.json"):
        continue
    path = os.path.join(packs, name)
    try:
        if os.path.getmtime(path) > cut:
            continue
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            pack = json.load(fh)
    except (OSError, ValueError):
        continue
    if not isinstance(pack, dict) or pack.get("host") != ownword:
        continue
    if name[:-len(".job.json")] in live:
        continue
    try:
        os.unlink(path)
        removed += 1
    except OSError:
        pass
PY

# Both halves wrote their packs in jobs_emit.py above, this host's last, so a
# far row's pack is never the only copy of a card that is here too. Nothing is
# written here: one writer, one id rule.
cat "$WORK/both.json"
exit 0
