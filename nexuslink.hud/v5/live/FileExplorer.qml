pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import Qt.labs.folderlistmodel
import "../kit"

// FileExplorer.qml - the s10/s11 file explorer inside the Find overlay.
//
// Panel 1840 x 1137 at 360,151 (FindPill's Loader). From top: places rail,
// smart sets with real counts, hairline, breadcrumb of dot nodes, toolbar,
// main area (mosaic / grid / list with columns), selection + status line,
// preview lane with a metadata block.
//
// LISTING CONTRACT. A listing is a state machine, never an implicit read:
//   listing = idle | loading | ready | empty | error
// `listed` holds the folder (or smart key) the rows describe. Rows are only
// rebuilt from models whose own folder matches the requested one, so a click
// can never paint the previous folder's contents (that was the empty/stale
// page bug of explorer2). Smart sets list their own files from a bounded fd
// scan, paged 500 at a time, newest first.
//
// COST. FindPill's Loader is active only while the explorer is open, so a closed
// explorer creates no models and runs nothing. Local folders: two
// FolderListModels merged in JS. Smart listings, metadata, posters, text
// previews and folder hashes run in feeds/ExplorerFeeds.qml behind the `feeds`
// seam; each is requested lazily and the thumbnail queue runs at most 2 jobs.
//
// SEAMS (host-wired, null in tests): launch (argv), macFeed (ssh listing),
// feeds (ExplorerFeeds), fileOps (the FileOps worker owns copy/move/delete).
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

    // ---- palette: +20 percent HSL lightness, popups brighter --------------
    // Marcel: the explorer panel reads brighter than the deck behind it; the
    // backdrop blur is untouched. Text tokens are lifted exactly 20 percent
    // (measured 18 to 19 percent after 8 bit rounding), the field base gets a
    // visible step so the panel separates from the dimmed HUD.
    readonly property color cField: "#0b0f13"
    readonly property color cWash: "#161d23"
    readonly property color cWashSel: "#20272e"
    readonly property color cWhite: "#f7fbfd"
    readonly property color cInk: "#f2fbfe"
    readonly property color cLabel: "#e8f1f4"
    readonly property color cCaption: "#d8e5ea"
    readonly property color cDim: "#bacfd8"
    readonly property color cIce: "#cdeef5"
    readonly property color cAzure: "#a3cbfc"
    readonly property color cCyan: "#21daff"
    readonly property color cAcid: "#d5f651"
    readonly property color cAmber: "#ffd298"

    // ---- navigation state --------------------------------------------------
    property string place: "local"      // local | mac
    property string folder: home
    property string macSub: ""
    property string sortBy: "name"      // name | kind | size | modified | path
    property bool sortAsc: true
    property bool showHidden: false
    property string note: ""
    property string view: "auto"        // auto | mosaic | grid | list
    property bool compact: false        // density: comfortable | compact
    property string groupBy: "none"     // none | kind | day | folder

    // ---- listing state machine --------------------------------------------
    property string listing: "idle"     // idle | loading | ready | empty | error
    property string listed: ""          // folder URL or "smart:<key>"
    property var srcEntries: []         // entries of the current listing, unfiltered
    property var localEntries: []       // last good local listing
    property int listToken: 0
    property string dirLoaded: ""       // folder the dir model finished loading
    property string fileLoaded: ""      // folder the file model finished loading

    // ---- smart sets ---------------------------------------------------------
    property var smartCounts: ({})
    property real smartAt: 0
    property bool smartBusy: false
    property int smartRuns: 0
    property string smartFilter: ""     // "" | recent | today | large | images | videos | pdfs
    readonly property int smartMaxAgeMs: 60000
    readonly property int smartPage: 500
    property var smartEntries: []
    property var smartCache: ({})       // key -> {at, entries, more}
    property bool smartMore: false
    property int smartShown: 0
    property bool smartLoading: false

    // ---- selection ---------------------------------------------------------
    property var sel: ({})              // path -> true
    property int anchor: 0
    readonly property int selCount: (function () {
        var n = 0
        for (var k in sel)
            if (sel[k] === true) n++
        return n
    })()
    readonly property real selBytes: (function () {
        var b = 0
        for (var i = 0; i < rows.count; i++) {
            var r = rows.get(i)
            if (r.isHeader !== true && sel[r.path] === true && r.isDir !== true)
                b += Number(r.size) || 0
        }
        return b
    })()
    readonly property int selDirs: (function () {
        var n = 0
        for (var i = 0; i < rows.count; i++) {
            var r = rows.get(i)
            if (r.isHeader !== true && sel[r.path] === true && r.isDir === true) n++
        }
        return n
    })()
    readonly property string selSummary: {
        root.tick
        if (selCount === 0)
            return ""
        var s = selCount + (selCount === 1 ? " selected" : " selected")
        if (selBytes > 0)
            s += ", " + sizeText(selBytes)
        if (selDirs > 0)
            s += (selBytes > 0 ? " + " : ", ") + selDirs + (selDirs === 1 ? " folder" : " folders")
        return s
    }

    // ---- metadata (lazy, per visible item, cached) -------------------------
    property var meta: ({})             // path -> "1920x1080" | "142.4" | "12"
    property var metaQueue: []
    property bool metaBusy: false

    // ---- chrome state ------------------------------------------------------
    property string toast: ""
    property var menu: null             // {path, x, y, items, dir}
    property bool quick: false
    property string renaming: ""        // path under an inline rename
    property string renameText: ""
    property int confirmTrash: 0        // items awaiting the 600 ms hold
    property string hoverName: ""       // row under the pointer, for the status line
    property string hoverPath: ""

    // Mac read state
    property string macState: "idle"    // idle | loading | fresh | error
    property real macAt: 0
    property int macSpawns: 0
    readonly property int macMaxAgeMs: 30000
    property var macCache: ({})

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
    readonly property int mainTop: 186
    readonly property int mainH: 838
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

    readonly property var smartWords: [
        { key: "recent", word: "Recent" },
        { key: "today", word: "Today" },
        { key: "large", word: "Large" },
        { key: "images", word: "Images" },
        { key: "videos", word: "Videos" },
        { key: "pdfs", word: "PDFs" }
    ]

    // ---- helpers -----------------------------------------------------------
    // BezierSpline takes exactly 6 numbers (x1,y1,x2,y2 plus the 1,1 end).
    readonly property var bezIn: [0.22, 1, 0.36, 1, 1, 1]
    readonly property var bezOut: [0.4, 0, 0.2, 1, 1, 1]

    function sizeText(bytes) {
        var b = Number(bytes)
        if (!(b >= 0))
            return ""
        if (b < 1024) return b + " B"
        if (b < 1048576) return (b / 1024).toFixed(0) + " KB"
        if (b < 1073741824) return (b / 1048576).toFixed(1) + " MB"
        return (b / 1073741824).toFixed(1) + " GB"
    }

    // Folder weight reads as a count, singular at one: "1 item", never "1 items".
    function itemsText(n) {
        if (!(n >= 0))
            return "folder"
        return n === 1 ? "1 item" : n + " items"
    }

    function dateText(ms) {
        var n = Number(ms)
        return n > 0 ? Qt.formatDateTime(new Date(n), "yyyy-MM-dd hh:mm") : ""
    }

    // Relative day, absolute on hover and in the preview lane.
    function relDate(ms) {
        var n = Number(ms)
        if (!(n > 0))
            return ""
        var d = new Date(n)
        var now = new Date()
        var day = 86400000
        var sod = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
        var t = d.getTime()
        var hm = Qt.formatDateTime(d, "hh:mm")
        if (t >= sod) return "today " + hm
        if (t >= sod - day) return "yesterday " + hm
        if (t >= sod - 6 * day) return Math.floor((sod - t) / day) + " d ago"
        if (d.getFullYear() === now.getFullYear()) return Qt.formatDateTime(d, "dd MMM")
        return Qt.formatDateTime(d, "yyyy-MM-dd")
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

    // Human word for the kind column and the metadata block.
    function kindWord(kind) {
        if (kind === "dir") return "Folder"
        if (kind === "image") return "Image"
        if (kind === "video") return "Video"
        if (kind === "pdf") return "PDF"
        if (kind === "md") return "Markdown"
        if (kind === "code") return "Code"
        if (kind === "doc") return "Document"
        return "File"
    }

    function typeText(r) {
        if (!r) return ""
        var n = String(r.name)
        var dot = n.lastIndexOf(".")
        if (r.kind === "dir" || dot <= 0) return kindWord(r.kind)
        var ext = n.slice(dot + 1).toLowerCase()
        if (ext === kindWord(r.kind).toLowerCase())
            return kindWord(r.kind)
        return kindWord(r.kind) + ", " + ext
    }

    function kindColor(kind) {
        if (kind === "dir" || kind === "md") return cIce
        if (kind === "code") return cAzure
        if (kind === "doc" || kind === "image") return cCyan
        if (kind === "pdf" || kind === "video") return cWhite
        return cDim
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

    // Folders first, then the chosen key in the chosen direction, then name.
    function nameCmp(a, b) {
        return String(a.name).toLowerCase().localeCompare(String(b.name).toLowerCase())
    }
    function cmp(a, b) {
        if (sortBy === "name") {
            if (a.isDir !== b.isDir)
                return a.isDir ? -1 : 1
            var rn = nameCmp(a, b)
            return sortAsc ? rn : -rn
        }
        var r = 0
        if (sortBy === "kind")
            r = String(a.kind).localeCompare(String(b.kind))
        else if (sortBy === "size")
            r = (Number(a.size) || 0) - (Number(b.size) || 0)
        else if (sortBy === "modified")
            r = (Number(a.mtime) || 0) - (Number(b.mtime) || 0)
        else if (sortBy === "path")
            r = String(a.path).localeCompare(String(b.path))
        if (!sortAsc)
            r = -r
        if (r !== 0)
            return r
        if (a.isDir !== b.isDir)
            return a.isDir ? -1 : 1
        return nameCmp(a, b)
    }

    // Cycle: click a header for its key flips direction, a new key starts ascending.
    function setSort(k) {
        if (sortBy === k) {
            sortAsc = !sortAsc
        } else {
            sortBy = k
            sortAsc = (k === "name" || k === "kind" || k === "path")
        }
        applyRows()
        activity()
    }

    function sortMark(k) {
        if (sortBy !== k) return ""
        return sortAsc ? " ^" : " v"
    }

    // ---- grouping ----------------------------------------------------------
    function groupOf(e) {
        if (groupBy === "kind") return kindWord(e.kind) + "s"
        if (groupBy === "folder") {
            var p = String(e.path)
            var k = p.lastIndexOf("/")
            var dir = k > 0 ? p.slice(0, k) : "/"
            var h = String(home).replace(/\/+$/, "")
            if (h !== "" && dir.indexOf(h) === 0)
                dir = "~" + dir.slice(h.length)
            return dir
        }
        if (groupBy === "day") {
            var n = Number(e.mtime) || 0
            if (n <= 0) return "No date"
            var d = new Date(n)
            var now = new Date()
            var sod = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
            var t = d.getTime()
            if (t >= sod) return "Today"
            if (t >= sod - 86400000) return "Yesterday"
            if (t >= sod - 7 * 86400000) return "This week"
            if (t >= sod - 30 * 86400000) return "This month"
            return Qt.formatDateTime(d, "MMMM yyyy")
        }
        return ""
    }

    // ---- rows ---------------------------------------------------------------
    ListModel { id: rows }
    readonly property int rowCount: rows.count
    function rowAt(i) { return rows.get(i) }
    function isHeaderRow(i) {
        var r = rows.get(i)
        return r !== null && r !== undefined && r.isHeader === true
    }
    function rowIndex(p) {
        for (var i = 0; i < rows.count; i++) {
            var r = rows.get(i)
            if (r.isHeader !== true && r.path === p) return i
        }
        return -1
    }
    // Step over group headers.
    function stepRow(i, dir) {
        var n = rows.count
        if (n === 0) return 0
        var j = i
        for (var guard = 0; guard < n; guard++) {
            j += dir
            if (j < 0 || j >= n) return i
            if (!isHeaderRow(j)) return j
        }
        return i
    }
    function firstRow() {
        for (var i = 0; i < rows.count; i++)
            if (!isHeaderRow(i)) return i
        return 0
    }
    function lastRow() {
        for (var i = rows.count - 1; i >= 0; i--)
            if (!isHeaderRow(i)) return i
        return 0
    }

    // ---- mode / geometry ---------------------------------------------------
    // Counted over the source entries, never over the model: applyRows reads
    // the mode to decide about group headers, so a mode that counted model
    // rows would loop through its own assignment.
    function countSource(kind) {
        var n = 0
        for (var i = 0; i < srcEntries.length; i++) {
            var e = srcEntries[i]
            if (kind === "media" ? isMedia(e.kind) : e.kind === kind) n++
        }
        return n
    }
    readonly property int mediaRows: countSource("media")
    readonly property int dirRows: countSource("dir")
    function headersInRows() {
        var n = 0
        for (var i = 0; i < rows.count; i++)
            if (isHeaderRow(i)) n++
        return n
    }
    function autoMosaic() {
        var media = 0
        var plain = 0
        for (var i = 0; i < srcEntries.length; i++) {
            var e = srcEntries[i]
            if (e.kind === "dir") continue
            if (isMedia(e.kind)) media++
            else plain++
        }
        return media > 0 && media >= plain * 0.4
    }
    // Same answer as `mode`, callable from inside applyRows.
    function modeNow() {
        if (view === "list") return "list"
        if (view === "mosaic") return "mosaic"
        if (view === "grid") return "grid"
        return autoMosaic() ? "mosaic" : "grid"
    }
    readonly property string mode: modeNow()
    readonly property bool mosaic: mode === "mosaic"
    readonly property int columns: mosaic ? 5 : 4
    readonly property int cellW: mosaic ? 208 : 264
    readonly property int cellH: mosaic ? 170 : (compact ? 92 : 116)
    readonly property int rowH: compact ? 32 : 48

    // ---- local folders ------------------------------------------------------
    function fileUrl(p) {
        if (String(p) === "")
            return ""
        return "file://" + String(p).split("/").map(encodeURIComponent).join("/")
    }
    function norm(u) {
        var s = String(u === undefined || u === null ? "" : u)
        s = s.replace(/^file:\/\//, "")
        try { s = decodeURIComponent(s) } catch (e) { }
        return s.replace(/\/+$/, "")
    }

    // Rebuild rows from the models, but only when both of them describe the
    // folder we asked for. Any mismatch keeps the previous rows on screen and
    // reports "loading": the old code painted whatever the models still held,
    // which showed the previous place's files (or nothing) after a click.
    function showLocal() {
        if (place !== "local" || smartFilter !== "")
            return
        var want = norm(fileUrl(folder))
        var d = dirModel, f = fileModel
        var dErr = d.status === FolderListModel.Error
        var fErr = f.status === FolderListModel.Error
        var dOk = !dErr && dirLoaded === want
        var fOk = !fErr && fileLoaded === want
        if (!dOk || !fOk) {
            if (dErr || fErr) {
                listing = "error"
                listed = want
                note = ""
                srcEntries = []
                applyRows()
                return
            }
            if (!dOk || !fOk)
                listing = "loading"
            return
        }
        var out = []
        var i, p, nm
        for (i = 0; i < d.count; i++) {
            p = String(d.get(i, "filePath"))
            nm = String(d.get(i, "fileName"))
            out.push({ name: nm, path: p, isDir: true, kind: "dir", size: 0,
                       mtime: Number(d.get(i, "fileModified")), url: fileUrl(p) })
        }
        for (i = 0; i < f.count; i++) {
            p = String(f.get(i, "filePath"))
            nm = String(f.get(i, "fileName"))
            out.push({ name: nm, path: p, isDir: false, kind: kindOf(nm, false),
                       size: Number(f.get(i, "fileSize")),
                       mtime: Number(f.get(i, "fileModified")), url: fileUrl(p) })
        }
        localEntries = out
        listed = want
        srcEntries = out
        applyRows()
    }

    FolderListModel {
        id: dirModel
        folder: root.fileUrl(root.folder)
        showDirs: true
        showFiles: false
        showDotAndDotDot: false
        showHidden: true
        onStatusChanged: {
            if (status === FolderListModel.Ready)
                root.dirLoaded = root.norm(dirModel.folder)
            root.showLocal()
        }
    }
    FolderListModel {
        id: fileModel
        folder: root.fileUrl(root.folder)
        showDirs: false
        showFiles: true
        showDotAndDotDot: false
        showHidden: true
        onStatusChanged: {
            if (status === FolderListModel.Ready)
                root.fileLoaded = root.norm(fileModel.folder)
            root.showLocal()
        }
    }

    // Child counts: one probe walks the visible folder tiles in turn.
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
        for (var i = 0; i < rows.count && q.length < 12; i++) {
            var r = rows.get(i)
            if (r.isHeader !== true && r.kind === "dir")
                q.push(r.path)
        }
        countQueue = q
        pumpCounts()
    }

    function pumpCounts() {
        if (place !== "local" || smartFilter !== "")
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

    // ---- feeds --------------------------------------------------------------
    Connections {
        target: root.feeds
        function onSmartDone(text) { root.smartDone(text) }
        function onSmartListDone(key, offset, text) { root.smartListDone(key, offset, text) }
        function onMetaDone(key, text) { root.metaDone(key, text) }
        function onThumbDone(key, ok) { root.thumbDone(key, ok) }
        function onTextDone(path, text) { root.textDone(path, text) }
        function onHashDone(dir, text) { root.hashDone(dir, text) }
    }

    // ---- row building -------------------------------------------------------
    function matches(e) {
        var q = String(filterText).trim().toLowerCase()
        if (!showHidden && String(e.name).charAt(0) === ".")
            return false
        if (q.length > 0 && String(e.name).toLowerCase().indexOf(q) < 0)
            return false
        return true
    }

    // Source -> filtered -> sorted -> grouped -> model. One path for local,
    // Mac and smart listings so all three behave the same.
    function applyRows(settled) {
        var done = settled === undefined ? true : settled === true
        var keep = []
        for (var i = 0; i < srcEntries.length; i++)
            if (matches(srcEntries[i]))
                keep.push(srcEntries[i])
        keep.sort(cmp)

        var wantHeaders = groupBy !== "none" && modeNow() === "list"
        var prev = null
        var out = []
        for (var j = 0; j < keep.length; j++) {
            var e = keep[j]
            var g = groupBy === "none" ? "" : groupOf(e)
            if (wantHeaders && g !== prev) {
                out.push({ isHeader: true, label: g, key: g, name: "", path: "", kind: "",
                           size: 0, mtime: 0, url: "", rel: "", isDir: false })
                prev = g
            }
            out.push({ isHeader: false, label: "", key: "",
                       name: e.name, path: e.path, kind: e.kind, size: e.size,
                       mtime: e.mtime, url: e.url, rel: e.rel || "", isDir: e.isDir === true })
        }

        rows.clear()
        for (var k = 0; k < out.length; k++)
            rows.append(out[k])

        if (keep.length === 0)
            listing = done ? (listing === "error" ? "error" : "empty") : "loading"
        else
            listing = "ready"

        current = Math.max(0, Math.min(current, rows.count - 1))
        if (isHeaderRow(current))
            current = firstRow()
        queueCounts()
        syncPreview()
        requestVisibleMeta()
    }

    // Kept for the host and the tests: a filter or hidden change is local.
    function fill(entries) {
        srcEntries = entries
        applyRows()
    }

    // ---- smart sets ---------------------------------------------------------
    function smartRefresh() {
        if (feeds === null || smartBusy)
            return
        if (smartAt > 0 && Date.now() - smartAt < smartMaxAgeMs)
            return
        smartBusy = true
        smartRuns++
        if (feeds.smartRead)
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
        if (smartFilter === k) {
            smartFilter = ""
            smartEntries = []
            smartMore = false
            sortBy = "name"
            sortAsc = true
            listing = "loading"
            srcEntries = []
            applyRows()
            showLocal()
        } else {
            smartFilter = k
            current = 0
            clearSel()
            // Recent, Today, Images and the rest are time views: newest first,
            // and the column header says so instead of the footer claiming it.
            sortBy = "modified"
            sortAsc = false
            loadSmart(k, false)
        }
        activity()
    }

    function clearSel() {
        sel = ({})
        anchor = 0
    }

    // One bounded fd walk per page; the first page answers in well under 1.5 s
    // on a real home tree, and the badge counts come from smartRefresh.
    function loadSmart(k, more) {
        if (feeds === null) {
            smartEntries = []
            smartMore = false
            listing = "empty"
            listed = "smart:" + k
            srcEntries = []
            applyRows()
            return
        }
        if (!more) {
            var hit = smartCache[k]
            if (hit && Date.now() - hit.at < smartMaxAgeMs) {
                smartEntries = hit.entries
                smartMore = hit.more
                listing = "loading"
                listed = "smart:" + k
                srcEntries = smartEntries
                applyRows()
                return
            }
            smartEntries = []
            smartMore = false
            srcEntries = []
            applyRows(false)
        }
        smartOffsetFor = more ? smartEntries.length : 0
        smartLoading = true
        listing = "loading"
        listed = "smart:" + k
        note = ""
        if (!feeds.smartList || !feeds.smartList(smartRoots, k, smartOffsetFor))
            smartLoading = false
    }
    property int smartOffsetFor: 0

    function smartListDone(key, offset, text) {
        smartLoading = false
        if (String(key) !== smartFilter)
            return
        var lines = String(text).split("\n")
        var page = []
        var seen = {}
        for (var i = 0; i < smartEntries.length; i++)
            seen[smartEntries[i].path] = true
        for (var j = 0; j < lines.length; j++) {
            var l = lines[j]
            if (l.length === 0)
                continue
            var p = l.split("|")
            if (p.length < 3)
                continue
            var path = p.slice(2).join("|")
            if (seen[path] === true)
                continue
            seen[path] = true
            var nm = path.split("/").pop()
            page.push({ name: nm, path: path, isDir: false, kind: kindOf(nm, false),
                        size: Number(p[1]) || 0, mtime: (Number(p[0]) || 0) * 1000,
                        url: fileUrl(path), rel: "" })
            if (page.length >= smartPage)
                break
        }
        var more = lines.length > smartPage
        smartEntries = offset === 0 ? page : smartEntries.concat(page)
        smartMore = more
        smartShown = smartEntries.length
        smartCache[key] = { at: Date.now(), entries: smartEntries, more: more }
        listed = "smart:" + key
        srcEntries = smartEntries
        applyRows()
    }

    function loadMore() {
        if (smartFilter === "" || !smartMore || smartLoading)
            return
        loadSmart(smartFilter, true)
    }

    // ---- metadata -----------------------------------------------------------
    function metaKey(path) { return String(path) }

    function metaOf(path) {
        var v = meta[metaKey(path)]
        return v === undefined ? "" : String(v)
    }

    // Dimensions, duration, page count: asked once per visible item, cached.
    function requestMeta(i) {
        var r = rows.get(i)
        if (!r || r.isHeader === true || feeds === null || !feeds.metaMake)
            return
        if (r.kind !== "image" && r.kind !== "video" && r.kind !== "pdf")
            return
        var k = metaKey(r.path)
        if (meta[k] !== undefined)
            return
        for (var q = 0; q < metaQueue.length; q++)
            if (metaQueue[q] === k)
                return
        metaQueue.push(k)
        pumpMeta()
    }

    function pumpMeta() {
        if (metaBusy || metaQueue.length === 0 || feeds === null)
            return
        var k = metaQueue[0]
        var i = rowIndex(k)
        if (i < 0) {
            metaQueue.shift()
            pumpMeta()
            return
        }
        var r = rows.get(i)
        metaBusy = true
        metaQueue.shift()
        if (!feeds.metaMake(k, r.path, r.kind))
            metaBusy = false
    }

    function metaDone(key, text) {
        metaBusy = false
        var v = String(text)
        if (v.length > 0) {
            var copy = {}
            for (var k in meta)
                copy[k] = meta[k]
            copy[String(key)] = v
            meta = copy
        }
        pumpMeta()
    }

    function requestVisibleMeta() {
        if (mode === "list") {
            var top = Math.max(0, Math.floor(list.contentY / rowH) - 1)
            for (var i = top; i < Math.min(rows.count, top + 22); i++)
                requestMeta(i)
        } else {
            var first = Math.floor(grid.contentY / cellH) * columns
            for (var j = Math.max(0, first); j < Math.min(rows.count, first + columns * 4); j++)
                requestMeta(j)
        }
    }

    // "64 x 48", "2:21", "12 pages" or "" while unknown.
    function metaLine(r) {
        if (!r) return ""
        var m = metaOf(r.path)
        if (m === "") return ""
        if (r.kind === "image") return m.replace(/x/, " x ")
        if (r.kind === "video") {
            var s = Number(m)
            if (!(s >= 0)) return ""
            var mm = Math.floor(s / 60)
            var ss = Math.round(s - mm * 60)
            return mm + ":" + (ss < 10 ? "0" : "") + ss
        }
        if (r.kind === "pdf") return m + (m === "1" ? " page" : " pages")
        return m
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
        if (!r || r.isHeader === true || feeds === null || !thumbs || !feeds.thumbMake)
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

    // ---- Mac place ----------------------------------------------------------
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
            srcEntries = hit.entries
            listed = "mac:" + sub
            applyRows()
            return
        }
        macState = "loading"
        listing = "loading"
        note = ""
        srcEntries = []
        applyRows()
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
            srcEntries = []
            applyRows()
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
        listed = "mac:" + sub
        srcEntries = entries
        applyRows()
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
    readonly property color line: stale ? cAmber : cIce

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
        smartEntries = []
        clearSel()
        activity()
        if (p.key === "mac") {
            place = "mac"
            macFetch("")
        } else {
            place = "local"
            macState = "idle"
            if (folder === p.path) {
                // same folder: keep what is on screen and refresh quietly
                listing = "loading"
                showLocal()
            } else {
                folder = p.path
                startLocalListing()
            }
        }
    }

    // FolderListModel stays silent for a folder that does not exist: no Ready
    // and no Error ever arrives, which is exactly how a place page used to sit
    // blank forever. The watchdog turns that silence into a state.
    function listWatchdog() {
        if (listing !== "loading" || place !== "local" || smartFilter !== "")
            return
        var want = norm(fileUrl(folder))
        if (dirLoaded === want || fileLoaded === want)
            return
        listing = "error"
        srcEntries = []
        applyRows()
    }
    Timer {
        id: listWatch
        interval: 900
        repeat: false
        onTriggered: root.listWatchdog()
    }

    function startLocalListing() {
        listToken++
        listWatch.restart()
        listing = "loading"
        listed = norm(fileUrl(folder))
        srcEntries = []
        note = ""
        // Rows from the previous folder are not kept: a click must never show
        // another place's files, so the loading state is honest instead.
        rows.clear()
        applyRows(false)
        syncPreview()
        showLocal()
    }

    function goInto(i) {
        var r = rows.get(i)
        if (!r || r.isHeader === true || r.kind !== "dir")
            return
        current = 0
        clearSel()
        activity()
        if (place === "local") {
            folder = r.path
            startLocalListing()
        } else {
            macFetch(macSub === "" ? r.name : macSub + "/" + r.name)
        }
    }

    function goUp() {
        current = 0
        clearSel()
        activity()
        if (smartFilter !== "") {
            setSmart(smartFilter)
            return
        }
        if (place === "local") {
            var p = folder.replace(/\/+$/, "")
            var k = p.lastIndexOf("/")
            folder = k <= 0 ? "/" : p.slice(0, k)
            startLocalListing()
        } else if (macSub !== "") {
            var j = macSub.lastIndexOf("/")
            macFetch(j < 0 ? "" : macSub.slice(0, j))
        }
    }

    // {label, key} or {label, macSub} or {label, path}; jumpTo runs on click.
    function crumbs() {
        var out = []
        if (smartFilter !== "") {
            var w = smartFilter
            for (var s = 0; s < smartWords.length; s++)
                if (smartWords[s].key === smartFilter) w = smartWords[s].word
            out.push({ label: "Smart", key: "" })
            out.push({ label: w, smart: smartFilter })
            return out
        }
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
        clearSel()
        activity()
        if (c.smart !== undefined) {
            smartFilter = ""
            loadSmart(c.smart, false)
        } else if (c.key === "mac") {
            setPlace("mac")
        } else if (c.macSub !== undefined) {
            macFetch(c.macSub)
        } else {
            place = "local"
            macState = "idle"
            folder = c.path
            startLocalListing()
        }
    }

    function openRow(i) {
        var r = rows.get(i)
        if (!r || r.isHeader === true)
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

    function openWith(i) {
        var r = rows.get(i)
        if (!r || r.isHeader === true)
            return
        if (place === "local") {
            launch(["xdg-open", String(r.path)])
            note = "Open with: the desktop default handler"
        } else {
            note = "Mac files open on the Mac only."
        }
    }

    function revealInTerminal(i) {
        var r = rows.get(i)
        if (!r || r.isHeader === true)
            return
        var dir = r.isDir === true ? String(r.path) : String(r.path).replace(/\/[^\/]*$/, "")
        launch(["xdg-terminal-exec", "--working-directory", dir])
        note = "Terminal at " + dir
    }

    function copyRow(i) {
        var r = rows.get(i)
        if (!r || r.isHeader === true)
            return
        copyPath(r.path)
    }

    function copyPath(p) {
        launch(["wl-copy", String(p)])
        note = "Copied " + String(p)
    }

    // ---- selection ---------------------------------------------------------
    function selectOnly(i) {
        var r = rows.get(i)
        if (!r || r.isHeader === true) return
        var m = {}
        m[r.path] = true
        sel = m
        anchor = i
        current = i
    }

    function toggleSel(i) {
        var r = rows.get(i)
        if (!r || r.isHeader === true) return
        var m = {}
        for (var k in sel)
            m[k] = sel[k]
        if (m[r.path] === true)
            delete m[r.path]
        else
            m[r.path] = true
        sel = m
        anchor = i
        current = i
    }

    function rangeSel(i) {
        var a = Math.min(anchor, i)
        var b = Math.max(anchor, i)
        var m = {}
        for (var j = a; j <= b; j++) {
            var r = rows.get(j)
            if (r && r.isHeader !== true)
                m[r.path] = true
        }
        sel = m
        current = i
    }

    function selectAll() {
        var m = {}
        for (var i = 0; i < rows.count; i++) {
            var r = rows.get(i)
            if (r.isHeader !== true && (showHidden || String(r.name).charAt(0) !== "."))
                m[r.path] = true
        }
        sel = m
    }

    // Only what the user actually selected. No fallback to the current row: on
    // a stale or empty selection that fallback aimed Ctrl+C, Ctrl+X and Delete
    // at a whole folder nobody picked.
    function selectionPaths() {
        var out = []
        for (var i = 0; i < rows.count; i++) {
            var r = rows.get(i)
            if (r.isHeader !== true && sel[r.path] === true)
                out.push(r.path)
        }
        return out
    }

    function noSelection() {
        toast = "nothing selected"
    }

    // ---- file operations (FileOps.qml owns the filesystem) ------------------
    readonly property bool opsReady: fileOps !== null && fileOps !== undefined

    function opsCopy() {
        if (!opsReady) { note = "File operations are not wired"; return }
        var p = selectionPaths()
        if (p.length === 0) { noSelection(); return }
        fileOps.copyToClipboard(p)
        note = (p.length === 1 ? "1 item" : p.length + " items") + " ready to paste"
    }
    function opsCut() {
        if (!opsReady) { note = "File operations are not wired"; return }
        var p = selectionPaths()
        if (p.length === 0) { noSelection(); return }
        fileOps.cut(p)
        note = (p.length === 1 ? "1 item" : p.length + " items") + " ready to move"
    }
    function opsPaste() {
        if (!opsReady) { note = "File operations are not wired"; return }
        var dest = folder
        if (place !== "local" || smartFilter !== "") {
            note = "Paste needs a folder, not a smart set"
            return
        }
        if (!fileOps.paste(dest))
            note = "Clipboard is empty"
    }
    function opsRename() {
        var r = rows.get(current)
        if (!r || r.isHeader === true) return
        startRename(r.path)
    }
    function opsMkdir() {
        if (!opsReady) { note = "File operations are not wired"; return }
        if (place !== "local" || smartFilter !== "") {
            note = "New folder needs a folder"
            return
        }
        fileOps.mkdir(folder, "New folder")
        note = "New folder"
    }
    function opsTrash() {
        if (!opsReady) { note = "File operations are not wired"; return }
        var p = selectionPaths()
        if (p.length === 0) { noSelection(); return }
        if (fileOps.trashNeedsConfirm && fileOps.trashNeedsConfirm(p)) {
            confirmTrash = p.length
            pendingTrash = p
            return
        }
        runTrash(p)
    }
    property var pendingTrash: []
    function runTrash(p) {
        confirmTrash = 0
        pendingTrash = []
        if (!opsReady) { note = "File operations are not wired"; return }
        fileOps.trash(p)
        note = ""
    }
    function opsUndo() {
        if (!opsReady) { note = "File operations are not wired"; return }
        fileOps.undo()
    }

    // Refresh after any operation: the tree it changed is the one on screen.
    Connections {
        target: root.fileOps
        ignoreUnknownSignals: true
        function onDone(op, results) {
            var n = results ? results.length : 0
            if (op === "trash")
                root.toast = "Moved " + n + (n === 1 ? " item" : " items") + " to Trash. Undo"
            else if (op === "undo")
                root.toast = "Undone"
            else if (op === "rename")
                root.toast = "Renamed"
            else if (op === "mkdir")
                root.toast = "Folder created"
            else
                root.toast = op + " done, " + n + (n === 1 ? " item" : " items")
            root.refresh()
        }
        function onFailed(op, error) {
            root.toast = op + " failed: " + String(error)
        }
    }

    function refresh() {
        clearSel()
        if (smartFilter !== "") {
            delete smartCache[smartFilter]
            loadSmart(smartFilter, false)
        } else if (place === "local") {
            startLocalListing()
        } else {
            macFetch(macSub)
        }
    }

    // ---- inline rename -----------------------------------------------------
    function startRename(p) {
        if (!opsReady) { note = "File operations are not wired"; return }
        renaming = String(p)
        renameText = String(p).split("/").pop()
        grabRename()
    }
    function commitRename() {
        if (renaming === "") return
        var p = renaming
        var t = String(renameText).trim()
        renaming = ""
        if (t === "" || t === String(p).split("/").pop()) return
        if (!opsReady) { note = "File operations are not wired"; return }
        fileOps.rename(p, t)
    }
    function cancelRename() {
        renaming = ""
    }

    // ---- context menu ------------------------------------------------------
    function menuItems(i) {
        var r = rows.get(i)
        var hasSel = selCount > 0
        var clip = opsReady && fileOps.clipboard && fileOps.clipboard.mode !== ""
            && fileOps.clipboard.paths.length > 0
        var canUndo = opsReady && fileOps.lastResult !== null && fileOps.lastResult !== undefined
        var inFolder = place === "local" && smartFilter === ""
        return [
            { key: "open", label: "Open", on: r !== null && r !== undefined },
            { key: "openWith", label: "Open with...", on: r !== null && r !== undefined },
            { key: "copyPath", label: "Copy path", on: r !== null && r !== undefined },
            { key: "sep", label: "", on: false },
            { key: "copy", label: "Copy", on: hasSel },
            { key: "cut", label: "Cut", on: hasSel },
            { key: "paste", label: "Paste", on: clip && inFolder },
            { key: "rename", label: "Rename", on: r !== null && r !== undefined && opsReady },
            { key: "mkdir", label: "New folder", on: inFolder && opsReady },
            { key: "trash", label: "Move to Trash", on: hasSel },
            { key: "sep", label: "", on: false },
            { key: "reveal", label: "Reveal in terminal", on: r !== null && r !== undefined },
            { key: "undo", label: "Undo", on: canUndo }
        ]
    }

    // sx, sy are scene coordinates (the delegate maps the click out), so the
    // menu opens at the pointer, not at a guessed offset inside the panel.
    function openMenu(i, sx, sy) {
        var r = rows.get(i)
        if (r && r.isHeader !== true && sel[r.path] !== true)
            selectOnly(i)
        var p = mapFromItem(null, sx, sy)
        var mx = Math.min(Math.max(8, p.x), panelW - 250)
        var my = Math.min(Math.max(8, p.y), panelH - 430)
        menu = { path: r && r.isHeader !== true ? r.path : "", index: i,
                 x: mx, y: my, items: menuItems(i) }
        activity()
    }

    function menuAction(k) {
        var i = menu ? menu.index : current
        menu = null
        if (k === "open") openRow(i)
        else if (k === "openWith") openWith(i)
        else if (k === "copyPath") {
            var r = rows.get(i)
            if (r && r.isHeader !== true) copyPath(r.path)
        } else if (k === "copy") opsCopy()
        else if (k === "cut") opsCut()
        else if (k === "paste") opsPaste()
        else if (k === "rename") opsRename()
        else if (k === "mkdir") opsMkdir()
        else if (k === "trash") opsTrash()
        else if (k === "undo") opsUndo()
        else if (k === "reveal") revealInTerminal(i)
        activity()
    }

    // ---- keyboard ----------------------------------------------------------
    // FindPill forwards keys here. Returns true when the key is used.
    function handleKey(key, modifiers) {
        var mods = modifiers === undefined ? 0 : modifiers
        var ctrl = (mods & Qt.ControlModifier) !== 0
        var shift = (mods & Qt.ShiftModifier) !== 0
        var n = rows.count
        if (menu !== null && key === Qt.Key_Escape) { menu = null; return true }
        if (quick && (key === Qt.Key_Space || key === Qt.Key_Escape)) { quick = false; return true }
        if (renaming !== "" && (key === Qt.Key_Escape)) { cancelRename(); return true }
        if (ctrl && key === Qt.Key_A) { selectAll(); activity(); return true }
        if (ctrl && key === Qt.Key_C) { opsCopy(); return true }
        if (ctrl && key === Qt.Key_X) { opsCut(); return true }
        if (ctrl && key === Qt.Key_V) { opsPaste(); return true }
        if (ctrl && key === Qt.Key_Z) { opsUndo(); return true }
        if (key === Qt.Key_F2) { opsRename(); return true }
        if (key === Qt.Key_Delete) { opsTrash(); return true }
        if (key === Qt.Key_Space) {
            if (n > 0) quick = !quick
            activity()
            return true
        }
        if (key === Qt.Key_Home) {
            current = firstRow()
            scrollToCurrent()
            activity()
            return true
        }
        if (key === Qt.Key_End) {
            current = lastRow()
            scrollToCurrent()
            activity()
            return true
        }
        if (key === Qt.Key_PageUp) {
            var back = mode === "list" ? Math.max(1, Math.floor(mainH / rowH) - 1) : columns * 3
            for (var a = 0; a < back; a++)
                current = stepRow(current, -1)
            scrollToCurrent()
            activity()
            return true
        }
        if (key === Qt.Key_PageDown) {
            var fwd = mode === "list" ? Math.max(1, Math.floor(mainH / rowH) - 1) : columns * 3
            for (var b = 0; b < fwd; b++)
                current = stepRow(current, 1)
            scrollToCurrent()
            activity()
            return true
        }
        if (key === Qt.Key_Up) {
            current = stepRow(current, -1)
            if (shift) rangeSel(current)
            else if (!ctrl) selectOnly(current)
            scrollToCurrent()
            activity()
            return true
        }
        if (key === Qt.Key_Down) {
            current = stepRow(current, 1)
            if (shift) rangeSel(current)
            else if (!ctrl) selectOnly(current)
            scrollToCurrent()
            activity()
            return true
        }
        if (key === Qt.Key_Right && mode !== "list") {
            current = stepRow(current, 1)
            selectOnly(current)
            scrollToCurrent()
            activity()
            return true
        }
        if (key === Qt.Key_Left && mode !== "list") {
            current = stepRow(current, -1)
            selectOnly(current)
            scrollToCurrent()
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

    function scrollToCurrent() {
        var v = mode === "list" ? list : grid
        var top = mode === "list" ? Math.floor(current * rowH) : Math.floor(Math.floor(current / columns) * cellH)
        var size = mode === "list" ? rowH : cellH
        if (top < v.contentY)
            v.contentY = top
        else if (top + size > v.contentY + v.height)
            v.contentY = Math.min(v.contentMaxY, top + size - v.height)
    }

    // ---- state wiring -------------------------------------------------------
    onCurrentChanged: { currentPicked(current); syncPreview() }
    onShowHiddenChanged: applyRows()
    onFilterTextChanged: applyRows()
    onGroupByChanged: applyRows()
    onModeChanged: applyRows()
    onViewChanged: { activity(); requestVisibleMeta() }
    onCompactChanged: { activity(); requestVisibleMeta() }
    onPlaceChanged: current = 0
    onFolderChanged: {
        previewPath = ""
        previewText = ""
        hashDir = ""
        hashText = ""
    }

    // Plain first paint: the local listing comes straight from the models, the
    // smart counts refresh in the background only when their 60 s cache is
    // stale. Nothing else runs until asked.
    Component.onCompleted: {
        listing = "loading"
        showLocal()
        smartRefresh()
    }

    // Toast clears itself; the timer only runs while a toast is up.
    Timer {
        id: toastTimer
        interval: 4000
        running: root.toast !== ""
        onTriggered: root.toast = ""
    }
    onToastChanged: if (toast !== "") toastTimer.restart()

    // ---- preview text and folder hash ---------------------------------------
    function syncPreview() {
        var r = rows.get(current)
        if (!r || r.isHeader === true || r.kind === "dir") {
            previewPath = ""
            previewText = ""
            return
        }
        if (previewPath !== r.path) {
            previewPath = r.path
            previewText = ""
        }
        if (place === "local" && r.size > 0 && r.size < 2097152 && feeds !== null
                && previewText === "" && feeds.textRead)
            feeds.textRead(r.path)
        if (place === "local" && hashDir !== folder && feeds !== null && feeds.hashRead) {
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

    // Relations: exact copies (sha256 of this folder), yuri text hits,
    // same-folder siblings. Only sources that exist.
    function relations() {
        var sel0 = rows.get(current)
        if (!sel0 || sel0.isHeader === true || sel0.kind === "dir")
            return []
        var out = []
        var seen = ({})
        seen[sel0.path] = true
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
            if (s.isHeader === true || s.kind === "dir" || seen[s.path])
                continue
            seen[s.path] = true
            out.push({ name: s.name, path: s.path, kind: s.kind, reason: "folder", url: s.url })
        }
        return out
    }

    // ---- yuri text hits for the typed query --------------------------------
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

    // Folder chain for a row: the parent folder, last three segments, dots.
    function folderChain(p) {
        var s = String(p)
        var k = s.lastIndexOf("/")
        var dir = k > 0 ? s.slice(0, k) : s
        var h = String(home).replace(/\/+$/, "")
        if (h !== "" && dir === h)
            return "~"
        if (h !== "" && dir.indexOf(h + "/") === 0)
            dir = "~/" + dir.slice(h.length + 1)
        return chainOf(dir)
    }

    // Dot chain path: the last four segments joined by a hairline dot.
    function chainOf(p) {
        var s = String(p).split("/").filter(function (x) { return x.length > 0 })
        if (s.length > 4)
            s = s.slice(s.length - 4)
        return s.join("  .  ")
    }

    readonly property string legend: "Enter open   Space look   F2 rename   Del trash   Ctrl+L path"

    // Near-black panel base. No box, no border, no glow: the panel is a window
    // cut into the dimmed HUD, one step brighter than the deck.
    Rectangle {
        anchors.fill: parent
        color: root.cField
    }

    // Swallow clicks so they never reach Find's dismiss layer. A click on empty
    // space clears the selection and closes the menu.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: {
            if (root.menu !== null) { root.menu = null; return }
            if (root.quick) { root.quick = false; return }
            root.clearSel()
            root.activity()
        }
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
                    : (root.smartFilter === "" && modelData.key !== "mac" && root.folder === modelData.path)
                width: placeWord.implicitWidth + 18
                height: 34
                Rectangle {
                    x: 0
                    y: 13
                    width: 6
                    height: 6
                    radius: 3
                    color: placeItem.modelData.key === "mac" ? root.cCyan : root.line
                    opacity: placeItem.active ? 0.95 : (placeHover.containsMouse ? 0.8 : 0.4)
                    Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
                }
                Text {
                    id: placeWord
                    x: 16
                    y: 4
                    text: placeItem.modelData.word
                    color: placeItem.active ? root.cWhite : (placeHover.containsMouse ? root.cLabel : root.cCaption)
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: placeItem.active ? 500 : 400
                    renderType: Text.NativeRendering
                    Behavior on color { ColorAnimation { duration: 160; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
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
            model: root.smartWords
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
                    color: smartItem.on ? root.cAcid : (smartHover.containsMouse ? root.cWhite : root.cLabel)
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: 400
                    renderType: Text.NativeRendering
                    Behavior on color { ColorAnimation { duration: 160; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
                }
                Text {
                    id: badge
                    x: smartWord.x + smartWord.implicitWidth + 8
                    y: 5
                    text: root.smartBadge(smartItem.modelData.key)
                    color: root.cAcid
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
                        color: crumbUnit.index === root.crumbs().length - 1 ? root.cWhite : root.cCaption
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

    // Right side of the breadcrumb row: stale age.
    Text {
        visible: root.place === "mac"
        x: root.panelW - root.mx - implicitWidth
        y: 130
        text: root.macState === "error" ? "unreachable"
            : (root.macState === "fresh" ? "last read " + root.macAgeS() + " s ago" + (root.stale ? ", stale" : "") : "reading")
        color: root.stale || root.macState === "error" ? root.cAmber : root.cCaption
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    // ---- toolbar: view mode, density, group by, hidden ----------------------
    Row {
        id: toggles
        x: root.panelW - root.mx - implicitWidth
        y: 126
        height: 30
        spacing: 22
        Text {
            y: 4
            readonly property var modes: ["auto", "mosaic", "grid", "list"]
            text: "View: " + (root.mode === "mosaic" ? "Mosaic" : (root.mode === "grid" ? "Grid" : "List"))
            color: root.cDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            renderType: Text.NativeRendering
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    var m = parent.modes
                    var i = (m.indexOf(root.view) + 1) % m.length
                    root.view = m[i]
                }
            }
        }
        Text {
            y: 4
            text: root.compact ? "Compact" : "Comfortable"
            color: root.cDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            renderType: Text.NativeRendering
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.compact = !root.compact; root.activity() }
            }
        }
        Text {
            y: 4
            readonly property var orders: ["none", "kind", "day", "folder"]
            readonly property var words: ["Group: off", "Group: kind", "Group: day", "Group: folder"]
            text: words[orders.indexOf(root.groupBy)]
            color: root.groupBy === "none" ? root.cDim : root.cAcid
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            renderType: Text.NativeRendering
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    var o = parent.orders
                    root.groupBy = o[(o.indexOf(root.groupBy) + 1) % o.length]
                }
            }
        }
        Text {
            y: 4
            text: root.showHidden ? "Hidden on" : "Hidden off"
            color: root.cDim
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
        y: 158
        text: "\"" + root.filterText + "\"   " + root.searchHits().length + " text hits"
        color: root.cAcid
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    // ---- group head (sticky label + hairline) -------------------------------
    readonly property int groupHead: (groupBy !== "none" && rows.count > 0) ? 30 : 0
    readonly property string stickyGroup: {
        root.tick
        if (groupBy === "none" || rows.count === 0)
            return ""
        // in list mode the first visible row may be a header itself: then the
        // sticky label would print the same word twice
        if (stickyOverride >= 0) {
            for (var q = Math.min(stickyOverride, rows.count - 1); q >= 0; q--)
                if (isHeaderRow(q)) return String(rows.get(q).label)
            return ""
        }
        if (modeNow() === "list") {
            var i0 = list.indexAt(4, Math.max(0, list.contentY) + 4)
            if (i0 >= 0 && isHeaderRow(i0) && list.contentY <= i0 * rowH + 4)
                return ""
        }
        var i = 0
        if (root.mode === "list")
            i = list.indexAt(4, list.contentY + 6)
        else
            i = Math.floor(grid.contentY / Math.max(1, grid.cellHeight)) * root.columns
        if (i < 0 || i >= rows.count)
            i = 0
        // walk back to the group the visible row belongs to
        if (root.mode === "list") {
            for (var j = i; j >= 0; j--) {
                var r = rows.get(j)
                if (r.isHeader === true) return String(r.label)
            }
        }
        var e = rows.get(i)
        if (!e || e.isHeader === true) return ""
        return root.groupOf(e)
    }

    // Test hook: the sticky label for a given first visible row.
    function stickyProbe(firstIndex) {
        stickyOverride = firstIndex
    }
    property int stickyOverride: -1

    Item {
        id: groupBar
        visible: root.groupHead > 0
        x: root.mainX
        y: root.mainTop
        width: root.mainW
        height: 30
        Rectangle {
            x: 0
            y: 28
            width: parent.width
            height: 1
            color: root.line
            opacity: 0.14
        }
        Text {
            x: 0
            y: 2
            text: root.stickyGroup
            color: root.cCaption
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            font.weight: 500
            renderType: Text.NativeRendering
        }
    }

    // ---- column header (list view) ------------------------------------------
    Item {
        id: header
        visible: root.mode === "list"
        x: root.mainX
        y: root.mainTop - 24
        width: root.mainW
        height: 22
        readonly property var cols: [
            { key: "name", label: "Name", x: 52, w: 300, align: Text.AlignLeft },
            { key: "kind", label: "Kind", x: 364, w: 104, align: Text.AlignLeft },
            { key: "size", label: "Size", x: 478, w: 92, align: Text.AlignRight },
            { key: "modified", label: "Modified", x: 586, w: 116, align: Text.AlignLeft },
            { key: "", label: "Detail", x: 714, w: 96, align: Text.AlignLeft },
            { key: "path", label: "Path", x: 820, w: 256, align: Text.AlignLeft }
        ]
        Repeater {
            model: header.cols
            delegate: Item {
                id: colUnit
                required property var modelData
                x: modelData.x
                width: modelData.w
                height: 26
                Text {
                    width: parent.width
                    text: colUnit.modelData.label + (colUnit.modelData.key === "" ? "" : root.sortMark(colUnit.modelData.key))
                    horizontalAlignment: colUnit.modelData.align
                    color: colUnit.modelData.key !== "" && root.sortBy === colUnit.modelData.key
                        ? root.cWhite : root.cDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: 500
                    renderType: Text.NativeRendering
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: colUnit.modelData.key !== ""
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.setSort(colUnit.modelData.key)
                }
            }
        }
    }

    // ---- main area: tiles (mosaic and grid) ---------------------------------
    GridView {
        id: grid
        visible: root.mode !== "list"
        x: root.mainX
        y: root.mainTop + root.groupHead
        width: root.mainW
        height: root.mainH - root.groupHead
        clip: true
        model: rows
        cellWidth: root.cellW
        cellHeight: root.cellH
        cacheBuffer: 0
        boundsBehavior: Flickable.StopAtBounds
        currentIndex: root.current
        flickDeceleration: 1400
        maximumFlickVelocity: 3200
        opacity: root.stale ? 0.72 : 1
        Behavior on opacity { NumberAnimation { duration: 200 } }
        onContentYChanged: { root.activity(); root.maybeLoadMore() }
        onMovementEnded: root.requestVisibleMeta()

        delegate: Item {
            id: cell
            required property int index
            required property string name
            required property string path
            required property string kind
            required property real size
            required property real mtime
            required property string url
            readonly property bool sel: root.sel[path] === true
            readonly property bool focused: index === root.current
            readonly property bool dir: kind === "dir"
            readonly property bool media: root.isMedia(kind)
            readonly property string key: root.thumbKey(path, mtime)
            readonly property string poster: root.thumbReady[key] === true ? root.thumbPathOf(key) : ""
            // a pdf or a video without its poster frame has no art to show
            readonly property bool hasArt: media && (kind === "image" || poster !== "")
            readonly property bool hovered: cellHover.containsMouse
            width: grid.cellWidth
            height: grid.cellHeight

            Component.onCompleted: { root.requestThumb(index); root.requestMeta(index) }

            // hover wash, 160 ms in
            Rectangle {
                anchors.fill: parent
                anchors.margins: 4
                color: cell.sel ? root.cWashSel : (cell.hovered ? root.cWash : "transparent")
                Behavior on color { ColorAnimation { duration: 200; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
            }

            // selected: one acid hairline under the tile. No box.
            Rectangle {
                visible: cell.focused
                x: 10
                y: cell.height - 6
                width: 34
                height: 2
                color: root.cAcid
            }

            // no poster yet: the tile is still a tile, hairline and all
            Rectangle {
                visible: root.mosaic && cell.media && !cell.hasArt
                x: 8
                y: 8
                width: cell.width - 16
                height: cell.height - 44
                color: "transparent"
                border.width: 1
                border.color: root.line
                opacity: 0.22
            }

            // image: Qt decodes it; video and pdf: cached poster frame
            Image {
                visible: cell.hasArt && root.mosaic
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
                opacity: cell.sel || cell.hovered ? 1 : 0.84
                Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
            }

            // grid mode: small square thumb or kind glyph on the left
            Image {
                visible: !root.mosaic && cell.hasArt
                x: 10
                y: (cell.height - 54) / 2
                width: 54
                height: 54
                source: !root.thumbs ? "" : (cell.kind === "image" ? cell.url : cell.poster)
                asynchronous: true
                cache: true
                sourceSize.width: 120
                sourceSize.height: 120
                fillMode: Image.PreserveAspectCrop
                opacity: 0.9
            }

            // folder: stacked dot form plus child count
            Item {
                visible: cell.dir
                x: root.mosaic ? 12 : 14
                y: root.mosaic ? 20 : (cell.height - 40) / 2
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
                    color: root.stale ? root.cAmber : root.cAcid
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    renderType: Text.NativeRendering
                }
            }

            // file: dot-matrix glyph in the kind colour
            Item {
                id: cellGlyph
                readonly property real k: root.mosaic ? 2.4 : 1
                visible: !cell.dir && !cell.hasArt
                // the dot block is 41 x 29 units wide, not 48 x 40
                x: root.mosaic ? (cell.width - 41 * k) / 2 : 16
                y: root.mosaic ? 8 + (cell.height - 44 - 29 * k) / 2 : (cell.height - 40) / 2
                width: 48 * k
                height: 40 * k
                Repeater {
                    model: root.glyphDots(cell.kind)
                    delegate: Rectangle {
                        required property var modelData
                        x: modelData.x * cellGlyph.k
                        y: modelData.y * cellGlyph.k
                        width: 5 * cellGlyph.k
                        height: 5 * cellGlyph.k
                        radius: 3 * cellGlyph.k
                        color: root.kindColor(cell.kind)
                        opacity: modelData.on ? 0.85 : 0.12
                    }
                }
            }

            Text {
                id: cellName
                x: root.mosaic ? 10 : 78
                y: root.mosaic ? cell.height - 26 : cell.height - 62
                width: root.mosaic ? cell.width - 20 : cell.width - 90
                text: cell.name
                elide: Text.ElideMiddle
                color: cell.sel || cell.focused ? root.cAcid : (cell.dir ? root.cIce : root.cLabel)
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: cell.dir ? 500 : 400
                renderType: Text.NativeRendering
                Behavior on color { ColorAnimation { duration: 200; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
            }

            // grid mode detail line: kind, size, dimensions or duration
            Text {
                visible: !root.mosaic
                x: 78
                y: cell.height - 42
                width: cell.width - 90
                text: (cell.dir ? root.itemsText(root.childCount(cell.path))
                                : root.sizeText(cell.size))
                    + (root.metaLine({ path: cell.path, kind: cell.kind, name: cell.name }) !== ""
                        ? "   " + root.metaLine({ path: cell.path, kind: cell.kind, name: cell.name }) : "")
                elide: Text.ElideRight
                color: root.cDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }

            MouseArea {
                id: cellHover
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onEntered: { root.hoverName = cell.name; root.hoverPath = cell.path }
                onClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) {
                        if (mouse.modifiers & Qt.ControlModifier) root.toggleSel(cell.index)
                        else if (mouse.modifiers & Qt.ShiftModifier) root.rangeSel(cell.index)
                        else { root.selectOnly(cell.index); root.activity() }
                    } else if (mouse.button === Qt.MiddleButton) {
                        root.copyRow(cell.index)
                    } else {
                        var p = cell.mapToItem(null, mouse.x, mouse.y)
                        if (cell.sel !== true) root.selectOnly(cell.index)
                        root.contextMenuRequested(cell.path, p.x, p.y)
                        root.openMenu(cell.index, p.x, p.y)
                    }
                }
                onDoubleClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) root.openRow(cell.index)
                }
            }
        }

        footer: Item {
            visible: root.smartFilter !== "" && root.smartMore
            width: grid.width
            height: 40
            Text {
                x: 0
                y: 12
                text: root.smartShown + " shown, scroll for more"
                color: root.cDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.loadMore()
            }
        }
    }

    // ---- main area: list with columns ---------------------------------------
    ListView {
        id: list
        visible: root.mode === "list"
        x: root.mainX
        y: root.mainTop + root.groupHead
        width: root.mainW
        height: root.mainH - root.groupHead
        clip: true
        model: rows
        cacheBuffer: 0
        boundsBehavior: Flickable.StopAtBounds
        currentIndex: root.current
        flickDeceleration: 1400
        maximumFlickVelocity: 3200
        opacity: root.stale ? 0.72 : 1
        Behavior on opacity { NumberAnimation { duration: 200 } }
        onContentYChanged: { root.activity(); root.maybeLoadMore() }
        onMovementEnded: root.requestVisibleMeta()

        delegate: Item {
            id: rowItem
            required property int index
            required property bool isHeader
            required property string label
            required property string name
            required property string path
            required property string kind
            required property real size
            required property real mtime
            required property string url
            readonly property bool sel: !isHeader && root.sel[path] === true
            readonly property bool focused: index === root.current
            readonly property bool isDir: kind === "dir"
            width: list.width
            height: isHeader ? 34 : root.rowH

            // group header: a hairline and a 16 px label
            Item {
                visible: rowItem.isHeader
                width: rowItem.width
                height: 34
                Rectangle {
                    x: 0
                    y: 16
                    width: rowItem.width
                    height: 1
                    color: root.line
                    opacity: 0.16
                }
                Text {
                    x: 0
                    y: 0
                    text: rowItem.label
                    color: root.cCaption
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: 500
                    renderType: Text.NativeRendering
                }
            }

            // hover wash and selection wash, 160 / 200 ms, bezier in
            Rectangle {
                visible: !rowItem.isHeader
                anchors.fill: parent
                anchors.leftMargin: 0
                anchors.rightMargin: 0
                color: rowItem.sel ? root.cWashSel : (rowHover.containsMouse ? root.cWash : "transparent")
                Behavior on color { ColorAnimation { duration: 200; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
            }

            Rectangle {
                visible: !rowItem.isHeader && rowItem.focused
                x: 0
                y: Math.round((rowItem.height - 22) / 2)
                width: 2
                height: 22
                color: root.cAcid
            }

            Image {
                visible: !rowItem.isHeader && rowItem.kind === "image" && root.thumbs
                x: 24
                y: Math.round((rowItem.height - 22) / 2)
                width: 22
                height: 22
                source: visible ? rowItem.url : ""
                asynchronous: true
                cache: true
                sourceSize.width: 44
                sourceSize.height: 44
                fillMode: Image.PreserveAspectCrop
            }

            Item {
                visible: !rowItem.isHeader && rowItem.isDir
                x: 26
                y: Math.round((rowItem.height - 16) / 2)
                width: 24
                height: 16
                Repeater {
                    model: root.folderDots()
                    delegate: Rectangle {
                        required property var modelData
                        x: modelData.x * 0.5
                        y: modelData.y * 0.5
                        width: 4
                        height: 4
                        radius: 2
                        color: root.line
                        opacity: modelData.o
                    }
                }
            }

            Item {
                visible: !rowItem.isHeader && !rowItem.isDir && !(rowItem.kind === "image" && root.thumbs)
                x: 24
                y: Math.round((rowItem.height - 16) / 2)
                width: 24
                height: 16
                Repeater {
                    model: root.glyphDots(rowItem.kind)
                    delegate: Rectangle {
                        required property var modelData
                        x: modelData.x * 0.5
                        y: modelData.y * 0.5
                        width: 4
                        height: 4
                        radius: 2
                        color: root.kindColor(rowItem.kind)
                        opacity: modelData.on ? 0.85 : 0.12
                    }
                }
            }

            Text {
                visible: !rowItem.isHeader
                x: 52
                width: 300
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.name
                elide: Text.ElideMiddle
                color: rowItem.sel || rowItem.focused ? root.cAcid : (rowItem.isDir ? root.cIce : root.cLabel)
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: rowItem.isDir ? 500 : 400
                renderType: Text.NativeRendering
                Behavior on color { ColorAnimation { duration: 200; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
            }

            Text {
                visible: !rowItem.isHeader
                x: 364
                width: 104
                anchors.verticalCenter: parent.verticalCenter
                text: root.kindWord(rowItem.kind)
                elide: Text.ElideRight
                color: root.kindColor(rowItem.kind)
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
                opacity: 0.85
            }

            Text {
                visible: !rowItem.isHeader
                x: 478
                width: 92
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                text: rowItem.isDir ? "" : root.sizeText(rowItem.size)
                color: root.cCaption
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }

            Text {
                visible: !rowItem.isHeader
                x: 586
                width: 116
                anchors.verticalCenter: parent.verticalCenter
                text: root.compact ? root.dateText(rowItem.mtime).slice(5, 10) : root.relDate(rowItem.mtime)
                elide: Text.ElideRight
                color: root.cDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }

            Text {
                visible: !rowItem.isHeader
                x: 714
                width: 96
                anchors.verticalCenter: parent.verticalCenter
                text: root.metaLine(rowItem)
                elide: Text.ElideRight
                color: root.cDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }

            Text {
                visible: !rowItem.isHeader
                x: 820
                width: 256
                anchors.verticalCenter: parent.verticalCenter
                text: root.folderChain(rowItem.path)
                elide: Text.ElideLeft
                color: root.cDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
                opacity: 0.7
            }

            MouseArea {
                id: rowHover
                anchors.fill: parent
                enabled: !rowItem.isHeader
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onEntered: { root.hoverName = rowItem.name; root.hoverPath = rowItem.path }
                onClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) {
                        if (mouse.modifiers & Qt.ControlModifier) root.toggleSel(rowItem.index)
                        else if (mouse.modifiers & Qt.ShiftModifier) root.rangeSel(rowItem.index)
                        else { root.selectOnly(rowItem.index); root.activity() }
                    } else if (mouse.button === Qt.MiddleButton) {
                        root.copyRow(rowItem.index)
                    } else {
                        var p = rowItem.mapToItem(null, mouse.x, mouse.y)
                        if (rowItem.sel !== true) root.selectOnly(rowItem.index)
                        root.contextMenuRequested(rowItem.path, p.x, p.y)
                        root.openMenu(rowItem.index, p.x, p.y)
                    }
                }
                onDoubleClicked: function (mouse) {
                    if (mouse.button === Qt.LeftButton) root.openRow(rowItem.index)
                }
            }
        }

        footer: Item {
            visible: root.smartFilter !== "" && root.smartMore
            width: list.width
            height: 40
            Text {
                x: 0
                y: 12
                text: root.smartShown + " shown, scroll for more"
                color: root.cDim
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.loadMore()
            }
        }
    }

    function maybeLoadMore() {
        if (smartFilter === "" || !smartMore || smartLoading)
            return
        var v = mode === "list" ? list : grid
        if (v.contentY + v.height > v.contentHeight - 240)
            loadMore()
    }

    // ---- row and cell points (tests and the deck use these) -----------------
    function listRowPoint(i) {
        return { x: root.mainX + 300,
                 y: root.mainTop + root.groupHead + i * root.rowH + root.rowH / 2 }
    }
    function gridCellPoint(i) {
        var col = i % root.columns
        var r = Math.floor(i / root.columns)
        return { x: root.mainX + col * root.cellW + root.cellW / 2,
                 y: root.mainTop + root.groupHead + r * root.cellH + root.cellH / 2 }
    }
    // Scroll of the active view, for the host and the tests (tst_explorer holds
    // that clearing the query comes back to the same scroll position).
    readonly property real viewScrollY: root.mode === "list" ? list.contentY : grid.contentY
    function setViewScrollY(y) {
        var v = root.mode === "list" ? list : grid
        v.contentY = Math.max(0, Math.min(Math.max(0, v.contentHeight - v.height), y))
    }

    // ---- dot scrollbar ------------------------------------------------------
    Item {
        id: scrollBar
        visible: root.mode === "list" ? list.contentHeight > list.height : grid.contentHeight > grid.height
        x: root.mainX + root.mainW + 14
        y: root.mainTop + root.groupHead
        width: 8
        height: root.mainH - root.groupHead
        readonly property Flickable view: root.mode === "list" ? list : grid
        readonly property real frac: view.contentHeight <= 0 ? 0 : Math.min(1, view.height / view.contentHeight)
        readonly property real pos: view.contentHeight <= view.height || view.contentHeight <= 0
            ? 0 : view.contentY / (view.contentHeight - view.height)

        Rectangle {
            x: 3
            y: Math.round(scrollBar.pos * (scrollBar.height - thumbH))
            width: 3
            height: Math.max(24, scrollBar.height * scrollBar.frac)
            readonly property real thumbH: height
            color: drag.containsMouse || drag.pressed ? root.cAcid : root.line
            opacity: drag.containsMouse || drag.pressed ? 0.9 : 0.4
            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
        }
        MouseArea {
            id: drag
            anchors.fill: parent
            hoverEnabled: true
            onPositionChanged: function (mouse) {
                if (!pressed) return
                var v = scrollBar.view
                var f = Math.max(0, Math.min(1, mouse.y / scrollBar.height))
                v.contentY = f * (v.contentHeight - v.height)
            }
            onClicked: function (mouse) {
                var v = scrollBar.view
                var f = Math.max(0, Math.min(1, mouse.y / scrollBar.height))
                v.contentY = f * (v.contentHeight - v.height)
            }
        }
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
    readonly property var selRow: (rows.count > 0 && current >= 0 && current < rows.count)
        ? rows.get(current) : null
    readonly property var rel: relations()

    Text {
        id: selName
        x: root.previewX
        y: root.mainTop
        width: root.previewW
        text: root.selRow && root.selRow.isHeader !== true ? root.selRow.name : ""
        elide: Text.ElideMiddle
        color: root.stale ? root.cAmber : root.cWhite
        font.family: Tokens.fontFamily
        font.pixelSize: 26
        font.weight: 500
        renderType: Text.NativeRendering
        opacity: 0.94
    }

    // Metadata block: label column and value column, hairlines between rows.
    Column {
        id: metaBlock
        x: root.previewX
        y: root.mainTop + 40
        width: root.previewW
        spacing: 0
        readonly property var item: root.selRow

        Repeater {
            model: {
                var r = metaBlock.item
                if (!r || r.isHeader === true) return []
                var rowsOut = [
                    { label: "Kind", value: root.typeText(r) },
                    { label: "Size", value: r.kind === "dir"
                        ? root.itemsText(root.childCount(r.path))
                        : root.sizeText(r.size) },
                    { label: "Modified", value: root.dateText(r.mtime) },
                    { label: "Detail", value: root.metaLine(r) },
                    { label: "Path", value: root.chainOf(r.path) }
                ]
                if (r.kind !== "dir" && r.kind !== "image" && r.kind !== "video" && r.kind !== "pdf")
                    rowsOut.splice(3, 1)
                return rowsOut
            }
            delegate: Item {
                id: metaRow
                required property var modelData
                required property int index
                width: metaBlock.width
                height: 32
                Rectangle {
                    y: 0
                    width: parent.width
                    height: 1
                    color: root.line
                    opacity: metaRow.index === 0 ? 0.18 : 0.1
                }
                Text {
                    x: 0
                    y: 8
                    width: 96
                    text: metaRow.modelData.label
                    color: root.cDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    renderType: Text.NativeRendering
                }
                Text {
                    x: 104
                    y: 8
                    width: metaBlock.width - 104
                    text: metaRow.modelData.value
                    elide: Text.ElideRight
                    color: root.cCaption
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    renderType: Text.NativeRendering
                }
            }
        }
    }

    // Hit list while a query is typed. Each row: title, then its dot-chain path.
    Column {
        id: hitList
        visible: root.searchHits().length > 0
        x: root.previewX
        y: root.mainTop + 248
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
                    color: hitRow.index === 0 ? root.cAcid : root.cWhite
                    font.family: Tokens.fontFamily
                    font.pixelSize: 18
                    font.weight: 500
                    renderType: Text.NativeRendering
                    opacity: 0.92
                }
                Text {
                    width: hitRow.width
                    text: root.chainOf(hitRow.modelData.path)
                    elide: Text.ElideLeft
                    color: root.cDim
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    renderType: Text.NativeRendering
                    opacity: 0.75
                }
            }
        }
    }

    // Large preview: image, cached poster frame, or the first 20 lines of text.
    Image {
        id: bigPreview
        visible: root.searchHits().length === 0 && root.selRow !== null
            && root.selRow.isHeader !== true && root.isMedia(root.selRow.kind) && source !== ""
        x: root.previewX
        y: root.mainTop + 236
        width: root.previewW
        height: 280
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
        sourceSize.height: 280
        fillMode: Image.PreserveAspectFit
        smooth: true
        opacity: 0.96
    }

    Text {
        id: textPreview
        visible: root.searchHits().length === 0 && !bigPreview.visible && root.previewText !== ""
        x: root.previewX
        y: root.mainTop + 236
        width: root.previewW
        height: 280
        text: root.previewText
        color: root.cCaption
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        lineHeight: 1.35
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
        maximumLineCount: 18
        clip: true
        renderType: Text.NativeRendering
    }

    // Relations: a hairline arc with small thumbs. Only sources that exist.
    // One relation reads as a line, an arc only earns its place with two or more.
    Text {
        id: relLine
        visible: root.searchHits().length === 0 && root.rel.length === 1
        x: root.previewX
        y: root.mainTop + 536
        width: root.previewW
        elide: Text.ElideRight
        text: root.rel.length === 1
            ? "1 related  .  " + root.rel[0].name + "  .  " + (root.rel[0].reason === "copy" ? "same content"
                : (root.rel[0].reason === "yuri" ? "search hit" : "same folder"))
            : ""
        color: root.cDim
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    Item {
        id: relArc
        visible: root.searchHits().length === 0 && root.rel.length > 1
        x: root.previewX
        y: root.mainTop + 530
        width: root.previewW
        height: 260

        readonly property real cx: width / 2
        readonly property real cy: height + 40
        readonly property real radius: 220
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
                width: 52
                height: 52

                Image {
                    // a pdf is not an image: only stills decode, video and pdf
                    // use the cached poster frame when one exists
                    readonly property string poster: relItem.modelData.kind === "image"
                        ? String(relItem.modelData.url)
                        : (root.thumbReady[root.thumbKey(relItem.modelData.path, 0)] === true
                            ? root.thumbPathOf(root.thumbKey(relItem.modelData.path, 0)) : "")
                    anchors.fill: parent
                    visible: root.thumbs && poster !== ""
                    source: visible ? poster : ""
                    asynchronous: true
                    cache: true
                    sourceSize.width: 104
                    sourceSize.height: 104
                    fillMode: Image.PreserveAspectCrop
                    opacity: 0.86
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
                        : (relItem.modelData.reason === "yuri" ? "hit" : "same folder")
                    color: relItem.modelData.reason === "copy" ? root.cAcid : root.cDim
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
                            root.selectOnly(i)
                            root.current = i
                            root.activity()
                        }
                    }
                }
            }
        }
    }

    // ---- empty and loading states -------------------------------------------
    // Three honest states, never a silent blank: a running scan (dot ring and
    // one line), a folder that really is empty (glyph and one line), and an
    // unreadable path (glyph and one line).
    Item {
        id: emptyState
        visible: rows.count === 0 && root.listing !== "ready"
        x: root.mainX
        y: root.mainTop + root.groupHead
        width: root.mainW
        height: 200

        // dot ring, only while something is loading
        Item {
            id: ring
            visible: root.listing === "loading"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 46
            width: 34
            height: 34
            Repeater {
                model: 8
                delegate: Rectangle {
                    required property int index
                    x: 16 + Math.cos(index * Math.PI / 4) * 13 - 1.5
                    y: 16 + Math.sin(index * Math.PI / 4) * 13 - 1.5
                    width: 3
                    height: 3
                    radius: 2
                    color: root.cAcid
                    opacity: 0.22
                }
            }
            Rectangle {
                id: orbit
                x: 14
                y: 14
                width: 6
                height: 6
                radius: 3
                color: root.cAcid
                opacity: 0.85
            }
            RotationAnimation on rotation {
                running: root.listing === "loading"
                from: 0
                to: 360
                duration: 1200
                loops: Animation.Infinite
            }
        }

        // static glyph for empty and error
        Item {
            visible: root.listing !== "loading"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 40
            width: 60
            height: 40
            Repeater {
                model: root.folderDots()
                delegate: Rectangle {
                    required property var modelData
                    x: modelData.x * 1.1
                    y: modelData.y * 1.05
                    width: 6
                    height: 6
                    radius: 3
                    color: root.listing === "error" ? root.cAmber : root.line
                    opacity: modelData.o * (root.listing === "error" ? 0.9 : 0.6)
                }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 100
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: {
                if (root.listing === "loading")
                    return root.smartFilter !== "" ? "Scanning for " + root.smartWord(root.smartFilter) + " items" : "Reading " + root.folderName()
                if (root.listing === "error")
                    return "This folder cannot be read"
                if (String(root.filterText).length > 0)
                    return "No name matches \"" + root.filterText + "\" here"
                return root.smartFilter !== "" ? "Nothing matches this smart set" : "This folder is empty"
            }
            color: root.listing === "error" ? root.cAmber : root.cDim
            font.family: Tokens.fontFamily
            font.pixelSize: 18
            renderType: Text.NativeRendering
        }
    }

    function smartWord(k) {
        for (var i = 0; i < smartWords.length; i++)
            if (smartWords[i].key === k) return smartWords[i].word.toLowerCase()
        return k
    }
    function folderName() {
        var p = String(folder).replace(/\/+$/, "")
        var n = p.split("/").pop()
        return n === "" ? "/" : n
    }

    // ---- context menu: a vertical hairline list, no box ---------------------
    Item {
        id: menuLayer
        visible: root.menu !== null
        x: root.menu ? root.menu.x : 0
        y: root.menu ? root.menu.y : 0
        width: 200
        height: menuCol.implicitHeight + 8
        opacity: 0
        transform: Translate { id: menuShift; y: 6 }

        states: State {
            name: "open"
            when: root.menu !== null
            PropertyChanges { target: menuLayer; opacity: 1 }
            PropertyChanges { target: menuShift; y: 0 }
        }
        transitions: Transition {
            NumberAnimation { properties: "opacity,y"; duration: 160; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn }
        }

        // No box: a base at field brightness so rows never show through the
        // labels, and one hairline down the left edge.
        Rectangle {
            x: 0
            y: 0
            width: menuLayer.width
            height: menuLayer.height
            color: "#151b21"
        }
        Rectangle {
            x: 0
            y: 0
            width: 1
            height: menuLayer.height
            color: root.line
            opacity: 0.5
        }

        Column {
            id: menuCol
            x: 18
            y: 4
            width: menuLayer.width - 18
            spacing: 0
            Repeater {
                model: root.menu ? root.menu.items : []
                delegate: Item {
                    id: menuItem
                    required property var modelData
                    width: menuCol.width
                    height: modelData.key === "sep" ? 11 : 30
                    Rectangle {
                        visible: menuItem.modelData.key !== "sep"
                        anchors.fill: parent
                        color: menuHover.containsMouse && menuItem.modelData.on ? root.cWash : "transparent"
                        Behavior on color { ColorAnimation { duration: 160; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
                    }
                    Rectangle {
                        visible: menuItem.modelData.key === "sep"
                        y: 5
                        width: parent.width
                        height: 1
                        color: root.line
                        opacity: 0.12
                    }
                    Text {
                        visible: menuItem.modelData.key !== "sep"
                        x: 8
                        y: 5
                        text: menuItem.modelData.label
                        color: !menuItem.modelData.on ? root.cDim
                            : (menuHover.containsMouse ? root.cAcid : root.cLabel)
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        renderType: Text.NativeRendering
                        opacity: menuItem.modelData.on ? 1 : 0.45
                    }
                    MouseArea {
                        id: menuHover
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: menuItem.modelData.on === true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.menuAction(menuItem.modelData.key)
                    }
                }
            }
        }
    }

    // ---- inline rename editor ----------------------------------------------
    Rectangle {
        id: renameBox
        visible: root.renaming !== ""
        x: root.renameX
        y: root.renameY
        width: 320
        height: 28
        color: root.cWashSel
        Rectangle {
            y: parent.height - 1
            width: parent.width
            height: 1
            color: root.cAcid
        }
        TextInput {
            id: renameInput
            anchors.fill: parent
            anchors.leftMargin: 8
            text: root.renameText
            onTextChanged: root.renameText = text
            color: root.cWhite
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            selectByMouse: true
            renderType: Text.NativeRendering
            onAccepted: root.commitRename()
            Keys.onEscapePressed: root.cancelRename()
            Keys.onReturnPressed: root.commitRename()
        }
    }
    function grabRename() {
        renameInput.forceActiveFocus()
        renameInput.selectAll()
    }
    readonly property real renameX: root.mainX + (root.mode === "list" ? 52 : 10)
    readonly property real renameY: {
        root.tick
        if (root.renaming === "") return root.mainTop + root.groupHead
        var i = root.rowIndex(root.renaming)
        if (i < 0) return root.mainTop + root.groupHead
        if (root.mode === "list") {
            var yy = root.mainTop + root.groupHead + i * root.rowH - list.contentY
            return Math.max(root.mainTop + root.groupHead, yy)
        }
        var r = Math.floor(i / root.columns)
        var yy2 = root.mainTop + root.groupHead + r * root.cellH - grid.contentY + root.cellH - 30
        return Math.max(root.mainTop + root.groupHead, yy2)
    }
    onRenamingChanged: if (renaming !== "") Qt.callLater(root.grabRename)

    // ---- big trash confirm: press and hold 600 ms ---------------------------
    Item {
        id: trashPrompt
        visible: root.confirmTrash > 0
        anchors.fill: parent
        Rectangle {
            anchors.fill: parent
            color: root.cField
            opacity: 0.82
        }
        Column {
            anchors.centerIn: parent
            spacing: 18
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Move " + root.confirmTrash + (root.confirmTrash === 1 ? " item" : " items") + " to Trash"
                color: root.cWhite
                font.family: Tokens.fontFamily
                font.pixelSize: 26
                font.weight: 500
                renderType: Text.NativeRendering
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 40
                Item {
                    width: 40
                    height: 40
                    Rectangle {
                        anchors.centerIn: parent
                        width: hold.pressed ? 22 : 10
                        height: width
                        radius: width / 2
                        color: root.cAcid
                        Behavior on width { NumberAnimation { duration: hold.pressed ? 600 : 200; easing.type: Easing.BezierSpline; easing.bezierCurve: hold.pressed ? [0.22, 1, 0.36, 1, 1, 1] : root.bezOut } }
                    }
                    MouseArea {
                        id: hold
                        anchors.fill: parent
                        pressAndHoldInterval: 600
                        onPressAndHold: root.runTrash(root.pendingTrash)
                        onReleased: if (!pressed) root.confirmTrash = 0
                        onCanceled: root.confirmTrash = 0
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 44
                        text: "hold"
                        color: root.cDim
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        renderType: Text.NativeRendering
                    }
                }
                Item {
                    width: 40
                    height: 40
                    Rectangle {
                        anchors.centerIn: parent
                        width: 10
                        height: 10
                        radius: 5
                        color: root.line
                        opacity: 0.7
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: { root.confirmTrash = 0; root.pendingTrash = [] }
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 44
                        text: "cancel"
                        color: root.cDim
                        font.family: Tokens.fontFamily
                        font.pixelSize: 16
                        renderType: Text.NativeRendering
                    }
                }
            }
        }
    }

    // ---- quick look overlay -------------------------------------------------
    Item {
        id: quickLayer
        visible: root.quick
        x: root.mainX
        y: root.mainTop
        width: root.previewX + root.previewW - root.mainX
        height: root.mainH
        opacity: root.quick ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.BezierSpline; easing.bezierCurve: root.quick ? root.bezIn : root.bezOut } }

        Rectangle {
            anchors.fill: parent
            color: root.cField
            opacity: 0.97
        }
        Rectangle {
            y: parent.height - 1
            width: parent.width
            height: 1
            color: root.line
            opacity: 0.2
        }

        Image {
            id: quickImage
            anchors.horizontalCenter: parent.horizontalCenter
            y: 20
            width: parent.width - 80
            height: parent.height - 160
            visible: root.selRow !== null && root.selRow.isHeader !== true && source !== ""
            source: {
                if (!root.selRow) return ""
                if (root.selRow.kind === "image") return root.selRow.url
                var k = root.thumbKey(root.selRow.path, root.selRow.mtime)
                return root.thumbReady[k] === true ? root.thumbPathOf(k) : ""
            }
            asynchronous: true
            cache: true
            sourceSize.width: 1400
            sourceSize.height: 900
            fillMode: Image.PreserveAspectFit
            smooth: true
        }

        Text {
            x: 40
            y: parent.height - 118
            width: parent.width - 80
            text: root.selRow && root.selRow.isHeader !== true ? root.selRow.name : ""
            elide: Text.ElideMiddle
            color: root.cWhite
            font.family: Tokens.fontFamily
            font.pixelSize: 26
            font.weight: 500
            renderType: Text.NativeRendering
        }
        Text {
            x: 40
            y: parent.height - 76
            width: parent.width - 80
            elide: Text.ElideRight
            text: {
                var r = root.selRow
                if (!r || r.isHeader === true) return ""
                var bits = [root.typeText(r), root.sizeText(r.size), root.dateText(r.mtime)]
                var m = root.metaLine(r)
                if (m !== "") bits.push(m)
                return bits.join("   .   ")
            }
            color: root.cCaption
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            renderType: Text.NativeRendering
        }
        Text {
            x: 40
            y: parent.height - 48
            width: parent.width - 80
            text: root.selRow && root.selRow.isHeader !== true ? root.chainOf(root.selRow.path) : ""
            elide: Text.ElideLeft
            color: root.cDim
            font.family: Tokens.fontFamily
            font.pixelSize: 16
            renderType: Text.NativeRendering
        }
    }

    // ---- selection summary and status line ----------------------------------
    Text {
        id: selectionLine
        x: root.mx
        y: root.mainTop + root.mainH + 6
        text: root.selSummary
        color: root.cAcid
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        font.weight: 500
        renderType: Text.NativeRendering
        opacity: root.selSummary === "" ? 0 : 0.95
        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.BezierSpline; easing.bezierCurve: root.bezIn } }
    }

    Text {
        id: statusLine
        x: root.mx + (root.selSummary === "" ? 0 : 260)
        y: root.mainTop + root.mainH + 6
        width: root.mainW - (root.selSummary === "" ? 0 : 260)
        elide: Text.ElideRight
        text: {
            root.tick
            if (root.toast !== "") return root.toast
            if (root.note !== "") return root.note
            if (root.hoverPath !== "") return root.hoverName + "   " + root.hoverPath
            if (root.confirmTrash > 0) return "Hold the acid dot to move to Trash"
            return ""
        }
        color: root.toast !== "" ? root.cAcid : (root.note !== "" ? root.cCaption : root.cDim)
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
        opacity: 0.85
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
        width: root.panelW - 2 * root.mx - 520
        elide: Text.ElideRight
        text: {
            if (root.place === "mac" && root.smartFilter === "") {
                if (root.macState === "error") return "Mac unreachable, read only"
                if (root.macState === "loading") return "Reading the Mac, read only"
                var mn = root.rowCount - root.headersInRows()
                return mn + (mn === 1 ? " item" : " items") + " on the Mac" + (root.stale ? ", stale" : "")
            }
            if (root.listing === "loading") return "Loading"
            if (root.smartFilter !== "") {
                var w = root.smartWord(root.smartFilter)
                return root.smartShown + (root.smartMore ? "+" : "") + " items, " + w + ", newest first"
            }
            var n = root.rowCount - root.headersInRows()
            return n + (n === 1 ? " item" : " items")
                + (root.showHidden ? ", hidden shown" : "")
                + (root.groupBy !== "none" ? ", grouped by " + root.groupBy : "")
        }
        color: root.place === "mac" && root.macState === "error" ? root.cAmber
            : (root.stale ? root.cAmber : root.cDim)
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
    }

    Text {
        x: root.panelW - root.mx - implicitWidth
        y: root.panelH - 44
        text: root.legend
        color: root.cDim
        font.family: Tokens.fontFamily
        font.pixelSize: 16
        renderType: Text.NativeRendering
        opacity: 0.55
    }
}
