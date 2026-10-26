import QtQuick
import Quickshell
import Quickshell.Io

// Jobs feed: the open board rows the crew list and the Agents popup draw, from
// feeds/jobs.sh --host both, one JSON line per run.
//
// Why a separate feed and not a field on the Agents counts: the counts answer
// "how many", the popup needs "which card, where does it work, what is the
// blocker, what did it commit". Same board, two shapes; a count feed that grew
// a job array would pay the whole row cost on every 30 s count poll.
//
// Both boards, not just this one: card POPUP-POLISH. The deck's own box is idle
// while the Mac board does the work, so one board alone made the popup read
// "0 blocked, 0 running, 0 waiting" over a widget that sums both hosts. The
// second host is one bounded ssh. Card QUESTS-LIVE made this feed run on the
// deck's live gate rather than only while a popup is open: the quests card
// draws one row at rest, so it needs the pool, and the popups now open onto a
// list that is already warm. One board read and one bounded ssh per minute.
// Rows from the other host carry a package path too (card MACJOB-PACK): their
// pack says which box the card runs on and where its code lives, so all four
// popup buttons work whichever machine holds the work.
//
// Poll 60 s while the deck is shown. The board moves on a human timescale, and
// every run re-reads a git log per workspace, so a faster beat would buy
// nothing and cost the two ssh-and-sqlite reads behind it. One Timer, no second
// clock. A stuck run is dropped after three periods, exactly like AgentsFeed.
//
// The script also writes ~/.local/state/nexuslink/packs/<id>.job.json for every
// row, which is the only file the popup's buttons point at: job-pack reads that
// path, so a launch can never carry a package the board did not produce.
Item {
    id: root

    property bool active: false
    property bool paused: false
    property int periodMs: 60000
    property int pausedPeriodMs: 900000
    property double startedMs: 0

    readonly property var jobs: _jobs
    property var _jobs: ({ "fetchedAt": 0, "host": "", "jobs": [], "status": "not read yet" })

    visible: false
    width: 0
    height: 0

    function finish(raw) {
        var text = String(raw || "").trim()
        if (text === "") {
            root._jobs = ({ "fetchedAt": 0, "host": "", "jobs": [], "status": "empty read" })
            return
        }
        try {
            var j = JSON.parse(text)
            if (!j || !Array.isArray(j.jobs))
                throw new Error("no jobs array")
            root._jobs = j
        } catch (e) {
            // a broken read must not blank a good list: keep the last one, say so
            var keep = root._jobs
            root._jobs = ({
                "fetchedAt": keep && keep.fetchedAt ? keep.fetchedAt : 0,
                "host": keep && keep.host ? keep.host : "",
                "jobs": keep && Array.isArray(keep.jobs) ? keep.jobs : [],
                "status": "read failed: " + e
            })
        }
    }

    Timer {
        interval: root.paused ? root.pausedPeriodMs : root.periodMs
        repeat: true
        triggeredOnStart: true
        running: root.active
        onTriggered: {
            if (!proc.running) {
                root.startedMs = Date.now()
                proc.running = true
            } else if (Date.now() - root.startedMs > 3 * interval) {
                proc.running = false
                root._jobs = ({ "fetchedAt": 0, "host": "", "jobs": [], "status": "timed out" })
            }
        }
    }

    Process {
        id: proc
        command: ["bash", Qt.resolvedUrl("jobs.sh").toString().replace("file://", ""), "--host", "both"]
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.finish(text)
        }
    }
}
