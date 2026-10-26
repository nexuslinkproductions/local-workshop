import QtQuick
import Quickshell
import Quickshell.Io
import "AgentsBoth.js" as Both

// Agents feed: running / ready / blocked / waiting task counts from BOTH Hermes
// Kanban boards, this box and the Mac. Read only on both sides: the script opens
// each board with PRAGMA query_only, which SQLite enforces against writes (a read
// still creates -wal/-shm beside a cold WAL board, as any SQLite reader does).
//
// Source: feeds/agentsboth.sh, one JSON line per run. It reads the local board
// and refreshes the Mac board with ONE ssh call at most every AGENTS_MAC_REFRESH_S
// seconds (default 30) from a cache, so this 30 s poll never stacks ssh sessions.
// This file owns no network and no board: it starts the script and turns the
// answer into state (feeds/AgentsBoth.js, pure, tested by verify/tst_agents.qml).
//
// Poll: one Timer, 30 s while the deck is shown. While game mode pause_heavy is
// up the deck stops the other feeds; this one keeps a slow 15 min beat so the
// number is not 3 hours old when the game closes. No second Timer.
//
// Count mapping (Kanban status column values, hermes_cli/kanban_workflow.py):
//   running                            -> running
//   ready                              -> ready (also part of waiting)
//   todo, ready, scheduled, triage     -> waiting
//   blocked, touched in the last 7 days -> blocked
//   done, review, archived             -> not counted
// The 7 day window is the script's AGENTS_BLOCKED_DAYS (default 7) and is
// reported back as agents.blockedWindowDays. Without it the old blocked cards
// (129 on the Linux board on 2026-10-24) own the number.
//
// Per host state (agents.byHost.<host>.state), produced by AgentsBoth.inflate:
//   "fresh"  that host answered and its newest board event is at most
//            staleAfterS old
//   "stale"  that host answered but its board went quiet (ageS set)
//   "error"  that host did not answer; counts are its last good sample and
//            ageS is how old that sample is (-1 when there never was one)
// agents.status is the worst of the two, agents.running/ready/blocked/waiting
// are the host sums. A failed host never zeroes the other host's numbers.
Item {
    id: root
    property bool active: false
    // game mode pause_heavy: the deck still wants this number, slowly.
    property bool paused: false

    property int periodMs: 30000
    property int pausedPeriodMs: 900000
    // Seconds since a host's newest board event before it reads as stale.
    property int staleAfterS: 900
    property double startedMs: 0   // when the running read was started (watchdog)

    readonly property var agents: _agents
    property var _agents: Both.errorState("not read yet", Math.floor(Date.now() / 1000))

    visible: false
    width: 0
    height: 0

    function finish(raw) {
        root._agents = Both.inflate(raw, Math.floor(Date.now() / 1000), root.staleAfterS)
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
                // watchdog: a run past 3 periods is stuck (a child holding stdout).
                // Stop it and say so, so one stuck read can never freeze the face.
                proc.running = false
                root._agents = Both.errorState("timed out", Math.floor(Date.now() / 1000))
            }
        }
    }

    Process {
        id: proc
        command: ["bash", Qt.resolvedUrl("agentsboth.sh").toString().replace(/^file:\/\//, "")]
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                // The script always prints one line and exits 0. Silence means it
                // could not run at all, so it must not leave the last good face
                // standing as if it were live.
                if (String(text).trim().length > 0)
                    root.finish(text)
                else
                    root._agents = Both.errorState("no feed output", Math.floor(Date.now() / 1000))
            }
        }
    }
}
