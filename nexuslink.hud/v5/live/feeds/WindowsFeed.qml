pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Hyprland

// WindowsFeed.qml - Hyprland toplevel reader for the launcher band.
//
// Live (default): every Hyprland.toplevels entry becomes { cls, title, focused,
// urgent }. cls is lastIpcObject["class"] (hyprctl's class, the XWayland
// WM_CLASS or the Wayland app_id), falling back to wayland.appId. focused is the
// toplevel's activated flag. urgent is the Hyprland urgent flag, which is the
// attention state.
//
// Fixture: set fixtureUrl (a JSON file, shape { "windows": [ { "class",
// "title", "activated", "urgent" } ] }) or fixtureWindows (the same array in
// memory). Hyprland is then not read. Renders and tests use this path.
//
// stateFor(app) matches the windows against the app and returns
// { running, focused, attention, title }. It is the only function the launcher
// calls. The class rules below are the source of truth for the match.
Item {
    id: root

    // The feed draws nothing. Item (not QtObject) so the Instantiator below
    // can sit inside it.
    visible: false
    width: 0
    height: 0

    property url fixtureUrl: ""
    property var fixtureWindows: null
    readonly property bool fixtureMode: fixtureUrl.toString().length > 0 || fixtureWindows !== null
    property string fixtureError: ""

    // Normalised toplevels: [{ cls, title, focused, urgent }].
    property var windows: []
    readonly property int count: windows.length

    // App id -> window class rules, lower case. A rule ending in "*" matches as a
    // prefix. Where the source is not verified it is named in the comment.
    //   hermes     StartupWMClass=Hermes (hermes-desktop.desktop) and
    //              com.nousresearch.hermes (the user desktop entry the command runs)
    //   devin      StartupWMClass=Devin (devin-desktop.desktop)
    //   files      org.gnome.Nautilus (app id; Nautilus on Wayland)
    //   terminal   StartupWMClass=foot (foot.desktop)
    //   chromium   StartupWMClass=chromium (chromium.desktop)
    //   discord, x, youtube, whatsapp
    //              Chromium --app windows: chrome-<host>__<path>-<profile>.
    //              Form inferred from Chromium's naming, not observed on this
    //              machine (hyprctl showed no clients when this was written).
    //   obs        StartupWMClass=obs (com.obsproject.Studio.desktop)
    //   arc-raiders  PioneerGame.exe. The executable from Heroic's
    //              legendary installed.json for app 20f01ab5e0fa4e798c6d58eeb8d86989.
    //              Proton/Wine usually sets the window class to the exe name.
    //              NOT VERIFIED: the game was never started (no windows allowed).
    //              Heroic's own window (class Heroic) is deliberately not matched.
    readonly property var classRules: ({
        "hermes": ["hermes", "hermes*", "com.nousresearch.hermes"],
        // Observed live 2026-10-23: the window class is devin-desktop and
        // devin-desktop-next, not "Devin", so the exact rule never matched.
        "devin": ["devin", "devin*"],
        "files": ["org.gnome.nautilus"],
        "terminal": ["foot"],
        "chromium": ["chromium", "chromium-browser"],
        "discord": ["chrome-discord.com*"],
        "x": ["chrome-x.com*"],
        "youtube": ["chrome-www.youtube.com*"],
        "whatsapp": ["chrome-web.whatsapp.com*"],
        "obs": ["obs", "com.obsproject.studio"],
        "arc-raiders": ["pioneergame.exe"]
    })

    function rulesFor(app) {
        if (app && app.id && classRules[app.id] !== undefined)
            return classRules[app.id]
        // Other apps: match the desktop id without its suffix (chromium.desktop).
        var out = []
        if (app && app.launch && app.launch.mode === "desktop" && app.launch.id)
            out.push(String(app.launch.id).replace(/\.desktop$/, ""))
        return out
    }

    function ruleMatches(rule, cls) {
        var r = String(rule).toLowerCase()
        var c = String(cls).toLowerCase()
        if (r.length === 0)
            return false
        if (r.charAt(r.length - 1) === "*")
            return c.indexOf(r.slice(0, -1)) === 0
        return c === r
    }

    // running: any matching toplevel. focused: a matching toplevel is the active
    // window. attention: a matching toplevel has the urgent flag.
    function stateFor(app) {
        var rules = rulesFor(app)
        var st = { running: false, focused: false, attention: false, title: "" }
        for (var i = 0; i < windows.length; i++) {
            var w = windows[i]
            var hit = false
            for (var k = 0; k < rules.length && !hit; k++)
                hit = ruleMatches(rules[k], w.cls)
            if (!hit)
                continue
            st.running = true
            if (w.focused)
                st.focused = true
            if (w.urgent)
                st.attention = true
            if (st.title.length === 0)
                st.title = String(w.title)
        }
        return st
    }

    function normalise(raw) {
        var out = []
        for (var i = 0; i < raw.length; i++) {
            var t = raw[i] || {}
            out.push({
                cls: String(t["class"] || ""),
                title: String(t.title || ""),
                focused: t.activated === true,
                urgent: t.urgent === true
            })
        }
        return out
    }

    onFixtureWindowsChanged: {
        if (fixtureWindows !== null)
            windows = normalise(fixtureWindows)
    }

    function loadFixture() {
        if (fixtureUrl.toString().length === 0)
            return
        var xhr = new XMLHttpRequest()
        xhr.open("GET", fixtureUrl)
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            try {
                var j = JSON.parse(xhr.responseText)
                root.windows = root.normalise(j.windows ? j.windows : j)
                root.fixtureError = ""
            } catch (e) {
                root.windows = []
                root.fixtureError = String(e)
            }
        }
        xhr.send()
    }
    onFixtureUrlChanged: loadFixture()
    Component.onCompleted: {
        if (fixtureMode && fixtureWindows === null)
            loadFixture()
    }

    // ---- live: Hyprland toplevels -----------------------------------------
    // Read the model directly instead of through an Instantiator: fewer
    // objects, and no `objects` (a Qt 5 API that is undefined in Qt 6) to trip
    // over. The Instantiator version threw "Cannot read property 'length'" once
    // per second in the live journal on the first install (2026-10-23 23:09).
    function syncLive() {
        if (fixtureMode)
            return
        var out = []
        var model = Hyprland.toplevels
        var vals = model ? model.values : null
        for (var i = 0; vals && i < vals.length; i++) {
            var t = vals[i]
            if (!t)
                continue
            var ipc = t.lastIpcObject
            var cls = ipc && ipc["class"] ? String(ipc["class"]) : ""
            if (cls.length === 0 && t.wayland)
                cls = String(t.wayland.appId)
            out.push({
                cls: cls,
                title: String(t.title || ""),
                focused: t.activated === true,
                urgent: t.urgent === true
            })
        }
        if (out.length !== root.windows.length)
            console.log("v5 windows feed: " + out.length + " toplevel(s)")
        root.windows = out
    }
    Connections {
        target: Hyprland.toplevels
        function onValuesChanged() { root.syncLive() }
    }
    Component.onCompleted: root.syncLive()
}
