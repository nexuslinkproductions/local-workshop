#!/usr/bin/env bash
# Mac link sample: one JSON line on stdout, link.json shape.
# Bounded: tailscale ping 2s, ssh 3s connect (cached, MACLINK_MAC_TTL seconds), always exit 0.
# Read-only on the Mac: pmset, sysctl, vm_stat, df, and `hermes kanban list --json` (no writes).
# `maclink.sh --parse` reads raw remote text on stdin and prints only the mac JSON line.
# `maclink.sh mem` refreshes the same cache and prints {"ts":N,"mem":{...},"disk":{...}}
# (the popup poller: no ping, no kanban, same single ssh).
# Memory: used = total - (free + inactive + speculative) pages. One definition,
# computed here; the popup prints it as a caption and never recomputes it.
set -u

# ---- raw text (section marked: BATT LOAD BOOT THERM VMS MEM DF) to one JSON line
parse_mac() {
    awk -v now="$(date +%s)" -v parts="${1:-0}" '
        function num(s) { gsub(/[^0-9]/, "", s); return (s == "" ? -1 : s + 0) }
        BEGIN {
            batt="null"; state="null"; rem="null"; up="null"; loads="[null,null,null]"; th="null"; sec=""
            pb=-1; pfree=-1; pina=-1; pspec=-1; memtot=-1
            dblk=-1; dused=-1; davail=-1
        }
        /^(BATT|LOAD|BOOT|THERM|VMS|MEM|DF)$/ { sec=$0; next }
        sec=="BATT" {
            if (match($0, /[0-9]+%/)) { batt=substr($0, RSTART, RLENGTH-1) }
            if (match($0, /%; *[A-Za-z ]+/)) {
                state=substr($0, RSTART+2, RLENGTH-2); sub(/^ +/,"",state); sub(/ +$/,"",state)
                state="\"" state "\""
            }
            if (match($0, /[0-9]+:[0-9]+ remaining/)) { rem=substr($0, RSTART, RLENGTH-10); rem="\"" rem "\"" }
            next
        }
        sec=="LOAD" {
            if (/^\{/ && /[0-9]\.[0-9]/) { gsub(/[{}]/,""); n=split($0,a," "); if (n>=3) loads="[" a[1] "," a[2] "," a[3] "]" }
            next
        }
        sec=="BOOT" {
            if (/sec =/ && match($0, /sec = [0-9]+/)) { s=substr($0, RSTART+6, RLENGTH-6); if (s+0>0) up=int((now-s)/60) }
            next
        }
        sec=="THERM" {
            if (/No thermal warning level/) { th="\"nominal\"" }
            if (/CPU_Speed_Limit/ && match($0, /= *[0-9]+/)) {
                v=substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", v)
                th=(v+0 < 100) ? "\"throttled\"" : "\"nominal\""
            }
            next
        }
        sec=="VMS" {
            if (pb < 0 && match($0, /page size of [0-9]+ bytes/)) { pb=num(substr($0, RSTART, RLENGTH)) }
            else if (/^Pages free:/) { pfree=num($0) }
            else if (/^Pages inactive:/) { pina=num($0) }
            else if (/^Pages speculative:/) { pspec=num($0) }
            next
        }
        sec=="MEM" { if (memtot < 0 && $0 ~ /^[0-9]+$/) { memtot=$0 + 0 } next }
        sec=="DF" {
            if ($1 ~ /^\/dev\// && $NF == "/") { dblk=$2+0; dused=$3+0; davail=$4+0 }
            next
        }
        END {
            if (pb > 0 && pfree >= 0 && pina >= 0 && pspec >= 0 && memtot > 0) {
                tp=int(memtot/pb); use=tp-(pfree+pina+pspec); if (use < 0) use=0
                mem=sprintf("{\"totalB\":%.0f,\"usedB\":%.0f,\"freeB\":%.0f,\"pageBytes\":%d}", memtot, use*pb, pfree*pb, pb)
            } else mem="null"
            if (dblk >= 0) {
                disk=sprintf("{\"mount\":\"/\",\"totalB\":%.0f,\"usedB\":%.0f,\"freeB\":%.0f}", dblk*1024, dused*1024, davail*1024)
            } else disk="null"
            if (parts) { printf "{\"mem\":%s,\"disk\":%s}\n", mem, disk; exit }
            printf "{\"batt\":%s,\"state\":%s,\"rem\":%s,\"load\":%s,\"up_min\":%s,\"thermal\":%s,\"mem\":%s,\"disk\":%s}\n", batt, state, rem, loads, (up=="null"?"null":up), th, mem, disk
        }
    '
}

# ---- self-test entry point: parse stdin only, no ssh, no cache, no kanban
if [ "${1:-}" = "--parse" ]; then
    parse_mac
    exit 0
fi

CACHE_DIR="${XDG_RUNTIME_DIR:-/tmp}/nexuslink-v5"
mkdir -p "$CACHE_DIR" 2>/dev/null || CACHE_DIR="/tmp/nexuslink-v5"
mkdir -p "$CACHE_DIR" 2>/dev/null
RING="$CACHE_DIR/maclink-rtt"
MACJSON="$CACHE_DIR/maclink-mac.json"
LOCK="$CACHE_DIR/maclink-ssh.lock"
KAN="$CACHE_DIR/maclink-kanban.json"
KLOCK="$CACHE_DIR/maclink-kanban.lock"
PARTSJSON="$CACHE_DIR/maclink-parts.json"
NOW=$(date +%s)
MODE="${1:-full}"
TTL="${MACLINK_MAC_TTL:-2}"

# ---- battery, load, memory, disk, thermal: ssh once per TTL, flock so parallel feeds cannot stack
fresh() { [ -f "$MACJSON" ] && [ $(( $(date +%s) - $(stat -c %Y "$MACJSON" 2>/dev/null || echo 0) )) -lt "$TTL" ]; }

refresh_mac() {
    if ! fresh; then
        (
            flock -w 5 9 || exit 0
            fresh && exit 0
            RAW=$(timeout 12 ssh -o BatchMode=yes -o ConnectTimeout=3 mac \
                'echo BATT; pmset -g batt; echo LOAD; sysctl -n vm.loadavg; echo BOOT; sysctl -n kern.boottime; echo THERM; pmset -g therm; echo VMS; vm_stat; echo MEM; sysctl -n hw.memsize; echo DF; df -k /' 2>/dev/null) || exit 0
            [ -n "$RAW" ] || exit 0
            printf '%s\n' "$RAW" | parse_mac > "$MACJSON.tmp" 2>/dev/null && mv "$MACJSON.tmp" "$MACJSON"
            printf '%s\n' "$RAW" | parse_mac 1 > "$PARTSJSON.tmp" 2>/dev/null && mv "$PARTSJSON.tmp" "$PARTSJSON"
        ) 9>"$LOCK"
    fi
}

# ---- mem mode: the popup poller. Same ssh, no ping, no kanban, nothing else.
if [ "$MODE" = "mem" ]; then
    refresh_mac
    P=$(cat "$PARTSJSON" 2>/dev/null)
    case "$P" in
        \{*) printf '{"ts":%s,%s\n' "$NOW" "${P#\{}" ;;
        *)   printf '{"ts":%s,"mem":null,"disk":null}\n' "$NOW" ;;
    esac
    exit 0
fi

# ---- tailnet peer name for the Mac (never print keys)
PEER=$(tailscale status 2>/dev/null | awk '$4=="macOS" && $0 !~ /offline/ {print $2; exit}')
[ -n "${PEER:-}" ] || PEER=$(tailscale status 2>/dev/null | awk '$4=="macOS" {print $2; exit}')

TUNNEL="down"; ROUTE="none"; RTT=""
if [ -n "${PEER:-}" ]; then
    PING=$(tailscale ping --c 1 --timeout 2s "$PEER" 2>/dev/null)
    RTT=$(printf '%s\n' "$PING" | sed -n 's/.* in \([0-9][0-9.]*\)ms.*/\1/p' | head -1)
    case "$PING" in
        *"via DERP"*) ROUTE="relay" ;;
        *"via "*"direct"*|*pong*) ROUTE="direct" ;;
    esac
    [ -n "$RTT" ] && TUNNEL="active"
fi

# ---- ring buffer, last 60 samples (one per 12 s poll, about 12 minutes)
if [ -n "$RTT" ]; then
    printf '%s %s\n' "$NOW" "$RTT" >> "$RING" 2>/dev/null
    tail -n 60 "$RING" > "$RING.tmp" 2>/dev/null && mv "$RING.tmp" "$RING"
fi
SAMPLES="[]"; LAST="null"; MED="null"; MIN="null"; MAX="null"
if [ -s "$RING" ]; then
    read -r LAST MED MIN MAX SAMPLES < <(awk '
        { v[n++]=$2; s=s (n>1?",":"") $2 }
        END {
            if (n==0) { print "null null null null []"; exit }
            for (i=0;i<n;i++) for (j=i+1;j<n;j++) if (v[j]<v[i]) { t=v[i]; v[i]=v[j]; v[j]=t }
            m=(n%2)?v[int(n/2)]:(v[n/2-1]+v[n/2])/2
            # last raw sample is the last line of the ring, not the sorted array
            printf "%s %.2f %.2f %.2f [%s]\n", last, m, v[0], v[n-1], s
        }' last="$(tail -1 "$RING" | awk '{print $2}')" "$RING")
fi

# ---- mac facts: refreshed above (refresh_mac); battery wins the cache
if ! fresh; then
    refresh_mac
fi
MAC=$(cat "$MACJSON" 2>/dev/null)
case "$MAC" in \{*) : ;; *) MAC='{"batt":null,"state":null,"rem":null,"load":[null,null,null],"up_min":null,"thermal":null,"mem":null,"disk":null}' ;; esac

# ---- Mac Kanban queue counts (running, ready, blocked): own 30 s cache, one ssh per 30 s.
# The Mac counts the top-level task status keys (4-space indent); only counts cross the wire.
kfresh() { [ -f "$KAN" ] && [ $(( $(date +%s) - $(stat -c %Y "$KAN" 2>/dev/null || echo 0) )) -lt 30 ]; }
if ! kfresh; then
    (
        flock -w 5 8 || exit 0
        kfresh && exit 0
        RAW=$(timeout 12 ssh -o BatchMode=yes -o ConnectTimeout=3 mac \
            'H="$HOME/.local/bin/hermes"; [ -x "$H" ] || H="$HOME/.hermes/hermes-agent/.hermes/bin/hermes"; env -u HERMES_DELEGATED_CHILD_CONTEXT -u HERMES_KANBAN_TASK -u HERMES_KANBAN_RUN_ID -u HERMES_KANBAN_CLAIM_LOCK "$H" kanban list --json 2>/dev/null | sed -n "s/^    .status.: *.\([a-z_]*\).*/\1/p" | sort | uniq -c' 2>/dev/null)
        [ -n "$RAW" ] || exit 0
        printf '%s\n' "$RAW" | awk '
            { c[$2]=$1 }
            END { printf "{\"running\":%d,\"ready\":%d,\"blocked\":%d}\n", c["running"]+0, c["ready"]+0, c["blocked"]+0 }
        ' > "$KAN.tmp" 2>/dev/null && mv "$KAN.tmp" "$KAN"
    ) 8>"$KLOCK"
fi
KANJ=$(cat "$KAN" 2>/dev/null)
case "$KANJ" in \{*) : ;; *) KANJ=null ;; esac
MAC="${MAC%\}}"
MAC="$MAC,\"kanban\":$KANJ}"

printf '{"ts":%s,"ts_iso":"%s","route":"%s","tunnel":"%s","rtt_ms":{"last":%s,"median":%s,"min":%s,"max":%s,"samples":%s},"pulse_period_s":2.932,"mac":%s}\n' \
    "$NOW" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$ROUTE" "$TUNNEL" \
    "$LAST" "$MED" "$MIN" "$MAX" "$SAMPLES" "$MAC"
exit 0
