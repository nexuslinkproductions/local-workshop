pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// QuestsConfigShell.qml - the disk half of QuestsConfig.
//
// QuestsConfig.qml holds the model, the validation and the JSON and cannot
// import Quickshell (the QML test harness cannot load the module, and neither
// can the Mac). This object is the injected runner and the one reader:
//
//   QuestsConfig { id: cfg; saver: QuestsConfigShell { onLoaded: cfg.loadText(text) } }
//
// Read: one FileView watch, no polling, atomicWrites so the write below is
// never read half written. Missing file is not an error (defaults stand).
// Write: mkdir -p the config dir, write a temp file next to the target, then
// rename over it, so a crash mid write leaves the old document intact. The
// JSON travels as $1, never through a shell string, so no quoting hazard.
QtObject {
    id: root

    readonly property string dir: Quickshell.env("HOME") + "/.config/nexuslink"
    readonly property string path: root.dir + "/quests.json"

    signal loaded(string text)

    // Injected into QuestsConfig as `saver`: QuestsConfig.save() calls write().
    function write(text) {
        if (proc.running)
            return false
        proc.command = ["bash", "-c",
                        'mkdir -p "$1" && printf %s "$3" > "$1/.quests.json.tmp" '
                        + '&& mv -f "$1/.quests.json.tmp" "$2"', "_", root.dir, root.path,
                        String(text)]
        proc.running = true
        return true
    }

    // A QtObject has no default property, so both children live in properties.
    property FileView file: FileView {
        path: root.path
        watchChanges: true
        atomicWrites: true
        printErrors: false
        onFileChanged: root.file.reload()
        onLoaded: root.loaded(root.file.text())
        onLoadFailed: {}            // no file yet: defaults, nothing to say
    }

    property Process proc: Process {
        running: false
        onExited: function (exitCode) {
            if (exitCode !== 0)
                console.warn("quests config: write failed (" + exitCode + ")")
        }
    }
}
