# CREW-LIVE build spec (branch ws/v5-s10-crewlive)

One shared job vocabulary for Crew rows, Agents rows and (later) Quests. ASCII only,
no em or en dashes anywhere in code, comments or docs.

## Job row shape (what a list draws)

```
{ "id": "t_73c2dc9f", "title": "CREW-LIVE: Crew list and JobDetail popup",
  "state": "running",            // running | blocked | waiting | idle
  "host": "Mac",                 // "Mac" | "Linux", words, never a letter
  "age_s": 640,                  // seconds since start (running) or last touch
  "sub": "started 10m ago",      // one clause: blocker, started N ago, todo not started
  "next": "waiting on the verifier verdict",  // blocker or next step, may be ""
  "workspace": "/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD",
  "branch": "ws/v5-s10-crewlive",
  "events": [ {"ts": 1793019298, "kind": "claimed", "text": "Mac:19764"} ],   // newest first, 5 max
  "commits": [ {"sha": "a6da746", "subject": "AGENTS feed: fix invalid JSON"} ], // 3 max
  "acceptance": "branch + sha, tests green, frame strip, measured numbers",
  "files": ["nexuslink.hud/v5/live/CrewExpanded.qml"],
  "jobPath": "/home/marcel/.local/state/nexuslink/packs/t_73c2dc9f.job.json" }
```

## Kit components (pure QtQuick, import QtQuick and ../kit only)

### JobList.qml
- `property var rows: []`, `property string emptyText`, `signal rowActivated(var row)`
- `function adapt(raw)` normalises a job array or a feed object into rows (pure, tested)
- each row: 3 px solid left rail (running acid #c8f31d, blocked amber #ffb454,
  waiting white #f4f8fb, idle textDim #8fb2c0 at 0.6), title 18 px elided right,
  sub 16 px dim, age 16 px right aligned. No dots, no ellipses glyph, min 16 px.
- row height 56, no animation at rest.

### JobDetail.qml
- `property var job: ({})`, `property var runner: null` (function(argv, cb) with
  cb(code, text)), `property string packCommand: "job-pack"`,
  `property string reason: ""` (one line shown in amber when a call fails),
  `signal closeRequested()`
- fields, each one labelled line, all read only: title, state, host, age, blocker or
  next step, project folder, branch, last 5 events, latest 3 commits, acceptance.
- three text buttons: COPY PACKAGE, OPEN IN DEVIN NEXT, OPEN IN HERMES. They call
  runner(["copy", job.jobPath], cb) and runner(["open", "devin"|"hermes", job.jobPath], cb).
  No pack logic in QML. A non zero exit puts its single output line in `reason`, amber.
- size 860 wide, height follows content, min text 16 px, contrast AA on #06080a.

## Exit contract of tools/job-pack

```
job-pack build <job.json>              markdown package on stdout
job-pack copy  <job.json>              build, clipboard, one line on stdout
job-pack open  devin|hermes <job.json> write the pack beside the job json, launch
job-pack --self-check                  fixture, asserts, exit 0/1
```
Refuse `open` only while a fullscreen game owns DP-2 (fresh game_mode.json): one line,
exit 3. build and copy are never refused.
