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
// Tracking widens the laid-out glyphs by (characters - 1) * font.letterSpacing.
// Whether tightBoundingRect already includes that depends on the text engine, so the
// ink width is the untracked tight width plus the gaps, never a double count.
// Multi line texts fall back to the content rect. The 2 px tolerance is unchanged.
// An opaque item painted later in the walk (the focus panel fill over the dimmed
// deck) hides the ink it fully contains, so pairs where either side is covered
// cannot collide on screen and are skipped. A cover may only suppress ink it
// truly paints over: one that spans the scene root is a backdrop under every
// text, so it is never registered and cannot reach the pairs above it.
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

    function collect(it, eo, ctx) {
        if (!it || !it.visible)
            return
        var o = eo * it.opacity
        if (o < 0.12)
            return
        var order = ctx.order++
        if (it.contentWidth !== undefined && it.contentHeight !== undefined && it.text !== undefined
                && String(it.text).length > 0 && it.font !== undefined) {
            var p = it.mapToItem(root, 0, 0)
            var cw = Math.min(it.contentWidth, it.width > 0 ? it.width : it.contentWidth)
            var e = {
                text: String(it.text),
                x: p.x, y: p.y, w: cw, h: it.contentHeight,
                order: order,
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
                // tightBoundingRect is measured from the item's left edge, but a
                // right or centre aligned text paints its glyphs inside the box
                // at width - contentWidth (half that when centred). Shift the ink
                // by that slack so the rect lands on the painted glyphs; the
                // slack is 0 for a non positive or overfull box.
                var slack = it.width > 0 ? Math.max(0, it.width - it.contentWidth) : 0
                var ax = it.horizontalAlignment === Text.AlignRight ? slack
                    : it.horizontalAlignment === Text.AlignHCenter ? slack / 2 : 0
                var spacing = it.font.letterSpacing || 0
                var chars = String(it.text).length
                if (spacing !== 0 && chars > 1) {
                    // letterSpacing shifts every glyph after the first right by
                    // one gap; whether tightBoundingRect already reflects that
                    // depends on the engine, so measure the untracked baseline
                    // on tm's own font copy (the item's font is not touched)
                    // and add the gaps: a double count would report phantom
                    // overlaps, a miss would hide real ones
                    tm.font.letterSpacing = 0
                    var tb0 = tm.tightBoundingRect
                    e.ix = p.x + tb0.x + ax
                    e.iy = p.y + fm.ascent + tb0.y
                    e.iw = tb0.width + (chars - 1) * spacing
                    e.ih = tb0.height
                } else {
                    var tb = tm.tightBoundingRect
                    e.ix = p.x + tb.x + ax
                    e.iy = p.y + fm.ascent + tb.y
                    e.iw = tb.width
                    e.ih = tb.height
                }
            }
            ctx.texts.push(e)
        } else if (it.color !== undefined && it.text === undefined && !it.gradient
                   && !it.rotation && !it.radius && o >= 0.98 && it.color.a >= 0.98) {
            // an opaque filled item hides whatever ink sits under it, so a text
            // whose ink is fully inside this cover cannot collide on screen
            var c0 = it.mapToItem(root, 0, 0)
            var c1 = it.mapToItem(root, it.width, it.height)
            var cx0 = Math.min(c0.x, c1.x), cy0 = Math.min(c0.y, c1.y)
            var cx1 = Math.max(c0.x, c1.x), cy1 = Math.max(c0.y, c1.y)
            // never the backdrop: a rect spanning the scene root is painted
            // under the whole deck, so it can hide nothing painted over it and
            // registering it could only silence real pairs
            if (!(cx0 <= 0 && cy0 <= 0 && cx1 >= root.width && cy1 >= root.height))
                ctx.covers.push({ x0: cx0, y0: cy0, x1: cx1, y1: cy1,
                                  order: order })
        }
        // paint order is z first, then declaration order. The engine's sort is
        // not stable, so a bare z compare shuffles equal-z siblings and
        // ctx.order stops meaning "painted later" (the field fill, painted
        // first in DeckView.qml, once came out above the crew panel it sits
        // under). Sort { item, i } pairs by z with the child index as tiebreak.
        var kids = []
        for (var i = 0; i < it.children.length; i++)
            kids.push({ item: it.children[i], i: i })
        kids.sort(function (a, b) { return (a.item.z - b.item.z) || (a.i - b.i) })
        for (var j = 0; j < kids.length; j++)
            collect(kids[j].item, o, ctx)
    }

    Timer {
        interval: 1800
        running: true
        onTriggered: {
            var ctx = { order: 0, texts: [], covers: [] }
            root.collect(scene.item, 1, ctx)
            var list = ctx.texts
            for (var t = 0; t < list.length; t++) {
                var tt = list[t]
                for (var c = 0; c < ctx.covers.length; c++) {
                    var cv = ctx.covers[c]
                    if (cv.order > tt.order && tt.ix >= cv.x0 && tt.ix + tt.iw <= cv.x1
                            && tt.iy >= cv.y0 && tt.iy + tt.ih <= cv.y1) {
                        tt.covered = true
                        break
                    }
                }
            }
            var overlaps = []
            for (var i = 0; i < list.length; i++) {
                if (list[i].covered)
                    continue
                for (var j = i + 1; j < list.length; j++) {
                    var a = list[i], b = list[j]
                    if (b.covered)
                        continue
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
