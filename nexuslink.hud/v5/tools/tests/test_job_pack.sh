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
chmod +x "$tmp/bin/devin" "$tmp/bin/wl-copy"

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

check "build: title, workspace, branch, acceptance, commits, under 1200 words" case_build
check "build: missing job json exits 2 with one line" case_missing_job
check "open: fresh gaming flag exits 3 and names the class" case_game_fresh
check "open: 400 s old flag does not refuse" case_game_stale
check "copy: stub wl-copy gets the pack, exit 0, one line" case_copy
check "open: stub devin gets --prompt-file and -p in the workspace, no block" case_open_devin

printf '%s: %s ok, %s failed\n' "$([ "$bad" -eq 0 ] && printf PASS || printf FAIL)" "$pass" "$bad"
[ "$bad" -eq 0 ] || exit 1
exit 0
