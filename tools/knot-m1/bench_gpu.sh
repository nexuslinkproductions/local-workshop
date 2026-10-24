#!/usr/bin/env bash
# bench_gpu.sh - frame time of the M1 knot pass against the R5 knot it replaces.
#
#   tools/knot-m1/bench_gpu.sh
#
# Runs bench_gpu.qml once per config, 300 kept frames each, and writes
# tools/knot-m1/bench_gpu.json plus a table on stdout.
#
# Three primary configs, twice each, interleaved new / old / floor / floor /
# old / new so a thermal drift cannot pass itself off as a win:
#   new    the M1 knot, 54068 dots, 4 shader slices
#   old    the R5 knot from d7c2727, 33000 points, 3 shader slices
#   floor  the new knot with running false: the same scene, nothing drawn
#
# Then two saturation configs (copies 64 and 256, twice each, new / old / old /
# new). At one knot both knots finish far inside the frame budget and the
# display link caps the run, so the primary numbers cannot separate them; the
# copies push the frame past the cap and the cost becomes visible. Copies only
# raise the load, they change neither knot.
#
# And one dpr 2 cross-check at copies 256, single run each, because this Mac's
# display cannot map a 2560 x 1440 window and QT_SCALE_FACTOR=0.5 is what makes
# the primary a real 2560 x 1440 frame at devicePixelRatio 1. The cross-check
# says whether four times the pixels changes the ratio.
#
# Platform: cocoa with rhi/Metal, a real window for the length of each run. The
# offscreen platform cannot make a Metal device on this stack and the software
# scene backend draws no ShaderEffect at all, so neither can time this pass.
# Every run has a perl alarm watchdog: the qml binary can outlive Qt.exit.
#
# Not niced, unlike render-stills.sh: a benchmark pushed below the rest of the
# machine measures the machine, not the pass. Nothing outside the temp dir and
# this directory is written.
#
# Exit 0 only when all 16 runs produced intervals and the stills show what they
# claim to show.

set -o pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
qt=${HUD_QT_PREFIX:-/opt/homebrew/opt/qt}
scene=$here/bench_gpu.qml
bench=${HUD_BENCH_DIR:-${TMPDIR:-/tmp}/knot-bench}
old=$bench/old
shots=$bench/png
new_url=file://$root/nexuslink.hud/v5/live/KnotSwarm.qml
old_url=file://$old/KnotSwarm.qml
frames=${HUD_BENCH_FRAMES:-300}
warmup=${HUD_BENCH_WARMUP:-120}
rev=${HUD_KNOT_OLD_REV:-d7c2727}
results=$bench/results.tsv

[ -x "$qt/bin/qml" ] || { echo "error: no qml at $qt/bin/qml (brew install qt)" >&2; exit 2; }
[ -f "$scene" ] || { echo "error: no scene at $scene" >&2; exit 2; }
[ -f "$root/nexuslink.hud/v5/live/KnotSwarm.qml" ] || {
    echo "error: no KnotSwarm.qml in $root" >&2; exit 2; }
git -C "$root" cat-file -e "$rev^{commit}" 2>/dev/null || {
    echo "error: $rev is not a commit here (HUD_KNOT_OLD_REV to override)" >&2; exit 2; }

# the old knot straight out of git, so the comparison cannot drift
mkdir -p "$old/shaders" "$shots" || exit 2
for f in KnotSwarm.qml shaders/knot-points5.png shaders/knot.vert.qsb \
         shaders/knot.frag.qsb shaders/knot-points5.meta.json; do
    git -C "$root" show "$rev:nexuslink.hud/v5/live/$f" > "$old/$f" || {
        echo "error: cannot read $f at $rev" >&2; exit 2; }
done

: > "$results"

cfg() { # mode copies scale png -> <bench>/cfg.json
    /usr/bin/python3 - "$bench/cfg.json" "$1" "$2" "$3" "$new_url" "$old_url" \
        "$frames" "$warmup" "$4" <<'PY'
import json, sys
path, mode, copies, scale, new, old, frames, warmup, png = sys.argv[1:10]
json.dump({"mode": mode, "copies": int(copies), "scale": float(scale),
           "newUrl": new, "oldUrl": old,
           "frames": int(frames), "warmup": int(warmup), "png": png},
          open(path, "w"), indent=1)
PY
}

run_one() { # tag mode copies scale png
    local tag=$1 mode=$2 copies=$3 scale=$4 png=$5
    local log=$bench/log-$tag.log line
    rm -f "$png"
    cfg "$mode" "$copies" "$scale" "$png"
    ( cd "$here" && perl -e 'alarm 180; exec @ARGV' -- env \
        QT_SCALE_FACTOR="$scale" QT_QPA_PLATFORM=cocoa QT_QUICK_BACKEND=rhi \
        QSG_RHI_BACKEND=metal QML_XHR_ALLOW_FILE_READ=1 \
        PATH="$qt/bin:$PATH" \
        "$qt/bin/qml" "$scene" ) > "$log" 2>&1
    line=$(grep -o 'BENCHRAW|.*' "$log" | head -1)
    if [ -z "$line" ]; then
        printf '  %-16s no numbers: %s\n' "$tag" \
            "$(grep -oE 'BENCHERR\|.*' "$log" | head -1)"
        return 1
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$tag" "$mode" "$copies" "$scale" "$line" >> "$results"
    return 0
}

fail=0
echo "bench: knot pass, 2560 x 1440, $frames frames per run (logs in $bench)"
echo

# primary: one knot, the deck's own scene, interleaved
run_one "p1-new"   new   1   0.5 "$shots/p1-new.png"   || fail=1
run_one "p2-old"   old   1   0.5 "$shots/p2-old.png"   || fail=1
run_one "p3-floor" floor 1   0.5 "$shots/p3-floor.png" || fail=1
run_one "p4-floor" floor 1   0.5 ""                    || fail=1
run_one "p5-old"   old   1   0.5 ""                    || fail=1
run_one "p6-new"   new   1   0.5 ""                    || fail=1

# saturation: the same knots, many times, so the frame leaves the display cap
run_one "s1-new64"  new 64  0.5 "" || fail=1
run_one "s2-old64"  old 64  0.5 "" || fail=1
run_one "s3-old64"  old 64  0.5 "" || fail=1
run_one "s4-new64"  new 64  0.5 "" || fail=1
run_one "s5-new256" new 256 0.5 "" || fail=1
run_one "s6-old256" old 256 0.5 "" || fail=1
run_one "s7-old256" old 256 0.5 "" || fail=1
run_one "s8-new256" new 256 0.5 "" || fail=1

# dpr 2 cross-check: the window clamps to the screen, so this is 4x the pixels
run_one "x1-new256-dpr2" new 256 1.0 "" || fail=1
run_one "x2-old256-dpr2" old 256 1.0 "" || fail=1

/usr/bin/python3 - "$here" "$results" "$bench" "$qt" "$root" "$rev" <<'PY'
import json, math, os, platform, statistics, subprocess, sys

here, results, bench, qt, root, rev = sys.argv[1:7]
out_json = os.path.join(here, "bench_gpu.json")

def p95(v):
    # nearest rank, the definition used everywhere else in this repo's tools
    if not v:
        return None
    v = sorted(v)
    return v[min(len(v) - 1, max(0, int(math.ceil(0.95 * len(v))) - 1))]

def stats(intervals):
    if not intervals:
        return None
    m = statistics.mean(intervals)
    return {"n": len(intervals), "p50_ms": round(statistics.median(intervals), 2),
            "p95_ms": round(p95(intervals), 2), "mean_ms": round(m, 3),
            "fps": round(1000.0 / m, 1), "min_ms": min(intervals), "max_ms": max(intervals)}

runs = []
for line in open(results):
    line = line.rstrip("\n")
    if not line:
        continue
    tag, mode, copies, scale, raw = line.split("\t")
    f = raw.split("|")
    # BENCHRAW|mode|dots|slices|copies|dpr|screen|window|elapsed|n|intervals
    runs.append({
        "tag": tag, "mode": mode, "copies": int(copies), "scale": float(scale),
        "dots": int(f[2]), "slices": int(f[3]), "dpr": float(f[5]),
        "screen": f[6], "window": f[7],
        "elapsed_ms": int(f[8]),
        "stats": stats([int(x) for x in f[10].split()]),
        "intervals": [int(x) for x in f[10].split()],
    })

groups, order = {}, []
for r in runs:
    k = (r["mode"], r["copies"], r["scale"])
    if k not in groups:
        groups[k] = []
        order.append(k)
    groups[k].append(r)

configs = []
for k in order:
    g = groups[k]
    pooled = [i for r in g for i in r["intervals"]]
    configs.append({
        "mode": k[0], "copies": k[1], "scale_factor": k[2],
        "dpr": g[0]["dpr"], "screen": g[0]["screen"], "window": g[0]["window"],
        "dots_per_instance": g[0]["dots"], "slices_per_instance": g[0]["slices"],
        "draw_calls": g[0]["slices"] * g[0]["copies"] if k[0] != "floor" else 0,
        "dots_drawn": g[0]["dots"] * g[0]["copies"] if k[0] != "floor" else 0,
        "runs": [{"tag": r["tag"], "elapsed_ms": r["elapsed_ms"], **r["stats"]} for r in g],
        "pooled": stats(pooled),
    })

def cfg_of(mode, copies, scale):
    for c in configs:
        if c["mode"] == mode and c["copies"] == copies and c["scale_factor"] == scale:
            return c
    return None

floor_mean = None
fl = cfg_of("floor", 1, 0.5)
if fl:
    floor_mean = fl["pooled"]["mean_ms"]

ratios = {}
for name, copies, scale in (("x1", 1, 0.5), ("x64", 64, 0.5),
                            ("x256", 256, 0.5), ("x256_dpr2", 256, 1.0)):
    a, b = cfg_of("new", copies, scale), cfg_of("old", copies, scale)
    if not a or not b:
        continue
    na, nb = a["pooled"], b["pooled"]
    entry = {
        "copies": copies, "scale_factor": scale,
        "new_mean_ms": na["mean_ms"], "old_mean_ms": nb["mean_ms"],
        "new_p50_ms": na["p50_ms"], "old_p50_ms": nb["p50_ms"],
        "new_p95_ms": na["p95_ms"], "old_p95_ms": nb["p95_ms"],
        "new_dots": a["dots_drawn"], "old_dots": b["dots_drawn"],
        "new_over_old_mean": round(na["mean_ms"] / nb["mean_ms"], 3),
        "new_over_old_p95": round(nb["p95_ms"] and na["p95_ms"] / nb["p95_ms"] or None, 3),
        # spread INSIDE a config, not across the pair: mixing new and old runs
        # would count the difference as noise
        "new_run_spread_ms": round(max(r["mean_ms"] for r in a["runs"])
                                   - min(r["mean_ms"] for r in a["runs"]), 3),
        "old_run_spread_ms": round(max(r["mean_ms"] for r in b["runs"])
                                   - min(r["mean_ms"] for r in b["runs"]), 3),
        "difference_ms": round(nb["mean_ms"] - na["mean_ms"], 3),
    }
    worst = max(entry["new_run_spread_ms"], entry["old_run_spread_ms"])
    entry["difference_over_worst_spread"] = (
        round(entry["difference_ms"] / worst, 1) if worst > 0 else None)
    if floor_mean and copies > 1:
        # what one mark costs once the frame budget the display link imposes is
        # taken out. Only comparable between rows at the same copies, and only
        # above copies 1: at one knot the difference is inside the run spread.
        entry["floor_mean_ms"] = floor_mean
        entry["marginal_us_per_mark_new"] = round(
            1000.0 * (na["mean_ms"] - floor_mean) / copies, 1)
        entry["marginal_us_per_mark_old"] = round(
            1000.0 * (nb["mean_ms"] - floor_mean) / copies, 1)
    ratios[name] = entry

# the stills have to show what the run claims: a lit knot for new and old,
# nothing at all for floor, inside the 700 x 700 box at 930, 200
stills = {}
try:
    from PIL import Image
    for tag in ("p1-new", "p2-old", "p3-floor"):
        path = os.path.join(bench, "png", tag + ".png")
        if not os.path.isfile(path):
            stills[tag] = {"error": "missing"}
            continue
        im = Image.open(path).convert("L")
        box = im.crop((930, 200, 1630, 900))
        px = list(box.getdata())
        stills[tag] = {"size": list(im.size), "peak": box.getextrema()[1],
                       "lit_px": sum(1 for p in px if p > 40)}
except ImportError:
    stills["error"] = "no PIL"

checks = {
    "16 of 16 runs produced intervals": len(runs) == 16,
    "primary new/old/floor twice each": all(
        len(groups.get(k, [])) == 2
        for k in (("new", 1, 0.5), ("old", 1, 0.5), ("floor", 1, 0.5))),
    "primary frame is 2560x1440 at dpr 1": all(
        c["window"] == "2560x1440" and c["dpr"] == 1.0
        for c in configs if c["copies"] == 1),
    "new knot drew a mark": stills.get("p1-new", {}).get("lit_px", 0) > 5000,
    "old knot drew a mark": stills.get("p2-old", {}).get("lit_px", 0) > 5000,
    "floor drew nothing": stills.get("p3-floor", {}).get("lit_px", 1 << 30) < 200,
    "new knot is 54068 dots in 4 slices": all(
        c["dots_per_instance"] == 54068 and c["slices_per_instance"] == 4
        for c in configs if c["mode"] == "new"),
    "old knot is 33000 points in 3 slices": all(
        c["dots_per_instance"] == 33000 and c["slices_per_instance"] == 3
        for c in configs if c["mode"] == "old"),
}

try:
    qt_ver = subprocess.run([os.path.join(qt, "bin", "qml"), "--version"],
                            capture_output=True, text=True, timeout=30).stdout.strip()
except Exception:
    qt_ver = "unknown"

display = {}
try:
    sp = subprocess.run(["system_profiler", "SPDisplaysDataType"],
                        capture_output=True, text=True, timeout=60).stdout
    for line in sp.splitlines():
        s = line.strip()
        if s.startswith("Resolution:"):
            display["resolution"] = s.split(":", 1)[1].strip()
        elif s.startswith("Display Asleep:"):
            display["asleep"] = s.split(":", 1)[1].strip()
except Exception:
    pass

out = {
    "generated": __import__("time").strftime("%Y-%m-%dT%H:%M:%S%z"),
    "host": {"machine": platform.machine(), "macos": platform.mac_ver()[0],
             "node": platform.node()},
    "qt": qt_ver,
    "display": display,
    "pacing": {
        "note": "frameSwapped interval of the empty-ish floor config; both knots "
                "sit on this cap at copies 1, so the primary numbers measure the "
                "display link, not the pass",
        "floor_fps": (fl["pooled"]["fps"] if fl else None),
        "floor_mean_ms": floor_mean,
    },
    "scene": {
        "frame": "2560 x 1440 (window is the deck frame; QT_SCALE_FACTOR 0.5 makes "
                 "it exactly 2560 x 1440 px at devicePixelRatio 1, because cocoa "
                 "will not map a 1440 pt tall window on this 1728 x 1117 display)",
        "knot_item": "700 x 700 at 930, 200 (deck: centre 1280, 550), knotPx 540",
        "frames_per_run": runs[0]["stats"]["n"] if runs else 0,
        "backend": "cocoa + rhi/Metal",
        "old_component_rev": rev,
    },
    "ratios": ratios,
    "configs": configs,
    "stills": stills,
    "checks": {k: bool(v) for k, v in checks.items()},
}
out["pass"] = all(checks.values())
json.dump(out, open(out_json, "w"), indent=1)

# ---- table
w = 112
print("%-13s %-5s %-6s %4s %7s %7s %8s %7s %8s %7s" %
      ("config", "cop", "scale", "n", "p50", "p95", "mean", "fps", "dots", "slices"))
print("-" * w)
for c in configs:
    for r in c["runs"]:
        print("%-13s %-5d %-6s %4d %7.2f %7.2f %8.3f %7.1f %8d %7d" %
              ("%s %s" % (c["mode"], r["tag"].split("-")[0]), c["copies"],
               c["scale_factor"], r["n"], r["p50_ms"], r["p95_ms"], r["mean_ms"],
               r["fps"], c["dots_drawn"], c["draw_calls"]))
print("-" * w)
for name, r in ratios.items():
    print("%-13s %-5d %-6s %4s %7.2f %7.2f %8.3f %7.1f   new/old mean %.3f  p95 %.3f"
          % (name, r["copies"], r["scale_factor"], "", r["new_p50_ms"],
             r["new_p95_ms"], r["new_mean_ms"], 1000.0 / r["new_mean_ms"],
             r["new_over_old_mean"], r["new_over_old_p95"]))
print()
for name, r in ratios.items():
    if "marginal_us_per_mark_new" in r:
        print("%-10s marginal cost per mark over the %.2f ms floor: "
              "new %7.1f us   old %7.1f us" %
              (name, r["floor_mean_ms"], r["marginal_us_per_mark_new"],
               r["marginal_us_per_mark_old"]))
print()
for name, r in ratios.items():
    print("%-10s difference %+.3f ms (old - new), worst within-config run spread "
          "%.3f ms, %s x the spread" %
          (name, r["difference_ms"],
           max(r["new_run_spread_ms"], r["old_run_spread_ms"]),
           r["difference_over_worst_spread"]))
print()
for tag, s in stills.items():
    print("still %-8s %s" % (tag, s))
print()
for k, v in checks.items():
    print("%s %s" % ("ok  " if v else "FAIL", k))
print("\nwrote %s  pass %s" % (out_json, out["pass"]))
sys.exit(0 if out["pass"] else 1)
PY
rc=$?
[ "$fail" = 0 ] || rc=1
exit $rc
