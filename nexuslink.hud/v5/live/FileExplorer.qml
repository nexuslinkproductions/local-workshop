pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import Qt.labs.folderlistmodel
import "../kit"

// FileExplorer.qml - the s11 file explorer inside the Find overlay.
//
// Panel 1840 x 1137 at 360,151 (FindPill's Loader). From top: places rail
// (9 places, Projects added), smart sets with real counts, hairline, breadcrumb
// of dot nodes, main area (mosaic for media folders, dot grid otherwise, list
// toggle), preview lane with relations on a hairline arc.
//
// COST. FindPill's Loader is active only while the explorer is open, so a closed
// explorer creates no models and runs nothing. Local folders: two FolderListModels
// merged in JS. Smart counts, thumbnail posters, text previews and folder hashes
// run in feeds/ExplorerFeeds.qml behind the `feeds` seam; each is requested
// lazily and the thumbnail queue runs at most 2 jobs at once.
//
// SEAMS (host-wired, null in tests): launch (argv), macFeed (ssh listing),
// feeds (ExplorerFeeds), fileOps (the FileOps worker owns copy/move/delete;
// this file only emits contextMenuRequested and never touches the filesystem).
//
// ASCII only. No em or en dashes.

Item {
    id: root

    // ---- inputs (FindPill wires these) ------------------------------------
    property string home: ""
    property string filterText: ""
    property real tick: 0
    property bool thumbs: true
    // yuri text hits for the typed query (FindPill's results while the explorer is open)
    property var searchResults: []

    // ---- seams -------------------------------------------------------------
    property var launch: function (argv) { }
    property var macFeed: null
    property var feeds: null
    property var fileOps: null

    // ---- outputs -----------------------------------------------------------
    property int current: 0
    signal currentPicked(int i)
    signal fileOpened(string path)
    signal activity()
    signal contextMenuRequested(string path, real sceneX, real sceneY)

    // ---- navigation state --------------------------------------------------
    property string place: "local"      // local | mac
    property string folder: home
    property string macSub: ""
    property string sortBy: "name"      // name | modified | size
    property bool showHidden: false
    property string note: ""
    property string view: "auto"        // auto | list

    // Mac read state
    property string macState: "idle"    // idle | loading | fresh | error
    property real macAt: 0
    property int macSpawns: 0
    readonly property int macMaxAgeMs: 30000
    property var macCache: ({})

    // Smart sets: counts from a bounded fd scan, cached 60 s.
    property var smartCounts: ({})
    property real smartAt: 0
    property bool smartBusy: false
    property int smartRuns: 0
    property string smartFilter: ""     // "" | recent | today | large | images | videos | pdfs
    readonly property int smartMaxAgeMs: 60000

    // Thumbnails: cache keyed by path + mtime, 2 concurrent jobs.
    property string thumbDir: home === "" ? "" : home + "/.cache/nexuslink-thumbs"
    property var thumbQueue: []
    property int thumbActive: 0
    property var thumbReady: ({})
    property int thumbTick: 0
    readonly property int thumbMaxActive: 2

    // Preview and relations
    property string previewPath: ""
    property string previewText: ""
    property string hashDir: ""
    property string hashText: ""

    // Folder child counts (one shared probe, visible folders only, max 12)
    property var dirCounts: ({})
    property var countQueue: []

    readonly property int panelW: 1840
    readonly property int panelH: 1137
    readonly property int mx: 26
    readonly property int mainX: 26
    readonly property int mainW: 1088
    readonly property int mainTop: 176
    readonly property int mainH: 897
    readonly property int previewX: 1166
    readonly property int previewW: 648

    width: panelW
    height: panelH

    readonly property var places: [
        { key: "home", word: "Home", path: home },
        { key: "nexus", word: "NEXUS", path: home + "/NEXUS_AI_CENTER" },
        { key: "projects", word: "Projects", path: home + "/NEXUS_AI_CENTER/04_PROJECTS" },
        { key: "downloads", word: "Downloads", path: home + "/Downloads" },
        { key: "pictures", word: "Pictures", path: home + "/Pictures" },
        { key: "videos", word: "Videos", path: home + "/Videos" },
        { key: "documents", word: "Documents", path: home + "/Documents" },
        { key: "desktop", word: "Desktop", path: home + "/Desktop" },
        { key: "mac", word: "Mac", path: "" }
    ]

    // Scope roots for the smart scan. Missing roots are skipped by the feed.
    readonly property var smartRoots: [
        home + "/NEXUS_AI_CENTER",
        home + "/Downloads",
        home + "/Pictures",
        home + "/Videos",
        home + "/Documents",
        home + "/Desktop"
    ]

    // ---- helpers -----------------------------------------------------------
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
        if (["png", "jpg", "jpeg", "webp", "avif", "gif", "bmp"].indexOf(e) >= 0) return "image"
        if (["md", "markdown"].indexOf(e) >= 0) return "md"
        if (["py", "rs", "js", "ts", "qml", "sh", "json", "yaml", "yml", "toml", "c", "h", "cpp", "go", "lua"].indexOf(e) >= 0) return "code"
        if (["txt", "doc", "docx", "odt", "rtf", "org", "csv", "log"].indexOf(e) >= 0) return "doc"
        if (e === "pdf") return "pdf"
        if (["mp4", "mkv", "webm", "mov", "avi", "m4v", "mpg", "mpeg"].indexOf(e) >= 0) return "video"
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

    function isMedia(kind) {
        return kind === "image" || kind === "video" || kind === "pdf"
    }

    // Dot-matrix glyph, 3 rows x 4 columns, 1 = lit.
    function glyph(kind) {
        if (kind === "image") return ["0110", "1111", "0110"]
        if (kind === "video") return ["1000", "1100", "1000"]
        if (kind === "pdf") return ["1110", "1111", "1110"]
        if (kind === "md") return ["1110", "1100", "1110"]
        if (kind === "code") return ["1010", "1110", "1010"]
        if (kind === "doc") return ["1110", "1010", "1110"]
        return ["1100", "1010", "1100"]
    }

    function glyphDots(kind) {
        var g = glyph(kind)
        var out = []
        for (var r = 0; r < 3; r++)
            for (var c = 0; c < 4; c++)
                out.push({ x: c * 12, y: r * 12, on: g[r].charAt(c) === "1" })
        return out
    }

    // Stacked folder form: rows of 4, 3, 2 dots, each row shorter and fainter.
    function folderDots() {
        var rowsN = [4, 3, 2]
        var out = []
        for (var r = 0; r < 3; r++)
            for (var c = 0; c < rowsN[r]; c++)
                out.push({ x: r * 4 + c * 10, y: r * 15, o: 0.55 - r * 0.12 })
        return out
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

    function smartHit(e) {
        if (smartFilter === "")
            return true
        var now = Date.now()
        if (smartFilter === "recent") return now - e.mtime < 7 * 86400000
        if (smartFilter === "today") return now - e.mtime < 86400000
        if (smartFilter === "large") return e.size > 100 * 1048576
        if (smartFilter === "images") return e.kind === "image"
        if (smartFilter === "videos") return e.kind === "video"
        if (smartFilter === "pdfs") return e.kind === "pdf"
        return true
    }

    // Build the visible rows: hidden, name filter, smart filter, sort.
    function fill(entries) {
        var q = String(filterText).trim().toLowerCase()
        var keep = []
        for (var i = 0; i < entries.length; i++) {
            var e = entries[i]
            if (!showHidden && e.name.charAt(0) === ".")
                continue
            if (q.length > 0 && e.name.toLowerCase().indexOf(q) < 0)
                continue
            if (!smartHit(e))
                continue
            keep.push(e)
        }
        keep.sort(cmp)
        rows.clear()
        for (var j = 0; j < keep.length; j++) {
            var k = keep[j]
            rows.append({ name: k.name, path: k.path, kind: k.kind, size: k.size,
                          mtime: k.mtime, url: k.url, rel: k.rel || "", isDir: k.isDir === true })
        }
        current = Math.max(0, Math.min(current, rows.count - 1))
        queueCounts()
        syncPreview()
    }

    ListModel { id: rows }
    readonly property int rowCount: rows.count
    function rowAt(i) { return rows.get(i) }
    function rowIndex(p) {
        for (var i = 0; i < rows.count; i++)
            if (rows.get(i).path === p) return i
        return -1
    }

    // Media share decides mosaic vs dot grid when view is auto.
    readonly property int mediaRows: {
        var n = 0
        for (var i = 0; i < rows.count; i++)
            if (isMedia(rows.get(i).kind)) n++
        return n
    }
    readonly property int dirRows: {
        var n = 0
        for (var i = 0; i < rows.count; i++)
            if (rows.get(i).kind === "dir") n++
        return n
    }
    readonly property bool mosaic: view === "auto" && mediaRows > 0
        && mediaRows >= (rows.count - dirRows) * 0.4
    readonly property int columns: mosaic ? 5 : 3
    readonly property int cellW: mosaic ? 208 : 352
    readonly property int cellH: mosaic ? 170 : 150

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
        showHidden: true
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

    // Child counts: one probe walks the visible folder tiles in turn. FolderListModel
    // counts only its own folder, so one shared probe is the cheap way; the queue is
    // capped at 12 so a folder with 30 subfolders does not spawn 30 listings.
    FolderListModel {
        id: childProbe
        showDirs: true
        showFiles: true
        showDotAndDotDot: false
        showHidden: false
        onStatusChanged: {
            if (status !== FolderListModel.Ready)
                return
            var k = String(folder)
            var copy = {}
            for (var key in root.dirCounts)
                copy[key] = root.dirCounts[key]
            copy[k] = childProbe.count
            root.dirCounts = copy
            root.pumpCounts()
        }
    }

    function queueCounts() {
        var q = []
        for (var i = 0; i < rows.count && q.length < 12; i++)
            if (rows.get(i).kind === "dir")
                q.push(rows.get(i).path)
        countQueue = q
        pumpCounts()
    }

    function pumpCounts() {
        if (place !== "local")
            return
        if (childProbe.status === FolderListModel.Loading)
            return
        if (countQueue.length === 0)
            return
        var p = countQueue.shift()
        if (dirCounts[fileUrl(p)] !== undefined)
            return
        childProbe.folder = fileUrl(p)
    }

    function childCount(path) {
        var n = dirCounts[fileUrl(path)]
        return n === undefined ? -1 : n
    }

    // ---- feeds (smart counts, posters, text, hashes) ------------------------
    Connections {
        target: root.feeds
        function onSmartDone(text) { root.smartDone(text) }
        function onThumbDone(key, ok) { root.thumbDone(key, ok) }
        function onTextDone(path, text) { root.textDone(path, text) }
        function onHashDone(dir, text) { root.hashDone(dir, text) }
    }

    // ---- Mac place: one read-only ssh call per navigation --------------------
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
    readonly property bool stale: place === "mac" && macStale()
    readonly property color line: stale ? Tokens.amber : Tokens.ice

    // ---- navigation ---------------------------------------------------------
    function setPlace(key) {
        var p = null
        for (var i = 0; i < places.length; i++)
            if (places[i].key === key) p = places[i]
        if (!p)
            return
        current = 0
        note = ""
        smartFilter = ""
        activity()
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
        activity()
        if (place === "local") {
            folder = r.path
        } else {
            macFetch(macSub === "" ? r.name : macSub + "/" + r.name)
        }
    }

    function goUp() {
        current = 0
        activity()
        if (place === "local") {
            var p = folder.replace(/\/+$/, "")
            var k = p.lastIndexOf("/")
            folder = k <= 0 ? "/" : p.slice(0, k)
        } else if (macSub !== "") {
            var j = macSub.lastIndexOf("/")
            macFetch(j < 0 ? "" : macSub.slice(0, j))
        }
    }

    // {label, key} or {label, macSub} or {label, path}; jumpTo runs on click.
    function crumbs() {
        var out = []
        if (place === "mac") {
            out.push({ label: "Mac", key: "mac" })
            out.push({ label: "NEXUS", macSub: "" })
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
        activity()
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
            activity()
            return true
        }
        if (key === Qt.Key_Down) {
            current = Math.min(Math.max(0, n - 1), current + 1)
            activity()
            return true
        }
        if (key === Qt.Key_Return || key === Qt.Key_Enter) {
            if (n > 0) openRow(current)
            activity()
            return true
        }
        if (key === Qt.Key_Backspace && String(filterText).length === 0) {
            goUp()
            return true
        }
        return false
    }

    onCurrentChanged: { currentPicked(current); syncPreview() }
    onShowHiddenChanged: showLocal()
    onFilterTextChanged: showLocal()
    onSortByChanged: showLocal()
    onPlaceChanged: current = 0
    onFolderChanged: { previewPath = ""; previewText = ""; hashDir = ""; hashText = "" }
    onViewChanged: activity()

    // Plain first paint: no Mac read and no feed call for a listing; smart
    // counts refresh in the background only when their 60 s cache is stale.
    Component.onCompleted: {
        showLocal()
        smartRefresh()
    }

    // ---- smart sets ---------------------------------------------------------
    function smartRefresh() {
        if (feeds === null || smartBusy)
            return
        if (smartAt > 0 && Date.now() - smartAt < smartMaxAgeMs)
            return
        smartBusy = true
        smartRuns++
        feeds.smartRead(smartRoots)
    }

    function smartDone(text) {
        smartBusy = false
        var p = String(text).trim().split("|")
        if (p.length < 6) {
            smartCounts = ({})
            return
        }
        smartCounts = {
            "recent": Number(p[0]), "today": Number(p[1]), "large": Number(p[2]),
            "images": Number(p[3]), "videos": Number(p[4]), "pdfs": Number(p[5])
        }
        smartAt = Date.now()
    }

    function smartBadge(k) {
        var v = smartCounts[k]
        if (v === undefined || v === null || isNaN(v))
            return ""
        return String(v)
    }

    function setSmart(k) {
        smartFilter = (smartFilter === k) ? "" : k
        current = 0
        activity()
        showLocal()
    }

    // ---- thumbnails ---------------------------------------------------------
    function thumbKey(path, mtime) {
        var s = String(path) + "|" + String(Math.round(Number(mtime) || 0))
        var h = 5381
        for (var i = 0; i < s.length; i++)
            h = ((h * 33) ^ s.charCodeAt(i)) >>> 0
        return ("00000000" + h.toString(16)).slice(-8)
    }

    function thumbPathOf(key) {
        return thumbDir + "/" + key + ".png"
    }

    // Visible media delegates ask once; the queue never runs more than
    // thumbMaxActive jobs at a time.
    function requestThumb(i) {
        var r = rows.get(i)
        if (!r || feeds === null || !thumbs)
            return
        if (r.kind !== "video" && r.kind !== "pdf")
            return
        if (place !== "local")
            return
        var k = thumbKey(r.path, r.mtime)
        if (thumbReady[k] === true)
            return
        for (var q = 0; q < thumbQueue.length; q++)
            if (thumbQueue[q].key === k)
                return
        thumbQueue.push({ key: k, path: r.path, kind: r.kind })
        pumpThumbs()
    }

    function pumpThumbs() {
        while (thumbActive < thumbMaxActive && thumbQueue.length > 0) {
            var job = thumbQueue.shift()
            thumbActive++
            feeds.thumbMake(job.key, job.path, job.kind, thumbPathOf(job.key))
        }
    }

    function thumbDone(key, ok) {
        thumbActive = Math.max(0, thumbActive - 1)
        if (ok) {
            var copy = {}
            for (var k in thumbReady)
                copy[k] = thumbReady[k]
            copy[key] = true
            thumbReady = copy
            thumbTick++
        }
        pumpThumbs()
    }

    // ---- text preview and folder hash ---------------------------------------
    function syncPreview() {
        var r = rows.get(current)
        if (!r || r.kind === "dir") {
            previewPath = ""
            previewText = ""
            return
        }
        if (previewPath !== r.path) {
            previewPath = r.path
            previewText = ""
        }
        if (place === "local" && r.size > 0 && r.size < 2097152 && feeds !== null
                && previewText === "")
            feeds.textRead(r.path)
        if (place === "local" && hashDir !== folder && feeds !== null) {
            hashDir = folder
            hashText = ""
            feeds.hashRead(folder)
        }
    }

    function textDone(path, text) {
        if (path !== previewPath)
            return
        var lines = String(text).split("\n").slice(0, 20)
        var out = []
        var budget = 1600
        for (var i = 0; i < lines.length && budget > 0; i++) {
            var l = lines[i].slice(0, budget)
            budget -= l.length
            out.push(l)
        }
        previewText = out.join("\n")
    }

    function hashDone(dir, text) {
        if (dir !== hashDir)
            return
        hashText = String(text)
    }

    function selectedHash() {
        var r = rows.get(current)
        if (!r || hashText === "")
            return ""
        var lines = hashText.split("\n")
        for (var i = 0; i < lines.length; i++) {
            var p = lines[i].trim().split(/\s+/)
            if (p.length < 2)
                continue
            var name = p[p.length - 1].replace(/^\.\//, "")
            if (name === r.name)
                return p[0]
        }
        return ""
    }

    // Relations: only sources that exist. exact copies (sha256 of this folder),
    // yuri text hits (searchResults), same-folder siblings.
    function relations() {
        var sel = rows.get(current)
        if (!sel || sel.kind === "dir")
            return []
        var out = []
        var seen = ({})
        seen[sel.path] = true
        var h = selectedHash()
        if (h !== "") {
            var lines = hashText.split("\n")
            for (var i = 0; i < lines.length && out.length < 6; i++) {
                var p = lines[i].trim().split(/\s+/)
                if (p.length < 2 || p[0] !== h)
                    continue
                var nm = p[p.length - 1].replace(/^\.\//, "")
                var fp = folder + "/" + nm
                if (seen[fp])
                    continue
                seen[fp] = true
                out.push({ name: nm, path: fp, kind: kindOf(nm, false), reason: "copy", url: fileUrl(fp) })
            }
        }
        var rs = root.searchResults
        if (rs && typeof rs.length === "number") {
            for (var j = 0; j < rs.length && out.length < 6; j++) {
                var hp = String(rs[j].path === undefined ? "" : rs[j].path)
                if (hp === "" || seen[hp])
                    continue
                seen[hp] = true
                var hn = hp.split("/").pop()
                out.push({ name: hn, path: hp, kind: kindOf(hn, false), reason: "yuri", url: fileUrl(hp) })
            }
        }
        for (var k = 0; k < rows.count && out.length < 6; k++) {
            var s = rows.get(k)
            if (s.kind === "dir" || seen[s.path])
                continue
            seen[s.path] = true
            out.push({ name: s.name, path: s.path, kind: s.kind, reason: "folder", url: s.url })
        }
        return out
    }

    // ---- yuri text hits for the typed query --------------------------------
    // Reuses the Find feed: the host passes FindPill's results in. In place means
    // the preview lane becomes the hit list while a query is typed.
    function searchHits() {
        var rs = root.searchResults
        if (!rs || typeof rs.length !== "number" || String(filterText).length === 0)
            return []
        var out = []
        for (var i = 0; i < rs.length && out.length < 6; i++)
            out.push({ title: String(rs[i].title === undefined ? "" : rs[i].title),
                       path: String(rs[i].path === undefined ? "" : rs[i].path) })
        return out
    }
    // Dot chain path: the last four segments joined by a hairline dot.
    function chainOf(p) {
        var s = String(p).split("/").filter(function (x) { return x.length > 0 })
        if (s.length > 4)
            s = s.slice(s.length - 4)
        return s.join("  .  ")
    }

    // ---- keyboard legend ----------------------------------------------------
    readonly property string legend: "Up Down move   Enter open   Backspace up   Esc back"

    // Near-black panel base. No box, no border, no glow: the panel is a window
    // cut into the dimmed HUD.
    Rectangle {
        anchors.fill: parent
        color: Tokens.field
    }

    // ---- interaction plumbing ----------------------------------------------
    // Swallow clicks so they never reach Find's dismiss layer. Wheel scroll is
    // activity for the 30 s guard, so it is reported from the views' contentY.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: root.activity()
    }

    // ---- places rail --------------------------------------------------------
    Row {
        id: placeRow
        x: root.mx
        y: 20
        height: 34
        spacing: 30
        Repeater {
            model: root.places
            delegate: Item {
                id: placeItem
                required property var modelData
                readonly property bool active: root.place === "mac"
                    ? modelData.key === "mac"
                    : (modelData.key !== "mac" && root.folder === modelData.path)
                width: placeWord.implicitWidth + 18
                height: 34
                Rectangle {
                    x: 0
                    y: 13
                    width: 6
                    height: 6
                    radius: 3
                    color: placeItem.modelData.key === "mac" ? Tokens.cyan : root.line
                    opacity: placeItem.active ? 0.95 : (placeHover.containsMouse ? 0.8 : 0.4)
                }
                Text {
                    id: placeWord
                    x: 16
                    y: 4
                    text: placeItem.modelData.word
                    color: placeItem.active ? Tokens.white : Tokens.textCaption
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: placeItem.active ? 500 : 400
                    renderType: Text.NativeRendering
                }
                MouseArea {
                    id: placeHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setPlace(placeItem.modelData.key)
                }
            }
        }
    }

    // ---- smart sets ---------------------------------------------------------
    Row {
        id: smartRow
        x: root.mx
        y: 72
        height: 30
        spacing: 26
        Repeater {
            model: [
                { key: "recent", word: "Recent" },
                { key: "today", word: "Today" },
                { key: "large", word: "Large" },
                { key: "images", word: "Images" },
                { key: "videos", word: "Videos" },
                { key: "pdfs", word: "PDFs" }
            ]
            delegate: Item {
                id: smartItem
                required property var modelData
                readonly property bool on: root.smartFilter === modelData.key
                width: smartWord.implicitWidth + badge.implicitWidth + 30
                height: 30
                Text {
                    id: smartWord
                    x: 12
                    y: 5
                    text: smartItem.modelData.word
                    color: smartItem.on ? Tokens.acid : (smartHover.containsMouse ? Tokens.white : Tokens.textLabel)
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: 400
                    renderType: Text.NativeRendering
                }
                Text {
                    id: badge
                    x: smartWord.x + smartWord.implicitWidth + 8
                    y: 5
                    text: root.smartBadge(smartItem.modelData.key)
                    color: Tokens.acid
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: 500
                    renderType: Text.NativeRendering
                    opacity: root.smartBusy ? 0.5 : 1
                }
                MouseArea {
                    id: smartHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setSmart(smartItem.modelData.key)
                }
            }
        }
    }

    // Hairline under the rails.
    Rectangle {
        x: root.mx
        y: 116
        width: root.panelW - 2 * root.mx
        height: 1
        color: root.line
        opacity: 0.18
    }

    // ---- breadcrumb: dot nodes joined by hairlines --------------------------
    Row {
        id: crumbRow
        x: root.mx
        y: 126
        height: 30
        spacing: 0
        Repeater {
            model: root.crumbs()
            delegate: Row {
                id: crumbUnit
                required property var modelData
                required property int index
                spacing: 0
                Rectangle {
                    visible: crumbUnit.index > 0
                    y: 15
                    width: 22
                    height: 1
                    color: root.line
                    opacity: 0.35
                }
                Item {
                    width: crumbWord.implicitWidth + 16
                    height: 30
                    Rectangle {
                        x: 0
                        y: 12
                        width: 5
                        height: 5
                        radius: 3
                        color: root.line
                        opacity: 0.55
                    }
                    Text {
                        id: crumbWord
                        x: 12
                        y: 4
                        text: crumbUnit.modelData.label
                        color: crumbUnit.index === root.crumbs().length - 1 ? Tokens.white : Tokens.textCaption
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        font.weight: crumbUnit.index === root.crumbs().length - 1 ? 500 : 400
                        renderType: Text.NativeRendering
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.jumpTo(crumbUnit.modelData)
                    }
                }
            }
        }
    }

    // Right side of the breadcrumb row: stale age, view toggle, hidden toggle.
    Text {
        visible: root.place === "mac"
        x: root.panelW - root.mx - implicitWidth
        y: 130
        text: root.macState === "error" ? "unreachable"
            : (root.macState === "fresh" ? "last read " + root.macAgeS() + " s ago" + (root.stale ? ", stale" : "") : "reading")
        color: root.stale || root.macState === "error" ? Tokens.amber : Tokens.textCaption
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    Row {
        id: toggles
        x: root.panelW - root.mx - implicitWidth
        y: 126
        height: 30
        spacing: 24
        visible: root.place === "local" && String(root.filterText).length === 0
        Text {
            y: 4
            text: root.view === "list" ? "List" : "Grid"
            color: Tokens.textCaption
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            renderType: Text.NativeRendering
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.view = root.view === "list" ? "auto" : "list"; root.activity() }
            }
        }
        Text {
            y: 4
            text: root.showHidden ? "Hidden on" : "Hidden off"
            color: Tokens.textDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            renderType: Text.NativeRendering
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.showHidden = !root.showHidden; root.activity() }
            }
        }
    }

    // Typed query, in place (the Find field itself is under this panel).
    Text {
        visible: String(root.filterText).length > 0
        x: root.panelW - root.mx - implicitWidth
        y: 130
        text: "\"" + root.filterText + "\"   " + root.searchHits().length + " text hits"
        color: Tokens.acid
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    // ---- column header (list view) ------------------------------------------
    Item {
        id: header
        visible: root.view === "list"
        x: root.mainX
        y: root.mainTop - 28
        width: root.mainW
        height: 26
        readonly property var cols: [
            { key: "name", label: "Name", x: 64, w: 620, align: Text.AlignLeft },
            { key: "size", label: "Size", x: 700, w: 190, align: Text.AlignRight },
            { key: "modified", label: "Modified", x: 900, w: 188, align: Text.AlignLeft }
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
                color: root.sortBy === modelData.key ? Tokens.white : Tokens.textDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: 500
                renderType: Text.NativeRendering
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { root.sortBy = colLabel.modelData.key; root.activity() }
                }
            }
        }
    }

    // ---- main area: grid (mosaic or dot grid) -------------------------------
    GridView {
        id: grid
        visible: root.view !== "list"
        x: root.mainX
        y: root.mainTop
        width: root.mainW
        height: root.mainH
        clip: true
        model: rows
        cellWidth: root.cellW
        cellHeight: root.cellH
        cacheBuffer: 0
        boundsBehavior: Flickable.StopAtBounds
        currentIndex: root.current
        opacity: root.stale ? 0.72 : 1
        Behavior on opacity { NumberAnimation { duration: 200 } }
        onContentYChanged: root.activity()

        delegate: Item {
            id: cell
            required property int index
            required property string name
            required property string path
            required property string kind
            required property real size
            required property real mtime
            required property string url
            readonly property bool sel: index === root.current
            readonly property bool dir: kind === "dir"
            readonly property bool media: root.isMedia(kind)
            readonly property string key: root.thumbKey(path, mtime)
            readonly property string poster: root.thumbReady[key] === true ? root.thumbPathOf(key) : ""
            width: grid.cellWidth
            height: grid.cellHeight

            Component.onCompleted: root.requestThumb(index)

            // image: Qt decodes it; video and pdf: cached poster frame
            Image {
                visible: cell.media && (cell.kind === "image" || cell.poster !== "")
                x: 8
                y: 8
                width: cell.width - 16
                height: cell.height - 44
                source: !root.thumbs ? "" : (cell.kind === "image" ? cell.url : cell.poster)
                asynchronous: true
                cache: true
                sourceSize.width: 420
                sourceSize.height: 320
                fillMode: Image.PreserveAspectFit
                smooth: true
                opacity: cell.sel ? 1 : 0.82
            }

            // folder: stacked dot form plus child count
            Item {
                visible: cell.dir
                x: 12
                y: 20
                width: 70
                height: 50
                Repeater {
                    model: root.folderDots()
                    delegate: Rectangle {
                        required property var modelData
                        x: modelData.x
                        y: modelData.y
                        width: 5
                        height: 5
                        radius: 3
                        color: root.line
                        opacity: modelData.o
                    }
                }
                Text {
                    x: 58
                    y: 0
                    text: root.childCount(cell.path) >= 0 ? String(root.childCount(cell.path)) : ""
                    color: root.stale ? Tokens.amber : Tokens.acid
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    renderType: Text.NativeRendering
                }
            }

            // file: dot-matrix glyph in the kind colour
            Item {
                visible: !cell.dir && !cell.media
                x: 12
                y: 20
                width: 48
                height: 40
                Repeater {
                    model: root.glyphDots(cell.kind)
                    delegate: Rectangle {
                        required property var modelData
                        x: modelData.x
                        y: modelData.y
                        width: 5
                        height: 5
                        radius: 3
                        color: root.kindColor(cell.kind)
                        opacity: modelData.on ? 0.85 : 0.12
                    }
                }
            }

            Text {
                x: 10
                y: cell.height - 26
                width: cell.width - 20
                text: cell.name
                elide: Text.ElideMiddle
                color: cell.sel ? Tokens.acid : (cell.dir ? Tokens.ice : Tokens.textLabel)
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: cell.dir ? 500 : 400
                renderType: Text.NativeRendering
                opacity: cell.sel ? 1 : (cellHover.containsMouse ? 0.95 : 0.7)
            }

            // selected: one acid hairline under the tile. No box.
            Rectangle {
                visible: cell.sel
                x: 10
                y: cell.height - 6
                width: 38
                height: 2
                color: Tokens.acid
            }

            MouseArea {
                id: cellHover
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) {
                        root.current = cell.index
                        root.activity()
                    } else if (mouse.button === Qt.MiddleButton) {
                        root.copyRow(cell.index)
                    } else {
                        root.current = cell.index
                        var p = cell.mapToItem(null, mouse.x, mouse.y)
                        root.contextMenuRequested(cell.path, p.x, p.y)
                    }
                }
                onDoubleClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) root.openRow(cell.index)
                }
            }
        }
    }

    // ---- main area: list ----------------------------------------------------
    ListView {
        id: list
        visible: root.view === "list"
        x: root.mainX
        y: root.mainTop
        width: root.mainW
        height: root.mainH
        clip: true
        model: rows
        cacheBuffer: 0
        boundsBehavior: Flickable.StopAtBounds
        currentIndex: root.current
        opacity: root.stale ? 0.72 : 1
        Behavior on opacity { NumberAnimation { duration: 200 } }
        onContentYChanged: root.activity()

        delegate: Item {
            id: rowItem
            required property int index
            required property string name
            required property string path
            required property string kind
            required property real size
            required property real mtime
            required property string url
            readonly property bool sel: index === root.current
            readonly property bool isDir: kind === "dir"
            width: list.width
            height: 52

            Rectangle {
                visible: rowItem.sel
                x: 0
                y: 8
                width: 2
                height: 36
                color: Tokens.acid
            }

            Image {
                x: 16
                y: 6
                width: 40
                height: 40
                visible: rowItem.kind === "image" && root.thumbs && root.place === "local"
                source: visible ? rowItem.url : ""
                asynchronous: true
                cache: true
                sourceSize.width: 80
                sourceSize.height: 80
                fillMode: Image.PreserveAspectCrop
            }

            Item {
                visible: rowItem.isDir
                x: 18
                y: 16
                width: 36
                height: 26
                Repeater {
                    model: root.folderDots()
                    delegate: Rectangle {
                        required property var modelData
                        x: modelData.x * 0.6
                        y: modelData.y * 0.6
                        width: 4
                        height: 4
                        radius: 2
                        color: root.line
                        opacity: modelData.o
                    }
                }
            }

            Item {
                visible: !rowItem.isDir && !(rowItem.kind === "image" && root.thumbs && root.place === "local")
                x: 22
                y: 16
                width: 30
                height: 24
                Repeater {
                    model: root.glyphDots(rowItem.kind)
                    delegate: Rectangle {
                        required property var modelData
                        x: modelData.x * 0.66
                        y: modelData.y * 0.66
                        width: 4
                        height: 4
                        radius: 2
                        color: root.kindColor(rowItem.kind)
                        opacity: modelData.on ? 0.85 : 0.12
                    }
                }
            }

            Text {
                x: 64
                width: 620
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.name
                elide: Text.ElideMiddle
                color: rowItem.sel ? Tokens.acid : (rowItem.isDir ? Tokens.ice : Tokens.textCaption)
                font.family: Tokens.fontFamily
                font.pixelSize: 18
                font.weight: rowItem.isDir ? 500 : 400
                renderType: Text.NativeRendering
            }

            // size: ten dots lit in proportion to log(size)
            Row {
                id: sizeDots
                x: 700
                width: 190
                height: 12
                anchors.verticalCenter: parent.verticalCenter
                layoutDirection: Qt.RightToLeft
                spacing: 4
                Repeater {
                    model: 10
                    delegate: Rectangle {
                        required property int index
                        width: 4
                        height: 4
                        radius: 2
                        anchors.verticalCenter: sizeDots.verticalCenter
                        color: root.line
                        opacity: (!rowItem.isDir && rowItem.size > 0
                            && index < Math.round(Math.log(Math.max(1, rowItem.size / 1024)) / Math.log(1024) * 3.4)) ? 0.8 : 0.12
                    }
                }
            }

            Text {
                x: 900
                width: 188
                anchors.verticalCenter: parent.verticalCenter
                text: root.dateText(rowItem.mtime)
                color: Tokens.textDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) {
                        root.current = rowItem.index
                        root.activity()
                    } else if (mouse.button === Qt.MiddleButton) {
                        root.copyRow(rowItem.index)
                    } else {
                        root.current = rowItem.index
                        var p = rowItem.mapToItem(null, mouse.x, mouse.y)
                        root.contextMenuRequested(rowItem.path, p.x, p.y)
                    }
                }
                onDoubleClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) root.openRow(rowItem.index)
                }
            }
        }
    }

    // ---- row and cell points (tests and the deck use these) -----------------
    function listRowPoint(i) {
        return { x: root.mainX + 300, y: root.mainTop + i * 52 + 26 }
    }
    function gridCellPoint(i) {
        var col = i % root.columns
        var r = Math.floor(i / root.columns)
        return { x: root.mainX + col * root.cellW + root.cellW / 2,
                 y: root.mainTop + r * root.cellH + root.cellH / 2 }
    }

    // ---- vertical hairline between main and preview -------------------------
    Rectangle {
        x: 1140
        y: root.mainTop
        width: 1
        height: root.mainH
        color: root.line
        opacity: 0.22
    }

    // ---- preview lane -------------------------------------------------------
    readonly property var selRow: rows.count > 0 && current >= 0 && current < rows.count ? rows.get(current) : null
    readonly property var rel: relations()

    Text {
        id: selName
        x: root.previewX
        y: root.mainTop
        width: root.previewW
        text: root.selRow ? root.selRow.name : ""
        elide: Text.ElideMiddle
        color: root.stale ? Tokens.amber : Tokens.white
        font.family: Tokens.fontFamily
        font.pixelSize: 26
        font.weight: 500
        renderType: Text.NativeRendering
        opacity: 0.92
    }

    Text {
        x: root.previewX
        y: root.mainTop + 38
        width: root.previewW
        elide: Text.ElideRight
        text: root.selRow
            ? (root.selRow.kind === "dir" ? "folder" : root.sizeText(root.selRow.size)) + "   " + root.dateText(root.selRow.mtime)
            : ""
        color: root.stale ? Tokens.amber : Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
        opacity: 0.8
    }

    // Hit list while a query is typed. Each row: title, then its dot-chain path.
    Column {
        id: hitList
        visible: root.searchHits().length > 0
        x: root.previewX
        y: root.mainTop + 72
        width: root.previewW
        spacing: 20
        Repeater {
            model: root.searchHits()
            delegate: Column {
                id: hitRow
                required property var modelData
                required property int index
                width: hitList.width
                spacing: 2
                Text {
                    width: hitRow.width
                    text: hitRow.modelData.title.length > 0 ? hitRow.modelData.title
                        : hitRow.modelData.path.split("/").pop()
                    elide: Text.ElideRight
                    color: hitRow.index === 0 ? Tokens.acid : Tokens.white
                    font.family: Tokens.fontFamily
                    font.pixelSize: 18
                    font.weight: 500
                    renderType: Text.NativeRendering
                    opacity: 0.9
                }
                Text {
                    width: hitRow.width
                    text: root.chainOf(hitRow.modelData.path)
                    elide: Text.ElideLeft
                    color: Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    renderType: Text.NativeRendering
                    opacity: 0.7
                }
            }
        }
    }

    // Folder preview: the same stacked dot form, larger, plus its child count.
    Item {
        visible: root.searchHits().length === 0 && root.selRow !== null && root.selRow.kind === "dir"
        x: root.previewX
        y: root.mainTop + 76
        width: root.previewW
        height: 140
        Repeater {
            model: root.folderDots()
            delegate: Rectangle {
                required property var modelData
                x: modelData.x * 2.6
                y: modelData.y * 2.6
                width: 12
                height: 12
                radius: 6
                color: root.line
                opacity: modelData.o
            }
        }
        Text {
            x: 220
            y: 46
            text: root.childCount(root.selRow.path) >= 0 ? root.childCount(root.selRow.path) + " items" : ""
            color: root.stale ? Tokens.amber : Tokens.acid
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            renderType: Text.NativeRendering
        }
    }

    // Large preview: image, cached poster frame, or the first 20 lines of text.
    Image {
        id: bigPreview
        visible: root.searchHits().length === 0 && root.selRow !== null && root.isMedia(root.selRow.kind) && source !== ""
        x: root.previewX
        y: root.mainTop + 72
        width: root.previewW
        height: 300
        source: {
            if (!root.thumbs || !root.selRow)
                return ""
            if (root.selRow.kind === "image")
                return root.selRow.url
            var k = root.thumbKey(root.selRow.path, root.selRow.mtime)
            return root.thumbReady[k] === true ? root.thumbPathOf(k) : ""
        }
        asynchronous: true
        cache: true
        sourceSize.width: 660
        sourceSize.height: 300
        fillMode: Image.PreserveAspectFit
        smooth: true
        opacity: 0.95
    }

    Text {
        id: textPreview
        visible: root.searchHits().length === 0 && !bigPreview.visible && root.previewText !== ""
        x: root.previewX
        y: root.mainTop + 72
        width: root.previewW
        height: 300
        text: root.previewText
        color: Tokens.textCaption
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        lineHeight: 1.35
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
        maximumLineCount: 20
        clip: true
        renderType: Text.NativeRendering
    }

    // Relations: a hairline arc with small thumbs. Only sources that exist.
    Item {
        id: relArc
        visible: root.searchHits().length === 0 && root.rel.length > 0
        x: root.previewX
        y: root.mainTop + 396
        width: root.previewW
        height: 300

        readonly property real cx: width / 2
        readonly property real cy: height + 40
        readonly property real radius: 250
        readonly property real startA: 208
        readonly property real sweep: 124

        Shape {
            anchors.fill: parent
            opacity: root.stale ? 0.5 : 0.7
            ShapePath {
                strokeColor: root.line
                strokeWidth: 1
                fillColor: "transparent"
                PathAngleArc {
                    centerX: relArc.cx
                    centerY: relArc.cy
                    radiusX: relArc.radius
                    radiusY: relArc.radius
                    startAngle: relArc.startA
                    sweepAngle: relArc.sweep
                }
            }
        }

        Repeater {
            model: root.rel
            delegate: Item {
                id: relItem
                required property var modelData
                required property int index
                readonly property real a: (relArc.startA + (root.rel.length === 1
                    ? relArc.sweep / 2 : index * relArc.sweep / (root.rel.length - 1))) * Math.PI / 180
                x: relArc.cx + Math.cos(a) * relArc.radius - width / 2
                y: relArc.cy + Math.sin(a) * relArc.radius - height / 2
                width: 56
                height: 56

                Image {
                    anchors.fill: parent
                    visible: root.isMedia(relItem.modelData.kind) && root.thumbs && relItem.modelData.url !== ""
                    source: visible ? relItem.modelData.url : ""
                    asynchronous: true
                    cache: true
                    sourceSize.width: 112
                    sourceSize.height: 112
                    fillMode: Image.PreserveAspectCrop
                    opacity: 0.85
                }
                Rectangle {
                    visible: !root.isMedia(relItem.modelData.kind)
                    anchors.centerIn: parent
                    width: 7
                    height: 7
                    radius: 4
                    color: root.line
                    opacity: 0.7
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: parent.height + 2
                    text: relItem.modelData.reason === "copy" ? "copy"
                        : (relItem.modelData.reason === "yuri" ? "hit" : "folder")
                    color: relItem.modelData.reason === "copy" ? Tokens.acid : Tokens.textDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    renderType: Text.NativeRendering
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        var i = root.rowIndex(relItem.modelData.path)
                        if (i >= 0) {
                            root.current = i
                            root.activity()
                        }
                    }
                }
            }
        }
    }

    // Nothing selected and nothing to show.
    Text {
        visible: rows.count === 0 && root.macState !== "loading" && root.macState !== "error"
        x: root.mainX
        y: root.mainTop + 40
        width: root.mainW
        horizontalAlignment: Text.AlignHCenter
        text: "Nothing here"
        color: root.stale ? Tokens.amber : Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 18
        renderType: Text.NativeRendering
    }

    // ---- footer -------------------------------------------------------------
    Rectangle {
        x: root.mx
        y: root.panelH - 58
        width: root.panelW - 2 * root.mx
        height: 1
        color: root.line
        opacity: 0.14
    }

    Text {
        x: root.mx
        y: root.panelH - 44
        width: root.panelW - 2 * root.mx - 420
        elide: Text.ElideRight
        text: {
            if (root.place === "mac") {
                if (root.macState === "error") return "Mac unreachable, read only"
                if (root.macState === "loading") return "Reading the Mac, read only"
                return rows.count + (rows.count === 1 ? " item" : " items") + " on the Mac" + (root.stale ? ", stale" : "")
            }
            if (root.note.length > 0) return root.note
            return rows.count + (rows.count === 1 ? " item" : " items") + (root.showHidden ? ", hidden shown" : "")
        }
        color: root.place === "mac" && root.macState === "error" ? Tokens.amber
            : (root.stale ? Tokens.amber : Tokens.textDim)
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    Text {
        x: root.panelW - root.mx - implicitWidth
        y: root.panelH - 44
        text: root.legend
        color: Tokens.textDim
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
        opacity: 0.55
    }
}
