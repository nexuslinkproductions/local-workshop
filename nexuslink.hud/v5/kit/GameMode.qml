pragma Singleton
import QtQuick

// GameMode.qml - the game mode pause flag, in one place.
//
// Writer: the Linux detector nexuslink.hud/v5/gamemode/game_mode_watch.py, which
// watches the Hyprland event socket and writes
//   ~/.local/state/nexuslink/game_mode.json
//   {"gaming": bool, "pause_heavy": bool, "since": iso|null, "updated_at": iso,
//    "class": str}
// Reader: DeckV5.qml, one FileView watch (not this file, so this stays pure
// QtQuick and DeckView keeps rendering offscreen with no Quickshell present).
// Consumers: DeckView, Environment (through HudV4) and the feeds read one bool,
// GameMode.paused. Nothing else parses the flag.
//
// Fail-open, the rule the fleet flag contract (v5/f3-gamemode, section "Fail-open
// rules") sets for any reader of this file: a flag that is missing, unreadable,
// malformed, has no boolean, or is older than staleMs means NOT paused. A dead
// detector must never pin the HUD dark.
//
// apply(text, nowMs) is the whole state machine. refresh(nowMs) re-checks
// staleness against the last text without touching the file, so the only timer
// in the pause path is DeckV5's 60 s staleness guard, which runs only while
// paused. No polling of the file, ever.
QtObject {
    id: root

    // true while a fullscreen game client holds the output and the flag is fresh
    property bool paused: false
    // window class the detector named (evidence and log lines read it)
    property string className: ""
    // ISO UTC of the current run start, as the detector wrote it
    property string since: ""
    // last raw text, so a clock tick can re-check staleness without a re-read
    property string raw: ""
    // when the last apply() ran, ms since epoch (for the evidence line)
    property double evaluatedAt: 0
    // a flag older than this is treated as not paused (contract: 300 s)
    property int staleMs: 300000

    function reset() {
        root.paused = false
        root.className = ""
        root.since = ""
        root.raw = ""
        root.evaluatedAt = 0
    }

    function _off() {
        root.paused = false
        root.className = ""
        root.since = ""
        return root.paused
    }

    // apply(text, nowMs): one flag read. nowMs defaults to the wall clock.
    // Returns the resulting paused value so a caller can log it in one line.
    function apply(text, nowMs) {
        var now = (nowMs === undefined || nowMs === null) ? Date.now() : nowMs
        var body = (text === undefined || text === null) ? "" : String(text)
        root.raw = body
        root.evaluatedAt = now
        var obj = null
        if (body.trim() !== "") {
            try {
                obj = JSON.parse(body)
            } catch (e) {
                obj = null                      // malformed: not paused
            }
        }
        if (obj === null || typeof obj !== "object" || obj.pause_heavy !== true)
            return root._off()
        // updated_at is the writer's proof of life. Absent or unparsable means
        // we cannot tell a live game from a dead detector, so we fail open.
        var at = Date.parse(String(obj.updated_at === undefined ? "" : obj.updated_at))
        if (isNaN(at) || (now - at) > root.staleMs)
            return root._off()
        root.paused = true
        root.className = String(obj["class"] === undefined ? "" : obj["class"])
        root.since = String(obj.since === undefined ? "" : obj.since)
        return root.paused
    }

    // refresh(nowMs): re-check staleness against the last text, no file read.
    function refresh(nowMs) {
        return root.apply(root.raw, nowMs)
    }
}
