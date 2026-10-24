import QtQuick
import QtTest
import "../live"
import "../live/AccentMath.js" as Accent

// tst_icon_accents.qml - the ICONS-COLOUR gate on the model and the assets.
//
//   1. every apps.json app carries a usable accent ("#rrggbb") and a known tone;
//   2. every app's accent layer and structure layer load from disk (a missing
//      -accent.svg or a mask-only glyph fails here), and the accent layer is
//      the one drawn in white, so the run time colorization has something to
//      tint;
//   3. the rest tone is chromatic: Accent.muted(accent, 0.55) keeps at least
//      0.15 saturation for every app, so "plain white at rest" is impossible by
//      construction of the model.
//
// The RENDERED check (no icon renders plain white at rest) cannot live here:
// under the offscreen QPA plugin grabToImage never returns a result (measured
// on this Mac, software and rhi backends alike), so there is no pixel access
// inside qmltestrunner. tools/mac/icons-rest.sh renders the same tiles through
// tools/qml-shot.sh and measures the accent pixels per tile; the two together
// are the gate. Linux runs both.
TestCase {
    id: test
    name: "IconAccents"
    when: windowShown
    width: 800
    height: 200

    readonly property real minSat: 0.20
    property var apps: ({})
    property string loadError: ""

    function loadApps() {
        var xhr = new XMLHttpRequest()
        try {
            xhr.open("GET", Qt.resolvedUrl("../live/assets/apps.json"), false)
            xhr.send()
        } catch (e) {
            test.loadError = "xhr: " + String(e)
            return {}
        }
        if (xhr.responseText === undefined || xhr.responseText === null
                || String(xhr.responseText).length === 0) {
            test.loadError = "xhr returned nothing (status " + xhr.status + "); run with QML_XHR_ALLOW_FILE_READ=1"
            return {}
        }
        try {
            return JSON.parse(String(xhr.responseText))
        } catch (e) {
            test.loadError = "parse: " + String(e)
            return {}
        }
    }

    Component.onCompleted: {
        test.apps = test.loadApps()
        console.log("ICON_ACCENTS load: " + (test.loadError.length > 0 ? test.loadError
                    : (test.apps.apps ? test.apps.apps.length + " apps" : "no apps key")))
    }

    // One ToneGlyph per app, rest level, so the asset load state is real.
    Item {
        id: row
        width: 800
        height: 80
        Rectangle { anchors.fill: parent; color: "#06080a" }

        Repeater {
            model: test.apps.apps ? test.apps.apps : []
            delegate: ToneGlyph {
                required property var modelData
                required property int index
                x: 4 + index * 68
                y: 8
                glyph: String(modelData.glyph)
                accent: String(modelData.accent)
                baked: String(modelData.tone) === "baked"
                level: 0
                sourcePx: 128
            }
        }
    }

    // ---- 1. the model ------------------------------------------------------
    function test_accent_field() {
        verify(test.loadError === "", "apps.json readable: " + test.loadError)
        var list = test.apps.apps
        verify(list !== undefined && list.length > 0, "apps.json has apps")
        var bad = []
        for (var i = 0; i < list.length; i++) {
            var a = list[i]
            var name = String(a.id)
            if (!Accent.isHex(String(a.accent)))
                bad.push(name + ": accent " + JSON.stringify(a.accent))
            var tone = String(a.tone)
            if (tone !== "two" && tone !== "baked")
                bad.push(name + ": tone " + JSON.stringify(a.tone))
            if (String(a.glyph).length === 0)
                bad.push(name + ": no glyph")
        }
        compare(bad.length, 0, bad.join(" | "))
        console.log("ICON_ACCENTS field ok, " + list.length + " apps")
    }

    // ---- 2. the assets -----------------------------------------------------
    function test_assets_load() {
        verify(test.loadError === "", "apps.json readable")
        var tiles = []
        for (var i = 0; i < row.children.length; i++) {
            var it = row.children[i]
            if (it && it.glyph !== undefined)
                tiles.push(it)
        }
        compare(tiles.length, test.apps.apps.length, "one glyph per app")
        var bad = []
        for (var t = 0; t < tiles.length; t++) {
            var g = tiles[t]
            var name = String(g.glyph)
            tryVerify(function () { return g.ready }, 3000)
            if (!g.ready)
                bad.push(name + ": no layer loaded")
            if (g.baked)
                continue
            if (!g.accentReady)
                bad.push(name + ": no accent layer")
            if (g.structSource.length === 0)
                bad.push(name + ": no structure source")
        }
        compare(bad.length, 0, bad.join(" | "))
        console.log("ICON_ACCENTS assets ok, " + tiles.length + " glyphs")
    }

    // ---- 3. the rest tone stays chromatic ----------------------------------
    function test_rest_tone_is_chromatic() {
        verify(test.loadError === "", "apps.json readable")
        var list = test.apps.apps
        var bad = []
        for (var i = 0; i < list.length; i++) {
            var a = list[i]
            var name = String(a.id)
            var c = Accent.hsl(String(a.accent))
            var mutedSat = c[1] * 0.55
            if (mutedSat < test.minSat)
                bad.push(name + ": rest saturation " + mutedSat.toFixed(3))
            if (c[2] < 0.20)
                bad.push(name + ": accent lightness " + c[2].toFixed(3) + " is too dark to read")
        }
        compare(bad.length, 0, bad.join(" | "))
        console.log("ICON_ACCENTS rest tone ok, " + list.length + " hues")
    }
}
