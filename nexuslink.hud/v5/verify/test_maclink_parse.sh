#!/usr/bin/env bash
# Parser test for maclink.sh --parse: raw remote text in, one mac JSON line out.
# No framework, no jq: python3 only for the JSON asserts.
set -u
cd "$(dirname "$0")" || exit 1
SCRIPT=../live/feeds/maclink.sh

pass=0; fail=0; total=0
ok() { echo "ok $1"; pass=$((pass+1)); }
bad() { echo "FAIL $1: $2"; fail=$((fail+1)); }

check() { # name, json, exit code, python asserts
    total=$((total + 1))
    if [ "$3" -ne 0 ]; then bad "$1" "exit $3"; return; fi
    if err=$(printf '%s' "$2" | python3 -c "import json,sys
d=json.load(sys.stdin)
$4" 2>&1); then
        ok "$1"
    else
        bad "$1" "$err"
    fi
}

run() { printf '%s\n' "$1" | bash "$SCRIPT" --parse; }

FIX='BATT
Now drawing from Battery Power
 -InternalBattery-0 (id=1234567) 85%; discharging; 4:12 remaining present: true
LOAD
{ 2.05 2.31 2.44 }
BOOT
{ sec = 1759000000, usec = 123456 } Mon Sep 22 10:00:00 2025
THERM
Note: No thermal warning level has been recorded
Note: No performance warning level has been recorded
VMS
Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                               52428.
Pages active:                            700000.
Pages inactive:                          600000.
Pages speculative:                        12345.
Pages throttled:                              0.
Pages wired down:                        200000.
Pages purgeable:                          10200.
"Translation faults":                 123456789.
Pages copy-on-write:                    9876543.
Pages zero filled:                     45678901.
Pages reactivated:                       123456.
Pages purged:                             54321.
File-backed pages:                       500000.
Anonymous pages:                         900000.
Pages stored in compressor:              100000.
Pages occupied by compressor:             80000.
Decompressions:                         1000000.
Compressions:                           2000000.
Pageins:                               10000000.
Pageouts:                               1000000.
Swapins:                                       0.
Swapouts:                                      0.
MEM
17179869184
DF
Filesystem    1024-blocks      Used Available Capacity iused      ifree %iused  Mounted on
/dev/disk3s1s1   239362496  12345678 104857600     6%  400000 900000    0%   /'

out=$(run "$FIX"); rc=$?

check mem_values "$out" "$rc" '
m = d["mem"]
assert m is not None, "mem null"
assert m["totalB"] == 17179869184, m["totalB"]
assert m["pageBytes"] == 16384, m["pageBytes"]
assert m["usedB"] == 6288228352, m["usedB"]
assert m["freeB"] == 858980352, m["freeB"]'

check disk_values "$out" "$rc" '
k = d["disk"]
assert k is not None, "disk null"
assert k["mount"] == "/", k["mount"]
assert k["totalB"] == 245107195904, k["totalB"]
assert k["usedB"] == 12641974272, k["usedB"]
assert k["freeB"] == 107374182400, k["freeB"]'

check existing_keys "$out" "$rc" '
assert d["batt"] == 85, d["batt"]
assert d["state"] == "discharging", d["state"]
assert d["rem"] == "4:12", d["rem"]
assert d["thermal"] == "nominal", d["thermal"]
assert isinstance(d["load"], list) and len(d["load"]) == 3, d["load"]
assert d["load"][0] == 2.05, d["load"]
assert isinstance(d["up_min"], int) and d["up_min"] > 0, d["up_min"]'

NOMEM=$(printf '%s\n' "$FIX" | sed '/^VMS$/,/^DF$/{/^DF$/!d;}')
out=$(run "$NOMEM"); rc=$?
check mem_missing_is_null "$out" "$rc" '
assert d["mem"] is None, d["mem"]
assert d["disk"] is not None, "disk should still parse"
assert d["batt"] == 85, d["batt"]'

NODF=$(printf '%s\n' "$FIX" | sed '/^DF$/,$d')
out=$(run "$NODF"); rc=$?
check disk_missing_is_null "$out" "$rc" '
assert d["disk"] is None, d["disk"]
assert d["mem"] is not None, "mem should still parse"'

out=$(printf '' | bash "$SCRIPT" --parse); rc=$?
check empty_input "$out" "$rc" '
assert d["mem"] is None and d["disk"] is None
assert d["batt"] is None and d["thermal"] is None
assert d["load"] == [None, None, None], d["load"]'

if [ "$fail" -gt 0 ]; then exit 1; fi
echo "PASS $pass/$total"
exit 0
