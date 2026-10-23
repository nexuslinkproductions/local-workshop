pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import Qt.labs.folderlistmodel
import "../kit"

// FileExplorer.qml - file explorer inside the Find overlay (deck coordinates).
//
// FindPill loads this with a Loader that is active only while the explorer is
// open, so a closed explorer costs nothing. Local folders: two FolderListModels
// (folders, files), merged in JS on each change (FolderListModel cannot list
// folders first). Mac place: one ssh read per navigation, cached 30 s, read only.
// Keys reach this item through FindPill's input (handleKey).
// Quickshell is not imported here (the harness cannot load it): the host passes
// home and launch in (FindPill <- DeckView <- DeckV5).
Item {
    id: root

    // ---- inputs (set by FindPill) ----------------------------------------
    property string home: ""
    property string filterText: ""
    property real tick: 0          // FindPill tick; drives the Mac age text
    property bool thumbs: true     // false in still renders that must hold pixels

    // ---- outputs ---------------------------------------------------------
    property int current: 0
    signal currentPicked(int i)
    signal fileOpened(string path)

    // ---- seams ---------------------------------------------------------------
    // launch: argv of a detached process (xdg-open, wl-copy). Inert until the host
    // wires Quickshell.execDetached, so an unwired explorer starts nothing.
    property var launch: function (argv) { }
    // macFeed: feeds/MacFolderFeed.qml (host-owned Process). read(sub) starts one read;
    // finished(sub, text) answers. Null until the host wires it.
    property var macFeed: null
    // ---- state -----------------------------------------------------------
    property string place: "local"      // "local" | "mac"
    property string folder: home        // local absolute path
    property string macSub: ""          // Mac path under ~/NEXUS_AI_CENTER
    property string sortBy: "name"      // name | modified | size
    property bool showHidden: false
    property string note: ""
    property string macState: "idle"    // idle | loading | fresh | error
    property real macAt: 0             // ms epoch of the listing on screen
    property int macSpawns: 0           // diagnostics: ssh reads started
    readonly property int macMaxAgeMs: 30000
    readonly property int listRows: 15

    property var macCache: ({})

    readonly property var places: [
        { key: "home", word: "Home", path: home },
        { key: "nexus", word: "NEXUS_AI_CENTER", path: home + "/NEXUS_AI_CENTER" },
        { key: "downloads", word: "Downloads", path: home + "/Downloads" },
        { key: "pictures", word: "Pictures", path: home + "/Pictures" },
        { key: "videos", word: "Videos", path: home + "/Videos" },
        { key: "documents", word: "Documents", path: home + "/Documents" },
        { key: "desktop", word: "Desktop", path: home + "/Desktop" },
        { key: "mac", word: "Mac", path: "" }
    ]

    // ---- helpers -----------------------------------------------------------
    function shq(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }

    function sizeText(bytes) {
        var b = Number(bytes)
        if (!(b >= 0))
            return ""
        if (b < 1024) return b + " B"
        if (b < 1048576) return (b / 1024).toFixed(0) + " KB"
        if (b < 1073741824) return (b / 1048576).toFixed(1) + " MB"
        return (b / 1073741824).toFixed(1) + " GB"
    }

    function dateText(ms) {
        var n = Number(ms)
        return n > 0 ? Qt.formatDateTime(new Date(n), "yyyy-MM-dd hh:mm") : ""
    }

    function kindOf(name, isDir) {
        if (isDir) return "dir"
        var dot = name.lastIndexOf(".")
        var e = dot < 0 ? "" : name.slice(dot + 1).toLowerCase()
        if (["png", "jpg", "jpeg", "webp"].indexOf(e) >= 0) return "image"
        if (["md", "markdown"].indexOf(e) >= 0) return "md"
        if (["py", "rs", "js", "ts", "qml", "sh", "json", "yaml", "yml", "toml", "c", "h", "cpp"].indexOf(e) >= 0) return "code"
        if (["txt", "doc", "docx", "odt", "rtf", "org", "csv"].indexOf(e) >= 0) return "doc"
        if (e === "pdf") return "pdf"
        if (["mp4", "mkv", "webm", "mov", "avi", "m4v"].indexOf(e) >= 0) return "video"
        return "file"
    }

    function kindColor(kind) {
        if (kind === "dir") return Tokens.ice
        if (kind === "md") return Tokens.ice
        if (kind === "code") return Tokens.azure
        if (kind === "doc" || kind === "image") return Tokens.cyan
        if (kind === "pdf" || kind === "video") return Tokens.white
        return Tokens.textDim
    }

    // Folders first, then the chosen key; name breaks ties.
    function cmp(a, b) {
        if (a.isDir !== b.isDir)
            return a.isDir ? -1 : 1
        var r = 0
        if (sortBy === "modified") r = b.mtime - a.mtime
        else if (sortBy === "size") r = b.size - a.size
        if (r !== 0)
            return r
        return a.name.toLowerCase().localeCompare(b.name.toLowerCase())
    }

    // Build the visible rows from plain entries: hidden and name filter, sort.
    function fill(entries) {
        var q = String(filterText).trim().toLowerCase()
        var keep = []
        for (var i = 0; i < entries.length; i++) {
            var e = entries[i]
            if (!showHidden && e.name.charAt(0) === ".")
                continue
            if (q.length > 0 && e.name.toLowerCase().indexOf(q) < 0)
                continue
            keep.push(e)
        }
        keep.sort(cmp)
        rows.clear()
        for (var j = 0; j < keep.length; j++) {
            var k = keep[j]
            rows.append({ name: k.name, path: k.path, kind: k.kind, size: k.size,
                          mtime: k.mtime, url: k.url, rel: k.rel || "" })
        }
        current = Math.max(0, Math.min(current, rows.count - 1))
    }

    ListModel { id: rows }
    readonly property int rowCount: rows.count
    function rowAt(i) { return rows.get(i) }

    // ---- local folders ------------------------------------------------------
    function fileUrl(p) {
        if (String(p) === "")
            return ""
        return "file://" + String(p).split("/").map(encodeURIComponent).join("/")
    }

    function showLocal() {
        if (place !== "local")
            return
        if (dirModel.status === FolderListModel.Loading || fileModel.status === FolderListModel.Loading)
            return
        var out = []
        var m, i, p
        m = dirModel
        for (i = 0; i < m.count; i++) {
            p = String(m.get(i, "filePath"))
            out.push({ name: String(m.get(i, "fileName")), path: p, isDir: true, kind: "dir",
                       size: 0, mtime: Number(m.get(i, "fileModified")), url: fileUrl(p) })
        }
        m = fileModel
        for (i = 0; i < m.count; i++) {
            p = String(m.get(i, "filePath"))
            var nm = String(m.get(i, "fileName"))
            out.push({ name: nm, path: p, isDir: false, kind: kindOf(nm, false),
                       size: Number(m.get(i, "fileSize")), mtime: Number(m.get(i, "fileModified")),
                       url: fileUrl(p) })
        }
        note = ""
        fill(out)
    }

    FolderListModel {
        id: dirModel
        folder: root.fileUrl(root.folder)
        showDirs: true
        showFiles: false
        showDotAndDotDot: false
        showHidden: true   // the explorer filters hidden itself, so the toggle is instant
        onStatusChanged: root.showLocal()
    }
    FolderListModel {
        id: fileModel
        folder: root.fileUrl(root.folder)
        showDirs: false
        showFiles: true
        showDotAndDotDot: false
        showHidden: true
        onStatusChanged: root.showLocal()
    }

    // ---- Mac place: one read-only ssh call per navigation (MacFolderFeed.qml)
    Connections {
        target: root.macFeed
        function onFinished(sub, text) { root.macDone(sub, text) }
    }

    function macFetch(sub) {
        macSub = sub
        var hit = macCache[sub]
        if (hit && Date.now() - hit.at < macMaxAgeMs) {
            macState = "fresh"
            macAt = hit.at
            fill(hit.entries)
            return
        }
        macState = "loading"
        note = ""
        rows.clear()
        macSpawns++
        if (macFeed)
            macFeed.read(sub)
        else
            macDone(sub, "")
    }

    function macDone(sub, text) {
        if (sub !== macSub || macState !== "loading")
            return
        var t = String(text)
        if (t.indexOf("__OK__\n") !== 0) {
            macState = "error"
            rows.clear()
            return
        }
        var entries = []
        var lines = t.split("\n")
        for (var i = 1; i < lines.length && entries.length < 500; i++) {
            var parts = lines[i].split("|")
            if (parts.length < 4)
                continue
            var nm = parts.slice(3).join("|")
            var isDir = parts[0] === "Directory"
            var rel = sub === "" ? nm : sub + "/" + nm
            entries.push({ name: nm, path: "~/NEXUS_AI_CENTER/" + rel, rel: rel, isDir: isDir,
                           kind: kindOf(nm, isDir), size: Number(parts[1]) || 0,
                           mtime: (Number(parts[2]) || 0) * 1000, url: "" })
        }
        macCache[sub] = { at: Date.now(), entries: entries }
        macAt = Date.now()
        macState = "fresh"
        fill(entries)
    }

    function macAgeS() {
        root.tick
        return Math.max(0, Math.floor((Date.now() - macAt) / 1000))
    }
    function macStale() {
        root.tick
        return macState === "fresh" && Date.now() - macAt >= macMaxAgeMs
    }

    // ---- navigation --------------------------------------------------------
    function setPlace(key) {
        var p = null
        for (var i = 0; i < places.length; i++)
            if (places[i].key === key) p = places[i]
        if (!p)
            return
        current = 0
        note = ""
        if (p.key === "mac") {
            place = "mac"
            macFetch("")
        } else {
            place = "local"
            folder = p.path
            macState = "idle"
            showLocal()
        }
    }

    function goInto(i) {
        var r = rows.get(i)
        if (!r || r.kind !== "dir")
            return
        current = 0
        if (place === "local") {
            folder = r.path
        } else {
            macFetch(macSub === "" ? r.name : macSub + "/" + r.name)
        }
    }

    function goUp() {
        current = 0
        if (place === "local") {
            var p = folder.replace(/\/+$/, "")
            var k = p.lastIndexOf("/")
            folder = k <= 0 ? "/" : p.slice(0, k)
        } else if (macSub !== "") {
            var j = macSub.lastIndexOf("/")
            macFetch(j < 0 ? "" : macSub.slice(0, j))
        }
    }

    // Crumbs for the breadcrumb: {label, go} where go runs on click.
    function crumbs() {
        var out = []
        if (place === "mac") {
            out.push({ label: "Mac", key: "mac" })
            out.push({ label: "NEXUS_AI_CENTER", macSub: "" })
            if (macSub !== "") {
                var segs = macSub.split("/")
                var acc = ""
                for (var i = 0; i < segs.length; i++) {
                    acc = acc === "" ? segs[i] : acc + "/" + segs[i]
                    out.push({ label: segs[i], macSub: acc })
                }
            }
            return out
        }
        var rel = folder === home ? "" : (folder.indexOf(home + "/") === 0 ? folder.slice(home.length + 1) : null)
        if (rel === null) {
            out.push({ label: "/", path: "/" })
            var parts = folder.split("/").filter(function (s) { return s.length > 0 })
            var pacc = ""
            for (var q = 0; q < parts.length; q++) {
                pacc += "/" + parts[q]
                out.push({ label: parts[q], path: pacc })
            }
        } else {
            out.push({ label: "~", path: home })
            var rs = rel === "" ? [] : rel.split("/")
            var racc = home
            for (var r2 = 0; r2 < rs.length; r2++) {
                racc += "/" + rs[r2]
                out.push({ label: rs[r2], path: racc })
            }
        }
        return out
    }

    function jumpTo(c) {
        current = 0
        if (c.key === "mac") setPlace("mac")
        else if (c.macSub !== undefined) macFetch(c.macSub)
        else { place = "local"; folder = c.path; macState = "idle"; showLocal() }
    }

    function openRow(i) {
        var r = rows.get(i)
        if (!r)
            return
        if (r.kind === "dir") {
            goInto(i)
        } else if (place === "local") {
            launch(["xdg-open", String(r.path)])
            fileOpened(String(r.path))
        } else {
            note = "Mac files open on the Mac only. Copy the path instead."
        }
    }

    function copyRow(i) {
        var r = rows.get(i)
        if (!r)
            return
        launch(["wl-copy", String(r.path)])
        note = "Copied " + String(r.path)
    }

    // FindPill input forwards keys here. Returns true when the key is used.
    function handleKey(key) {
        var n = rows.count
        if (key === Qt.Key_Up) {
            current = Math.max(0, current - 1)
            return true
        }
        if (key === Qt.Key_Down) {
            current = Math.min(Math.max(0, n - 1), current + 1)
            return true
        }
        if (key === Qt.Key_Return || key === Qt.Key_Enter) {
            if (n > 0) openRow(current)
            return true
        }
        if (key === Qt.Key_Backspace && String(filterText).length === 0) {
            goUp()
            return true
        }
        return false
    }

    onCurrentChanged: currentPicked(current)
    onShowHiddenChanged: showLocal()
    onFilterTextChanged: showLocal()
    onSortByChanged: showLocal()
    onPlaceChanged: current = 0

    // Plain first paint: no Mac read on open, only the local place.
    Component.onCompleted: showLocal()

    // ---- layout (panel 1520 x 980 at 520,400) -------------------------------
    width: 1520
    height: 980

    // Swallow clicks in the panel so they never reach Find's dismiss layer.
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: {} }

    // Places row: dot plus word, active place in white.
    Row {
        id: placeRow
        x: 16
        y: 0
        spacing: 26
        Repeater {
            model: root.places
            delegate: Item {
                id: placeItem
                required property var modelData
                readonly property bool active: root.place === "mac"
                    ? modelData.key === "mac"
                    : (modelData.key !== "mac" && root.folder === modelData.path)
                width: placeWord.implicitWidth + 22
                height: 40
                Rectangle {
                    x: 0
                    y: 16
                    width: 8
                    height: 8
                    radius: 4
                    color: placeItem.modelData.key === "mac" ? Tokens.cyan : Tokens.ice
                    opacity: placeItem.active ? 0.95 : 0.4
                }
                Text {
                    id: placeWord
                    x: 22
                    y: 8
                    text: placeItem.modelData.word
                    color: placeItem.active ? Tokens.white : Tokens.textCaption
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: placeItem.active ? 500 : 400
                    renderType: Text.NativeRendering
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setPlace(placeItem.modelData.key)
                }
            }
        }
    }

    // Breadcrumb, click a crumb to jump.
    Row {
        id: crumbRow
        x: 16
        y: 50
        width: 1200
        clip: true
        spacing: 10
        Repeater {
            model: root.crumbs()
            delegate: Text {
                id: crumb
                required property var modelData
                required property int index
                text: (index > 0 ? "> " : "") + modelData.label
                color: index === root.crumbs().length - 1 ? Tokens.white : Tokens.textCaption
                font.family: Tokens.fontFamily
                font.pixelSize: 18
                font.weight: 400
                renderType: Text.NativeRendering
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.jumpTo(crumb.modelData)
                }
            }
        }
    }

    // Hidden toggle, top right of the breadcrumb row.
    Text {
        x: 1520 - width - 16
        y: 50
        text: root.showHidden ? "Hidden: on" : "Hidden: off"
        color: Tokens.textCaption
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.showHidden = !root.showHidden
        }
    }

    // Column header: each name sorts (name, modified, size).
    Item {
        id: header
        x: 0
        y: 96
        width: parent.width
        height: 30
        readonly property var cols: [
            { key: "name", label: "Name", x: 72, w: 760, align: Text.AlignLeft },
            { key: "size", label: "Size", x: 880, w: 150, align: Text.AlignRight },
            { key: "modified", label: "Modified", x: 1050, w: 220, align: Text.AlignLeft }
        ]
        Repeater {
            model: header.cols
            delegate: Text {
                id: colLabel
                required property var modelData
                x: modelData.x
                width: modelData.w
                text: modelData.label
                horizontalAlignment: modelData.align
                color: root.sortBy === modelData.key ? Tokens.white : Tokens.textCaption
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: 500
                renderType: Text.NativeRendering
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.sortBy = colLabel.modelData.key
                }
                // sort chevron beside the active label: up for name (A to Z), down for size and modified (largest, newest first)
                Shape {
                    id: chev
                    visible: root.sortBy === colLabel.modelData.key
                    width: 12
                    height: 8
                    y: (colLabel.height - height) / 2
                    x: colLabel.modelData.align === Text.AlignRight ? colLabel.width - colLabel.contentWidth - 20 : colLabel.contentWidth + 8
                    readonly property bool up: colLabel.modelData.key === "name"
                    ShapePath {
                        fillColor: Tokens.white
                        strokeColor: "transparent"
                        startX: 0
                        startY: chev.up ? 8 : 0
                        PathLine { x: 6; y: chev.up ? 0 : 8 }
                        PathLine { x: 12; y: chev.up ? 8 : 0 }
                    }
                }
            }
        }
    }

    // The list. Delegates exist only for visible rows (cacheBuffer 0).
    ListView {
        id: list
        x: 0
        y: 132
        width: parent.width
        height: root.listRows * 52
        clip: true
        model: rows
        cacheBuffer: 0
        boundsBehavior: Flickable.StopAtBounds
        currentIndex: root.current
        opacity: root.macStale() ? 0.5 : 1
        Behavior on opacity { NumberAnimation { duration: 200 } }

        delegate: Item {
            id: rowItem
            required property int index
            required property string name
            required property string path
            required property string kind
            required property real size
            required property real mtime
            required property string url
            required property string rel
            readonly property bool sel: index === root.current
            readonly property bool isDir: kind === "dir"
            width: list.width
            height: 52

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 6
                anchors.rightMargin: 6
                radius: 12
                color: Qt.rgba(Tokens.ice.r, Tokens.ice.g, Tokens.ice.b, rowItem.sel ? 0.12 : (rowMouse.containsMouse ? 0.05 : 0))
            }

            // Icon slot: thumbnail for local images, else a dot-style glyph.
            Item {
                x: 16
                y: 6
                width: 40
                height: 40

                Image {
                    anchors.fill: parent
                    visible: rowItem.kind === "image" && root.place === "local" && root.thumbs
                    source: visible ? rowItem.url : ""
                    asynchronous: true
                    cache: true
                    sourceSize.width: 80
                    sourceSize.height: 80
                    fillMode: Image.PreserveAspectCrop
                }
                // folder: tab plus body, ice
                Item {
                    visible: rowItem.isDir
                    x: 2
                    y: 9
                    width: 36
                    height: 26
                    Rectangle { x: 0; y: 0; width: 15; height: 7; radius: 3; color: Tokens.ice; opacity: 0.6 }
                    Rectangle { x: 0; y: 5; width: 36; height: 21; radius: 5; color: Tokens.ice; opacity: 0.45 }
                }
                // file: page, tinted by kind
                Rectangle {
                    visible: !rowItem.isDir && !(rowItem.kind === "image" && root.place === "local" && root.thumbs)
                    x: 8
                    y: 4
                    width: 24
                    height: 32
                    radius: 4
                    color: root.kindColor(rowItem.kind)
                    opacity: 0.45
                    Rectangle { x: 4; y: 10; width: 16; height: 2; radius: 1; color: Tokens.field; opacity: 0.8 }
                    Rectangle { x: 4; y: 16; width: 12; height: 2; radius: 1; color: Tokens.field; opacity: 0.8 }
                }
            }

            Text {
                x: 72
                width: 760
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.name
                elide: Text.ElideMiddle
                color: rowItem.sel ? Tokens.white : (rowItem.isDir ? Tokens.ice : Tokens.textCaption)
                font.family: Tokens.fontFamily
                font.pixelSize: 18
                font.weight: rowItem.isDir ? 500 : 400
                renderType: Text.NativeRendering
            }
            Text {
                x: 880
                width: 150
                horizontalAlignment: Text.AlignRight
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.isDir ? "" : root.sizeText(rowItem.size)
                color: Tokens.textDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }
            Text {
                x: 1050
                width: 220
                anchors.verticalCenter: parent.verticalCenter
                text: root.dateText(rowItem.mtime)
                color: Tokens.textDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }

            MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) root.current = rowItem.index
                    else root.copyRow(rowItem.index)
                }
                onDoubleClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) root.openRow(rowItem.index)
                }
            }
        }
    }

    // Hairline scroll thumb, drawn only when the list overflows.
    Rectangle {
        visible: list.visibleArea.heightRatio < 1
        x: list.x + list.width - 8
        y: list.y + list.height * list.visibleArea.yPosition
        width: 3
        height: Math.max(24, list.height * list.visibleArea.heightRatio)
        radius: 1.5
        color: Tokens.ice
        opacity: 0.35
    }

    // Footer: count, Mac freshness, honest notes. Text is 16 px minimum.
    Text {
        x: 16
        y: 132 + root.listRows * 52 + 12
        width: parent.width - 32
        elide: Text.ElideRight
        text: {
            if (root.place === "mac") {
                if (root.macState === "loading") return "Reading the Mac, read only..."
                if (root.macState === "error") return "unreachable"
                if (root.macState === "fresh") return rows.count + " items on the Mac, read " + root.macAgeS() + " s ago" + (root.macStale() ? " (stale)" : "")
                return ""
            }
            if (root.note.length > 0) return root.note
            return rows.count + " items" + (root.showHidden ? ", hidden shown" : "")
        }
        color: root.place === "mac" && root.macState === "error" ? Tokens.amber
            : (root.macStale() ? Tokens.textDim : Tokens.textCaption)
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    Text {
        visible: rows.count === 0 && root.macState !== "loading" && root.macState !== "error"
        x: 0
        y: 132 + 40
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: "Nothing here"
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 18
        renderType: Text.NativeRendering
    }

}
