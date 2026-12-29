import QtQuick
import "KbText.js" as KbText
import "Markup.js" as Markup

// What came of a block of Typst, as the page has it, and written on as if it were text: the letters
// drawn know where in the source they are (nool_module kb_picture). It says where a place in the
// text is as an editor does, so that whatever asks one can ask the other; the editor itself is
// under it, out of sight, and has the keys, the caret and the text.
Item {
    id: face
    property var view
    // What is to be drawn, and what is: a picture takes a moment to load, and until then the one
    // before it stays, with all that is known of it.
    property var coming: null
    property real comingHeight: 0
    property var picture: null
    property real tall: 0
    onComingChanged: { image.source = coming ? coming.url : ""; take() }
    onComingHeightChanged: take()
    function take() {
        if (coming && image.status === Image.Loading) return
        picture = coming
        tall = comingHeight
    }
    property bool old: false
    property string text: ""      // as the editor has it now
    property bool live: false     // it is written on
    property bool active: false   // and has the caret
    property bool rests: false    // has it, on the side of the window that is not written on
    property int cursor: 0
    property int from: 0          // of what is chosen
    property int to: 0
    property var formula: null    // the one that is written, { from, to }
    property var noted: []        // what there are comments on, [{ from, to }]
    property var misspelt: []     // the words that are in no dictionary, [{ x, y, w, h }]
    property var found: []        // what a search has found, [{ x, y, w, h, on }]; `on`: the one it is at
    property var words: null      // the text alone, while there is no picture yet
    readonly property int length: text.length
    readonly property real lineHeight: 21

    // ── where the text is ──
    // The picture is of the text a moment ago: `now` is where that is in what there is since.
    readonly property var change: picture && picture.text !== text ? KbText.diff(picture.text, text) : null
    function now(at) { return change ? KbText.shift(change, at) : at }
    readonly property var lines: picture ? picture.lines.map(function(l) {
        return { y: l.y, h: l.h, stops: l.stops.map(function(s) { return { x: s.x, at: face.now(s.at) } }) }
    }) : []
    readonly property var things: picture ? picture.things.map(function(t) {
        return { from: face.now(t.from), to: face.now(t.to), x: t.x, y: t.y, w: t.w, h: t.h }
    }) : []
    // What code or a reference comes to in words.
    function says(from, to) {
        var s = picture ? (picture.says || []).filter(function(s) { return face.now(s.from) === from && face.now(s.to) === to })[0] : null
        return s ? s.text : ""
    }
    readonly property real leftmost: Math.min.apply(null, things.map(function(t) { return t.x }).concat(lines.map(function(l) { return l.stops[0].x }), width))
    function isFormula(t) { return text[t.from] === "$" }
    // Whether it is written in, as the cells of a table are.
    function isOpen(t) { return !isFormula(t) && lines.some(function(l) { return l.stops.some(function(s) { return s.at > t.from && s.at < t.to }) }) }
    readonly property bool blank: lines.length === 0 && things.length === 0

    // Where the cells of a table are drawn: those with nothing in them by the others of their row and
    // column. { cells: [{ from, to }], wide, xs: [{ from, to }], ys: [{ from, to, h }] }, or null.
    function gridOf(t) {
        var g = Markup.tableAt(text, t.from)
        if (!g || g.from !== t.from) return null
        var high = g.cells.length / g.wide, xs = [], ys = []
        for (var c = 0; c < g.wide; c++) xs.push({ from: 1e9, to: -1e9 })
        for (var r = 0; r < high; r++) ys.push({ from: 1e9, to: -1e9, h: lineHeight * 0.6 })
        g.cells.forEach(function(cell, i) {
            var x = xs[i % g.wide], y = ys[Math.floor(i / g.wide)]
            lines.forEach(function(l) {
                l.stops.forEach(function(s) {
                    if (s.at < cell.from || s.at > cell.to) return
                    if (y.from > l.y) { y.from = l.y; y.h = l.h }
                    x.from = Math.min(x.from, s.x); x.to = Math.max(x.to, s.x); y.to = Math.max(y.to, l.y + l.h)
                })
            })
        })
        function fill(all, from, size) {
            all.forEach(function(e, i) {
                if (e.from > e.to) e.from = e.to = i > 0 && all[i - 1].to >= from + size * i / all.length ? all[i - 1].to + 12 : from + size * i / all.length + 6
            })
        }
        fill(xs, t.x, t.w)
        fill(ys, t.y, t.h)
        return { cells: g.cells, wide: g.wide, xs: xs, ys: ys }
    }
    readonly property var grids: things.filter(isOpen).map(function(t) { return { t: t, g: face.gridOf(t) } }).filter(function(e) { return !!e.g })
    // The cell drawn at a point.
    function cellAt(x, y) {
        var e = grids.filter(function(e) { return x >= e.t.x && x <= e.t.x + e.t.w && y >= e.t.y && y <= e.t.y + e.t.h })[0]
        if (!e) return null
        function which(all, v) { for (var i = 0; i + 1 < all.length; i++) if (v < (all[i].to + all[i + 1].from) / 2) return i; return all.length - 1 }
        return e.g.cells[which(e.g.ys, y) * e.g.wide + which(e.g.xs, x)]
    }
    // Where the caret stood last tells which it is of two places for the same text.
    property var hint: null
    // { x, y, h, line } for `pos`; for one that is not drawn, the end of what is before it.
    // Of the end of a line and the start of the next, the start: but for where it stood.
    function spot(pos) { return spotBy(pos, hint) }
    function spotBy(pos, hint) {
        for (var e = 0; e < grids.length; e++) {
            var g = grids[e].g, i = g.cells.findIndex(function(c) { return c.from === pos && c.to === pos })
            if (i >= 0) { var row = g.ys[Math.floor(i / g.wide)]; return { x: g.xs[i % g.wide].from, y: row.from, h: row.h, line: -1 } }
        }
        // Nor is a space that an item begins with: the caret is where the words begin.
        var lead = Markup.lineMark(text, pos), first = lead && pos > lead.from ? pos + /^ */.exec(text.substring(pos))[0].length : pos
        if (first > pos && text.substring(lead.from + lead.mark.length, pos).replace(lead.box, "").trim() === "" && lines.some(function(l) { return l.stops.some(function(s) { return s.at === first }) })) pos = first
        var best = null, less = -1, near = 1e9
        for (var i = 0; i < lines.length; i++) {
            var s = lines[i].stops
            for (var j = 0; j < s.length; j++) {
                if (s[j].at > pos || s[j].at < less) continue
                var far = hint ? Math.abs(lines[i].y - hint.y) + Math.abs(s[j].x - hint.x) / 1000 : 0
                if (s[j].at === less && (far > near || far === near && best.line === i)) continue
                less = s[j].at
                near = far
                best = { x: s[j].x, y: lines[i].y, h: lines[i].h, line: i }
            }
        }
        for (var k = 0; k < things.length; k++) {
            var t = things[k], end = t.to <= pos ? t.to : t.from <= pos ? t.from : -1
            if (end <= less) continue
            less = end
            // Beside a formula it is as high as the line that is on; around cells, as the first of them or the last.
            var open = isOpen(t), on = lineNear(open ? end === t.to ? t.y + t.h : t.y : t.y + t.h / 2), l = on >= 0 && (open || t.h < 60) ? lines[on] : null
            // Within a formula there is only about where, until its source is there.
            var part = end === t.to ? 1 : isFormula(t) ? (pos - t.from) / (t.to - t.from) : 0
            best = { x: t.x + t.w * part, y: l ? l.y : t.y, h: l ? l.h : Math.min(t.h, lineHeight), line: on }
            var its = open ? grids.find(function(e) { return e.t === t }) : null
            if (its) { var r = its.g.ys[end === t.to ? its.g.ys.length - 1 : 0]; if (r.from === r.to) { best.y = r.from; best.h = r.h } }
        }
        if (!best) {
            var first = lines[0]
            return first && first.stops.length ? { x: first.stops[0].x, y: first.y, h: first.h, line: 0 } : { x: 0, y: 0, h: lineHeight, line: 0 }
        }
        // Spaces at the end of a line are not drawn; nor is what follows them, for a moment: the caret waits
        // behind them, and does not go back.
        var gap = /^ */.exec(text.substring(less, pos))[0]
        best.x += gap.length * best.h * 0.25
        return best
    }
    function positionToRectangle(pos) {
        if (words && blank) { var r = words.positionToRectangle(Markup.letter(Markup.said(text), pos)); return Qt.rect(r.x, r.y, 1, r.height) }
        var s = spot(pos)
        return Qt.rect(s.x, s.y, 1, s.h)
    }
    readonly property rect cursorRectangle: (lines, things, text, words && words.text, positionToRectangle(cursor))
    function lineNear(y) {
        var best = -1, by = 1e9
        for (var i = 0; i < lines.length; i++) {
            var l = lines[i], d = y < l.y ? l.y - y : y > l.y + l.h ? y - l.y - l.h : 0
            if (d < by) { by = d; best = i }
        }
        return best
    }
    // The place nearest to a point: on its line, and of what is drawn there.
    function positionAt(x, y) {
        var t = thingAt(x, y)
        if (t && !isOpen(t)) return x < t.x + t.w / 2 ? t.from : t.to
        var best = 0, by = 1e12, cell = cellAt(x, y)
        if (cell) { best = cell.from; if (cell.from === cell.to) return best }
        lines.forEach(function(l) {
            var dy = y < l.y ? l.y - y : y > l.y + l.h ? y - l.y - l.h : 0
            l.stops.forEach(function(s) {
                if (cell && (s.at < cell.from || s.at > cell.to)) return
                var d = dy * 1000 + Math.abs(s.x - x)
                if (d < by) { by = d; best = s.at }
            })
        })
        if (!cell) things.forEach(function(t) {
            var dy = y < t.y ? t.y - y : y > t.y + t.h ? y - t.y - t.h : 0
            ;[[t.x, t.from], [t.x + t.w, t.to]].forEach(function(e) {
                var d = dy * 1000 + Math.abs(e[0] - x)
                if (d < by) { by = d; best = e[1] }
            })
        })
        return best
    }
    // The place on the next line down, or up, nearest to `x`.
    property real landing: 0     // the middle of the line that a motion went to
    function lineBeside(pos, x, down) {
        var s = spot(pos), mid = s.y + s.h / 2, y = null, all = lines.concat(things)
        // A row with nothing in it is a line too.
        grids.forEach(function(e) { e.g.ys.forEach(function(r) { if (r.from === r.to) all.push({ y: r.from, h: r.h }) }) })
        all.forEach(function(l) {
            var m = l.y + l.h / 2, past = down ? l.y - mid : mid - l.y - l.h
            if (past > -2 && (y === null || (down ? m < y : m > y))) y = m
        })
        landing = y === null ? mid : y
        return y === null ? pos : positionAt(x, y)
    }
    // Letters are, also those on a plot.
    function lettersAt(x, y) {
        return lines.some(function(l) {
            if (y < l.y || y > l.y + l.h) return false
            for (var i = 1; i < l.stops.length; i++) {
                var a = l.stops[i - 1].x, b = l.stops[i].x
                if (x >= a && x <= b && b - a < 2 * l.h) return true
            }
            return false
        })
    }
    // What is not letters there, a formula or a picture.
    function thingAt(x, y) {
        // In a cell, what is all there is in it, or part of that.
        var cell = cellAt(x, y)
        if (cell) return things.filter(function(t) { return t.from >= cell.from && t.to <= cell.to && x >= t.x && x <= t.x + t.w && y >= t.y && y <= t.y + t.h })[0] || null
        if (lettersAt(x, y)) return null
        for (var i = 0; i < things.length; i++) {
            var t = things[i]
            if (x >= t.x && x <= t.x + t.w && y >= t.y && y <= t.y + t.h) return t
        }
        return null
    }
    // Where a click there would go.
    function linkAt(x, y) {
        var all = picture ? picture.links.filter(function(l) { return l.to.indexOf("picture:") !== 0 }) : []
        for (var i = 0; i < all.length; i++) {
            var l = all[i]
            if (x >= l.x && x <= l.x + l.w && y >= l.y - 2 && y <= l.y + l.h + 2) return l.to
        }
        // In a list of contents beside the words is as good.
        var row = all.filter(function(l) { return l.to.indexOf("y:") === 0 && y >= l.y - 2 && y <= l.y + l.h + 2 })
        if (row.length > 0 && all.length > 1 && lines.every(function(l) { return y < l.y - 2 || y > l.y + l.h + 2 })) return row[row.length - 1].to
        return ""
    }
    // Every place there is for the caret, in the order of the text.
    readonly property var places: {
        var all = {}
        lines.forEach(function(l) { l.stops.forEach(function(s) { all[s.at] = true }) })
        things.forEach(function(t) { all[t.from] = all[t.to] = true })
        grids.forEach(function(e) { e.g.cells.forEach(function(c) { if (c.from === c.to) all[c.from] = true }) })
        things.filter(isFormula).forEach(function(t) { for (var i = t.from; i < t.to; i++) all[i] = true })
        var out = Object.keys(all).map(Number).sort(function(a, b) { return a - b })
        // After spaces that are typed and not drawn.
        var last = out.length ? out[out.length - 1] : 0, m = /^( +)[*_]*$/.exec(text.substring(last))
        if (m) for (var k = 1; k <= m[1].length; k++) out.push(last + k)
        return out.length ? out : [text.length]
    }
    // The place itself, or the nearest on one side of it.
    function settle(pos, dir) {
        var all = change || !picture ? Markup.places(text) : places, best = all[0]
        for (var i = 0; i < all.length; i++) {
            if (all[i] === pos) return pos
            if (all[i] > pos) return dir > 0 || i === 0 ? all[i] : best
            best = all[i]
        }
        return best
    }
    // The next place that looks like another one, or -1.
    function beside(pos, dir) {
        // What has been written since is not drawn yet, nor is the source of a formula beside it.
        if (change || !picture || Markup.formulaAt(text, pos, pos) || Markup.formulaAt(text, pos + dir, pos + dir)) return Markup.beside(text, pos, dir)
        var i = places.indexOf(settle(pos, -dir)), was = spot(places[i])
        for (i += dir; i >= 0 && i < places.length; i += dir) {
            var is = spotBy(places[i], null)
            if (Math.abs(is.x - was.x) > 0.6 || is.line !== was.line || Math.abs(is.y - was.y) > 2) return places[i]
        }
        return -1
    }
    function edge(end) { return change || !picture ? Markup.edge(text, end) : end ? last : first }
    readonly property int first: places[0]
    readonly property int last: places[places.length - 1]

    // The boxes around the text from `a` to `b`.
    function boxes(a, b) {
        var out = []
        lines.forEach(function(l) {
            var box = null
            for (var i = 0; i + 1 < l.stops.length; i++) {
                var p = l.stops[i], q = l.stops[i + 1]
                if (Math.min(p.at, q.at) < a || Math.max(p.at, q.at) > b || p.at === q.at || q.x <= p.x) { box = null; continue }
                if (box) box.w = q.x - box.x
                else out.push(box = { x: p.x, y: l.y - 1, w: q.x - p.x, h: l.h + 4 })
            }
        })
        things.forEach(function(t) { if (t.from >= a && t.to <= b) out.push({ x: t.x - 1, y: t.y - 1, w: t.w + 2, h: t.h + 2 }) })
        return out
    }

    Repeater {
        model: face.formula ? face.boxes(face.formula.from, face.formula.to) : []
        Rectangle {
            required property var modelData
            x: modelData.x - 3; y: modelData.y - 2; width: modelData.w + 6; height: modelData.h + 4
            radius: 3
            color: face.view.th.card
        }
    }
    Repeater {
        model: [].concat.apply([], face.noted.map(function(n) { return face.boxes(n.from, n.to).map(function(b) { b.on = n.on; return b }) }))
        Rectangle {
            required property var modelData
            x: modelData.x; y: modelData.y; width: modelData.w; height: modelData.h
            radius: 2
            color: modelData.on ? Qt.alpha(face.view.th.amber, 0.22) : face.view.th.amberBg
        }
    }
    Repeater {
        model: face.from < face.to ? face.boxes(face.from, face.to) : []
        Rectangle {
            required property var modelData
            x: modelData.x; y: modelData.y; width: modelData.w; height: modelData.h
            radius: 2
            color: face.view.th.sel
        }
    }
    Repeater {
        model: face.live ? face.found : []
        Found { th: face.view.th }
    }
    Repeater {
        model: face.live ? face.misspelt : []
        Misspelt { light: face.view.light }
    }
    Image {
        id: image
        objectName: "facePicture"
        retainWhileLoading: true
        onStatusChanged: face.take()
        visible: !!face.picture
        opacity: face.old ? 0.35 : 1
        x: face.picture ? face.picture.x : 0
        y: face.picture ? face.picture.y : 0
        width: face.picture ? face.picture.w : 0
        height: face.picture ? face.picture.h : 0
    }
    // A big picture is drawn from its preview: over that goes the original, once it is here.
    Repeater {
        model: face.picture ? face.picture.links.filter(function(l) { return l.to.indexOf("picture:") === 0 }) : []
        Image {
            required property var modelData
            readonly property string artifact: modelData.to.substring(8)
            x: modelData.x; y: modelData.y; width: modelData.w; height: modelData.h
            opacity: face.old ? 0.35 : 1
            source: (face.view.imageCacheRev, view.maps.originals[artifact] === "shown" ? view.maps.imageCache[artifact] : "")
            fillMode: Image.PreserveAspectCrop
            mipmap: true
            asynchronous: true
            Component.onCompleted: face.view.hub.requestOriginal(artifact)
            // Whoever has it may come online later.
            Timer { interval: 60000; repeat: true; running: face.view.session.bc04; onTriggered: face.view.hub.requestOriginal(parent.artifact) }
        }
    }
    // A picture, or a table with colours of its own, hides what is behind it: chosen, it shows on it.
    Repeater {
        model: face.from < face.to ? face.things.filter(function(t) { return t.from >= face.from && t.to <= face.to && !face.isFormula(t) }) : []
        Rectangle {
            required property var modelData
            x: modelData.x - 1; y: modelData.y - 1; width: modelData.w + 2; height: modelData.h + 2
            radius: 2
            color: Qt.alpha(face.view.th.selDown, 0.25)
        }
    }
    Rectangle {
        id: caret
        objectName: "faceCaret"
        visible: face.live && (face.active || face.rests) && face.from === face.to
        x: face.cursorRectangle.x - 0.5; y: face.cursorRectangle.y - 1
        width: 1.5; height: face.cursorRectangle.height + 4
        color: face.rests ? face.view.th.faint : face.view.th.text
        opacity: blink.on || face.rests ? 1 : 0
        onXChanged: blink.again()
        onYChanged: blink.again()
        onVisibleChanged: blink.again()
        Timer {
            id: blink
            property bool on: true
            function again() { on = true; if (caret.visible && !face.rests) restart(); else stop() }
            interval: Qt.styleHints.cursorFlashTime / 2
            repeat: true
            onTriggered: on = !on
        }
    }
}
