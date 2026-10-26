pragma ComponentBehavior: Bound

import QtQuick
import "."

// JobDetail.qml - one job, read only, one column, with three text actions.
//
// Why it exists: the crew view lists many jobs; this is the sheet you read before
// you hand one to an agent. It shows facts and calls out. It never edits a job, never
// writes a file, never builds a shell string. The only side effect in the whole
// file is `runner(argv, cb)`, a function the caller injects, so the offscreen
// macOS harness renders it with a stub and the live deck wires it to the shell.
// Pure QtQuick and the Tokens singleton: no Quickshell, no Controls.
//
// Job shape, read tolerantly (a missing key draws "none", it never throws):
//   jobPath                        absolute path handed to job-pack, nothing else
//   title, state, host             state: running blocked waiting idle; host: mac, linux
//   ageS (seconds) or age (text)   drawn in words: 12m, 3h, 2d
//   blocker, next or nextStep      one line; amber when state is blocked
//   project, branch
//   events  [{ageS|age, kind, text}]  chronological; the last 5 are drawn
//   commits [{sha, subject}]          newest first as git prints them; first 3
//   acceptance                     wrapped, clipped at 3 lines
//
// Actions, exactly these argv shapes and no others:
//   [packCommand, "copy", jobPath]
//   [packCommand, "open", "devin",  jobPath]
//   [packCommand, "open", "hermes", jobPath]
// call("copy") and call("open", "devin") are the two spellings; call("devin")
// is accepted as shorthand for the second. While `busy` no second call starts.
// cb(code, text): code 0 clears `reason` and sets `confirmation` to one word;
// anything else puts the first line of text into `reason`, drawn amber.
//
// Layout: 860 wide, 34 px gutter, height follows content, no scroll. Minimum
// text is 16 px. Every colour is drawn at full opacity, so the contrast against
// Tokens.field is the token's own: dim 8:1 and better, amber and acid above 10:1.
// The only mark on a button is a 2 px hairline under the hovered one.
Item {
    id: root

    property var job: ({})
    property var runner: null
    property string packCommand: "job-pack"
    property string reason: ""
    property bool busy: false
    signal closeRequested()

    property string confirmation: ""

    readonly property var events: {
        const e = (root.job && root.job.events) ? root.job.events : []
        return e.slice(-5).map(function (x) {
            return { age: root.words(x.ageS !== undefined ? x.ageS : x.age),
                     kind: String(x.kind || ""), text: String(x.text || "") }
        })
    }
    readonly property var commits: {
        const c = (root.job && root.job.commits) ? root.job.commits : []
        return c.slice(0, 3).map(function (x) {
            return { sha: String(x.sha || "").slice(0, 8), subject: String(x.subject || "") }
        })
    }
    readonly property string ageText: root.words(root.job ? (root.job.ageS !== undefined ? root.job.ageS : root.job.age) : undefined)
    readonly property string stateWord: root.job && root.job.state ? String(root.job.state).toLowerCase() : ""
    readonly property color stateColour: root.stateWord === "running" ? Tokens.acid
        : root.stateWord === "blocked" ? Tokens.amber
        : root.stateWord === "waiting" ? Tokens.white : Tokens.textDim
    readonly property bool empty: !root.job || (!root.job.title && !root.job.jobPath)
    readonly property string hostWord: {
        const h = root.job && root.job.host ? String(root.job.host).toLowerCase() : ""
        return h === "mac" || h === "darwin" ? "Mac" : h === "linux" ? "Linux" : ""
    }
    readonly property string nextText: {
        const j = root.job || {}
        return String(j.blocker || j.next || j.nextStep || "")
    }

    readonly property int gutter: Tokens.gutter
    readonly property int labelW: 144

    implicitWidth: 860
    implicitHeight: root.empty ? emptyText.implicitHeight + 2 * root.gutter
                               : col.implicitHeight + 2 * root.gutter
    width: implicitWidth
    height: implicitHeight

    // seconds or ready-made text -> "12m" "3h" "2d"; anything else -> ""
    function words(v) {
        if (v === undefined || v === null || v === "") return ""
        if (typeof v === "string" && isNaN(Number(v))) return v
        const s = Math.max(0, Number(v))
        if (s < 3600) return Math.floor(s / 60) + "m"
        if (s < 86400) return Math.floor(s / 3600) + "h"
        return Math.floor(s / 86400) + "d"
    }

    function call(verb, target) {
        if (root.busy || !root.runner || !root.job || !root.job.jobPath) return false
        let argv
        if (verb === "copy") argv = [root.packCommand, "copy", root.job.jobPath]
        else if (verb === "open" && (target === "devin" || target === "hermes"))
            argv = [root.packCommand, "open", target, root.job.jobPath]
        else if (verb === "devin" || verb === "hermes")
            argv = [root.packCommand, "open", verb, root.job.jobPath]
        else return false
        const word = verb === "copy" ? "copied" : "opened"
        root.busy = true
        root.runner(argv, function (code, text) {
            root.busy = false
            if (code === 0) {
                root.reason = ""
                root.confirmation = word
            } else {
                root.confirmation = ""
                const line = String(text === undefined || text === null ? "" : text).split("\n")[0]
                root.reason = line !== "" ? line : "failed, code " + code
            }
        })
        return true
    }

    // one label over a value is two lines; one labelled line is label left, value right
    component Field: Item {
        id: f
        property string label: ""
        property string value: ""
        property color valueColour: Tokens.ink
        property color labelColour: Tokens.textLabel
        property int valueSize: Tokens.sizeBody
        property int valueWeight: Tokens.weightRegular
        property int maxLines: 0
        property int wrap: Text.Wrap
        width: parent ? parent.width : 0
        implicitHeight: Math.max(lab.implicitHeight, val.implicitHeight)
        Text {
            id: lab
            x: 0
            y: Math.round((val.firstLineHeight - lab.implicitHeight) / 2)
            width: root.labelW
            text: f.label
            color: f.labelColour
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.sizeCaption
            font.weight: Tokens.weightMedium
            font.letterSpacing: Tokens.sizeCaption * 0.12
        }
        Text {
            id: val
            readonly property real firstLineHeight: val.font.pixelSize * 1.2
            x: root.labelW + Tokens.sp3
            width: f.width - x
            text: f.value !== "" ? f.value : "none"
            color: f.value !== "" ? f.valueColour : Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: f.valueSize
            font.weight: f.valueWeight
            wrapMode: f.wrap
            maximumLineCount: f.maxLines > 0 ? f.maxLines : 100
            elide: f.maxLines > 0 ? Text.ElideRight : Text.ElideNone
        }
    }

    Text {
        id: emptyText
        visible: root.empty
        x: root.gutter
        y: root.gutter
        width: root.width - 2 * root.gutter
        text: "no job selected"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.sizeBody
        font.weight: Tokens.weightMedium
    }

    Column {
        id: col
        visible: !root.empty
        x: root.gutter
        y: root.gutter
        width: root.width - 2 * root.gutter
        spacing: Tokens.sp3

        Field {
            label: "TITLE"
            value: root.job && root.job.title ? String(root.job.title) : ""
            valueColour: Tokens.white
            valueSize: Tokens.sizeTitle
            valueWeight: Tokens.weightBold
        }
        Field {
            label: "STATE"
            value: root.stateWord
            valueColour: root.stateColour
            valueWeight: Tokens.weightMedium
        }
        Field { label: "HOST"; value: root.hostWord }
        Field { label: "AGE"; value: root.ageText }
        Field {
            label: "NEXT"
            value: root.nextText
            valueColour: root.stateWord === "blocked" ? Tokens.amber : Tokens.ink
            labelColour: root.stateWord === "blocked" ? Tokens.amber : Tokens.textLabel
        }
        Field {
            label: "PROJECT"
            value: root.job && root.job.project ? String(root.job.project) : ""
            wrap: Text.WrapAtWordBoundaryOrAnywhere
        }
        Field {
            label: "BRANCH"
            value: root.job && root.job.branch ? String(root.job.branch) : ""
            wrap: Text.WrapAtWordBoundaryOrAnywhere
        }

        Item {
            width: col.width
            implicitHeight: evCol.implicitHeight
            height: implicitHeight
            Text {
                text: "EVENTS"
                width: root.labelW
                color: Tokens.textLabel
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.sizeCaption
                font.weight: Tokens.weightMedium
                font.letterSpacing: Tokens.sizeCaption * 0.12
            }
            Column {
                id: evCol
                x: root.labelW + Tokens.sp3
                width: parent.width - x
                spacing: Tokens.sp1
                Text {
                    visible: root.events.length === 0
                    text: "none"
                    color: Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.sizeBody
                }
                Repeater {
                    model: root.events
                    delegate: Item {
                        id: ev
                        required property var modelData
                        width: evCol.width
                        implicitHeight: evText.implicitHeight
                        height: implicitHeight
                        Text {
                            id: evAge
                            width: 55
                            text: ev.modelData.age
                            color: Tokens.textDim
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.sizeCaption + 4
                        }
                        Text {
                            id: evKind
                            x: 55
                            width: 110
                            text: ev.modelData.kind
                            color: Tokens.textLabel
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.sizeCaption + 4
                            font.weight: Tokens.weightMedium
                        }
                        Text {
                            id: evText
                            x: 165
                            width: ev.width - 165
                            text: ev.modelData.text
                            color: Tokens.ink
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.sizeLabel
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
        }

        Item {
            width: col.width
            implicitHeight: cmCol.implicitHeight
            height: implicitHeight
            Text {
                text: "COMMITS"
                width: root.labelW
                color: Tokens.textLabel
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.sizeCaption
                font.weight: Tokens.weightMedium
                font.letterSpacing: Tokens.sizeCaption * 0.12
            }
            Column {
                id: cmCol
                x: root.labelW + Tokens.sp3
                width: parent.width - x
                spacing: Tokens.sp1
                Text {
                    visible: root.commits.length === 0
                    text: "none"
                    color: Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.sizeBody
                }
                Repeater {
                    model: root.commits
                    delegate: Item {
                        id: cm
                        required property var modelData
                        width: cmCol.width
                        implicitHeight: cmSubject.implicitHeight
                        height: implicitHeight
                        Text {
                            width: 110
                            text: cm.modelData.sha
                            color: Tokens.azure
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.sizeLabel
                            font.weight: Tokens.weightMedium
                        }
                        Text {
                            id: cmSubject
                            x: 110
                            width: cm.width - 110
                            text: cm.modelData.subject
                            color: Tokens.ink
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.sizeLabel
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
        }

        Field {
            label: "ACCEPT"
            value: root.job && root.job.acceptance ? String(root.job.acceptance) : ""
            maxLines: 3
        }

        Row {
            id: actions
            spacing: Tokens.sp5
            topPadding: Tokens.sp2
            Repeater {
                model: [
                    { label: "COPY PACKAGE", verb: "copy", target: "" },
                    { label: "OPEN IN DEVIN NEXT", verb: "open", target: "devin" },
                    { label: "OPEN IN HERMES", verb: "open", target: "hermes" }
                ]
                delegate: Item {
                    id: btn
                    required property var modelData
                    width: btnText.implicitWidth
                    height: btnText.implicitHeight + 8
                    Text {
                        id: btnText
                        text: btn.modelData.label
                        color: root.busy ? Tokens.textDim : Tokens.white
                        font.family: Tokens.fontFamily
                        font.pixelSize: 18
                        font.weight: Tokens.weightBold
                        font.letterSpacing: 18 * 0.08
                    }
                    Rectangle {
                        x: 0
                        y: btnText.implicitHeight + 4
                        width: btn.width
                        height: 2
                        color: Tokens.white
                        visible: hit.containsMouse && !root.busy
                    }
                    MouseArea {
                        id: hit
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: root.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
                        onClicked: root.call(btn.modelData.verb, btn.modelData.target)
                    }
                }
            }
        }

        Text {
            visible: root.reason !== "" || root.confirmation !== ""
            width: col.width
            text: root.reason !== "" ? root.reason : root.confirmation
            color: root.reason !== "" ? Tokens.amber : Tokens.acid
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.sizeLabel
            font.weight: Tokens.weightMedium
            wrapMode: Text.Wrap
        }
    }
}
