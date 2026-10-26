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

# A Mac pack: the card runs on the Mac, this box is the Linux deck that opened
# the copy. host says Mac, origin_path says where the code really lives.
macmap="$HOME/NEXUS_AI_CENTER/04_PROJECTS/HUD"
mkdir -p "$macmap"
macjob="$tmp/t_73c2dc9f-mac.job.json"
cat > "$macjob" <<JSON
{ "id": "t_73c2dc9f", "title": "MACJOB: the buttons open a card that runs on the Mac",
  "state": "running", "host": "Mac", "age_s": 300,
  "sub": "started 5m ago", "next": "",
  "workspace": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD",
  "origin_path": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD",
  "branch": "ws/v5-s10-macjob-pack",
  "events": [ {"ts": $((now - 120)), "kind": "heartbeat", "text": "pack written for a far row"} ],
  "commits": [ {"sha": "af5b9b2", "subject": "feeds: --host both merges again on Linux"} ],
  "acceptance": "branch + sha, tests green, live proof",
  "files": ["nexuslink.hud/v5/tools/job-pack"],
  "jobPath": "$macjob" }
JSON

# Written with a title full of shell metacharacters and a newline: none of it
# may reach an argv, and the newline may not break the pack's shape.
eviljob="$tmp/t_0badf00d.job.json"
cat > "$eviljob" <<JSON
{ "id": "t_0badf00d", "title": "evil \"quoted\" \$(touch $tmp/PWNED) \`id\` ; rm -rf / {brace} \\n second line",
  "state": "running", "host": "Mac", "age_s": 60,
  "sub": "started 1m ago", "next": "",
  "workspace": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD",
  "origin_path": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD",
  "branch": "main", "events": [], "commits": [], "acceptance": "none",
  "files": [], "jobPath": "$eviljob" }
JSON

# ssh and scp stubs: record the argv they were handed, run nothing.
cat > "$tmp/bin/ssh" <<'SH'
#!/usr/bin/env bash
{ printf 'ssh'; printf ' [%s]' "$@"; printf '\n'; } >> "$STUB_SSH"
exit "${STUB_SSH_RC:-0}"
SH
cat > "$tmp/bin/scp" <<'SH'
#!/usr/bin/env bash
{ printf 'scp'; printf ' [%s]' "$@"; printf '\n'; } >> "$STUB_SCP"
SH
cat > "$tmp/bin/hermes" <<'SH'
#!/usr/bin/env bash
{ printf 'arg=%s\n' "$@"; printf 'cwd=%s\n' "$PWD"; } > "$STUB_HERMES"
SH
chmod +x "$tmp/bin/ssh" "$tmp/bin/scp" "$tmp/bin/hermes"

case_mac_header() {
  local out rc want pack
  out=$(JOB_PACK_LOCAL_HOST=Linux "$jp" build "$macjob" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  build exited %s: %s\n' "$rc" "$out"; return 1; }
  want="Runs on the Mac (host Mac). Board card t_73c2dc9f. Work folder on the Mac: /Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD. This copy was opened on the Linux box."
  case $out in *"$want"*) ;; *) printf '  header missing, got:\n%s\n' "$(printf '%s' "$out" | head -4)"; return 1 ;; esac
  # at the top means the first line of the package, above the title
  case $(printf '%s' "$out" | head -1) in
    "$want"|"$want Use \`ssh mac\` to reach that folder.") ;;
    *) printf '  header is not the first line: %s\n' "$(printf '%s' "$out" | head -1)"; return 1 ;;
  esac
  case $out in *'ssh mac'*) ;; *) printf '  no ssh mac hint\n'; return 1 ;; esac
  # the package stays under the 6000 char cap the popup's copy is held to
  pack="$tmp/t_73c2dc9f.md"
  "$jp" build "$macjob" > "$pack" 2>/dev/null
  len=$(wc -c < "$pack" | tr -d ' ')
  [ "$len" -lt 6000 ] || { printf '  pack is %s bytes, cap is 6000\n' "$len"; return 1; }
  # a local card's pack says nothing about the Mac
  out=$("$jp" build "$job" 2>&1)
  case $out in *"Runs on the"*) printf '  a local pack grew a far header\n'; return 1 ;; esac
  return 0
}

case_map_existing() {
  local out rc
  out=$("$jp" open hermes "$macjob" --dry-run 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$out"; return 1; }
  case $out in *"cwd=$macmap"*) ;; *) printf '  mapped folder missing: %s\n' "$out"; return 1 ;; esac
  case $out in *"hermes chat --query-file"*) ;; *) printf '  no hermes argv: %s\n' "$out"; return 1 ;; esac
  case $out in *"/Users/marcelspatz"*) printf '  dry-run still prints the Mac path as cwd: %s\n' "$out"; return 1 ;; esac
  return 0
}

case_map_missing() {
  local out rc
  rm -rf "$HOME/NEXUS_AI_CENTER/04_PROJECTS/HUD/.worktrees"
  cat > "$tmp/deep.job.json" <<JSON
{ "id": "t_73c2dc9f", "title": "deep worktree", "state": "running", "host": "Mac",
  "age_s": 60, "sub": "", "next": "",
  "workspace": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD/.worktrees/macjob-pack",
  "origin_path": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD/.worktrees/macjob-pack",
  "branch": "main", "events": [], "commits": [], "acceptance": "", "files": [],
  "jobPath": "$tmp/deep.job.json" }
JSON
  out=$("$jp" open hermes "$tmp/deep.job.json" --dry-run 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$out"; return 1; }
  case $out in *"cwd=$macmap"*) ;; *) printf '  no fallback to the project folder: %s\n' "$out"; return 1 ;; esac
  return 0
}

case_map_none() {
  local out rc lines
  # the stub launcher, so a bug here can never start a real agent
  export STUB_HERMES="$tmp/hermes3.ran"
  rm -f "$STUB_HERMES"
  mv "$HOME/NEXUS_AI_CENTER" "$HOME/NEXUS_AI_CENTER.away"
  out=$(PATH="$tmp/bin:$PATH" "$jp" open hermes "$macjob" 2>&1); rc=$?
  mv "$HOME/NEXUS_AI_CENTER.away" "$HOME/NEXUS_AI_CENTER"
  [ "$rc" -ne 0 ] || { printf '  exit 0 with no folder: %s\n' "$out"; return 1; }
  [ ! -s "$STUB_HERMES" ] || { printf '  launched anyway: %s\n' "$(cat "$STUB_HERMES")"; return 1; }
  lines=$(printf '%s\n' "$out" | grep -c .)
  [ "$lines" -eq 1 ] || { printf '  %s lines, wanted 1: %s\n' "$lines" "$out"; return 1; }
  case $out in *"cwd=$HOME "*) printf '  fell back to the home root: %s\n' "$out"; return 1 ;; esac
  case $out in *"no folder"*) ;; *) printf '  message does not say what is missing: %s\n' "$out"; return 1 ;; esac
  return 0
}

case_mac_dry_run() {
  local out rc
  export STUB_SSH="$tmp/ssh.ran" STUB_SCP="$tmp/scp.ran"
  rm -f "$STUB_SSH" "$STUB_SCP" "$tmp/PWNED"
  out=$(PATH="$tmp/bin:$PATH" "$jp" open mac "$macjob" --dry-run 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$out"; return 1; }
  [ ! -s "$STUB_SSH" ] || { printf '  dry-run ran ssh: %s\n' "$(cat "$STUB_SSH")"; return 1; }
  [ ! -s "$STUB_SCP" ] || { printf '  dry-run ran scp: %s\n' "$(cat "$STUB_SCP")"; return 1; }
  case $out in *"scp -q"*) ;; *) printf '  no scp argv: %s\n' "$out"; return 1 ;; esac
  case $out in *"mac:/tmp/jobpack-t_73c2dc9f.md"*) ;; *) printf '  temp name not derived from the id: %s\n' "$out"; return 1 ;; esac
  case $out in *"hermes -p default chat -c t_73c2dc9f --create-if-missing --query-file /tmp/jobpack-t_73c2dc9f.md"*) ;; *) printf '  no hermes argv: %s\n' "$out"; return 1 ;; esac
  case $out in *"/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD"*) ;; *) printf '  the Mac work folder is not in the argv: %s\n' "$out"; return 1 ;; esac
  return 0
}

case_mac_launch() {
  local out rc
  export STUB_SSH="$tmp/ssh2.ran" STUB_SCP="$tmp/scp2.ran" STUB_SSH_RC=0
  rm -f "$STUB_SSH" "$STUB_SCP" "$tmp/PWNED"
  out=$(PATH="$tmp/bin:$PATH" "$jp" open mac "$eviljob" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { printf '  exit %s: %s\n' "$rc" "$out"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line: %s\n' "$out"; return 1; }
  [ -s "$STUB_SCP" ] || { printf '  scp never ran\n'; return 1; }
  [ -s "$STUB_SSH" ] || { printf '  ssh never ran\n'; return 1; }
  case $(cat "$STUB_SCP") in *"[mac:/tmp/jobpack-t_0badf00d.md]"*) ;; *) printf '  scp target: %s\n' "$(cat "$STUB_SCP")"; return 1 ;; esac
  case $(cat "$STUB_SSH") in *"[-c] [t_0badf00d]"*) ;; *) printf '  the card id is not passed: %s\n' "$(cat "$STUB_SSH")"; return 1 ;; esac
  # the title is text in the pack, never a word on a command line
  case $(cat "$STUB_SSH")$(cat "$STUB_SCP") in
    *"evil"*|*'$(touch'*|*'rm -rf'*) printf '  row text reached an argv: %s\n' "$(cat "$STUB_SSH")"; return 1 ;;
  esac
  [ ! -e "$tmp/PWNED" ] || { printf '  a title was executed\n'; return 1; }
  # a newline in the title is flattened into the pack, it does not split it
  local pack="$tmp/t_0badf00d.md"
  [ "$(grep -c '^job ' "$pack")" -eq 1 ] || { printf '  the newline broke the pack lines\n'; return 1; }
  [ "$(head -1 "$pack" | cut -c1-2)" = "# " ] || { printf '  the title line is not the first line\n'; return 1; }
  return 0
}

case_hostile_id() {
  local out rc bad_id
  bad_id="$tmp/bad.job.json"
  cat > "$bad_id" <<JSON
{ "id": "../../etc/t_evil", "title": "hostile id", "state": "running", "host": "Mac",
  "age_s": 60, "sub": "", "next": "", "workspace": "$ws", "branch": "main",
  "events": [], "commits": [], "acceptance": "", "files": [], "jobPath": "$bad_id" }
JSON
  out=$("$jp" copy "$bad_id" 2>&1); rc=$?
  [ "$rc" -ne 0 ] || { printf '  hostile id accepted: %s\n' "$out"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line: %s\n' "$out"; return 1; }
  [ ! -e "$tmp/../../etc/t_evil.md" ] || { printf '  wrote outside the packs dir: %s\n' "$tmp/../../etc/t_evil.md"; rm -f "$tmp/../../etc/t_evil.md"; return 1; }
  [ ! -e "$tmp/t_evil.md" ] || { printf '  wrote a pack for a hostile id\n'; return 1; }
  # a second hostile id, this time built to run something
  cat > "$bad_id" <<JSON
{ "id": "t_\$(touch $tmp/PWNED)", "title": "hostile id 2", "state": "running", "host": "Mac",
  "age_s": 60, "sub": "", "next": "", "workspace": "$ws", "branch": "main",
  "events": [], "commits": [], "acceptance": "", "files": [], "jobPath": "$bad_id" }
JSON
  out=$("$jp" open mac "$bad_id" 2>&1); rc=$?
  [ "$rc" -ne 0 ] || { printf '  hostile id launched: %s\n' "$out"; return 1; }
  [ ! -e "$tmp/PWNED" ] || { printf '  the id was executed\n'; return 1; }
  return 0
}

case_hostile_origin() {
  local out rc
  export STUB_SSH="$tmp/ssh3.ran" STUB_SCP="$tmp/scp3.ran"
  rm -f "$STUB_SSH" "$STUB_SCP"
  cat > "$tmp/badorigin.job.json" <<JSON
{ "id": "t_0badf00d", "title": "bad origin", "state": "running", "host": "Mac",
  "age_s": 60, "sub": "", "next": "",
  "workspace": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD; rm -rf /",
  "origin_path": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD; rm -rf /",
  "branch": "main", "events": [], "commits": [], "acceptance": "", "files": [],
  "jobPath": "$tmp/badorigin.job.json" }
JSON
  out=$(PATH="$tmp/bin:$PATH" "$jp" open mac "$tmp/badorigin.job.json" 2>&1); rc=$?
  [ "$rc" -ne 0 ] || { printf '  hostile folder accepted: %s\n' "$out"; return 1; }
  [ ! -s "$STUB_SSH" ] || { printf '  ssh ran on a hostile folder: %s\n' "$(cat "$STUB_SSH")"; return 1; }
  [ ! -s "$STUB_SCP" ] || { printf '  scp ran on a hostile folder: %s\n' "$(cat "$STUB_SCP")"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { printf '  not one line: %s\n' "$out"; return 1; }
  return 0
}

check "build: title, workspace, branch, acceptance, commits, under 1200 words" case_build
check "build: missing job json exits 2 with one line" case_missing_job
check "open: fresh gaming flag exits 3 and names the class" case_game_fresh
check "open: 400 s old flag does not refuse" case_game_stale
check "copy: stub wl-copy gets the pack, exit 0, one line" case_copy
check "open: stub devin gets --prompt-file and -p in the workspace, no block" case_open_devin
check "build: a Mac pack states the host, the card and the Mac work folder" case_mac_header
check "open hermes: a Mac workspace maps to this box's existing folder (dry-run)" case_map_existing
check "open hermes: a Mac-only worktree falls back to the nearest parent (dry-run)" case_map_missing
check "open hermes: no folder on this box refuses, never the home root" case_map_none
check "open mac: dry-run prints the scp and ssh argv, runs nothing" case_mac_dry_run
check "open mac: stubs get the fixed argv, the title never reaches it" case_mac_launch
check "copy: a hostile id is refused and writes nothing" case_hostile_id
check "open mac: a hostile work folder is refused before any ssh" case_hostile_origin

printf '%s: %s ok, %s failed\n' "$([ "$bad" -eq 0 ] && printf PASS || printf FAIL)" "$pass" "$bad"
[ "$bad" -eq 0 ] || exit 1
exit 0
