import QtQuick
import QtTest
import "../live"

// still_explorer3.qml - stills for the explorer3 review: list with columns,
// mosaic, the Recent smart set, the context menu and a 3 item selection.
// Renders at the real panel size so a crop is 1:1. The feeds are a fake (no
// processes), the tree is the scratch home built for this run.
//
//   FLOCK: flock /tmp/hudlive-render.lock nice -n 19 ionice -c3 env \
//     DISPLAY=:0 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi \
//     QSG_RHI_BACKEND=opengl qmltestrunner -input still_explorer3.qml
TestCase {
    id: test
    name: "Explorer3Stills"
    when: windowShown
    width: 1840
    height: 1137

    readonly property string home: "/home/nexuslink/.hermes/cache/scratch/explorer3-home"
    property string outDir: "/home/nexuslink/.hermes/cache/scratch/hud-live/explorer3/stills"

    Window {
        id: win
        width: 1840
        height: 1137
        visible: true
        Rectangle { anchors.fill: parent; color: "#06080a" }

        FileExplorer {
            id: ex
            x: 0
            y: 0
            home: test.home
            feeds: fakeFeeds
            fileOps: fakeOps
            launch: function (argv) { }
        }

        Item {
            id: fakeFeeds
            signal smartDone(string text)
            signal smartListDone(string key, int offset, string text)
            signal metaDone(string key, string text)
            signal thumbDone(string key, bool ok)
            signal textDone(string path, string text)
            signal hashDone(string dir, string text)
            function smartRead(roots) { }
            function smartList(roots, key, offset) {
                var H = test.home
                var out = ""
                if (key === "images")
                    out = "1792790000|158|" + H + "/Pictures/pic-a.png\n1792789000|157|" + H + "/Pictures/pic-b.png\n1792788000|90|" + H + "/Pictures/extra.pdf"
                else if (key === "videos")
                    out = "1792790641|120000000|" + H + "/Videos/big-take.mp4\n1792790000|155|" + H + "/Videos/poster.png"
                else if (key === "pdfs")
                    out = "1792780000|12|" + H + "/Downloads/manual.pdf\n1792770000|9|" + H + "/Pictures/extra.pdf"
                else if (key === "large")
                    out = "1792790641|120000000|" + H + "/Videos/big-take.mp4"
                else
                    out = "1792790641|120000000|" + H + "/Videos/big-take.mp4"
                        + "\n1792790500|155|" + H + "/Videos/poster.png"
                        + "\n1792790400|158|" + H + "/Pictures/pic-a.png"
                        + "\n1792790300|12|" + H + "/Downloads/manual.pdf"
                        + "\n1792790200|120|" + H + "/NEXUS_AI_CENTER/04_PROJECTS/HAZE/notes.md"
                        + "\n1792790100|80|" + H + "/Documents/report.txt"
                        + "\n1792790000|40|" + H + "/Desktop/todo.md"
                Qt.callLater(function () { smartListDone(key, offset, out) })
                return true
            }
            function metaMake(key, path, kind) {
                var v = kind === "image" ? "64x48" : (kind === "video" ? "142.0" : "3")
                Qt.callLater(function () { metaDone(key, v) })
                return true
            }
            function thumbMake(k, p, kind, out) { return false }
            function textRead(p) { }
            function hashRead(d) { }
        }

        Item {
            id: fakeOps
            property var clipboard: ({ mode: "", paths: [] })
            property var lastResult: ({ op: "copy", ok: true })
            function copyToClipboard(u) { clipboard = { mode: "copy", paths: u } }
            function cut(u) { clipboard = { mode: "cut", paths: u } }
            function paste(d) { return true }
            function rename(a, b) { }
            function mkdir(a, b) { }
            function trash(u) { }
            function undo() { }
            function trashNeedsConfirm(u) { return u.length > 10 }
        }
    }

    function saveStill(name) {
        var done = false
        win.contentItem.grabToImage(function (r) {
            r.saveToFile(test.outDir + "/" + name + ".png")
            done = true
        })
        tryVerify(function () { return done }, 6000, "still " + name)
    }

    function test_01_downloads_list() {
        ex.setPlace("downloads")
        ex.view = "list"
        ex.groupBy = "kind"
        ex.tick = 1
        wait(900)
        console.log("downloads rows", ex.rowCount, ex.listing)
        saveStill("e3-downloads-list")
    }

    function test_02_pictures_mosaic() {
        ex.setPlace("pictures")
        ex.view = "auto"
        ex.groupBy = "none"
        ex.tick = 2
        wait(900)
        console.log("pictures rows", ex.rowCount, ex.mode)
        saveStill("e3-pictures-mosaic")
    }

    function test_03_recent_smart() {
        ex.setPlace("home")
        ex.view = "list"
        ex.tick = 3
        wait(300)
        ex.setSmart("recent")
        wait(900)
        console.log("recent rows", ex.rowCount, ex.listing)
        saveStill("e3-recent")
    }

    function test_04_context_menu() {
        ex.setSmart("recent")
        wait(200)
        ex.setPlace("downloads")
        ex.view = "list"
        wait(900)
        ex.openMenu(0, 120, 240)
        wait(400)
        saveStill("e3-menu")
    }

    function test_05_three_selected() {
        ex.menu = null
        ex.setPlace("pictures")
        ex.view = "list"
        wait(900)
        ex.selectOnly(0)
        for (var i = 1; i < Math.min(3, ex.rowCount); i++)
            ex.toggleSel(i)
        ex.tick = 5
        wait(500)
        console.log("selected", ex.selCount, ex.selSummary)
        saveStill("e3-selected")
    }
}
