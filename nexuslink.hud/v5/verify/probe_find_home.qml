import QtQuick
import QtTest
import QtCore
import "../live"

// probe_find_home.qml - the live Find open-empty state against the REAL home
// directory, for tools/linux/find-home-gate.sh.
//
// Prints three lines the gate script reads:
//   FINDHOMEPATH <abs path>            the home the probe listed
//   FINDCLOSED ok|bad                  closed Find owns no item and no model
//   FINDROWS <n> <json array of names> the rows drawn with an empty query
//
// The gate compares FINDROWS against `ls -1` of the same path, so the listing
// is checked by a tool that does not share the model. Offscreen only.
TestCase {
    id: test
    name: "FindHome"
    when: windowShown
    width: 2560
    height: 1440

    readonly property string homePath: {
        var u = StandardPaths.writableLocation(StandardPaths.HomeLocation).toString()
        return u.indexOf("file://") === 0 ? u.slice(7) : u
    }

    Item {
        id: fakeFeeds
        signal smartDone(string text)
        signal smartListDone(string key, string offset, string text)
        signal metaDone(string key, string text)
        signal thumbDone(string key, bool ok)
        signal textDone(string path, string text)
        signal hashDone(string dir, string text)
        property string filterOut: ""
        function smart() { filterOut = "" }
    }

    Item {
        id: fakeOps
        function call() { }
    }

    Item {
        id: fakeMac
        signal finished(string sub, string text)
        function read(sub) { finished(sub, "") }
    }

    Window {
        id: win
        width: 2560
        height: 1440
        visible: true

        Rectangle { anchors.fill: parent; color: "#06080a" }

        FindPill {
            id: find
            anchors.fill: parent
            tick: 0
            home: test.homePath
            feeds: fakeFeeds
            fileOps: fakeOps
            macFeed: fakeMac
            launch: function (argv) { }
            thumbsAsync: false
            onOpenRequested: find.open = true
            onQueryEdited: q => find.query = q
            onCloseRequested: find.open = false
        }
    }

    function names() {
        var ex = find.explorer
        var out = []
        if (!ex)
            return out
        for (var i = 0; i < ex.rowCount; i++) {
            var r = ex.rowAt(i)
            if (!r || r.isHeader === true)
                continue
            out.push(String(r.name))
        }
        return out
    }

    function test_find_home() {
        // closed: nothing instantiated
        find.open = false
        wait(200)
        var closedOk = find.explorer === null && find.explorerOpen === false
        console.log("FINDCLOSED " + (closedOk ? "ok" : "bad") + " item=" + find.explorer)

        // open with an empty query: the directory, no key pressed
        win.requestActivate()
        wait(60)
        find.open = true
        var waited = 0
        while ((find.explorer === null || find.explorer.rowCount === 0) && waited < 5000) {
            wait(1)
            waited += 1
        }
        wait(300)
        console.log("FINDHOMEPATH " + homePath)
        var n = names()
        console.log("FINDROWS " + n.length + " " + JSON.stringify(n))
        verify(find.explorerOpen === true, "empty query rests on the directory")
    }
}
