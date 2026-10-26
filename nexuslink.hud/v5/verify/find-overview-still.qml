import QtQuick
import QtTest
import QtCore
import "../live"

// find-overview-still.qml - FIND-OVERVIEW renders, 1:1 at 2560 x 1440.
//
// Three states, the deck size, offscreen:
//   1 open-empty    Find just opened, empty query: places rail, breadcrumb,
//                   folders then files, item count, preview lane, no key pressed
//   2 typing        a query typed: the yuri hits replace the listing
//   3 deep          a deep folder with a file selected
//
//   cd v5/verify && nice -n 19 env QT_QPA_PLATFORM=offscreen \
//     QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic QML_XHR_ALLOW_FILE_READ=1 \
//     /opt/homebrew/opt/qt/bin/qmltestrunner -input find-overview-still.qml
//
// PNGs land in <temp>/find-overview-stills. Nothing on screen, no process.
TestCase {
    id: test
    name: "FindOverviewStill"
    when: windowShown
    width: 2560
    height: 1440

    readonly property string home: Qt.resolvedUrl("fixtures/explorer-home").toString().replace("file://", "")
    // Satoshi from the kit, so the render is the deck's type and not a fallback.
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Medium.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Bold.ttf") }
    FontLoader { source: Qt.resolvedUrl("../fonts/Satoshi-Black.ttf") }
    // StandardPaths hands back a url object here, so take the plain path first.
    readonly property string tmpPath: {
        var u = StandardPaths.writableLocation(StandardPaths.TempLocation).toString()
        return u.indexOf("file://") === 0 ? u.slice(7) : u
    }
    property string outDir: tmpPath + "/find-overview-stills"

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true

        Rectangle { anchors.fill: parent; color: "#06080a" }

        FindPill {
            id: find
            x: 0
            y: 0
            width: 2560
            height: 1440
            tick: 0
            home: test.home
            feeds: fakeFeeds
            fileOps: fakeOps
            macFeed: fakeMac
            launch: function (argv) { }
            thumbsAsync: false
            onOpenRequested: find.open = true
            onQueryEdited: q => find.query = q
            onCloseRequested: find.open = false
        }

        Item {
            id: fakeMac
            signal finished(string sub, string text)
            function read(sub) { finished(sub, "") }
        }

        // Explorer feed stand-in: counts, folder metadata, preview text, hashes.
        Item {
            id: fakeFeeds
            signal smartDone(string text)
            signal smartListDone(string key, int offset, string text)
            signal metaDone(string key, string text)
            signal thumbDone(string key, bool ok)
            signal textDone(string path, string text)
            signal hashDone(string dir, string text)
            property string smartReply: "1366|1222|9|812|96|41"
            function smartRead(roots) { Qt.callLater(function () { smartDone(smartReply) }) }
            function smartList(roots, key, offset) {
                var H = test.home
                var out = ""
                if (key === "images")
                    out = "1792790000|158|" + H + "/Pictures/pic-a.png\n1792789000|157|" + H + "/Pictures/pic-b.png"
                else if (key === "videos")
                    out = "1792790641|120000000|" + H + "/Videos/take-one.mp4"
                else if (key === "pdfs")
                    out = "1792780000|12|" + H + "/Downloads/manual.pdf"
                else if (key === "large")
                    out = "1792790641|120000000|" + H + "/Videos/take-one.mp4"
                else
                    out = "1792790641|2048|" + H + "/NEXUS_AI_CENTER/README.md"
                        + "\n1792790000|1024|" + H + "/Documents/report.txt"
                        + "\n1792789000|860|" + H + "/Documents/notes.md"
                var reply = out
                Qt.callLater(function () { smartListDone(key, offset, reply) })
            }
            function metaRead(key, path) { Qt.callLater(function () { metaDone(key, "1920x1080") }) }
            function thumb(key, path) { Qt.callLater(function () { thumbDone(key, false) }) }
            function textRead(p) {
                var reply = "NEXUS AI CENTER\n\n04_PROJECTS holds the build plans.\nHUD is the deck this window belongs to.\n"
                Qt.callLater(function () { textDone(p, reply) })
            }
            function hashRead(d) { Qt.callLater(function () { hashDone(d, "aaaa1111  ./notes.md\n") }) }
        }

        Item {
            id: fakeOps
            property var actions: ["copy", "move", "rename", "trash"]
            property var clipboard: ({ mode: "", paths: [] })
            function copyToClipboard(urls) { clipboard = { mode: "copy", paths: urls } }
            function cut(urls) { clipboard = { mode: "cut", paths: urls } }
            function paste(dir) { return false }
            function rename(url, name) { }
            function mkdir(dir, name) { }
            function trash(urls) { }
            function undo() { }
            function trashNeedsConfirm(urls) { return urls.length > 10 }
        }
    }

    property var ex: find.explorer

    function saveStill(name) {
        var done = false
        win.contentItem.grabToImage(function (r) {
            r.saveToFile(test.outDir + "/" + name + ".png")
            done = true
        })
        tryVerify(function () { return done }, 6000, "still " + name)
        console.log("still " + test.outDir + "/" + name + ".png")
    }

    function openFind() {
        win.requestActivate()
        wait(100)
        find.open = true
        find.focusInput()
        wait(80)
        var waited = 0
        while ((ex === null || ex.rowCount === 0) && waited < 3000) {
            wait(25)
            waited += 25
        }
        wait(500)
    }

    function test_stills() {
        // ---- 1 open-empty: the directory with no query and no key pressed
        openFind()
        compare(find.explorerOpen, true)
        ex.view = "list"
        ex.current = 0
        wait(600)
        saveStill("find-overview-empty")

        // ---- 2 typing: the yuri hits replace the listing
        find.results = [
            { path: test.home + "/NEXUS_AI_CENTER/README.md", title: "README.md" },
            { path: test.home + "/Documents/notes.md", title: "notes.md" },
            { path: test.home + "/Desktop/todo.md", title: "todo.md" },
            { path: test.home + "/Downloads/manual.pdf", title: "manual.pdf" }
        ]
        find.query = "the"
        wait(700)
        compare(find.explorerOpen, false)
        saveStill("find-overview-typing")

        // ---- 3 deep: a folder three levels down, a file selected
        find.query = ""
        find.results = []
        wait(300)
        ex.view = "list"
        ex.folder = test.home + "/NEXUS_AI_CENTER/04_PROJECTS/HAZE"
        ex.current = 0
        wait(800)
        compare(find.explorerOpen, true)
        saveStill("find-overview-deep")
    }
}
