import QtQuick
import Quickshell
import Quickshell.Io

// ExplorerFeeds.qml - the processes behind the file explorer. Nothing here
// runs until the explorer asks: no timer, no poll, no read on load.
//
// smartRead(roots)  bounded `fd` scan -> "recent|today|large|images|videos|pdfs".
//                   The explorer caches the answer for 60 s.
// thumbMake(key, path, kind, out)
//                   video poster via ffmpeg (-ss 1), pdf first page via
//                   pdftoppm, written under ~/.cache/nexuslink-thumbs. Two
//                   Process slots, so the queue never exceeds 2 jobs.
// textRead(path)    first page of a text file through FileView.
// hashRead(dir)     sha256 of up to 60 files in one folder (exact copies).
//
// ASCII only. No em or en dashes.

Item {
    id: root

    signal smartDone(string text)
    // Paged smart-set listing: offset 0 is the first 500 matches, newest first.
    // text is one "mtime|size|path" line per file; 501 lines means there is more.
    signal smartListDone(string key, int offset, string text)
    // One metadata answer per path: "1920x1080", "142" seconds, "12" pages.
    signal metaDone(string key, string text)
    signal thumbDone(string key, bool ok)
    signal textDone(string path, string text)
    signal hashDone(string dir, string text)

    // Diagnostics for tests and the harness.
    property int smartRuns: 0
    property int smartListRuns: 0
    property int metaRuns: 0
    property int thumbRuns: 0
    property int textRuns: 0
    property int hashRuns: 0

    readonly property int smartPage: 500

    function shq(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }

    // ---- smart counts -------------------------------------------------------
    function smartRead(roots) {
        if (smartProc.running)
            return false
        var list = []
        for (var i = 0; i < roots.length; i++)
            if (String(roots[i]) !== "")
                list.push(shq(roots[i]))
        if (list.length === 0)
            return false
        var R = list.join(" ")
        var script = "recent=$(timeout 4 fd --type f --changed-within 7d . " + R + " 2>/dev/null | head -n 5000 | wc -l); "
            + "today=$(timeout 4 fd --type f --changed-within 1d . " + R + " 2>/dev/null | head -n 5000 | wc -l); "
            + "large=$(timeout 4 fd --type f --size +100m . " + R + " 2>/dev/null | head -n 2000 | wc -l); "
            + "images=$(timeout 4 fd --type f -e png -e jpg -e jpeg -e webp -e avif -e gif . " + R + " 2>/dev/null | head -n 5000 | wc -l); "
            + "videos=$(timeout 4 fd --type f -e mp4 -e mkv -e webm -e mov -e m4v . " + R + " 2>/dev/null | head -n 5000 | wc -l); "
            + "pdfs=$(timeout 4 fd --type f -e pdf . " + R + " 2>/dev/null | head -n 5000 | wc -l); "
            + "printf '%s|%s|%s|%s|%s|%s\\n' \"$recent\" \"$today\" \"$large\" \"$images\" \"$videos\" \"$pdfs\""
        smartRuns++
        smartProc.command = ["timeout", "10", "sh", "-c", script]
        smartProc.running = true
        return true
    }

    Process {
        id: smartProc
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.smartDone(text.trim())
        }
    }

    // ---- smart set listing (paged, newest first) ----------------------------
    // One bounded fd walk per smart set, capped at smartPage items per page and
    // 8 s. fd already knows the filters, so no per-file stat loop is needed
    // beyond the one stat that carries mtime and size to the UI.
    function smartFilterArgs(k) {
        if (k === "recent") return "--changed-within 7d"
        if (k === "today") return "--changed-within 1d"
        if (k === "large") return "--size +100m"
        if (k === "images") return "-e png -e jpg -e jpeg -e webp -e avif -e gif -e bmp"
        if (k === "videos") return "-e mp4 -e mkv -e webm -e mov -e avi -e m4v"
        if (k === "pdfs") return "-e pdf"
        return ""
    }

    function smartList(roots, k, offset) {
        if (smartListProc.running)
            return false
        var list = []
        for (var i = 0; i < roots.length; i++)
            if (String(roots[i]) !== "")
                list.push(shq(roots[i]))
        if (list.length === 0)
            return false
        var skip = Math.max(0, Number(offset) || 0)
        var script = "fd --type f --exclude .git " + smartFilterArgs(String(k)) + " . "
            + list.join(" ") + " -0 2>/dev/null"
            + " | xargs -0 -r stat --printf '%Y|%s|%n\\n' 2>/dev/null"
            + " | sort -t'|' -k1,1nr -k3,3 | tail -n +" + (skip + 1)
            + " | head -n " + (smartPage + 1)
        smartListRuns++
        smartListProc.jobKey = String(k)
        smartListProc.jobOffset = skip
        smartListProc.command = ["timeout", "8", "sh", "-c", script]
        smartListProc.running = true
        return true
    }

    Process {
        id: smartListProc
        property string jobKey: ""
        property int jobOffset: 0
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.smartListDone(smartListProc.jobKey, smartListProc.jobOffset, text)
        }
    }

    // ---- per-item metadata (lazy, cached by the caller) ---------------------
    // identify and pdfinfo are installed here; exiftool is not. Both are asked
    // about one file at a time, only for rows that are actually on screen.
    function metaMake(key, path, kind) {
        if (metaProc.running)
            return false
        var p = shq(path)
        var cmd
        if (kind === "image") cmd = "identify -format '%wx%h' " + p + " 2>/dev/null | head -n 1"
        else if (kind === "video") cmd = "ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 " + p + " 2>/dev/null | head -n 1"
        else if (kind === "pdf") cmd = "pdfinfo " + p + " 2>/dev/null | awk '/^Pages:/{print $2}'"
        else return false
        metaRuns++
        metaProc.jobKey = String(key)
        metaProc.command = ["timeout", "6", "sh", "-c", cmd]
        metaProc.running = true
        return true
    }

    Process {
        id: metaProc
        property string jobKey: ""
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.metaDone(metaProc.jobKey, text.trim())
        }
    }

    // ---- thumbnails ---------------------------------------------------------
    function thumbMake(key, path, kind, out) {
        var slot = null
        if (!thumbA.running) slot = thumbA
        else if (!thumbB.running) slot = thumbB
        if (slot === null)
            return false
        var mk = "mkdir -p " + shq(String(out).replace(/\/[^\/]*$/, "")) + " && "
        var cmd
        if (kind === "pdf") {
            cmd = mk + "pdftoppm -f 1 -l 1 -singlefile -scale-to 480 -png " + shq(path) + " " + shq(String(out).replace(/\.png$/, ""))
        } else {
            cmd = mk + "ffmpeg -v error -y -ss 1 -i " + shq(path) + " -frames:v 1 -vf 'scale=480:-1' " + shq(out)
        }
        slot.jobKey = String(key)
        slot.command = ["timeout", "20", "sh", "-c", cmd]
        slot.running = true
        thumbRuns++
        return true
    }

    Process {
        id: thumbA
        property string jobKey: ""
        running: false
        onExited: function (code) { root.thumbDone(jobKey, code === 0) }
    }
    Process {
        id: thumbB
        property string jobKey: ""
        running: false
        onExited: function (code) { root.thumbDone(jobKey, code === 0) }
    }

    // ---- text preview -------------------------------------------------------
    function textRead(path) {
        if (String(path) === "")
            return false
        textRuns++
        textFile.path = String(path)
        return true
    }

    FileView {
        id: textFile
        path: ""
        watchChanges: false
        printErrors: false
        blockLoading: true
        onLoaded: root.textDone(textFile.path, textFile.text())
    }

    // ---- folder hash (exact copies) ----------------------------------------
    function hashRead(dir) {
        if (hashProc.running)
            return false
        var script = "cd " + shq(dir) + " && find . -maxdepth 1 -type f -print0 "
            + "| head -z -n 60 | xargs -0 sha256sum 2>/dev/null"
        hashRuns++
        hashProc.jobDir = String(dir)
        hashProc.command = ["timeout", "8", "sh", "-c", script]
        hashProc.running = true
        return true
    }

    Process {
        id: hashProc
        property string jobDir: ""
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.hashDone(hashProc.jobDir, text)
        }
    }
}
