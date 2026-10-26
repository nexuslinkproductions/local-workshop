#!/usr/bin/env python3
"""jobs_emit - turn jobs.sh's board rows into the job objects the deck draws.

This file exists because the feed has to emit JSON, and building JSON out of
shell strings double-escapes the moment a card body or an event payload carries
a quote (measured 2026-10-26: a blocked reason with a quoted sentence produced
four backslashes and broke JSON.parse, which reads on the deck as a dead feed).
Python's json.dumps cannot make that mistake, so the field work happens here and
jobs.sh keeps the SQLite reads and the git calls.

Input: jobs.sh pipes its sqlite3 -separator rows on stdin:
  T SEP id SEP status SEP title SEP started_at SEP created_at SEP workspace
    SEP branch SEP last_failure_error SEP touched SEP newest blocked reason
  E SEP task_id SEP created_at SEP kind SEP payload
  B SEP task_id SEP lineno SEP body line
Output: one job JSON object per line to argv[3] (the packs are written by the
caller), and the single feed line to argv[4].

argv: 1 SEP  2 work dir  3 jobs out  4 final out  5 now  6 host word
      7 packs dir  8 host argument  9 "far" for the other host's rows

Stdlib only. Exit 0 always: a feed that exits nonzero reads as a dead feed.
"""
import json
import os
import re
import sys

SEP, WORK, JOBS_OUT, FINAL_OUT = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
NOW, HOSTW, PACKS, HOSTARG = int(sys.argv[5]), sys.argv[6], sys.argv[7], sys.argv[8]
# The other host's half of a --host both run. Its rows carry a path on THAT box,
# so the pack has to say where it really is: the cards run there, the deck does
# not.
FAR = len(sys.argv) > 9 and sys.argv[9] == "far"

ACCEPT_CAP = 400
SUBS = 90
NEXT_CAP = 160
EVENT_CAP = 120
FILE_MAX = 8
STATE = {"running": "running", "blocked": "blocked"}
# The id names a pack file, so it has to be a board id and nothing else: no
# slash, no quote, no dot. A title never reaches a path.
SAFE_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$")


def read_map(path, width):
    out = {}
    if not os.path.isfile(path):
        return out
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            parts = line.rstrip("\n").split(SEP)
            if len(parts) >= width and parts[0]:
                out[parts[0]] = parts[1:]
    return out


def one_line(text, cap):
    flat = " ".join(str(text or "").split())
    return flat[:cap]


def age_words(seconds):
    if seconds < 60:
        return "just now"
    if seconds < 3600:
        return "%dm" % (seconds // 60)
    if seconds < 86400:
        return "%dh" % (seconds // 3600)
    return "%dd" % (seconds // 86400)


def acceptance(body_lines):
    out = []
    taking = False
    for line in body_lines:
        stripped = line.strip()
        if re.match(r"^#{1,2}\s*acceptance", stripped, re.I) or re.match(r"^acceptance\b", stripped, re.I):
            taking = True
            rest = re.sub(r"^#{1,2}\s*acceptance\s*:?", "", stripped, flags=re.I).strip(" :")
            if rest:
                out.append(rest)
            continue
        if taking:
            if re.match(r"^##\s", stripped):
                break
            if stripped:
                out.append(stripped)
    return one_line(" ".join(out), ACCEPT_CAP)


def files_of(body_text):
    seen = []
    for token in re.findall(r"[A-Za-z0-9_./~-]+\.[A-Za-z0-9]{1,8}\b", body_text or ""):
        token = token.strip(".,;:")
        if "/" not in token:
            continue
        if token not in seen:
            seen.append(token)
        if len(seen) >= FILE_MAX:
            break
    return seen


def blocked_reason(payload):
    """The reason inside a blocked event payload, else the payload flattened.

    The board stores task_events.payload as JSON ({"reason": "..."}), so the raw
    column would print braces and key names into the popup.
    """
    text = (payload or "").strip()
    if not text:
        return ""
    try:
        data = json.loads(text)
    except ValueError:
        return text
    return one_line(flatten(data), NEXT_CAP)


def flatten(value):
    """Every leaf as text, no Python repr: a nested payload must read as a
    sentence, not as {'why': 'nested', 'code': 7} in the popup."""
    if isinstance(value, dict):
        for key in ("reason", "why", "message", "note", "summary"):
            if value.get(key):
                return flatten(value[key])
        return " ".join(flatten(v) for v in value.values() if v not in (None, ""))
    if isinstance(value, (list, tuple)):
        return " ".join(flatten(v) for v in value if v not in (None, ""))
    if value is None:
        return ""
    return str(value)


def main():
    rows = []
    events = {}
    bodies = {}
    for raw in sys.stdin.read().split("\n"):
        if not raw:
            continue
        parts = raw.split(SEP)
        kind = parts[0]
        if kind == "T" and len(parts) >= 11:
            rows.append(parts[1:])
        elif kind == "E" and len(parts) >= 5:
            events.setdefault(parts[1], []).append({
                "ts": int(parts[2] or 0),
                "kind": parts[3],
                # payload is JSON on the board: flatten it, else the popup prints
                # braces and key names instead of a sentence
                "text": one_line(blocked_reason(parts[4]), EVENT_CAP),
            })
        elif kind == "B" and len(parts) >= 4:
            bodies.setdefault(parts[1], []).append(parts[3])

    branches = read_map(os.path.join(WORK, "branch"), 2)
    commits = read_map(os.path.join(WORK, "commits"), 3)

    jobs = []
    for row in rows:
        (tid, status, title, started, created, workspace, branch,
         lastfail, touched, reason) = row[:10]
        assignee = row[10] if len(row) > 10 else ""
        started, created, touched = int(started or 0), int(created or 0), int(touched or 0)
        state = STATE.get(status, "waiting")
        base = (started or touched) if status == "running" else touched
        age = max(0, NOW - base)
        body_text = "\n".join(bodies.get(tid, []))
        next_step = one_line(blocked_reason(reason) or lastfail, NEXT_CAP)
        if status == "blocked":
            sub = "blocked: " + one_line(blocked_reason(reason), SUBS) if reason else "blocked"
        elif status == "running":
            sub = "started %s ago" % age_words(age) if age >= 60 else "started just now"
        else:
            sub = "todo, not started"
        resolved = branch or (branches.get(workspace, [""])[0] if workspace else "")
        job = {
            "id": tid,
            "title": title,
            "state": state,
            "host": HOSTW,
            "assignee": assignee,
            "age_s": age,
            "sub": sub,
            "next": next_step,
            "workspace": workspace,
            # The installed /home/nexuslink/.local/bin/job-pack (the command the
            # popup's buttons exec) reads `project`, the deck and this feed use
            # `workspace`. Without both keys a press resolved to `cd ''` and an
            # empty launcher path. One word, both consumers.
            "project": workspace,
            # The other host writes packs too (card MACJOB-PACK): a row from the
            # Mac carries a Mac path, and its pack has to say so, because the
            # agent that receives the copy works on that box.
            "origin_path": workspace if FAR else "",
            "branch": resolved,
            "events": events.get(tid, [])[:5],
            "commits": [{"sha": c[0], "subject": c[1] if len(c) > 1 else ""}
                        for c in commits.get(workspace, [])[:3]],
            "acceptance": acceptance(bodies.get(tid, [])),
            "files": files_of(body_text),
            # A pack needs a card id a file can be named after and a title: a row
            # without either gets no path, so no button can point at it.
            "jobPath": (os.path.join(PACKS, tid + ".job.json")
                        if SAFE_ID.match(tid or "") and one_line(title, 1) else ""),
        }
        jobs.append(job)

    with open(JOBS_OUT, "w", encoding="utf-8") as fh:
        for job in jobs:
            fh.write(json.dumps(job, ensure_ascii=False, separators=(",", ":")) + "\n")
    with open(FINAL_OUT, "w", encoding="utf-8") as fh:
        fh.write(json.dumps({
            "fetchedAt": NOW,
            "host": HOSTARG,
            "packs": PACKS,
            "jobs": jobs,
        }, ensure_ascii=False, separators=(",", ":")) + "\n")

    # The ONE write the feed makes, and the reason the HUD never writes a file:
    # job-pack reads this path and nothing else, so a popup can only ever point
    # at a package the board actually produced. Atomic, so a reader never sees
    # half a job.
    try:
        os.makedirs(PACKS, exist_ok=True)
    except OSError:
        return
    for job in jobs:
        path = job["jobPath"]
        if not path:
            continue
        tmp = path + ".tmp"
        try:
            with open(tmp, "w", encoding="utf-8") as fh:
                fh.write(json.dumps(job, ensure_ascii=False, separators=(",", ":")))
            os.replace(tmp, path)
        except OSError:
            continue


if __name__ == "__main__":
    main()
