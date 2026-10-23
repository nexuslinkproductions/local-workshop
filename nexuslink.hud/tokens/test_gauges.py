#!/usr/bin/env python3
"""Self-check for the gauge contract: error never shows the last good number."""
import json, os, tempfile, time
import gauges

tmp = tempfile.mkdtemp()
os.environ["XDG_RUNTIME_DIR"] = tmp
gauges.RUN = gauges.Path(tmp) / "gauges"

def good():
    return [gauges.win("Weekly", 12.5, resets="2026-10-30T06:00:00+00:00")], None

def boom():
    raise gauges.GaugeError("sign-in expired")

# fresh: a successful poll writes a fresh contract with the value
g = gauges.Gauge("t", "T", "src", 300, good, True, [])
now = time.time()
g.poll(now); g.write(now)
d = json.loads((gauges.RUN / "t.json").read_text())
assert d["state"] == "fresh" and d["windows"][0]["value"] == 12.5, d

# error: value is gone, reason is shown, last good kept only as lastGood
g.fetch = boom
g.next_due = 0
g.poll(now + 1); g.write(now + 1)
d = json.loads((gauges.RUN / "t.json").read_text())
assert d["state"] == "error" and d["windows"] == [], d
assert d["error"] == "sign-in expired" and d["lastGood"]["windows"][0]["value"] == 12.5, d

# stale: data older than its ttl is marked stale, not fresh
g2 = gauges.Gauge("s", "S", "src", 300, lambda: ([], now - 900), True, [])
g2.poll(now); g2.write(now)
assert json.loads((gauges.RUN / "s.json").read_text())["state"] == "stale"

# units: contract percent (66.0) becomes the ledger fraction (0.66) the HUD expects
import types, ledger
(gauges.RUN / "claude.json").write_text(json.dumps({
    "state": "fresh", "fetchedAt": "2026-10-23T11:00:00+00:00", "ttl": 300, "error": None,
    "windows": [{"label": "Session (5-hour)", "value": 66.0, "unit": "%", "resetsAt": None}]}))
led = types.SimpleNamespace(meta={})
ledger.merge_gauge_contract(led)
assert abs(led.meta["claude"]["limits"][0]["percent"] - 0.66) < 1e-9, led.meta
assert led.meta["claude"]["gauge"]["ttl"] == 300

# devin: Next cache preferred, legacy cache is the fallback, and the weekly
# value is USED percent (100 - remaining). A used/remaining mix fails here.
import shutil
fixture = json.loads((gauges.Path(__file__).parent / "fixtures/devin_user_status_next.json").read_text())
fixture["fetched_at_secs"] = int(time.time()) - 60
next_dir = gauges.Path(tmp) / "cli-next"
legacy_dir = gauges.Path(tmp) / "cli"
for d in (next_dir, legacy_dir):
    d.mkdir()
    (d / "user_status.deadbeef.bin").write_text(json.dumps(fixture))
gauges.DEVIN_SOURCES = (("next", next_dir), ("legacy", legacy_dir))

g3 = gauges.Gauge("devin", "Devin", "src", 1800, gauges.fetch_devin, True, [])
g3.poll(time.time()); g3.write(time.time())
d = json.loads((gauges.RUN / "devin.json").read_text())
assert d["sourceKind"] == "next", d
w = d["windows"][0]
assert w["label"] == "Weekly" and w["value"] == 36.0, w      # 100 - 64 remaining
assert w["value"] + 64 == 100, w                             # used, never remaining
assert w["resetsAt"].startswith("2027-01-16"), w               # q[18], weekly reset
assert d["state"] == "fresh", d

shutil.rmtree(next_dir)                                      # fallback path
g3.next_due = 0
g3.poll(time.time()); g3.write(time.time())
d = json.loads((gauges.RUN / "devin.json").read_text())
assert d["sourceKind"] == "legacy" and d["windows"][0]["value"] == 36.0, d

shutil.rmtree(legacy_dir)                                    # neither: honest error
g3.next_due = 0
g3.poll(time.time()); g3.write(time.time())
d = json.loads((gauges.RUN / "devin.json").read_text())
assert d["state"] == "error" and d["windows"] == [] and "cli-next" in d["error"], d

# game mode: a fullscreen game stretches every gauge to one fetch per 15 min, and a
# dead detector flag fails open (same alert-and-honest rules as the HUD side)
flag = gauges.Path(tmp) / "state" / "game_mode.json"
gauges.GAME_FLAG = flag
stamp = gauges.datetime.fromtimestamp(now, gauges.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
assert gauges.game_paused(now) is False, "no flag file means not paused"
flag.parent.mkdir(parents=True)
flag.write_text(json.dumps({"pause_heavy": True, "updated_at": stamp}))
assert gauges.game_paused(now) is True, "a fresh pause flag pauses the collector"
assert gauges.game_paused(now + gauges.PAUSE_STALE_S + 1) is False, "stale flag fails open"
flag.write_text(json.dumps({"pause_heavy": False, "updated_at": stamp}))
assert gauges.game_paused(now) is False
flag.write_text("not json")
assert gauges.game_paused(now) is False, "malformed flag fails open"
flag.write_text(json.dumps({"pause_heavy": True, "updated_at": stamp}))
g4 = gauges.Gauge("gm", "GM", "src", 30, good, True, [])
g4.poll(now, gauges.PAUSE_REFRESH_S)
assert g4.next_due == now + gauges.PAUSE_REFRESH_S, g4.next_due
g4.next_due = 0
g4.poll(now, 0)
assert g4.next_due == now + 30, "without a game the gauge keeps its own ttl"
g4.fetch = boom
g4.next_due = 0
g4.poll(now, gauges.PAUSE_REFRESH_S)
assert g4.next_due == now + gauges.PAUSE_REFRESH_S, "a paused retry is not a 60 s fetch"

print("test_gauges: ok")
