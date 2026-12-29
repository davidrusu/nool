import QtQuick
import QtQuick.Window

// The open page as a Typst document: what the hub makes of its blocks (nool_module kb_typeset),
// asked for again whenever the page or its look changes, and while some of it is still running. One request at a time, so a document
// that takes long is only behind, never piled up.
Item {
    id: typst
    property var view
    readonly property var backend: view.session.backend
    readonly property string kind: view.currentPage !== "" && backend ? backend.pageKind || "" : ""
    // A page whose blocks are source: a document, or the formatting they all start with.
    readonly property bool source: kind !== ""
    readonly property bool document: kind === "typst"
    // Pixels to a point: 11 points are the size of the other pages' text.
    readonly property real px: 4 / 3
    property real column: 0
    // Left of it, for what the blocks define; nothing where that would be a sliver.
    property real margin: 0
    property real beyond: 0  // the room to the right of the column
    readonly property string look: [Math.round(column / px * 100), Math.round(Screen.devicePixelRatio * px * 100), view.th.text].join(" ")
    onLookChanged: ask()

    // By block: { height, picture: { name, x, y, w, h, url, text, lines, things } (Face.qml), defs, old, mistakes, limit, took, waits,
    // running, doing }, in pixels and seconds. What `waits` is as it was, or not `known`. `old`: the
    // picture and defs are from before the mistakes, which are often another block's, half written.
    property var made: ({})
    property int said: 0  // the answer it is from
    // The font the page's text begins in: its title is in the same.
    property string font: ""
    // The fonts Typst has of its own, bold, as they are for titles.
    readonly property var bold: ({ "Libertinus Serif": libertinus, "New Computer Modern": computerModern, "New Computer Modern Math": computerModern, "DejaVu Sans Mono": dejaVu })
    FontLoader { id: libertinus; source: "fonts/LibertinusSerif-Bold.otf" }
    // For words of a page that is not set yet.
    FontLoader { id: regular; source: "fonts/LibertinusSerif-Regular.otf" }
    readonly property string words: regular.status === FontLoader.Ready ? regular.name : view.proseFont
    FontLoader { id: computerModern; source: "fonts/NewCM10-Bold.otf" }
    FontLoader { id: dejaVu; source: "fonts/DejaVuSansMono-Bold.ttf" }
    function face(family) {
        var f = bold[family] || libertinus
        return f.status === FontLoader.Ready ? f.name : view.proseFont
    }
    // What is being done: the block that runs, else how long the page is being laid out (or -1).
    property var at: null
    property real laying: -1
    readonly property bool opening: asked && page !== "" && Object.keys(made).length === 0
    readonly property string status: at ? at.doing + "  " + secs(at.took) + " of " + at.limit + " s"
                                     : laying >= 0 ? "laying out the page  " + secs(laying) + " s"
                                     : opening ? "opening the page" : ""
    // What takes no longer than this, in ms, is not told of.
    readonly property int brief: 300
    function secs(s) { return s < 9.95 ? s.toFixed(1) : Math.round(s) }
    // What is wrong with the formatting, or with the whole document.
    property string trouble: ""

    // ── the document first ── The column has only what the page shows. What its blocks define is
    // in the margin beside them, in order, each below the last; or, where there is no room for
    // one, behind a thread. `code` brings every block back.
    readonly property bool roomy: margin >= 120
    readonly property var withCode: view.whole.pagesWithCode === "" ? [] : view.whole.pagesWithCode.split(" ")  // pages
    readonly property bool code: withCode.indexOf(page) >= 0
    function toggleCode() {
        view.whole.pagesWithCode = (code ? withCode.filter(function(p) { return p !== page }) : withCode.concat([page]).slice(-200)).join(" ")
    }
    property real reach: 0     // how far down the margin goes
    property var run: []       // the blocks a thread was opened to
    // By block, the names it misses. One that a block with a mistake would have defined is missed
    // only because of that.
    property var missing: ({})
    readonly property var noName: /^unknown variable: /
    function missed(blocks) {
        var out = {}, known = {}
        view.flatLeaves.forEach(function(n) {
            var it = blocks[n.obj], wrong = it ? it.mistakes : []
            out[n.obj] = wrong.filter(function(m) { return noName.test(m.what) }).map(function(m) { return m.what.replace(noName, "") })
                .filter(function(name, i, all) { return !known[name] && all.indexOf(name) === i })
            if (wrong.length === 0) return
            var let_ = /#let\s+([^\s=(]+)/g, m, l = view.leafOf(n.obj), t = l ? l.plainText() : ""
            while ((m = let_.exec(t))) known[m[1]] = true
        })
        return out
    }
    // What is told of a block's mistakes: the first, and of names all.
    function tells(leaf) {
        var all = leaf.made ? leaf.made.mistakes : [], names = missing[leaf.object] || [], text = leaf.textNow
        // One the block itself means to define is missed for what is wrong before.
        names = names.filter(function(name) { return text.indexOf("#let " + name) < 0 || all[0].what === "unknown variable: " + name })
        // A name nobody knows stands there as its word: that it is no number is not worth telling.
        if (all.some(function(m) { return noName.test(m.what) })) all = all.filter(function(m) { return !/\bcontent\b/.test(m.what) })
        var m = all.filter(function(m) { return !noName.test(m.what) || names.indexOf(m.what.replace(noName, "")) >= 0 })[0]
        m = all.filter(function(m) { return noName.test(m.what) && names.indexOf(m.what.replace(noName, "")) >= 0 })[0] || m
        // One that is defined, but not above it.
        var of = m && noName.test(m.what) ? m.what.replace(noName, "") : ""
        if (names.length === 1 && of !== "" && view.flatLeaves.slice(view.leafIndex(leaf.object) + 1).some(function(n) {
            var it = made[n.obj]
            return !!it && it.defs.some(function(d) { return d.depth === 0 && d.name === of })
        })) return Object.assign({}, m, { what: of + " is defined further down" })
        return !m ? null : names.length > 1 && noName.test(m.what) ? Object.assign({}, m, { what: "unknown variables: " + names.join(", ") }) : m
    }
    onRoomyChanged: tidy()
    // To a place so many points down the document, as an outline tells it.
    function goDown(points) {
        var left = points * px, to = null
        view.leaves().some(function(l) {
            to = l
            var h = l.made ? l.made.height : 0
            if (left < h) return true
            left -= h
            return false
        })
        if (to) view.revealTop(to, left)
    }
    function tidy() { if (source) Qt.callLater(tidyNow) }
    function tidyNow() {
        var end = 0, first = null, names = []
        var tie = function() { if (first) first.strand = names.join(", ") || "\u2026"; first = null; names = [] }
        // Behind the DAG or the canvas nothing has its place: it is done once the page is back.
        if (view.dagOpen || view.canvasOpen) return
        var told = []
        view.leaves().forEach(function(l, i) {
            var at = l.mapToItem(view.blocksHost, 0, l.defs.beside)
            l.defs.inset = at.x
            if (roomy && l.defs.visible && l.defs.height > 0) told.push({ l: l, y: at.y, i: i })
            else l.slide = 0
            if (l.hidden && !roomy) {
                if (!first) first = l
                else l.strand = ""
                names = names.concat(l.defs.names())
            } else { tie(); l.strand = "" }
        })
        tie()
        // Those side by side share it too, as they come down the page.
        told.sort(function(a, b) { return a.y - b.y || a.i - b.i }).forEach(function(d) {
            d.l.slide = Math.max(0, end - d.y)
            end = d.y + d.l.slide + d.l.defs.height + 7
        })
        reach = end
    }
    function openRun(object) {
        var on = false, all = []
        view.leaves().some(function(l) {
            on = on || l.object === object
            if (on && l.hidden) all.push(l.object)
            return on && !l.hidden
        })
        run = all
        view.focusBlockAt(object, 0)
    }
    function leave() {
        if (run.length > 0 && !view.leaves().some(function(l) { return l.written && run.indexOf(l.object) >= 0 })) run = []
    }

    property var opened: []  // of the defs: { object, path }
    function toggle(object, path) {
        var others = opened.filter(function(o) { return o.object !== object || o.path !== path })
        opened = others.length < opened.length ? others : opened.concat([{ object: object, path: path }])
        ask()
    }

    property string shownLook: ""  // that `made` is from
    property var urls: ({})  // the pictures shown, by name
    // How long something may be wrong before its code is shown, in ms.
    property int patience: 1200
    property bool asked: false
    property string asLook: ""
    property bool stale: false
    // Some of the page is still being worked out, and when none is any more.
    property bool behind: false
    signal caughtUp()
    // The formula the caret is in shows its source: { object, at }.
    property var writing: null
    function write(object, at) {
        var on = writing && writing.object === object
        if (at < 0 ? !on : on && writing.at === at) return
        writing = at < 0 ? null : { object: object, at: at }
        ask()
    }
    readonly property string page: source ? view.currentPage : ""
    // The last pages as they were shown, or are to be: { page, look, made, urls }. One that is
    // opened again is there at once, and set anew behind that.
    property var pages: []
    property string was: ""
    function keep(page, look, made, urls) {
        forget(function(p) { return p.page === page })
        pages = [{ page: page, look: look, made: made, urls: urls }].concat(pages)
        forget(function(p, i) { return i >= 8 })
    }
    function forget(which) {
        var gone = pages.filter(which)
        pages = pages.filter(function(p) { return gone.indexOf(p) < 0 })
        gone.forEach(function(p) { release(p.urls, {}) })
        return gone.length > 0
    }
    // A page that may be opened next.
    property string next: ""
    function ready(object) {
        if (next !== "" || column <= 0 || object === page || pages.some(function(p) { return p.page === object && p.look === look })) return
        var of = look, l = of.split(" ")
        next = object
        view.hub.direct("typeset", { width: Number(l[0]), scale: Number(l[1]), ink: l[2], open: [], card: object, side: view.seat }, function(r) {
            typst.next = ""
            var made = {}, urls = {}, blocks = view.plainList(r.blocks)
            if (object === typst.page || of !== look || blocks.some(function(b) { return b.waits })) return
            blocks.forEach(function(b) { made[b.object] = typst.block(b, undefined, true, urls) })
            typst.keep(object, of, made, urls)
        }, function() { typst.next = "" })
    }
    Connections {
        target: typst.view
        function onJoinedSpaceChanged() { typst.forget(function() { return true }) }
    }
    onPageChanged: {
        if (was !== "" && Object.keys(made).length > 0) keep(was, shownLook, made, urls)
        else release(urls, {})
        was = page
        shownLook = look
        var had = pages.filter(function(p) { return p.page === page && p.look === look })[0]
        if (had) pages = pages.filter(function(p) { return p !== had })
        made = had ? had.made : ({})
        urls = had ? had.urls : ({})
        said = 0
        opened = []
        run = []
        writing = null
        at = null
        laying = -1
        behind = false
        trouble = ""
        ask()
    }
    Connections {
        target: typst.source ? typst.backend : null
        ignoreUnknownSignals: true
        function onBlockUpdated() { typst.ask() }
        function onLayoutChanged() { typst.ask() }
        // What it starts with has changed, on another page.
        function onFormattingChanged() { typst.ask(); paused.restart() }
    }
    // By somebody else: it counts once they have paused.
    Timer { id: paused; interval: 2700; onTriggered: typst.ask() }
    // Not by a timer: those wait for the next frame.
    function ask() {
        if (source && column > 0) Qt.callLater(go)
    }
    function go() {
        if (asked) { stale = true; return }
        var of = page, l = look.split(" ")
        if (of === "") return
        asked = true
        asLook = look
        stale = false
        var what = { width: Number(l[0]), scale: Number(l[1]), ink: l[2], open: opened, side: view.seat }
        if (said > 0) what.since = said
        if (writing) what.writing = writing
        view.hub.direct("typeset", what,
                        function(r) { if (r.page === typst.page && of === r.page) typst.show(r); typst.answered() },
                        function(e) { if (of === typst.page) { typst.behind = false; typst.trouble = view.errText(e); typst.at = null; typst.laying = -1 } typst.answered() })
    }
    function answered() {
        asked = false
        if (stale) ask()
        else if (!behind && !view.hub.inflight && view.hub.queue.length === 0) caughtUp()
    }
    // The hub tells only what is new, unless it does not know what was shown.
    function show(r) {
        var were = made, now = {}, gone = Array.prototype.slice.call(r.gone || []), news = view.plainList(r.blocks)
        if (said > 0 && r.said === said + 1)
            for (var o in were) if (gone.indexOf(o) < 0) now[o] = were[o]
        said = r.said
        if (r.font) font = r.font
        shownLook = asLook
        var place = {}, runs = -1
        view.flatLeaves.forEach(function(n, i) { place[n.obj] = i })
        news.forEach(function(b) { if (b.waits && b.doing !== undefined) runs = place[b.object] })
        news.forEach(function(b) { now[b.object] = block(b, were[b.object], runs < 0 || place[b.object] < runs, urls) })
        // What ran before the one that others wait for was the last on the page then, with nothing below to keep off.
        if (news.some(function(b) { return b.waits }))
            for (o in now) if (now[o].picture) now[o].height = now[o].picture.lines.reduce(function(h, l) { return Math.max(h, l.y + l.h + 9) }, now[o].height)
        made = now
        news.forEach(function(b) { tell(b.object) })
        var shown = {}, waits = false, running = null
        for (o in now) {
            var it = now[o]
            if (it.picture) shown[it.picture.name] = it.picture
            if (it.running) running = Object.assign({ object: o }, it)
            waits = waits || it.waits
        }
        release(urls, shown)
        urls = shown
        at = running
        laying = r.laying === undefined || !waits || r.laying < brief ? -1 : r.laying / 1000
        missing = missed(now)
        trouble = (r.formatting || []).length > 0 ? "The Formatting page: " + r.formatting[0].what : ""
        behind = waits
        if (waits) ask()
    }
    // Only the block itself hears of it: on a long page all others are as they were.
    function tell(object) {
        var l = view.maps.leafRegistry[object]
        if (l) l.made = made[object]
    }
    // What is shown of a block now. `ran`: it is known what it defines. `urls`: the pictures its
    // page has, and each once.
    function block(b, was, ran, urls) {
        var p = b.picture, wrong = b.mistakes || []
        if (was && !was.known) was = undefined
        if (b.waits || !p && wrong.length > 0 && was) {
            var it = Object.assign({ height: 0, picture: null, defs: [], old: false, known: false }, was)
            it.old = it.old || !b.waits
            // Of what was wrong itself nothing is worth keeping.
            if (!b.waits && it.flawed) { it.picture = null; it.height = 0 }
            it.mistakes = wrong  // none yet, while it waits
            it.broken = it.broken || wrong.length > 0
            it.running = b.waits && b.doing !== undefined && b.took >= brief
            it.doing = b.doing || ""
            // It has run, and waits to be laid out.
            if (b.waits && !it.running && ran) it.defs = view.plainList(b.defs)
            it.waits = b.waits
            it.limit = b.limit
            it.took = b.took / 1000
            return it
        }
        return {
            height: b.height * px / 100,
            old: false,
            picture: p ? urls[p.name] || (urls[p.name] = picture(p)) : null,
            defs: view.plainList(b.defs),
            mistakes: wrong,
            flawed: wrong.length > 0,  // when it was drawn
            broken: wrong.length > 0,  // or it was, and is not made again yet
            limit: b.limit, took: b.took / 1000, waits: false, running: false, doing: "", known: true,
        }
    }
    function picture(p) {
        var u = px / 100
        return {
            name: p.name, url: view.pictures.take(p.data_url), text: p.text || "",
            // Drawn with as much around it on the left as above.
            x: p.top * u, y: p.top * u, w: p.width * u, h: p.height * u,
            lines: view.plainList(p.lines).map(function(l) {
                var stops = []
                for (var i = 0; i < l.x.length; i++) stops.push({ x: l.x[i] * u, at: l.at[i] })
                return { y: l.top * u, h: l.height * u, stops: stops }
            }),
            things: view.plainList(p.things).map(function(t) {
                return { from: t.start, to: t.end, x: t.x * u, y: t.y * u, w: t.width * u, h: t.height * u }
            }),
            says: view.plainList(p.says).map(function(s) { return { from: s.start, to: s.end, text: s.text } }),
            links: view.plainList(p.links).map(function(l) { return { to: l.to, x: l.x * u, y: l.y * u, w: l.width * u, h: l.height * u } }),
        }
    }
    // Of these pictures, those that are not still `shown`.
    function release(urls, shown) {
        for (var name in urls) if (!shown[name]) view.pictures.drop(urls[name].url)
    }
    function letGo() {
        forget(function() { return true })
        release(urls, {})
        urls = ({})
    }
    function forgetOne() { var last = pages[pages.length - 1]; return forget(function(p) { return p === last }) }
}
