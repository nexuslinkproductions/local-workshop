# BRIEF: JobDetail.qml candidate (Fusion arena, branch ws/v5-s10-crewlive-fusion)

You are one of two builders on the CREW-LIVE card. You build ONE file. Do not touch any other
file, do not commit, do not run the deck.

## Deliverable

`/Users/marcelspatz/NEXUS_AI_CENTER/04_PROJECTS/HUD/plugins/.worktrees/crewlive-fusion/nexuslink.hud/v5/kit/JobDetail.qml`

Pure QtQuick. `import QtQuick` and `import ".."`-free: it must live in kit/ next to Tokens.qml,
Motion.qml and qmldir, so it may use the Tokens singleton with `import "."` style used by its
neighbours. Read `nexuslink.hud/v5/kit/Tokens.qml`, `kit/Motion.qml`, `kit/qmldir` and one
sibling kit component first, and follow their comment voice (dense header comment, why, not what).
Never import Quickshell: this file is rendered by the macOS offscreen harness.

## Contract

```
Item {
    property var job: ({})              // job object, shape below
    property var runner: null           // function(argv, cb); cb(code, text)
    property string packCommand: "job-pack"
    property string reason: ""          // one line, amber, from a failed call
    property bool busy: false           // a call is in flight
    signal closeRequested()
}
```

Buttons call, and only call:
`runner([packCommand, "copy", job.jobPath], cb)` and
`runner([packCommand, "open", "devin", job.jobPath], cb)` and the same with "hermes".
No pack logic, no file writing, no shell strings in QML. `cb(code, text)`: code 0 clears the
amber line and shows one confirmation word line; non zero puts `text` (first line only) into
`reason` at amber `Tokens.amber`. While busy no second call starts.

Fields, each drawn as one labelled line, read only, no editing, no truncation that eats meaning:
title (44 px, Tokens.white), state (word: running, blocked, waiting, idle; colour acid, amber,
white, textDim), host (the words Mac or Linux), age (in words: 12m, 3h, 2d), blocker or next
step (label NEXT, amber text when job.state is blocked), project folder (absolute path, wrap at
the panel edge and never clip mid character), branch, last 5 events (each one line: age, kind,
text), latest 3 commits (sha, subject), acceptance (wrapped, up to 3 lines).

Buttons: three text buttons, COPY PACKAGE, OPEN IN DEVIN NEXT, OPEN IN HERMES. Text only, 18 px,
no dots, no icons, no pill fills; a 2 px hairline underline on the hovered one is the only mark.
Minimum text anywhere is 16 px. Contrast must be at least 4.5:1 against Tokens.field at every
opacity actually used.

Size: 860 wide, height follows content, one column, 34 px gutter, no scroll view (the caller
gives it room). Empty job (`{}`) draws an honest empty state: one line, "no job selected".

ASCII only. No em dashes, no en dashes, no ellipsis glyph. Every property a test can read must
be a real property, not a local id reference: `job`, `reason`, `busy`, plus `events`, `commits`,
`ageText`, `stateColour` as readonly derived properties, and `function call(verb, target)` that
the buttons and the test both use.

## Verify before you finish

```
/opt/homebrew/opt/qt/bin/qmllint nexuslink.hud/v5/kit/JobDetail.qml
/opt/homebrew/opt/qt/bin/qml -e 'import QtQuick; Item { width: 860; height: 600 }' # smoke, not required
```
qmllint must report no errors on your file. Paste the qmllint output and the file's line count
in your final message. Do not claim a render you did not run.
