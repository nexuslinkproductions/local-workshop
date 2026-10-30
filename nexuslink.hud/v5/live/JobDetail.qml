pragma ComponentBehavior: Bound

import QtQuick
import "../kit"

// JobDetail.qml - the ONE job detail popup. Crew rows, Agents popup rows and
// (later) Quests all open this file with the same job object, so there is no
// second detail view anywhere in the deck.
//
// Source of truth for the fields: card t_9d06240c (title, state, host, age,
// blocker or next step, project folder and branch, last 5 events, latest
// commits, acceptance) and hud-candidates/jobdetail/*.jpg for the column.
//
// No logic beyond drawing and one call path: the three buttons hand argv to
// `runner`, which is the shell seam DeckV5 wires to ONE Quickshell Process
// (`job-pack copy|open <job.json>`). This file writes no file, builds no pack
// and starts no timer. A failed call prints one reason line in amber, which is
// the same line job-pack prints when it refuses to launch during game mode.
//
// Every value is read only. Text floor 16 px, contrast AA against Tokens.field.
Item {
    id: root

    property var job: ({})
    // function(argv, cb), cb(code, text). Null in a still, the test injects a fake.
    property var runner: null
    property string packCommand: "job-pack"
    property string reason: ""
    property string confirmation: ""
    property bool busy: false

    // QUESTS-OPS part B1: the PRIORITY control. This file is shared by the
    // Crew and Agents popups, so the control is gated: only the quests popup
    // sets showPriority. It writes nothing itself - priorityPicked carries
    // the rank out and the popup owns the config and the save.
    property bool showPriority: false
    property int priority: 3

    signal closeRequested()
    signal priorityPicked(int rank)

    // The tag's own press path, and the seam a test drives without a pointer.
    function pick(rank) {
        root.priorityPicked(rank)
    }

    // R-PRIORITY keys: the label promises that 1..4 set the shown job's rank.
    // The popup that owns the keys never hands them down (QuestsExpanded's
    // navKey returns false while the detail is up), so the detail takes the
    // focus itself while it is on screen and routes a digit through the same
    // pick() the tags use - the popup's write path stays the only write.
    // Anything else falls through to the parent chain, so Escape still backs
    // out. With the gate off, or the face hidden, nothing here runs.
    focus: root.showPriority
    onVisibleChanged: {
        if (visible && root.showPriority)
            root.forceActiveFocus()
    }

    function navKey(k) {
        if (root.showPriority && root.visible && !root.empty
                && k >= Qt.Key_1 && k <= Qt.Key_4) {
            root.pick(k - Qt.Key_0)
            return true
        }
        return false
    }

    Keys.onPressed: event => {
        if (root.navKey(event.key))
            event.accepted = true
    }

    implicitWidth: 860
    readonly property int gut: 24
    readonly property int labelW: 152
    readonly property int fieldX: root.gut + root.labelW
    // QUESTS-OPS R-PRIORITY: the control is the sixth labelled field row now,
    // so while the gate is on every section below the fields slides one row
    // (34 px) down. With the gate off (Crew, Agents) nothing moves.
    readonly property int priShift: root.showPriority ? 34 : 0

    readonly property string stateWord: root.stateOf(root.job)
    readonly property color stateColour: {
        var s = root.stateWord
        if (s === "running")
            return Tokens.acid
        if (s === "blocked")
            return Tokens.amber
        if (s === "waiting")
            return Tokens.white
        return Tokens.textDim
    }
    readonly property string ageText: root.words(root.num(root.job.age_s, -1))
    readonly property var events: root.listOf(root.job.events)
    readonly property var commits: root.listOf(root.job.commits)
    readonly property var files: root.listOf(root.job.files)
    readonly property bool empty: root.job === undefined || root.job === null
                                 || root.str(root.job.title) === ""
    readonly property string nextText: root.str(root.job.next) !== ""
        ? root.str(root.job.next) : (root.str(root.job.sub) !== "" ? root.str(root.job.sub) : "none recorded")

    // ---- small readers ---------------------------------------------------
    function str(v) {
        return (v === undefined || v === null) ? "" : String(v)
    }
    function num(v, d) {
        var n = Number(v)
        return isFinite(n) ? n : d
    }
    function listOf(v) {
        return Array.isArray(v) ? v : []
    }
    function stateOf(j) {
        var s = root.str(j && j.state).toLowerCase()
        if (s === "running" || s === "active" || s === "streaming")
            return "running"
        if (s === "blocked" || s === "error" || s === "failed")
            return "blocked"
        if (s === "waiting" || s === "ready" || s === "todo" || s === "scheduled"
                || s === "triage" || s === "idle")
            return "waiting"
        return "idle"
    }
    // Seconds in words. The popup never prints a raw epoch.
    function words(s) {
        var n = Number(s)
        if (!isFinite(n) || n < 0)
            return "unknown"
        if (n < 60)
            return "just now"
        if (n < 3600)
            return Math.floor(n / 60) + "m ago"
        if (n < 86400)
            return Math.floor(n / 3600) + "h ago"
        return Math.floor(n / 86400) + "d ago"
    }
    function eventLine(e) {
        if (!e || typeof e !== "object")
            return ""
        // the feed writes ts (seconds); an event without one falls back to age_s
        var ts = root.num(e.ts, 0)
        var age = ts > 0 ? Math.max(0, Date.now() / 1000 - ts) : root.num(e.age_s, -1)
        var when = root.words(age)
        var kind = root.str(e.kind)
        var text = root.str(e.text)
        var out = when
        if (kind !== "")
            out += "  " + kind
        if (text !== "")
            out += "  " + text
        return out
    }
    function commitLine(c) {
        if (!c || typeof c !== "object")
            return ""
        var sha = root.str(c.sha)
        var subject = root.str(c.subject)
        return sha === "" ? subject : (sha + "  " + subject)
    }

    // ---- the one call path -----------------------------------------------
    // verb is "copy" or "open", target is "devin" or "hermes" (ignored by copy).
    function call(verb, target) {
        if (root.busy)
            return false
        var path = root.str(root.job && root.job.jobPath)
        if (path === "") {
            root.reason = "no job package path in the feed"
            return false
        }
        if (root.runner === null || root.runner === undefined) {
            root.reason = "no command runner wired in this build"
            return false
        }
        // argv[0] is the command to run and the seam executes exactly that, so a
        // test (or a different install) can swap packCommand without touching
        // this file. The verbs after it are the script's own arguments.
        var argv = [root.packCommand, verb]
        if (verb === "open")
            argv.push(target)
        argv.push(path)
        root.reason = ""
        root.confirmation = ""
        root.busy = true
        root.runner(argv, function (code, text) {
            root.busy = false
            var line = root.str(text).split("\n")[0]
            if (code === 0) {
                root.reason = ""
                root.confirmation = verb === "copy"
                    ? "package on the clipboard" : ("launching " + target + " in the workspace")
            } else {
                root.confirmation = ""
                root.reason = line !== "" ? line : ("job-pack exited " + code)
            }
        })
        return true
    }

    implicitHeight: 720

    // ---- empty face ------------------------------------------------------
    Text {
        x: root.gut
        y: 24
        visible: root.empty
        text: "no job selected"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 18
        font.weight: Tokens.weightRegular
    }

    // ---- back ------------------------------------------------------------
    Text {
        id: back
        x: root.gut
        y: 12
        visible: !root.empty
        text: "< BACK"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightMedium
        font.letterSpacing: 16 * Tokens.trackLabel

        MouseArea {
            anchors.fill: parent
            anchors.margins: -8
            cursorShape: Qt.PointingHandCursor
            onClicked: root.closeRequested()
        }
    }

    // ---- title and state --------------------------------------------------
    Text {
        id: title
        x: root.gut
        y: 44
        width: root.width - 2 * root.gut - 120
        visible: !root.empty
        text: root.str(root.job.title)
        color: Tokens.white
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
        font.family: Tokens.fontFamily
        font.pixelSize: 32
        font.weight: Tokens.weightMedium
        lineHeight: 0.95
    }

    Text {
        id: stateText
        x: root.width - root.gut - width
        y: 50
        visible: !root.empty
        text: root.stateWord
        color: root.stateColour
        font.family: Tokens.fontFamily
        font.pixelSize: 18
        font.weight: Tokens.weightMedium
    }

    // ---- labelled fields --------------------------------------------------
    // One row per field, label left, value right of it. A field with no value
    // still prints its label and the words "none recorded": an absent branch is
    // information, an absent line reads as a bug.
    Repeater {
        model: [
            { "label": "HOST", "value": root.str(root.job.host) },
            { "label": "AGE", "value": root.ageText },
            { "label": root.stateWord === "blocked" ? "BLOCKER" : "NEXT", "value": root.nextText },
            { "label": "PROJECT", "value": root.str(root.job.workspace) },
            { "label": "BRANCH", "value": root.str(root.job.branch) }
        ]

        delegate: Item {
            id: field
            required property var modelData
            required property int index
            x: 0
            y: 148 + field.index * 34
            width: root.width
            height: 34
            visible: !root.empty

            Text {
                x: root.gut
                y: 0
                width: root.labelW
                text: field.modelData.label
                color: Tokens.textLabel
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightMedium
                font.letterSpacing: 16 * Tokens.trackLabel
            }
            Text {
                x: root.fieldX
                y: 0
                width: field.width - x - root.gut
                text: field.modelData.value !== "" ? field.modelData.value : "none recorded"
                color: field.modelData.value === "" ? Tokens.textDim
                     : (field.modelData.label === "BLOCKER" ? Tokens.amber : Tokens.ink)
                elide: Text.ElideMiddle
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightRegular
            }
        }
    }

    // ---- the gated PRIORITY field -----------------------------------------
    // QUESTS-OPS R-PRIORITY: the sixth labelled row, the same shape as the
    // five above it - the label at root.gut in the label column, the four
    // tags where the value would sit, and the one-line key hint after them
    // on the same row (the reason line is not reliably free, so the hint
    // costs no height). Inside the showPriority gate: Crew and Agents draw
    // nothing here at all.
    Item {
        id: priorityField
        x: 0
        y: 148 + 5 * 34
        width: root.width
        height: 34
        visible: root.showPriority && !root.empty

        Text {
            x: root.gut
            y: 0
            width: root.labelW
            text: "PRIORITY"
            color: Tokens.textLabel
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightMedium
            font.letterSpacing: 16 * Tokens.trackLabel
        }

        Row {
            id: priorityRow
            objectName: "priorityRow"
            x: root.fieldX
            y: 0
            spacing: 20

            Repeater {
                model: [1, 2, 3, 4]

                delegate: Text {
                    id: priTag
                    required property int modelData
                    text: "P" + priTag.modelData
                    color: root.priority === priTag.modelData ? Tokens.acid : Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: Tokens.weightMedium

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -8
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.pick(priTag.modelData)
                    }
                }
            }
        }

        Text {
            x: priorityRow.x + priorityRow.width + 24
            y: 0
            text: "1-4 set the rank"
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }
    }

    // ---- events ----------------------------------------------------------
    Text {
        id: eventsLabel
        x: root.gut
        y: 330 + root.priShift
        visible: !root.empty
        text: "LAST 5 EVENTS"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightMedium
        font.letterSpacing: 16 * Tokens.trackLabel
    }

    Column {
        id: eventsColumn
        x: root.fieldX
        y: 350 + root.priShift
        width: root.width - x - root.gut
        spacing: 4
        visible: !root.empty

        Repeater {
            model: root.events.slice(0, 5)

            delegate: Text {
                required property var modelData
                width: eventsColumn.width
                text: root.eventLine(modelData)
                color: Tokens.textDim
                elide: Text.ElideRight
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightRegular
            }
        }

        Text {
            visible: root.events.length === 0
            text: "none recorded"
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }
    }

    // ---- commits ---------------------------------------------------------
    Text {
        id: commitsLabel
        x: root.gut
        y: 470 + root.priShift
        visible: !root.empty
        text: "LATEST COMMITS"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightMedium
        font.letterSpacing: 16 * Tokens.trackLabel
    }

    Column {
        id: commitsColumn
        x: root.fieldX
        y: 490 + root.priShift
        width: root.width - x - root.gut
        spacing: 4
        visible: !root.empty

        Repeater {
            model: root.commits.slice(0, 3)

            delegate: Text {
                required property var modelData
                width: commitsColumn.width
                text: root.commitLine(modelData)
                color: Tokens.textDim
                elide: Text.ElideRight
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Tokens.weightRegular
            }
        }

        Text {
            visible: root.commits.length === 0
            text: "none recorded"
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: Tokens.weightRegular
        }
    }

    // ---- acceptance ------------------------------------------------------
    Text {
        id: acceptLabel
        x: root.gut
        y: 560 + root.priShift
        visible: !root.empty
        text: "ACCEPTANCE"
        color: Tokens.textLabel
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightMedium
        font.letterSpacing: 16 * Tokens.trackLabel
    }

    Text {
        id: acceptText
        x: root.fieldX
        y: 560 + root.priShift
        width: root.width - x - root.gut
        visible: !root.empty
        text: root.str(root.job.acceptance) !== "" ? root.str(root.job.acceptance) : "none recorded"
        color: root.str(root.job.acceptance) !== "" ? Tokens.ink : Tokens.textDim
        wrapMode: Text.WordWrap
        maximumLineCount: 3
        elide: Text.ElideRight
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightRegular
        lineHeight: 1.25
    }

    // ---- reason line, then the three buttons ------------------------------
    Text {
        id: reasonText
        x: root.gut
        y: 626 + root.priShift
        width: root.width - 2 * root.gut
        visible: !root.empty && root.reason !== ""
        text: root.reason
        color: Tokens.amber
        elide: Text.ElideRight
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightRegular
    }

    Text {
        id: confirmText
        x: root.gut
        y: 626 + root.priShift
        width: root.width - 2 * root.gut
        visible: !root.empty && root.reason === "" && root.confirmation !== ""
        text: root.confirmation
        color: Tokens.textDim
        elide: Text.ElideRight
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: Tokens.weightRegular
    }

    Row {
        id: buttons
        x: root.gut
        // the sixth field row pushes this one past 720 when it shifts the
        // full 34, so it gives 8 back: 686 + the 34 row box still ends at the
        // panel foot. Gate off: the original 660.
        y: 660 + root.priShift - (root.showPriority ? 8 : 0)
        spacing: 34
        visible: !root.empty

        Repeater {
            model: [
                { "label": "COPY PACKAGE", "verb": "copy", "target": "" },
                { "label": "OPEN IN DEVIN NEXT", "verb": "open", "target": "devin" },
                { "label": "OPEN IN HERMES", "verb": "open", "target": "hermes" }
            ]

            delegate: Item {
                id: button
                required property var modelData
                width: buttonLabel.width
                height: 34
                // the labels are 18 px: the row is as wide as the three of them
                readonly property string label: button.modelData.label
                readonly property string verb: button.modelData.verb
                readonly property string target: button.modelData.target
                readonly property bool hovered: buttonArea.containsMouse

                Text {
                    id: buttonLabel
                    text: button.label
                    color: root.busy ? Tokens.textDim : Tokens.ink
                    font.family: Tokens.fontFamily
                    font.pixelSize: 18
                    font.weight: Tokens.weightMedium
                }

                Rectangle {
                    y: button.height - 3
                    width: button.width
                    height: 2
                    color: Tokens.acid
                    opacity: button.hovered ? 1 : 0
                }

                MouseArea {
                    id: buttonArea
                    anchors.fill: parent
                    anchors.margins: -6
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.call(button.verb, button.target)
                }
            }
        }
    }
}
