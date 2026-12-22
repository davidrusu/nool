.pragma library

// Where the space's DAG (SpaceDagView.qml) draws each page: a board is a box around its own ops
// and the pages on it, packed in rows, so the drawing fills a window at any size of space.

var PAD = 70, GAP = 56

// Room for a board's name: more on a larger board, so that it can be read from further off.
function headOf(w) { return Math.max(90, Math.min(700, w * 0.055)) }

function ops(page) {
    var n = 0
    for (var i = 0; i < page.layers.length; i++) n += page.layers[i].ops
    return n
}

// Plain copies of the pages as the backend sent them, with the ops of each.
function plain(pages) {
    var out = []
    for (var i = 0; i < pages.length; i++) {
        var p = pages[i], layers = []
        for (var l = 0; l < p.layers.length; l++) layers.push({ layer: p.layers[l].layer, ops: p.layers[l].ops })
        layers.sort(function(a, b) { return b.ops - a.ops })
        var q = { obj: p.obj, title: p.title || "untitled", board: p.board, parent: p.parent === undefined ? -1 : p.parent,
                  refs: Array.from(p.refs || []), links: Array.from(p.links || []), objects: p.objects, layers: layers }
        q.ops = ops(q)
        out.push(q)
    }
    return out
}

// Tiles grow slowly with what was written: 10,000 ops are about four times as wide as 40. They
// are wide, as a page's graph is (time runs left to right), with a line above for the title.
function tileSize(n) {
    var w = Math.round(320 * Math.pow(Math.max(4, n) / 4, 0.25))
    return { w: w, h: Math.round(w * 0.3) }
}

// { pages, boxes, width, height }: `pages[i].tile` is where page i's own ops are drawn, and
// `boxes` the boards, outermost first: { page, x, y, w, h, head, depth, ops, up, most }, `up` the box
// it is in, as `inside[i]` is page i's (-1: none).
function layout(pages) {
    var kids = [], root = [], seen = [], i
    for (i = 0; i < pages.length; i++) { kids.push([]); seen.push(false) }
    for (i = 0; i < pages.length; i++) {
        var up = pages[i].parent
        if (up >= 0 && up < pages.length && up !== i) kids[up].push(i)
        else root.push(i)
    }
    var boxes = []
    // Rows of `items` ({w, h, ...}), tallest first, in about a window's shape.
    function pack(items) {
        items.sort(function(a, b) { return b.h - a.h || a.page - b.page })
        var area = 0, widest = 0
        items.forEach(function(it) { area += (it.w + GAP) * (it.h + GAP); widest = Math.max(widest, it.w) })
        function rows(limit) {
            var x = 0, y = 0, row = 0, w = 0
            items.forEach(function(it) {
                if (x > 0 && x + it.w > limit) { x = 0; y += row + GAP; row = 0 }
                it.x = x; it.y = y
                x += it.w + GAP
                row = Math.max(row, it.h)
                w = Math.max(w, x - GAP)
            })
            return { w: w, h: y + row }
        }
        // The width whose rows take the smallest window.
        var best = 0, least = Infinity
        for (var f = 0.8; f < 2.4; f += 0.1) {
            var limit = Math.max(widest, Math.sqrt(area * 1.7) * f), s = rows(limit), size = Math.max(s.w / 1.7, s.h)
            if (size < least) { least = size; best = limit }
        }
        return rows(best)
    }
    // A page and what is on it: { page, w, h, inner }.
    function build(p) {
        seen[p] = true
        var size = tileSize(pages[p].ops)
        var below = kids[p].filter(function(k) { return !seen[k] })
        if (below.length === 0) return { page: p, w: size.w, h: size.h, inner: null }
        var inner = [{ page: p, w: size.w, h: size.h, inner: null }].concat(below.map(build))
        var s = pack(inner)
        var head = headOf(s.w)
        return { page: p, w: s.w + 2 * PAD, h: s.h + PAD + head, head: head, inner: inner }
    }
    var inside = pages.map(function() { return -1 })
    function place(it, x, y, depth, up) {
        if (!it.inner) { pages[it.page].tile = { x: x, y: y, w: it.w, h: it.h, depth: depth }; inside[it.page] = up; return it.page }
        var me = boxes.length
        boxes.push({ page: it.page, x: x, y: y, w: it.w, h: it.h, head: it.head, depth: depth, ops: 0, up: up, most: it.page })
        // What it all adds up to, and the page most of that is.
        it.inner.forEach(function(k) {
            var before = boxes.length, big = place(k, x + PAD + k.x, y + it.head + k.y, depth + 1, me)
            boxes[me].ops += k.inner ? boxes[before].ops : pages[k.page].ops
            if (pages[big].ops > pages[boxes[me].most].ops) boxes[me].most = big
        })
        return boxes[me].most
    }
    var top = root.map(build)
    // Boards that hold each other are on no board that is reached: the space shows them.
    for (i = 0; i < pages.length; i++) if (!seen[i]) top.push(build(i))
    if (top.length === 0) return { pages: pages, boxes: [], inside: [], width: 0, height: 0 }
    var size = pack(top)
    top.forEach(function(it) { place(it, PAD + it.x, PAD + it.y, 0, -1) })
    return { pages: pages, boxes: boxes, inside: inside, width: size.w + 2 * PAD, height: size.h + 2 * PAD }
}

// Where a page's graph goes in its tile: below a line for the title, as large as fits. `dag` has
// its width and height; `k` is tile points per point of the layout.
function inside(tile, dag) {
    var head = tile.h * 0.28, m = tile.w * 0.025, w = tile.w - 2 * m, h = tile.h - head - m
    var k = Math.min(w / Math.max(1, dag.width), h / Math.max(1, dag.height))
    return { x: tile.x + m, y: tile.y + head + (h - dag.height * k) / 2, k: k }
}
