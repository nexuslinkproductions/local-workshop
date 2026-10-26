import QtQuick
import QtTest
import "../kit"
import "../live"

// tst_job_detail.qml - the shared job popup (card t_73c2dc9f, part JOB-DETAIL).
//
// Held here:
//   1. every field of the job object reaches the screen, read only: title,
//      state (word), host (word), age (words), NEXT or BLOCKER, project folder,
//      branch, the last 5 events, the latest 3 commits, acceptance;
//   2. the buttons call the ONE runner with exactly
//      [packCommand, "copy", jobPath] and [packCommand, "open", "devin"|"hermes"|"mac",
//      jobPath] and nothing else: no shell strings, no pack logic in QML;
//      the mac action exists for a card whose host is Mac only, and a dry run
//      appends --dry-run to a launch and never to a copy;
//   3. a non zero exit shows its single line in amber (that is how job-pack's
//      game mode refusal reaches the popup), a zero exit clears it;
//   4. with no runner wired the popup says so in amber instead of failing
//      silently;
//   5. no text under 16 px and nothing draws outside 860 px.
//
// Run: tools/mac/run-qml-tests.sh tst_job_detail
TestCase {
    id: test
    name: "JobDetail"
    when: windowShown

    property var job: ({})
    property var calls: []
    property int lastCode: 0
    property string lastText: ""

    // the fake job-pack: records argv, answers with whatever the case set
    function fakeRunner(argv, cb) {
        test.calls = test.calls.concat([argv])
        if (cb)
            cb(test.lastCode, test.lastText)
    }

    function fixtureJob() {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "fixtures/jobs.json", false)
        xhr.send()
        var feed = JSON.parse(xhr.responseText)
        return feed.jobs[0]
    }

    function collectTexts(node, out) {
        var kids = node.children
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i]
            if (c.font !== undefined && c.text !== undefined && c.visible)
                out.push(c)
            collectTexts(c, out)
        }
        return out
    }

    Window {
        id: win
        width: 1000
        height: 820
        visible: true
        color: Tokens.field

        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
        FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }

        Rectangle { anchors.fill: parent; color: Tokens.field }

        JobDetail {
            id: detail
            x: 20
            y: 20
            job: test.job
            runner: test.fakeRunner
        }

        SignalSpy {
            id: closeSpy
            target: detail
            signalName: "closeRequested"
        }

        property alias detailRef: detail
        property alias closeSpyRef: closeSpy
    }

    function test_fields_from_the_job() {
        var job = test.fixtureJob()
        test.job = job
        var d = win.detailRef
        tryCompare(d, "ageText", d.words(job.age_s), 1000)
        compare(d.stateWord, job.state)
        compare(d.empty, false)
        compare(d.width, 860, "the approved width")
        verify(d.height >= 700, "the popup must hold the whole card, saw " + d.height)
        var texts = collectTexts(d, [])
        var blob = ""
        for (var i = 0; i < texts.length; i++)
            blob += texts[i].text + "\n"
        verify(blob.indexOf(job.title.substring(0, 24)) >= 0, "title missing")
        verify(blob.indexOf(job.host) >= 0, "host missing")
        verify(blob.indexOf(job.workspace) >= 0, "project folder missing")
        verify(blob.indexOf("LAST 5 EVENTS") >= 0, "events label missing")
        verify(blob.indexOf("LATEST COMMITS") >= 0, "commits label missing")
        verify(blob.indexOf("ACCEPTANCE") >= 0, "acceptance label missing")
        compare(d.events.length, Math.min(5, job.events.length), "events capped at 5")
        // event times come from ts: the feed never writes age_s, so a line that
        // says "unknown" means the reader is looking at the wrong key
        for (i = 0; i < d.events.length; i++) {
            var line = d.eventLine(d.events[i])
            verify(line.indexOf("unknown") < 0, "event time not read: " + line)
            // the event text must be a sentence: a raw payload that reaches the
            // popup starts with a brace or a bracket
            var body = String(d.events[i].text)
            verify(body.charAt(0) !== "{" && body.charAt(0) !== "[",
                   "raw payload in an event line: " + body)
        }
        compare(d.commits.length, Math.min(3, job.commits.length), "commits capped at 3")
    }

    function test_copy_button_argv() {
        test.job = test.fixtureJob()
        test.calls = []
        test.lastCode = 0
        test.lastText = "pack copied (1412 bytes, ~352 tokens)"
        var d = win.detailRef
        d.call("copy", "")
        compare(test.calls.length, 1, "one call")
        var argv = test.calls[0]
        compare(argv.length, 3, "argv is verb plus path")
        compare(argv[0], "job-pack")
        compare(argv[1], "copy")
        compare(argv[2], test.job.jobPath)
        tryCompare(d, "confirmation", "package on the clipboard", 1000)
        compare(d.reason, "")
    }

    function test_open_buttons_argv() {
        test.job = test.fixtureJob()
        test.calls = []
        test.lastCode = 0
        test.lastText = "starting devin in /tmp/work"
        var d = win.detailRef
        d.call("open", "devin")
        d.call("open", "hermes")
        compare(test.calls.length, 2)
        compare(test.calls[0].join("|"), "job-pack|open|devin|" + test.job.jobPath)
        compare(test.calls[1].join("|"), "job-pack|open|hermes|" + test.job.jobPath)
        compare(d.reason, "")
    }

    function test_mac_button_only_for_mac_jobs() {
        var job = test.fixtureJob()
        var d = win.detailRef
        test.job = job
        wait(60)
        compare(d.str(d.job.host), "Mac", "the fixture is a Mac card")
        var seen = 0
        var texts = collectTexts(d, [])
        for (var i = 0; i < texts.length; i++)
            if (texts[i].text === "OPEN ON MAC IN HERMES")
                seen++
        compare(seen, 1, "a Mac card offers the Mac launch")
        // the same card as this box sees it: no fourth action
        var local = JSON.parse(JSON.stringify(job))
        local.host = "Linux"
        test.job = local
        wait(60)
        texts = collectTexts(d, [])
        for (i = 0; i < texts.length; i++)
            verify(texts[i].text !== "OPEN ON MAC IN HERMES",
                   "a Linux card must not offer the Mac launch")
        // the three that already worked still work on a Mac card
        test.job = job
        wait(60)
        texts = collectTexts(d, [])
        var labels = ""
        for (i = 0; i < texts.length; i++)
            labels += texts[i].text + "\n"
        verify(labels.indexOf("COPY PACKAGE") >= 0, "copy is gone")
        verify(labels.indexOf("OPEN IN DEVIN NEXT") >= 0, "devin is gone")
        verify(labels.indexOf("OPEN IN HERMES") >= 0, "hermes is gone")
    }

    function test_mac_button_argv_dry_run() {
        test.job = test.fixtureJob()
        test.calls = []
        test.lastCode = 0
        test.lastText = "dry-run mac-open: ssh -T mac hermes -p default chat"
        var d = win.detailRef
        d.dryRun = true
        d.call("open", "mac")
        compare(test.calls.length, 1, "one call")
        compare(test.calls[0].join("|"),
                "job-pack|open|mac|" + test.job.jobPath + "|--dry-run",
                "the Mac launch is a fixed argv plus the flag")
        tryCompare(d, "confirmation", "opening the card on the Mac", 1000)
        // a copy never takes the flag: job-pack answers an unknown argument with
        // the usage line and the clipboard would get nothing
        test.calls = []
        d.call("copy", "")
        compare(test.calls[0].length, 3, "copy is verb plus path, flag never added")
        d.dryRun = false
    }

    function test_pack_command_is_replaceable() {
        test.job = test.fixtureJob()
        var d = win.detailRef
        test.calls = []
        d.packCommand = "/home/marcel/bin/job-pack"
        d.call("copy", "")
        compare(test.calls[0][0], "/home/marcel/bin/job-pack",
                "the command comes from the property, never a literal")
        d.packCommand = "job-pack"
    }

    function test_refusal_line_is_amber() {
        test.job = test.fixtureJob()
        var d = win.detailRef
        test.calls = []
        test.lastCode = 3
        test.lastText = "game mode: ArcRaiders holds DP-2, launch refused"
        d.call("open", "devin")
        tryCompare(d, "reason", test.lastText, 1000)
        var texts = collectTexts(d, [])
        var found = null
        for (var i = 0; i < texts.length; i++)
            if (texts[i].text === test.lastText)
                found = texts[i]
        verify(found !== null, "reason line not drawn")
        compare(String(found.color).toUpperCase(), "#FFB454", "reason must be amber")
        compare(String(found.color).toUpperCase(), String(Tokens.amber).toUpperCase())
    }

    function test_no_runner_is_honest() {
        test.job = test.fixtureJob()
        var d = win.detailRef
        var keep = d.runner
        d.runner = null
        d.call("copy", "")
        compare(d.reason, "no command runner wired in this build")
        d.runner = keep
    }

    function test_missing_path_is_refused() {
        var d = win.detailRef
        var keepJob = test.job
        var copy = JSON.parse(JSON.stringify(keepJob))
        copy.jobPath = ""
        test.job = copy
        test.calls = []
        d.call("copy", "")
        compare(test.calls.length, 0, "no call without a package path")
        compare(d.reason, "no job package path in the feed")
        test.job = keepJob
    }

    function test_text_floor_and_bounds() {
        var d = win.detailRef
        test.job = test.fixtureJob()
        wait(60)
        var texts = collectTexts(d, [])
        verify(texts.length >= 12, "too few text items, saw " + texts.length)
        for (var i = 0; i < texts.length; i++) {
            var t = texts[i]
            verify(t.font.pixelSize >= 16,
                   "text under 16 px: '" + t.text + "' at " + t.font.pixelSize)
            var gx = t.mapToItem(d, 0, 0)
            verify(gx.x >= -1, "text left of the popup: '" + t.text + "'")
            verify(gx.x + t.width <= d.width + 1, "text right of the popup: '" + t.text + "'")
        }
    }

    function test_empty_job() {
        test.job = ({})
        wait(40)
        var d = win.detailRef
        compare(d.empty, true)
        var texts = collectTexts(d, [])
        var sawEmpty = false
        for (var i = 0; i < texts.length; i++)
            if (texts[i].text === "no job selected")
                sawEmpty = true
        verify(sawEmpty, "an empty job must say so")
    }
}
