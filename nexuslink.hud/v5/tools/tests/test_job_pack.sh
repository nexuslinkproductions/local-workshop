#!/usr/bin/env bash
# test_job_pack.sh - self test for tools/job-pack. Fixtures only: no network,
# no real devin, no real hermes, no real clipboard.
#
# Sources: docs/spec-crewlive.md (job shape and exit contract) and job-pack
# itself. Run from anywhere: bash nexuslink.hud/v5/tools/tests/test_job_pack.sh
#
# Decisions that are not obvious:
# - HOME is redirected into the temp dir, so the game mode flag the guard reads
#   is ours and the real one on this machine is never touched.
# - Stubs go on PATH (a prepended dir) rather than behind a fake argv builder,
#   because job-pack must find them exactly the way it finds the real tools.
# - open detaches, so the devin stub writes its argv to a file and the test
#   polls that file for up to 2 s instead of waiting on the process.

set -u

here=$(cd "$(dirname "$0")" && pwd)
jp="$here/../job-pack"
[ -r "$jp" ] || { printf 'FAIL job-pack not found at %s\n' "$jp"; exit 1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/jobpack.XXXXXX") || exit 1
tmp=$(cd "$tmp" && pwd)   # pwd drops the double slash TMPDIR can carry
trap 'rm -rf "$tmp"' EXIT

export HOME="$tmp/home"
mkdir -p "$HOME/.local/state/nexuslink" "$tmp/bin"
ws="$tmp/ws"
mkdir -p "$ws"

now=$(date +%s)
job="$tmp/t_73c2dc9f.job.json"
cat > "$job" <<JSON
{ "id": "t_73c2dc9f", "title": "CREW-LIVE: Crew list and JobDetail popup",
  "state": "running", "host": "Mac", "age_s": 640,
  "sub": "started 10m ago",
  "next": "waiting on the verifier verdict",
  "workspace": "$ws",
  "branch": "ws/v5-s10-crewlive",
  "events": [ {"ts": $((now - 600)), "kind": "claimed", "text": "Mac:19764"},
              {"ts": $((now - 120)), "kind": "progress", "text": "pack built, quote \"kept\", brace {kept}"} ],
  "commits": [ {"sha": "a6da746", "subject": "AGENTS feed: fix invalid JSON"} ],
  "acceptance": "branch + sha, tests green, frame strip, measured numbers",
  "files": ["nexuslink.hud/v5/live/CrewExpanded.qml"],
  "jobPath": "$job" }
JSON

# Game mode flag writer used by the guard cases.
set_flag() { # $1 age seconds, $2 gaming true/false
  cat > "$HOME/.local/state/nexuslink/game_mode.json" <<EOF
{"gaming": $2, "pause_heavy": $2, "class": "ArcRaiders", "ts": $(( $(date +%s) - $1 )), "since": null}
EOF
}

# devin stub: records argv and cwd, exits at once.
cat > "$tmp/bin/devin" <<'SH'
#!/usr/bin/env bash
{ printf 'arg=%s\n' "$@"; printf 'cwd=%s\n' "$PWD"; } > "$STUB_ARGV"
SH

# wl-copy stub: records the pack it was handed on stdin.
cat > "$tmp/bin/wl-copy" <<'SH'
#!/usr/bin/env bash
cat > "$STUB_CLIP"
SH

# hermes stub: STUB_ARGV gets the devin-style argv+cwd record (for
# `hermes chat` launches); STUB_HERMES gets a running kanban call log and the
# stub prints a "Created <id>  (<status>, assignee=<x>)" line the way the real
# `hermes kanban create` does, so sprint-file stdout is per-card lines then
# the count - the shape the deck reads the LAST line of.
# The real CLI takes the title positionally: the stub rejects a --title argv
# with exit 1 and a usage line the same way, so a regression cannot pass
# silently. --body-file contents land in the log as body= lines, and
# STUB_FAIL_AT=n makes the nth call fail the way a dead board would.
cat > "$tmp/bin/hermes" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do
  case $a in
    --title|--title=*)
      printf 'usage: hermes kanban create [-h] [--body BODY] [--body-file PATH] [--assignee ASSIGNEE] [--priority PRIORITY] [--json] title\n' >&2
      printf 'hermes: error: unrecognized arguments: --title\n' >&2
      exit 1 ;;
  esac
done
if [ -n "${STUB_ARGV:-}" ]; then
  { printf 'arg=%s\n' "$@"; printf 'cwd=%s\n' "$PWD"; } > "$STUB_ARGV"
fi
if [ -n "${STUB_HERMES:-}" ]; then
  printf 'arg=%s\n' "$@" >> "$STUB_HERMES"
  prev=""
  for a in "$@"; do
    if [ "$prev" = "--body-file" ]; then
      printf 'bodyfile=%s\n' "$a" >> "$STUB_HERMES"
      sed 's/^/body=/' "$a" >> "$STUB_HERMES"
    fi
    prev=$a
  done
  printf -- '---\n' >> "$STUB_HERMES"
  n=$(grep -c '^---$' "$STUB_HERMES" 2>/dev/null)
  if [ -n "${STUB_FAIL_AT:-}" ] && [ "${n:-0}" -ge "$STUB_FAIL_AT" ]; then
    printf 'hermes: error: board write refused (stub)\n' >&2
    exit 1
  fi
  printf 'Created k_card_%s  (todo, assignee=default)\n' "${n:-0}"
fi
SH
chmod +x "$tmp/bin/devin" "$tmp/bin/wl-copy" "$tmp/bin/hermes"

# A PATH with every tool job-pack needs but no clipboard and no hermes:
# proves the exit 4 and exit 5 branches are ours, not a missing-tool accident.
mkdir -p "$tmp/noclip"
for t in env bash sh awk sed date mkdir mv wc tr basename dirname cat rm nohup sleep mktemp; do
  src=$(command -v "$t" 2>/dev/null) || continue
  case $src in /*) ln -sf "$src" "$tmp/noclip/$t" ;; esac
done

# Sprint fixtures: one expanded sprint json, three quests, full feed rows
# inline (the HUD expands before calling, so each section prints the same
# fields a single pack does).
ws1="$tmp/ws1"; ws2="$tmp/ws2"; ws3="$tmp/ws3"
mkdir -p "$ws1" "$ws2" "$ws3"
sprint="$tmp/s_1a2b3c4d.sprint.json"
cat > "$sprint" <<JSON
{ "id": "s_1a2b3c4d", "name": "Sprint HUD 2026-10-30",
  "goal": "bundle the queue", "target": "devin",
  "created": $((now - 300)), "lead": "ops-lead",
  "quests": [
    { "id": "t_q1aaaa", "title": "first quest", "priority": "P1", "priority_rank": 1,
      "category": "HUD", "workspace": "$ws1", "branch": "ws/q1",
      "acceptance": "q1 tests green", "jobPath": "$tmp/t_q1aaaa.job.json",
      "state": "running", "host": "Mac", "age_s": 120, "next": "q1 next step",
      "events": [{"ts": $((now - 60)), "kind": "claimed", "text": "q1 event"}],
      "commits": [{"sha": "c1c1c1c", "subject": "q1 commit"}],
      "files": ["q1.qml"] },
    { "id": "t_q2bbbb", "title": "second quest", "priority": "P2", "priority_rank": 2,
      "category": "HUD", "workspace": "$ws2", "branch": "ws/q2",
      "acceptance": "q2 done", "jobPath": "$tmp/t_q2bbbb.job.json",
      "state": "queued", "host": "VPS", "age_s": 90, "next": "q2 next",
      "events": [{"ts": $((now - 30)), "kind": "queued", "text": "q2 event"}],
      "commits": [{"sha": "c2c2c2c", "subject": "q2 commit"}],
      "files": ["q2.qml"] },
    { "id": "t_q3cccc", "title": "third quest", "priority": "P4", "priority_rank": 4,
      "category": "HUD", "workspace": "$ws3", "branch": "ws/q3",
      "acceptance": "q3 done", "jobPath": "$tmp/t_q3cccc.job.json",
      "state": "queued", "host": "VPS", "age_s": 60, "next": "q3 next",
      "events": [{"ts": $((now - 10)), "kind": "queued", "text": "q3 event"}],
      "commits": [{"sha": "c3c3c3c", "subject": "q3 commit"}],
      "files": ["q3.qml"] } ] }
JSON
pack="$HOME/.local/state/nexuslink/packs/s_1a2b3c4d.md"

# Writes a sprint json: $1 file, $2 sprint id, $3 quest id, $4 quest count.
bad_sprint() {
  local f=$1 sid=$2 qid=$3 n=$4 i
  { printf '{"id":"%s","name":"n","goal":"g","target":"devin","created":1,"lead":"l","quests":[' "$sid"
    i=0
    while [ "$i" -lt "$n" ]; do
      [ "$i" -gt 0 ] && printf ','
      printf '{"id":"%s","title":"t","priority":"P1","priority_rank":1,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"}' "$qid"
      i=$((i + 1))
    done
    printf ']}'
  } > "$f"
}

# Asserts a sprint verb dies at validation: exit 2, one reason line naming the
# field, and nothing written under the packs dir.
bad_check() { # $1 fixture, $2 field word expected in the reason line
  local out rc
  rm -rf "$HOME/.local/state/nexuslink/packs"
  out=$("$jp" sprint-write "$1" 2>&1); rc=$?
  [ "$rc" -eq 2 ] || { printf '  exit %s, wanted 2\n' "$rc"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line: %s\n' "$out"; return 1; }
  case $out in *"$2"*) ;; *) printf '  reason names no %s: %s\n' "$2" "$out"; return 1 ;; esac
  [ ! -e "$HOME/.local/state/nexuslink/packs" ] || { printf '  packs dir written anyway\n'; return 1; }
  return 0
}

pass=0
bad=0
check() { # name, function
  if "$2"; then printf 'ok   %s\n' "$1"; pass=$((pass + 1))
  else printf 'FAIL %s\n' "$1"; bad=$((bad + 1)); fi
}

case_build() {
  local out rc want
  out=$("$jp" build "$job" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  build exited %s: %s\n' "$rc" "$out"; return 1; }
  for want in "CREW-LIVE: Crew list and JobDetail popup" "$ws" \
              "ws/v5-s10-crewlive" "branch + sha, tests green" \
              "waiting on the verifier verdict" "a6da746"; do
    case $out in *"$want"*) ;; *) printf '  missing: %s\n' "$want"; return 1 ;; esac
  done
  case $out in *'quote "kept"'*) ;; *) printf '  escaped quote mangled\n'; return 1 ;; esac
  [ "$(printf '%s' "$out" | wc -w | tr -d ' ')" -lt 1200 ] || { printf '  pack over 1200 words\n'; return 1; }
  return 0
}

case_missing_job() {
  local out rc lines
  out=$("$jp" build "$tmp/absent.json" 2>&1); rc=$?
  lines=$(printf '%s\n' "$out" | grep -c .)
  [ "$rc" -eq 2 ] || { printf '  exit %s, wanted 2\n' "$rc"; return 1; }
  [ "$lines" -eq 1 ] || { printf '  %s lines, wanted 1: %s\n' "$lines" "$out"; return 1; }
  return 0
}

case_game_fresh() {
  local out err rc
  set_flag 0 true
  out=$("$jp" open devin "$job" 2>"$tmp/err"); rc=$?
  err=$(cat "$tmp/err")
  [ "$rc" -eq 3 ] || { printf '  exit %s, wanted 3\n' "$rc"; return 1; }
  [ -z "$out" ] || { printf '  stdout not empty: %s\n' "$out"; return 1; }
  case $err in *"ArcRaiders holds DP-2"*) ;; *) printf '  no class line: %s\n' "$err"; return 1 ;; esac
  [ "$(printf '%s\n' "$err" | grep -c .)" -eq 1 ] || { printf '  more than one stderr line\n'; return 1; }
  return 0
}

case_game_stale() {
  local out err rc
  set_flag 400 true
  out=$(STUB_ARGV="$tmp/stale.argv" PATH="$tmp/bin:$PATH"; "$jp" open devin "$job" 2>"$tmp/err"); rc=$?
  err=$(cat "$tmp/err")
  [ "$rc" -eq 0 ] || { printf '  exit %s, wanted 0: %s\n' "$rc" "$err"; return 1; }
  case $err in *"launch refused"*) printf '  refused a stale flag\n'; return 1 ;; esac
  case $err in *"launch allowed"*) ;; *) printf '  no fail-open note: %s\n' "$err"; return 1 ;; esac
  return 0
}

case_copy() {
  local out rc pack
  export STUB_CLIP="$tmp/clip.md"
  out=$(PATH="$tmp/bin:$PATH" "$jp" copy "$job" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line: %s\n' "$out"; return 1; }
  pack="$tmp/t_73c2dc9f.md"
  [ -s "$STUB_CLIP" ] || { printf '  stub got nothing\n'; return 1; }
  cmp -s "$STUB_CLIP" "$pack" || { printf '  stub did not get the pack\n'; return 1; }
  return 0
}

case_open_devin() {
  local out rc t0 elapsed
  set_flag 0 false
  rm -f "$tmp/argv"
  t0=$(date +%s)
  export STUB_ARGV="$tmp/argv"
  out=$(PATH="$tmp/bin:$PATH" "$jp" open devin "$job" 2>"$tmp/err"); rc=$?
  elapsed=$(( $(date +%s) - t0 ))
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line: %s\n' "$out"; return 1; }
  [ "$elapsed" -le 4 ] || { printf '  blocked for %ss\n' "$elapsed"; return 1; }
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -s "$tmp/argv" ] && break
    sleep 0.1
  done
  [ -s "$tmp/argv" ] || { printf '  stub never ran\n'; return 1; }
  grep -qx 'arg=--prompt-file' "$tmp/argv" || { printf '  no --prompt-file: %s\n' "$(cat "$tmp/argv")"; return 1; }
  grep -qx "arg=$tmp/t_73c2dc9f.md" "$tmp/argv" || { printf '  pack path not passed\n'; return 1; }
  grep -qx "arg=-p" "$tmp/argv" || { printf '  no -p\n'; return 1; }
  grep -qx "cwd=$ws" "$tmp/argv" || { printf '  wrong cwd: %s\n' "$(cat "$tmp/argv")"; return 1; }
  return 0
}

case_sprint_build() {
  local out rc want
  out=$("$jp" sprint "$sprint" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  sprint exited %s: %s\n' "$rc" "$out"; return 1; }
  for want in '# Sprint HUD 2026-10-30' 'sprint s_1a2b3c4d / target devin / 3 quests' \
              'goal: bundle the queue' '## inputs' '## process' '## outputs' \
              '## acceptance' '## quest 1 of 3: first quest' '## quest 2 of 3: second quest' \
              '## quest 3 of 3: third quest' '1. t_q1aaaa first quest (P1)' \
              'q1 event' 'c2c2c2c' 'q3.qml' 'q3 done' \
              "Work in $ws3 on branch ws/q3"; do
    case $out in *"$want"*) ;; *) printf '  missing: %s\n' "$want"; return 1 ;; esac
  done
  printf '%s\n' "$out" | awk '
    index($0, "first quest") && !a { a = NR }
    index($0, "second quest") && !b { b = NR }
    index($0, "third quest") && !c { c = NR }
    END { exit !(a > 0 && b > a && c > b) }' \
    || { printf '  quest order not preserved\n'; return 1; }
  return 0
}

case_sprint_hostile() {
  local h out rc want
  h="$tmp/hostile.sprint.json"
  cat > "$h" <<'JSON'
{"id":"s_5a6b7c8d","name":"h","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_h1","title":"x \" ; rm -rf x $(id) `id` \\ {b} y","priority":"P1","priority_rank":1,
 "workspace":"/nope","branch":"br","acceptance":"a \"quoted\"","jobPath":"/nope/h.job.json"}]}
JSON
  out=$("$jp" sprint "$h" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$out"; return 1; }
  for want in '; rm -rf x' '$(id)' '`id`' '{b}' '"quoted"' '## quest 1 of 1:'; do
    case $out in *"$want"*) ;; *) printf '  literal missing: %s\n' "$want"; return 1 ;; esac
  done
  case $out in *uid=*) printf '  id was executed\n'; return 1 ;; esac
  [ ! -d "$tmp/x" ] || { printf '  rm -rf x ran\n'; return 1; }
  return 0
}

case_sprint_bad_id() {
  bad_sprint "$tmp/b1.json" "s_1a2b3c4g" "t_ok" 1
  bad_check "$tmp/b1.json" 'sprint id'
}
case_sprint_quest_slash() {
  bad_sprint "$tmp/b2.json" "s_1a2b3c4d" "t_a/b" 1
  bad_check "$tmp/b2.json" 'quest id'
}
case_sprint_quest_long() {
  bad_sprint "$tmp/b3.json" "s_1a2b3c4d" \
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" 1
  bad_check "$tmp/b3.json" 'quest id'
}
case_sprint_zero() {
  bad_sprint "$tmp/b4.json" "s_1a2b3c4d" "t_ok" 0
  bad_check "$tmp/b4.json" 'quests'
}
case_sprint_fortyone() {
  bad_sprint "$tmp/b5.json" "s_1a2b3c4d" "t_ok" 41
  bad_check "$tmp/b5.json" 'quests'
}

case_sprint_secrets() {
  local s out rc want bad
  s="$tmp/secrets.sprint.json"
  cat > "$s" <<'JSON'
{"id":"s_9f8e7d6c","name":"sec","target":"devin","created":1,"lead":"l",
 "goal":"keys sk-ABCDEFGHIJKLMNOP and lek_live_ABC123 plus ghp_0123456789abcdefghij then AKIA0123456789ABCD also eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9 and Bearer abcdef123456 plus password=hunter2 done",
 "quests":[{"id":"t_s1","title":"t","priority":"P2","priority_rank":2,"workspace":"/w","branch":"b",
 "acceptance":"token=abc12345","jobPath":"/j"}]}
JSON
  out=$("$jp" sprint "$s" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$out"; return 1; }
  for want in 'keys [redacted]' 'password=[redacted]' 'token=[redacted]' \
              'Bearer [redacted]' 'done'; do
    case $out in *"$want"*) ;; *) printf '  missing: %s\n' "$want"; return 1 ;; esac
  done
  for bad in 'sk-ABCDEFGHIJKLMNOP' 'lek_live_ABC123' 'ghp_0123456789abcdefghij' \
             'AKIA0123456789ABCD' 'JIUzI1Ni' 'hunter2' 'abcdef123456'; do
    case $out in *"$bad"*) printf '  secret survived: %s\n' "$bad"; return 1 ;; esac
  done
  return 0
}

case_sprint_cap() {
  local big c out rc want
  big=$(printf 'x%.0s' $(seq 1 20000))
  c="$tmp/cap.sprint.json"
  cat > "$c" <<JSON
{"id":"s_a0b1c2d3","name":"cap","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[
  {"id":"t_c1","title":"big","priority":"P1","priority_rank":1,"workspace":"/w1","branch":"b1",
   "acceptance":"$big","jobPath":"/cap/c1.job.json"},
  {"id":"t_c2","title":"small","priority":"P2","priority_rank":2,"workspace":"/w2","branch":"b2",
   "acceptance":"q2-marker","jobPath":"/cap/c2.job.json","state":"queued","host":"M","age_s":5,
   "next":"n2","files":["f2"]}]}
JSON
  out=$("$jp" sprint "$c" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  for want in '## quest 2 of 2: small' 'q2-marker' 'Work in /w2 on branch b2'; do
    case $out in *"$want"*) ;; *) printf '  missing: %s\n' "$want"; return 1 ;; esac
  done
  # The 6000 cap is per quest section: the giant acceptance keeps its head
  # inside quest 1 but the clip leaves most of the 20000 chars on the floor.
  sec=$(printf '%s\n' "$out" | awk '/## quest 1 of 2:/{f=1;next} /## quest 2 of 2:/{f=0} f')
  case $sec in *'section truncated at 6000 chars, full job json: /cap/c1.job.json'*) ;; *)
    printf '  no truncation line in section 1\n'; return 1 ;; esac
  xc=$(printf '%s' "$sec" | tr -cd 'x' | wc -c | tr -d ' ')
  [ "$xc" -gt 100 ] || { printf '  clipped head not kept: %s x\n' "$xc"; return 1; }
  [ "$xc" -lt 6100 ] || { printf '  the 20000 char acceptance survived in section 1\n'; return 1; }
  [ "${#sec}" -lt 6150 ] || { printf '  section over cap: %s chars\n' "${#sec}"; return 1; }
  return 0
}

case_sprint_write() {
  local out rc
  rm -f "$pack"
  out=$("$jp" sprint-write "$sprint" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$out"; return 1; }
  [ -s "$pack" ] || { printf '  no pack at %s\n' "$pack"; return 1; }
  [ "$out" = "wrote $pack ($(wc -c < "$pack" | tr -d ' ') bytes)" ] \
    || { printf '  line: %s\n' "$out"; return 1; }
  case $(cat "$pack") in *'## quest 3 of 3: third quest'*) ;; *)
    printf '  pack missing quest 3\n'; return 1 ;; esac
  return 0
}

case_sprint_copy_small() {
  local out rc
  export STUB_CLIP="$tmp/clip.md"; rm -f "$STUB_CLIP"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-copy "$sprint" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  [ "$out" = "copied $pack ($(wc -c < "$pack" | tr -d ' ') bytes)" ] \
    || { printf '  line: %s\n' "$out"; return 1; }
  cmp -s "$STUB_CLIP" "$pack" || { printf '  clip is not the pack\n'; return 1; }
  return 0
}

case_sprint_copy_index() {
  local big l out rc lpack
  big=$(printf 'y%.0s' $(seq 1 5000))
  l="$tmp/large.sprint.json"
  lpack="$HOME/.local/state/nexuslink/packs/s_b2c3d4e5.md"
  { printf '{"id":"s_b2c3d4e5","name":"large","goal":"g","target":"devin","created":1,"lead":"l","quests":['
    for q in 1 2 3; do
      [ "$q" -gt 1 ] && printf ','
      printf '{"id":"t_L%s","title":"lq%s","priority":"P1","priority_rank":1,"workspace":"/w","branch":"b","acceptance":"%s","jobPath":"/L%s"}' \
        "$q" "$q" "$big" "$q"
    done
    printf ']}'
  } > "$l"
  export STUB_CLIP="$tmp/clip.md"; rm -f "$STUB_CLIP" "$lpack"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-copy "$l" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  [ "$out" = "copied index, package at $lpack" ] || { printf '  line: %s\n' "$out"; return 1; }
  [ "$(wc -c < "$lpack" | tr -d ' ')" -gt 12000 ] || { printf '  pack under cap\n'; return 1; }
  [ "$(wc -c < "$STUB_CLIP" | tr -d ' ')" -lt 12000 ] || { printf '  index not short\n'; return 1; }
  for want in 'sprint s_b2c3d4e5' '1. t_L1' '2. t_L2' '3. t_L3' "$lpack"; do
    grep -qF "$want" "$STUB_CLIP" || { printf '  index missing: %s\n' "$want"; return 1; }
  done
  return 0
}

case_sprint_copy_noclip() {
  local out rc
  rm -f "$pack"
  out=$(PATH="$tmp/noclip" "$jp" sprint-copy "$sprint" 2>&1); rc=$?
  [ "$rc" -eq 4 ] || { printf '  exit %s, wanted 4: %s\n' "$rc" "$out"; return 1; }
  [ -s "$pack" ] || { printf '  pack not written before exit 4\n'; return 1; }
  case $out in *"$pack"*) ;; *) printf '  line names no path: %s\n' "$out"; return 1 ;; esac
  return 0
}

case_sprint_open_devin() {
  local out rc
  set_flag 0 false
  rm -f "$tmp/argv" "$pack"; export STUB_ARGV="$tmp/argv"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-open devin "$sprint" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line: %s\n' "$out"; return 1; }
  [ -s "$pack" ] || { printf '  pack not written\n'; return 1; }
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -s "$tmp/argv" ] && break; sleep 0.1
  done
  [ -s "$tmp/argv" ] || { printf '  stub never ran\n'; return 1; }
  grep -qx 'arg=--prompt-file' "$tmp/argv" || { printf '  no --prompt-file\n'; return 1; }
  grep -qx "arg=$pack" "$tmp/argv" || { printf '  pack not passed\n'; return 1; }
  grep -qx 'arg=-p' "$tmp/argv" || { printf '  no -p\n'; return 1; }
  grep -qx "cwd=$ws1" "$tmp/argv" || { printf '  cwd not first quest workspace\n'; return 1; }
  return 0
}

case_sprint_open_hermes() {
  local out rc
  set_flag 0 false
  rm -f "$tmp/argv"; export STUB_ARGV="$tmp/argv"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-open hermes "$sprint" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -s "$tmp/argv" ] && break; sleep 0.1
  done
  [ -s "$tmp/argv" ] || { printf '  stub never ran\n'; return 1; }
  grep -qx 'arg=chat' "$tmp/argv" || { printf '  no chat\n'; return 1; }
  grep -qx 'arg=--query-file' "$tmp/argv" || { printf '  no --query-file\n'; return 1; }
  grep -qx "arg=$pack" "$tmp/argv" || { printf '  pack not passed\n'; return 1; }
  grep -qx "cwd=$ws1" "$tmp/argv" || { printf '  wrong cwd\n'; return 1; }
  return 0
}

case_sprint_open_hermes_mac() {
  local out rc
  # Off Darwin the target refuses before the write: a fake uname on a
  # prepended PATH answers Linux, and the stub hermes must never run.
  mkdir -p "$tmp/nomac"
  printf '#!/bin/sh\necho Linux\n' > "$tmp/nomac/uname"
  chmod +x "$tmp/nomac/uname"
  set_flag 0 false
  rm -f "$tmp/argv" "$pack"; export STUB_ARGV="$tmp/argv"
  out=$(PATH="$tmp/nomac:$tmp/bin:$PATH" "$jp" sprint-open hermes-mac "$sprint" 2>&1); rc=$?
  [ "$rc" -eq 5 ] || { printf '  exit %s, wanted 5: %s\n' "$rc" "$out"; return 1; }
  [ "$out" = "job-pack: hermes-mac target needs this deck to run on the Mac" ] \
    || { printf '  line: %s\n' "$out"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line\n'; return 1; }
  sleep 0.3
  [ ! -s "$tmp/argv" ] || { printf '  stub ran anyway\n'; return 1; }
  [ ! -e "$pack" ] || { printf '  pack written under a refused target\n'; return 1; }
  # On Darwin it is the hermes launch, same flags, same workspace.
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-open hermes-mac "$sprint" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -s "$tmp/argv" ] && break; sleep 0.1
  done
  [ -s "$tmp/argv" ] || { printf '  stub never ran\n'; return 1; }
  grep -qx 'arg=chat' "$tmp/argv" || { printf '  no chat\n'; return 1; }
  grep -qx 'arg=--query-file' "$tmp/argv" || { printf '  no --query-file\n'; return 1; }
  grep -qx "cwd=$ws1" "$tmp/argv" || { printf '  wrong cwd\n'; return 1; }
  return 0
}

case_sprint_open_nowork() {
  local nw out rc nwpack
  nw="$tmp/nowork.sprint.json"
  nwpack="$HOME/.local/state/nexuslink/packs/s_c3d4e5f6.md"
  cat > "$nw" <<JSON
{"id":"s_c3d4e5f6","name":"nw","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_nw","title":"t","priority":"P1","priority_rank":1,
 "workspace":"$tmp/absent-ws","branch":"b","acceptance":"a","jobPath":"/j"},
 {"id":"t_nw2","title":"t2","priority":"P2","priority_rank":2,"workspace":"$ws2",
 "branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  set_flag 0 false
  rm -f "$tmp/argv" "$nwpack"; export STUB_ARGV="$tmp/argv"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-open devin "$nw" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 5 ] || { printf '  exit %s, wanted 5\n' "$rc"; return 1; }
  sleep 0.3
  [ ! -s "$tmp/argv" ] || { printf '  stub ran anyway\n'; return 1; }
  [ ! -e "$nwpack" ] || { printf '  pack written before the workspace check\n'; return 1; }
  return 0
}

case_sprint_file() {
  local out rc prios
  export STUB_HERMES="$tmp/hermes.log"; rm -f "$STUB_HERMES"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-file "$sprint" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  [ "$(grep -c '^---$' "$STUB_HERMES")" -eq 3 ] || { printf '  not 3 calls\n'; return 1; }
  for want in k_card_1 k_card_2 k_card_3; do
    case $out in *"$want"*) ;; *) printf '  id not echoed: %s\n' "$want"; return 1 ;; esac
  done
  [ "$(printf '%s\n' "$out" | tail -n 1)" = "created 3 of 3 cards" ] \
    || { printf '  no count line: %s\n' "$out"; return 1; }
  [ "$(grep -c '^arg=kanban$' "$STUB_HERMES")" -eq 3 ] || { printf '  not kanban create\n'; return 1; }
  prios=$(awk '$0 == "arg=--priority" { getline; sub(/^arg=/, ""); print }' "$STUB_HERMES")
  [ "$prios" = "4
3
1" ] || { printf '  priorities wrong: %s\n' "$prios"; return 1; }
  [ "$(grep -c '^arg=ops-lead$' "$STUB_HERMES")" -eq 3 ] || { printf '  assignee wrong\n'; return 1; }
  grep -qF 'arg=first quest' "$STUB_HERMES" || { printf '  title missing\n'; return 1; }
  [ "$(grep -c '^arg=--body-file$' "$STUB_HERMES")" -eq 3 ] \
    || { printf '  body not via --body-file\n'; return 1; }
  grep -qF 'body=sprint Sprint HUD 2026-10-30 (s_1a2b3c4d) quest 1 of 3' "$STUB_HERMES" \
    || { printf '  body misses order\n'; return 1; }
  grep -qF "$tmp/t_q1aaaa.job.json" "$STUB_HERMES" || { printf '  body misses jobPath\n'; return 1; }
  grep -qx 'arg=--json' "$STUB_HERMES" && { printf '  --json passed\n'; return 1; }
  return 0
}

case_sprint_file_nohermes() {
  local out rc
  rm -f "$STUB_HERMES"
  out=$(PATH="$tmp/noclip" "$jp" sprint-file "$sprint" 2>&1); rc=$?
  [ "$rc" -eq 5 ] || { printf '  exit %s, wanted 5: %s\n' "$rc" "$out"; return 1; }
  [ ! -e "${STUB_HERMES:-$tmp/none}" ] || { printf '  stub ran anyway\n'; return 1; }
  return 0
}

case_sprint_game_fresh() {
  local out err rc
  set_flag 0 true
  rm -f "$tmp/argv" "$pack"; export STUB_ARGV="$tmp/argv"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-open devin "$sprint" 2>"$tmp/err"); rc=$?
  err=$(cat "$tmp/err")
  [ "$rc" -eq 3 ] || { printf '  exit %s, wanted 3\n' "$rc"; return 1; }
  [ -z "$out" ] || { printf '  stdout not empty: %s\n' "$out"; return 1; }
  case $err in *"holds DP-2"*) ;; *) printf '  no refusal line: %s\n' "$err"; return 1 ;; esac
  sleep 0.3
  [ ! -s "$tmp/argv" ] || { printf '  launched anyway\n'; return 1; }
  [ ! -e "$pack" ] || { printf '  pack written under a fresh flag\n'; return 1; }
  return 0
}

case_sprint_game_stale() {
  local out rc
  set_flag 400 true
  rm -f "$tmp/argv"; export STUB_ARGV="$tmp/argv"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-open devin "$sprint" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  stale flag refused: exit %s\n' "$rc"; return 1; }
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -s "$tmp/argv" ] && break; sleep 0.1
  done
  [ -s "$tmp/argv" ] || { printf '  stub never ran\n'; return 1; }
  return 0
}

# --- repair cases (PK-R) --------------------------------------------------

# A sprint json whose event ts carries the arithmetic-subscript payload; the
# canary path goes in expanded so the command substitution would land in tmp.
inj_sprint() { # $1 file, $2 canary path
  cat > "$1" <<JSON
{"id":"s_aaaa0000","name":"inj","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_i1","title":"t","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"a","jobPath":"/j",
 "events":[{"ts":"now[\$(touch $2)]","kind":"k","text":"e"}]}]}
JSON
}

case_canary_build() {
  local c="$tmp/canary_build" j="$tmp/inj.job.json"
  rm -f "$c"
  printf '%s' "{\"id\":\"t_inj\",\"title\":\"t\",\"age_s\":5,\"events\":[{\"ts\":\"now[\$(touch $c)]\",\"kind\":\"k\",\"text\":\"e\"}]}" > "$j"
  "$jp" build "$j" >/dev/null 2>&1 || { printf '  build failed\n'; return 1; }
  [ ! -e "$c" ] || { printf '  canary landed\n'; return 1; }
  return 0
}

case_canary_sprint() {
  local c="$tmp/canary_sprint" s="$tmp/inj.sprint.json"
  rm -f "$c"; inj_sprint "$s" "$c"
  "$jp" sprint "$s" >/dev/null 2>&1 || { printf '  sprint failed\n'; return 1; }
  [ ! -e "$c" ] || { printf '  canary landed\n'; return 1; }
  return 0
}

case_canary_write() {
  local c="$tmp/canary_write" s="$tmp/injw.sprint.json" ip
  rm -f "$c"; inj_sprint "$s" "$c"
  ip="$HOME/.local/state/nexuslink/packs/s_aaaa0000.md"
  "$jp" sprint-write "$s" >/dev/null 2>&1 || { printf '  sprint-write failed\n'; return 1; }
  [ ! -e "$c" ] || { printf '  canary landed\n'; return 1; }
  [ -s "$ip" ] || { printf '  pack not written\n'; return 1; }
  return 0
}

case_sprint_file_scrub() {
  local s="$tmp/filescrub.sprint.json" out rc bad
  cat > "$s" <<'JSON'
{"id":"s_a1b2c3d4","name":"sprint api_key: abcdef123456 tail","goal":"g","target":"devin",
 "created":1,"lead":"ops-lead",
 "quests":[{"id":"t_f1","title":"card sk-QQQQQQQQQ","priority":"P2","priority_rank":2,
 "workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j/sk-LIVEKEY9"}]}
JSON
  export STUB_HERMES="$tmp/hermes.log"; rm -f "$STUB_HERMES"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-file "$s" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  for bad in 'sk-QQQQQQQQQ' 'abcdef123456' 'sk-LIVEKEY9'; do
    grep -qF "$bad" "$STUB_HERMES" && { printf '  secret in argv: %s\n' "$bad"; return 1; }
  done
  grep -qF 'arg=card [redacted]' "$STUB_HERMES" || { printf '  title not scrubbed\n'; return 1; }
  grep -qF 'api_key=[redacted]' "$STUB_HERMES" || { printf '  name not scrubbed in body\n'; return 1; }
  return 0
}

case_accept_cap() {
  local big c out rc blk maxl
  big=$(printf 'x%.0s' $(seq 1 20000))
  c="$tmp/accap.sprint.json"
  cat > "$c" <<JSON
{"id":"s_b0c1d2e3","name":"accap","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_a1","title":"big","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"$big","jobPath":"/cap/a1.job.json"}]}
JSON
  out=$("$jp" sprint "$c" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  blk=$(printf '%s\n' "$out" | awk '/^## acceptance/{f=1} /^## quest 1/{f=0} f')
  case $blk in *'section truncated at 6000 chars, full job json: /cap/a1.job.json'*) ;; *)
    printf '  header cap lacks the truncation pointer\n'; return 1 ;; esac
  maxl=$(printf '%s\n' "$blk" | awk '{if (length($0) > m) m = length($0)} END {print m + 0}')
  [ "$maxl" -lt 6100 ] || { printf '  header line over cap: %s\n' "$maxl"; return 1; }
  return 0
}

case_index_cap() {
  local long l out rc lpack maxl qlines q
  long=$(printf 'y%.0s' $(seq 1 2000))
  l="$tmp/forty.sprint.json"
  lpack="$HOME/.local/state/nexuslink/packs/s_d1e2f3a4.md"
  { printf '{"id":"s_d1e2f3a4","name":"%s","goal":"%s","target":"devin","created":1,"lead":"l","quests":[' "$long" "$long"
    q=0
    while [ "$q" -lt 40 ]; do
      [ "$q" -gt 0 ] && printf ','
      printf '{"id":"t_I%02d","title":"%s","priority":"P1","priority_rank":1,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"}' \
        "$q" "$long"
      q=$((q + 1))
    done
    printf ']}'
  } > "$l"
  export STUB_CLIP="$tmp/clip.md"; rm -f "$STUB_CLIP" "$lpack"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-copy "$l" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  [ "$out" = "copied index, package at $lpack" ] || { printf '  line: %s\n' "$out"; return 1; }
  [ "$(wc -c < "$STUB_CLIP" | tr -d ' ')" -lt 12000 ] || { printf '  index over 12000\n'; return 1; }
  qlines=$(grep -cE '^[0-9]+\. ' "$STUB_CLIP")
  [ "$qlines" -le 40 ] || { printf '  more than 40 quest lines: %s\n' "$qlines"; return 1; }
  maxl=$(awk '{if (length($0) > m) m = length($0)} END {print m + 0}' "$STUB_CLIP")
  [ "$maxl" -le 200 ] || { printf '  index line over 160 plus marker: %s\n' "$maxl"; return 1; }
  grep -qF 'clipped from' "$STUB_CLIP" || { printf '  clipping not stated\n'; return 1; }
  return 0
}

case_bad_lead() {
  local f="$tmp/badlead.sprint.json" out rc
  cat > "$f" <<'JSON'
{"id":"s_e1f2a3b4","name":"bl","goal":"g","target":"devin","created":1,"lead":"--json",
 "quests":[{"id":"t_l1","title":"t","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  bad_check "$f" 'lead' || return 1
  export STUB_HERMES="$tmp/hermes.log"; rm -f "$STUB_HERMES"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-file "$f" 2>&1); rc=$?
  [ "$rc" -eq 2 ] || { printf '  sprint-file exit %s, wanted 2\n' "$rc"; return 1; }
  [ ! -e "$STUB_HERMES" ] || { printf '  hermes ran under a bad lead\n'; return 1; }
  return 0
}

case_scrub_wide() {
  local s="$tmp/wide.sprint.json" out rc bad want
  cat > "$s" <<'JSON'
{"id":"s_f0e1d2c3","name":"w","target":"devin","created":1,"lead":"l",
 "goal":"password: hunter2 api_key: abcdef123456 sk-short12 sk-learn stays",
 "quests":[{"id":"t_w1","title":"t","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  out=$("$jp" sprint "$s" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  for bad in 'hunter2' 'abcdef123456' 'sk-short12'; do
    case $out in *"$bad"*) printf '  secret survived: %s\n' "$bad"; return 1 ;; esac
  done
  for want in 'password=[redacted]' 'api_key=[redacted]' 'sk-learn stays'; do
    case $out in *"$want"*) ;; *) printf '  missing: %s\n' "$want"; return 1 ;; esac
  done
  return 0
}

case_ctrl_reject() {
  local t="$tmp/tab.sprint.json" n="$tmp/nl.sprint.json"
  printf '%s' '{"id":"s_c1d2e3f4","name":"t","goal":"g","target":"devin","created":1,"lead":"l","quests":[{"id":"t_t1","title":"x	y","priority":"P1","priority_rank":1,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"}]}' > "$t"
  bad_check "$t" 'title' || return 1
  printf '%s' '{"id":"s_c1d2e3f4","name":"t","goal":"g","target":"devin","created":1,"lead":"l","quests":[{"id":"t_n1","title":"x
id	s_ffffffff","priority":"P1","priority_rank":1,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"}]}' > "$n"
  bad_check "$n" 'title' || return 1
  [ ! -e "$HOME/.local/state/nexuslink/packs/s_ffffffff.md" ] \
    || { printf '  smuggled id wrote a pack\n'; return 1; }
  return 0
}

case_dup_id() {
  local f="$tmp/dup.sprint.json"
  cat > "$f" <<'JSON'
{"id":"s_d2e3f4a5","name":"d","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_dup","title":"a","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"a","jobPath":"/j"},
 {"id":"t_dup","title":"b","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  bad_check "$f" 't_dup'
}

case_rank_clamp() {
  local r="$tmp/rank.sprint.json" out rc prios
  cat > "$r" <<'JSON'
{"id":"s_e4f5a6b7","name":"r","goal":"g","target":"devin","created":1,"lead":"lead",
 "quests":[
 {"id":"t_r0","title":"r0","priority":"P1","priority_rank":0,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"},
 {"id":"t_r9","title":"r9","priority":"P1","priority_rank":9,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"},
 {"id":"t_ra","title":"ra","priority":"P3","priority_rank":"abc","workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"},
 {"id":"t_rm","title":"rm","priority":"P2","workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  export STUB_HERMES="$tmp/hermes.log"; rm -f "$STUB_HERMES"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-file "$r" 2>"$tmp/err"); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$(cat "$tmp/err")"; return 1; }
  prios=$(awk '$0 == "arg=--priority" { getline; sub(/^arg=/, ""); print }' "$STUB_HERMES")
  [ "$prios" = "1
1
2
3" ] || { printf '  priorities wrong: %s\n' "$prios"; return 1; }
  return 0
}

case_tmp_safe() {
  local packs="$HOME/.local/state/nexuslink/packs" evil="$tmp/evil" out rc leftovers
  rm -rf "$packs"; mkdir -p "$packs"
  printf 'EVIL\n' > "$evil"
  ln -s "$evil" "$packs/sentinel"
  out=$("$jp" sprint-write "$sprint" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$out"; return 1; }
  { [ -L "$packs/sentinel" ] && [ "$(cat "$evil")" = "EVIL" ]; } \
    || { printf '  temp handling touched the planted symlink\n'; return 1; }
  leftovers=$(find "$packs" -type f -name '*.tmp.*')
  [ -z "$leftovers" ] || { printf '  temp left: %s\n' "$leftovers"; return 1; }
  [ -s "$pack" ] || { printf '  pack missing\n'; return 1; }
  return 0
}

# --- repair cases (PK-R2) -------------------------------------------------

# The stub mirrors the real CLI: --title is not a flag, so a --title argv
# must die with exit 1 and a usage line even before the card log opens.
case_file_title_rejected() {
  local out rc
  rm -f "$tmp/title.log"
  out=$(PATH="$tmp/bin:$PATH" STUB_HERMES="$tmp/title.log" \
    hermes kanban create --title x 2>&1); rc=$?
  [ "$rc" -eq 1 ] || { printf '  stub exit %s, wanted 1\n' "$rc"; return 1; }
  case $out in *usage*) ;; *) printf '  no usage line: %s\n' "$out"; return 1 ;; esac
  case $out in *'unrecognized arguments: --title'*) ;; *)
    printf '  no reason line: %s\n' "$out"; return 1 ;; esac
  return 0
}

# A failed create stops the run: no retry, the rest of the sprint is not
# attempted, the count line says what the board really got, exit 5.
case_file_partial() {
  local out rc err first last
  export STUB_HERMES="$tmp/hermes.log"; rm -f "$STUB_HERMES"
  out=$(PATH="$tmp/bin:$PATH" STUB_FAIL_AT=2 "$jp" sprint-file "$sprint" 2>"$tmp/err"); rc=$?
  err=$(cat "$tmp/err")
  [ "$rc" -eq 5 ] || { printf '  exit %s, wanted 5: %s\n' "$rc" "$err"; return 1; }
  # the real shape, mirrored from the QML suite: a per-card Created line
  # precedes the count, so a first-line read shows the card, never the count
  first=$(printf '%s\n' "$out" | head -n 1)
  [ "$first" = "Created k_card_1  (todo, assignee=default)" ] \
    || { printf '  first line: %s\n' "$first"; return 1; }
  last=$(printf '%s\n' "$out" | tail -n 1)
  [ "$last" = "created 1 of 3 cards" ] || { printf '  last line: %s\n' "$last"; return 1; }
  case $err in *'kanban create failed for t_q2bbbb'*) ;; *)
    printf '  failure names no quest: %s\n' "$err"; return 1 ;; esac
  [ "$(grep -c '^---$' "$STUB_HERMES")" -eq 2 ] \
    || { printf '  run did not stop at the failure\n'; return 1; }
  return 0
}

case_scrub_ghpat() {
  local s="$tmp/ghpat.sprint.json" out rc
  cat > "$s" <<'JSON'
{"id":"s_a9b8c7d6","name":"gp","goal":"key github_pat_11ABCDEFGHIJKLMNOPQRST_uvwxyz0123456789 tail and github_patient stays","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_g1","title":"t","priority":"P1","priority_rank":1,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  out=$("$jp" sprint "$s" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  case $out in *'github_pat_11ABC'*) printf '  pat survived\n'; return 1 ;; esac
  case $out in *'key [redacted] tail and github_patient stays'*) ;; *)
    printf '  redaction or neighbour missing\n'; return 1 ;; esac
  return 0
}

case_scrub_xoxb() {
  local s="$tmp/xoxb.sprint.json" out rc
  cat > "$s" <<'JSON'
{"id":"s_b9a8c7d6","name":"xb","goal":"key xoxb-1234567890-abcdefghijkl tail and xox-abc stays","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_x1","title":"t","priority":"P1","priority_rank":1,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  out=$("$jp" sprint "$s" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  case $out in *'xoxb-1234567890'*) printf '  token survived\n'; return 1 ;; esac
  case $out in *'key [redacted] tail and xox-abc stays'*) ;; *)
    printf '  redaction or neighbour missing\n'; return 1 ;; esac
  return 0
}

case_scrub_aiza() {
  local s="$tmp/aiza.sprint.json" out rc
  cat > "$s" <<'JSON'
{"id":"s_c9b8a7d6","name":"az","goal":"key AIzaSyD4iE2xVSpkLvkRlawKl-mN43pci tail and AIza12345 stays","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_a1","title":"t","priority":"P1","priority_rank":1,"workspace":"/w","branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  out=$("$jp" sprint "$s" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  case $out in *'AIzaSyD4iE2xVSpk'*) printf '  key survived\n'; return 1 ;; esac
  case $out in *'key [redacted] tail and AIza12345 stays'*) ;; *)
    printf '  redaction or neighbour missing\n'; return 1 ;; esac
  return 0
}

# A directory at the pack path must stop the write: mv would put the temp
# inside it and still print "wrote".
case_write_target_dir() {
  local packs="$HOME/.local/state/nexuslink/packs" out rc
  rm -rf "$packs"; mkdir -p "$pack"
  out=$("$jp" sprint-write "$sprint" 2>&1); rc=$?
  [ "$rc" -eq 2 ] || { printf '  exit %s, wanted 2: %s\n' "$rc" "$out"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line: %s\n' "$out"; return 1; }
  [ -d "$pack" ] || { printf '  target directory gone\n'; return 1; }
  [ -z "$(ls -A "$pack")" ] || { printf '  package moved into the directory\n'; return 1; }
  rm -rf "$pack"
  return 0
}

# A single line over the cap keeps its head instead of dropping the whole
# line, and the marker says where it was cut.
case_trunc_clip() {
  local big c out rc xcount
  big=$(printf 'x%.0s' $(seq 1 20000))
  c="$tmp/clip.sprint.json"
  cat > "$c" <<JSON
{"id":"s_c4d5e6f7","name":"clip","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_clip","title":"big","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"$big","jobPath":"/clip/t_clip.job.json"}]}
JSON
  out=$("$jp" sprint "$c" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  case $out in *'... (clipped at 6000)'*) ;; *) printf '  no clip marker\n'; return 1 ;; esac
  case $out in *'full job json: /clip/t_clip.job.json'*) ;; *)
    printf '  no pointer\n'; return 1 ;; esac
  xcount=$(printf '%s' "$out" | tr -cd 'x' | wc -c | tr -d ' ')
  [ "$xcount" -gt 1000 ] || { printf '  head not kept: %s x\n' "$xcount"; return 1; }
  [ "$xcount" -lt 13000 ] || { printf '  not clipped: %s x\n' "$xcount"; return 1; }
  return 0
}

# An empty jobPath must not leave the pointer empty: it says 'not named'.
case_trunc_nonamed() {
  local big c out rc
  big=$(printf 'x%.0s' $(seq 1 20000))
  c="$tmp/nonamed.sprint.json"
  cat > "$c" <<JSON
{"id":"s_d4e5f6a7","name":"nn","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_nn","title":"big","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"$big"}]}
JSON
  out=$("$jp" sprint "$c" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  case $out in *'full job json: not named'*) ;; *)
    printf '  no not-named pointer\n'; return 1 ;; esac
  printf '%s\n' "$out" | grep -qE 'full job json:[[:space:]]*$' \
    && { printf '  empty pointer survived\n'; return 1; }
  return 0
}

# A first quest with no workspace in the feed says what happened, exits 5,
# writes nothing and launches nothing.
case_sprint_open_noworkfeed() {
  local f out rc fpack
  f="$tmp/nows.sprint.json"
  fpack="$HOME/.local/state/nexuslink/packs/s_d4e5f6a8.md"
  cat > "$f" <<JSON
{"id":"s_d4e5f6a8","name":"nows","goal":"g","target":"devin","created":1,"lead":"l",
 "quests":[{"id":"t_nows","title":"t","priority":"P1","priority_rank":1,
 "branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  set_flag 0 false
  rm -f "$tmp/argv" "$fpack"; export STUB_ARGV="$tmp/argv"
  out=$(PATH="$tmp/bin:$PATH" "$jp" sprint-open devin "$f" 2>&1); rc=$?
  [ "$rc" -eq 5 ] || { printf '  exit %s, wanted 5\n' "$rc"; return 1; }
  case $out in *'first quest has no workspace in the feed: t_nows'*) ;; *)
    printf '  no reason line: %s\n' "$out"; return 1 ;; esac
  sleep 0.3
  [ ! -s "$tmp/argv" ] || { printf '  stub ran anyway\n'; return 1; }
  [ ! -e "$fpack" ] || { printf '  pack written anyway\n'; return 1; }
  return 0
}

case_bad_target() {
  local f="$tmp/badtarget.sprint.json"
  cat > "$f" <<'JSON'
{"id":"s_f1a2b3c4","name":"bt","goal":"g","target":"--yolo","created":1,"lead":"l",
 "quests":[{"id":"t_bt","title":"t","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  bad_check "$f" 'target'
}

case_target_default() {
  local f="$tmp/notarget.sprint.json" out rc
  cat > "$f" <<'JSON'
{"id":"s_a5b6c7d8","name":"dt","goal":"g","created":1,"lead":"l",
 "quests":[{"id":"t_dt","title":"t","priority":"P1","priority_rank":1,"workspace":"/w",
 "branch":"b","acceptance":"a","jobPath":"/j"}]}
JSON
  out=$("$jp" sprint "$f" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s\n' "$rc"; return 1; }
  case $out in *'target devin'*) ;; *) printf '  no devin default: %s\n' "$out"; return 1 ;; esac
  return 0
}

check "build: title, workspace, branch, acceptance, commits, under 1200 words" case_build
check "build: missing job json exits 2 with one line" case_missing_job
check "open: fresh gaming flag exits 3 and names the class" case_game_fresh
check "open: 400 s old flag does not refuse" case_game_stale
check "copy: stub wl-copy gets the pack, exit 0, one line" case_copy
check "open: stub devin gets --prompt-file and -p in the workspace, no block" case_open_devin
check "sprint: 3 quest package, order preserved, ICM headings, one section each" case_sprint_build
check "sprint: hostile title lands verbatim, nothing executes" case_sprint_hostile
check "sprint: bad sprint id exits 2 naming the field, nothing written" case_sprint_bad_id
check "sprint: quest id with a slash exits 2, nothing written" case_sprint_quest_slash
check "sprint: quest id over 64 chars exits 2, nothing written" case_sprint_quest_long
check "sprint: zero quests exits 2, nothing written" case_sprint_zero
check "sprint: 41 quests exits 2, nothing written" case_sprint_fortyone
check "sprint: secrets come out [redacted], surrounding words survive" case_sprint_secrets
check "sprint: 20000 char acceptance truncates at 6000, next section complete" case_sprint_cap
check "sprint-write: lands under packs/<id>.md with the wrote line" case_sprint_write
check "sprint-copy: under 12000 the stub gets the whole package" case_sprint_copy_small
check "sprint-copy: over 12000 the stub gets a short index naming the file" case_sprint_copy_index
check "sprint-copy: no clipboard exits 4 after the file is written" case_sprint_copy_noclip
check "sprint-open: stub devin gets --prompt-file and -p in quest 1 workspace" case_sprint_open_devin
check "sprint-open: stub hermes gets chat --query-file in quest 1 workspace" case_sprint_open_hermes
check "sprint-open hermes-mac: refuses off Darwin, launches on Darwin" case_sprint_open_hermes_mac
check "sprint-open: missing workspace exits 5, stub never runs, no pack" case_sprint_open_nowork
check "sprint-file: one kanban create per quest, argv form, priorities mapped" case_sprint_file
check "sprint-file: missing hermes exits 5, no calls" case_sprint_file_nohermes
check "sprint-open: fresh gaming flag exits 3, nothing launched, no pack" case_sprint_game_fresh
check "sprint-open: 400 s old flag does not refuse" case_sprint_game_stale
check "build: hostile ts runs no command, canary absent" case_canary_build
check "sprint: hostile ts runs no command, canary absent" case_canary_sprint
check "sprint-write: hostile ts runs no command, canary absent" case_canary_write
check "sprint-file: title, name and jobPath take the scrub pass" case_sprint_file_scrub
check "sprint: acceptance header line caps at 6000 with the pointer" case_accept_cap
check "sprint-copy: index caps at 40 lines of 160 chars, clipping stated" case_index_cap
check "sprint: flag-shaped lead exits 2 naming lead, hermes never runs" case_bad_lead
check "sprint: colon secrets and short keys redact, sk-learn survives" case_scrub_wide
check "sprint: raw tab or newline in a string exits 2 naming the field" case_ctrl_reject
check "sprint: duplicate quest id exits 2 naming the id" case_dup_id
check "sprint-file: priority_rank 0, 9, abc and missing clamp to 1..4" case_rank_clamp
check "sprint-write: mktemp temp, planted symlink untouched, no residue" case_tmp_safe
check "sprint-file: stub mirrors the real CLI and rejects a --title argv" case_file_title_rejected
check "sprint-file: second create fails, run stops, created 1 of 3, exit 5" case_file_partial
check "sprint: github_pat_ token redacts, github_patient survives" case_scrub_ghpat
check "sprint: xoxb- token redacts, xox- survives" case_scrub_xoxb
check "sprint: AIza key redacts, short AIza survives" case_scrub_aiza
check "sprint-write: directory at target exits 2, nothing moved inside" case_write_target_dir
check "sprint: 20000 char line clips keeping its head with the marker" case_trunc_clip
check "sprint: empty jobPath pointer says not named" case_trunc_nonamed
check "sprint-open: first quest without workspace exits 5 naming the id" case_sprint_open_noworkfeed
check "sprint: flag-shaped target exits 2 naming target" case_bad_target
check "sprint: absent target defaults to devin" case_target_default

printf '%s: %s ok, %s failed\n' "$([ "$bad" -eq 0 ] && printf PASS || printf FAIL)" "$pass" "$bad"
[ "$bad" -eq 0 ] || exit 1
exit 0
