import QtQuick
import "../live"
import "../kit"

// icons-sheet.qml - the ICONS-COLOUR evidence sheet.
//
// Every glyph in both tones, three states, at 400 percent (256 px, so the ink
// detail and the accent split are readable) and at 100 percent (64 px, the real
// launcher size), on a crop of the s10 room still. The 11 launcher glyphs use
// the real IconTile (ring counts, running dot and all); the 5 corner controls
// have no tile, so they use ToneGlyph at their real 44 px size, scaled 4x. A
// corner control cannot "run", so its third column is the armed hold state that
// power shows while its confirm ring fills.
//
// Render (see hud-candidates/icons-r1/README.md):
//   tools/qml-shot.sh nexuslink.hud/v5/verify/icons-sheet.qml /tmp/sheet.png 2012 2788
Item {
    id: sheet
    width: 2012
    height: 2788

    readonly property int cellW: 272
    readonly property int launcherRowH: 336
    readonly property int cornerRowH: 236
    readonly property int labelW: 120
    readonly property int headerH: 88
    readonly property int blockW: labelW + 3 * cellW
    readonly property int blockGap: 72
    readonly property int marginL: 32

    // apps.json order and values (assets/apps.json), inlined so the sheet is
    // one self contained file.
    readonly property var launcher: [
        { label: "Hermes", glyph: "hermes", accent: "#5aa9ff", tone: "two", launches: 3 },
        { label: "Devin Next", glyph: "devin-next", accent: "#3d86e8", tone: "baked", launches: 8 },
        { label: "Files", glyph: "files", accent: "#3fd0c9", tone: "two", launches: 2 },
        { label: "Terminal", glyph: "terminal", accent: "#8fa8ff", tone: "two", launches: 0 },
        { label: "Chromium", glyph: "chrome", accent: "#35d6e8", tone: "baked", launches: 0 },
        { label: "Discord", glyph: "discord", accent: "#5aa9ff", tone: "two", launches: 3 },
        { label: "X", glyph: "x", accent: "#8fa8ff", tone: "two", launches: 0 },
        { label: "YouTube", glyph: "youtube", accent: "#ffb454", tone: "two", launches: 0 },
        { label: "WhatsApp", glyph: "whatsapp", accent: "#35d6e8", tone: "two", launches: 0 },
        { label: "OBS Studio", glyph: "obs", accent: "#5aa9ff", tone: "two", launches: 1 },
        { label: "ARC Raiders", glyph: "arc-raiders", accent: "#8fa8ff", tone: "two", launches: 0 }
    ]
    readonly property var corners: [
        { label: "Chief", glyph: "chief", accent: "#35d6e8" },
        { label: "All apps", glyph: "all-apps", accent: "#8fa8ff" },
        { label: "Capture", glyph: "capture", accent: "#5aa9ff" },
        { label: "OCR", glyph: "ocr", accent: "#3fd0c9" },
        { label: "Power", glyph: "power", accent: "#ffb454" }
    ]
    readonly property var stateNames: ["REST", "HOVER", "RUNNING"]

    // ---- room background ---------------------------------------------------
    // The crop is the HUD project's s10 still. The depth differs per layout (a
    // Mac worktree sits two levels deeper than a Linux worktree), so the first
    // candidate that loads wins; a missing file just leaves the deck field
    // colour, it never fails the render.
    Image {
        id: room
        anchors.fill: parent
        property int idx: 0
        readonly property var candidates: [
            "../../../../../../hud-candidates/comp-r1/s10/s10-rest.png",
            "../../../../../NEXUS_AI_CENTER/04_PROJECTS/HUD/hud-candidates/comp-r1/s10/s10-rest.png",
            "../../../../../../04_PROJECTS/HUD/hud-candidates/comp-r1/s10/s10-rest.png"
        ]
        source: Qt.resolvedUrl(candidates[Math.min(idx, candidates.length - 1)])
        fillMode: Image.PreserveAspectCrop
        visible: status === Image.Ready
        onStatusChanged: {
            if (status === Image.Error && idx < candidates.length - 1)
                idx++
        }
    }
    Rectangle { anchors.fill: parent; color: "#06080a"; opacity: 0.74 }

    Text {
        x: sheet.marginL
        y: 26
        text: "ICONS-R2   two tone app glyphs, cool palette   rest / hover / running   400 percent (256 px) and 100 percent (64 px)"
        color: "#eaf4f8"
        font.family: Tokens.fontFamily
        font.pixelSize: 24
        font.weight: 500
        font.letterSpacing: 1.2
    }

    // ---- row placement -----------------------------------------------------
    // Rows 0..10 are launcher tiles, 11..15 are corner controls. Block 0 takes
    // the first eight rows, block 1 the rest, so the sheet reads landscape.
    function rowIsCorner(i) {
        return i >= sheet.launcher.length
    }
    function rowHeight(i) {
        return rowIsCorner(i) ? sheet.cornerRowH : sheet.launcherRowH
    }
    function blockOf(i) {
        return i < 8 ? 0 : 1
    }
    function blockFirstRow(b) {
        return b === 0 ? 0 : 8
    }
    function rowY(i) {
        var y = sheet.headerH + 40
        for (var r = blockFirstRow(blockOf(i)); r < i; r++)
            y += rowHeight(r)
        return y
    }
    function rowX(i) {
        return sheet.marginL + blockOf(i) * (sheet.blockW + sheet.blockGap)
    }
    function rowData(i) {
        return rowIsCorner(i) ? sheet.corners[i - sheet.launcher.length] : sheet.launcher[i]
    }
    function rowLaunches(i) {
        var e = rowData(i)
        return e && e.launches !== undefined ? e.launches : 0
    }

    // Column headers over each block.
    Repeater {
        model: 2
        delegate: Row {
            id: head
            required property int index
            x: sheet.rowX(head.index === 0 ? 0 : 8) + sheet.labelW
            y: sheet.headerH
            spacing: 0
            Repeater {
                model: 3
                delegate: Text {
                    required property int index
                    width: sheet.cellW
                    text: sheet.stateNames[index]
                    color: "#8fb2c0"
                    font.family: Tokens.fontFamily
                    font.pixelSize: 16
                    font.weight: 500
                    font.letterSpacing: 2
                }
            }
        }
    }

    Repeater {
        model: sheet.launcher.length + sheet.corners.length
        delegate: Item {
            id: rowItem
            required property int index
            readonly property var entry: sheet.rowData(rowItem.index)
            readonly property bool isCorner: sheet.rowIsCorner(rowItem.index)
            x: sheet.rowX(rowItem.index)
            y: sheet.rowY(rowItem.index)
            width: sheet.blockW
            height: sheet.rowHeight(rowItem.index)

            Text {
                x: 0
                y: 6
                text: rowItem.entry.label
                color: "#b3d0da"
                font.family: Tokens.fontFamily
                font.pixelSize: 19
                font.weight: 500
            }
            Text {
                x: 0
                y: 34
                text: rowItem.entry.accent
                color: rowItem.entry.accent
                font.family: Tokens.fontFamily
                font.pixelSize: 15
            }

            // ---- launcher tile, three states, 400 then 100 percent ----------
            Repeater {
                model: 3
                delegate: Item {
                    id: cellItem
                    required property int index
                    x: sheet.labelW + cellItem.index * sheet.cellW
                    y: 0
                    width: 256
                    height: 336
                    visible: !rowItem.isCorner

                    IconTile {
                        scale: 4
                        // Center is Qt's default origin; the sheet wants the
                        // tile's box to stay inside its 256 px cell.
                        transformOrigin: Item.TopLeft
                        sourcePx: 512
                        app: rowItem.entry
                        launches: sheet.rowLaunches(rowItem.index)
                        clock: 1.0
                        hovered: cellItem.index === 1
                        running: cellItem.index === 2
                    }
                    IconTile {
                        y: 272
                        sourcePx: 128
                        app: rowItem.entry
                        launches: sheet.rowLaunches(rowItem.index)
                        clock: 1.0
                        hovered: cellItem.index === 1
                        running: cellItem.index === 2
                    }
                }
            }

            // ---- corner control glyph, three states, 400 then 100 percent ---
            Repeater {
                model: 3
                delegate: Item {
                    id: cornerCell
                    required property int index
                    x: sheet.labelW + cornerCell.index * sheet.cellW
                    y: 0
                    width: 176
                    height: 236
                    visible: rowItem.isCorner

                    ToneGlyph {
                        width: 176
                        height: 176
                        sourcePx: 512
                        glyph: rowItem.entry.glyph
                        accent: rowItem.entry.accent
                        level: cornerCell.index === 0 ? 0 : 1
                    }
                    ToneGlyph {
                        y: 192
                        width: 44
                        height: 44
                        sourcePx: 176
                        glyph: rowItem.entry.glyph
                        accent: rowItem.entry.accent
                        level: cornerCell.index === 0 ? 0 : 1
                    }
                }
            }
        }
    }

    Text {
        x: sheet.marginL
        y: sheet.height - 44
        text: "corner controls have no running state, so their third column is the armed hold (power amber while the confirm ring fills)."
        color: "#8fb2c0"
        font.family: Tokens.fontFamily
        font.pixelSize: 16
    }
}
