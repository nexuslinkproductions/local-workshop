import QtQuick

// Text audit for the deck scene. Loads _deck_audit.qml (a copy of deck.qml with the state
// markers filled in by verify/audit.sh), waits for layout, then walks every visible text
// item, maps its content rectangle to scene coordinates and prints
//   AUDIT texts=N words=W minPx=P overlaps=O clipped=C
//   OVERLAP_CHECK violations=O
// plus one line per violation. Run with the software offscreen platform (no GPU needed).
//
// Overlap is measured on ink, not on the line box: a Text's content rect is the whole
// font line (about 1.2 x pixelSize), so a caption that only shares line box whitespace
// with the numeral below it must not count as a collision. For single line texts the
// pair test uses TextMetrics.tightBoundingRect, which is baseline relative: the item's
// baseline sits at y + FontMetrics.ascent, so scene ink is p.y + ascent + tb.y.
// Multi line texts fall back to the content rect. The 2 px tolerance is unchanged.
// Exits 1 when violations remain, so audit.sh is a real gate.
Item {
    id: root
    width: 2560
    height: 1440

    Loader {
        id: scene
        anchors.fill: parent
        source: "_deck_audit.qml"
    }

    FontMetrics { id: fm }
    TextMetrics { id: tm }

    function collect(it, eo, out) {
        if (!it || !it.visible)
            return
        var o = eo * it.opacity
        if (o < 0.12)
            return
        if (it.contentWidth !== undefined && it.contentHeight !== undefined && it.text !== undefined
                && String(it.text).length > 0 && it.font !== undefined) {
            var p = it.mapToItem(root, 0, 0)
            var cw = Math.min(it.contentWidth, it.width > 0 ? it.width : it.contentWidth)
            var e = {
                text: String(it.text),
                x: p.x, y: p.y, w: cw, h: it.contentHeight,
                px: it.font.pixelSize > 0 ? it.font.pixelSize : it.font.pointSize,
                clipped: it.truncated === true || (it.contentWidth > it.width + 1 && it.width > 0 && it.elide === undefined),
                ix: p.x, iy: p.y, iw: cw, ih: it.contentHeight
            }
            // Ink only for plain single line text: StyledText markup measures
            // as literal characters, and tightBoundingRect is one line.
            var fmt = it.textFormat
            var markup = fmt === Text.StyledText || fmt === Text.RichText
                || (fmt !== Text.PlainText && String(it.text).indexOf("<") >= 0)
            if (!markup && String(it.text).indexOf("\n") < 0) {
                fm.font = it.font
                tm.font = it.font
                tm.text = String(it.text)
                tm.elide = it.elide === undefined ? Text.ElideNone : it.elide
                tm.elideWidth = it.width > 0 ? it.width : it.contentWidth
                var tb = tm.tightBoundingRect
                e.ix = p.x + tb.x
                e.iy = p.y + fm.ascent + tb.y
                e.iw = tb.width
                e.ih = tb.height
            }
            out.push(e)
        }
        var kids = it.children
        for (var i = 0; i < kids.length; i++)
            collect(kids[i], o, out)
    }

    Timer {
        interval: 1800
        running: true
        onTriggered: {
            var list = []
            root.collect(scene.item, 1, list)
            var overlaps = []
            for (var i = 0; i < list.length; i++) {
                for (var j = i + 1; j < list.length; j++) {
                    var a = list[i], b = list[j]
                    var ox = Math.min(a.ix + a.iw, b.ix + b.iw) - Math.max(a.ix, b.ix)
                    var oy = Math.min(a.iy + a.ih, b.iy + b.ih) - Math.max(a.iy, b.iy)
                    if (ox > 2 && oy > 2)
                        overlaps.push([i, j, Math.round(ox), Math.round(oy)])
                }
            }
            var words = 0
            var minPx = 9999
            var clipped = 0
            for (var k = 0; k < list.length; k++) {
                words += String(list[k].text).trim().split(/\s+/).length
                if (list[k].px < minPx)
                    minPx = list[k].px
                if (list[k].clipped)
                    clipped++
            }
            for (var m = 0; m < list.length; m++)
                console.log("TEXT " + JSON.stringify(list[m]))
            for (var n = 0; n < overlaps.length; n++)
                console.log("OVERLAP " + JSON.stringify(list[overlaps[n][0]].text) + " x " + JSON.stringify(list[overlaps[n][1]].text) + " by " + overlaps[n][2] + "x" + overlaps[n][3])
            console.log("AUDIT texts=" + list.length + " words=" + words + " minPx=" + minPx + " overlaps=" + overlaps.length + " clipped=" + clipped)
            console.log("OVERLAP_CHECK violations=" + overlaps.length)
            Qt.exit(overlaps.length > 0 ? 1 : 0)
        }
    }
}
