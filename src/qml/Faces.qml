import QtQuick
import QtQuick.Window

// The tops of Typst documents for their cards on the canvas, set one after the other, when a card
// is seen and what it is set from is new.
Item {
    id: faces
    property var view
    // The width they are set to and how far down a card shows them, in points: narrow, so that
    // their words are as large as those of other cards.
    readonly property real column: 264
    readonly property real enough: 290
    // The pictures' dots for a point.
    readonly property real dots: 1.5 * Screen.devicePixelRatio
    readonly property string ink: String(view.th.text)
    // By page: { set, ink, font, height, parts: [{ url, x, y, w, h }] }, in points.
    property var of: ({})
    property var wanted: []  // { page, set, ink }, the last first
    property var at: null
    property real since: 0
    // So long for one, in ms, while others wait.
    readonly property int patience: 20000

    readonly property string space: view.joinedSpace
    onSpaceChanged: letGo()
    function letGo() {
        for (var page in of) drop(of[page])
        of = ({})
        wanted = []
        at = null
    }
    function drop(face) { face.parts.forEach(function(p) { view.pictures.drop(p.url) }) }
    // `of` without a page's face; the one that was made first is the first there.
    function without(page) {
        var left = {}
        for (var p in of) if (p !== page) left[p] = of[p]
        return left
    }
    // For others there is no room else. It is made again when its card is next seen.
    function forgetOne() {
        for (var page in of) {
            var was = of[page]
            of = without(page)
            drop(was)
            return true
        }
        return false
    }
    function want(page, set) {
        var has = of[page]
        if (has && has.set === set && has.ink === ink) return
        wanted = [{ page: page, set: set, ink: ink }].concat(wanted.filter(function(w) { return w.page !== page }))
        next()
    }
    function next() {
        if (at || wanted.length === 0) return
        at = wanted[0]
        wanted = wanted.slice(1)
        since = Date.now()
        ask()
    }
    function ask() {
        var it = at
        view.hub.direct("typeset", { width: Math.round(column * 100), scale: Math.round(100 * dots), ink: it.ink, open: [], card: it.page, face: Math.round(enough * 100) },
                        function(r) { if (faces.at === it) faces.show(it, r) },
                        function() { if (faces.at === it) faces.done() })
    }
    function done() { at = null; next() }
    function show(it, r) {
        var blocks = view.plainList(r.blocks), y = 0, parts = []
        // What is not on the card does not matter.
        var waits = blocks.some(function(b) { var here = y < enough; y += b.height / 100; return here && b.waits })
        if (waits && (wanted.length === 0 || Date.now() - since < patience)) { again.restart(); return }
        y = 0
        blocks.forEach(function(b) {
            var p = b.picture
            if (p && y < enough)
                parts.push({ url: view.pictures.take(p.data_url), x: (column - p.width / 100) / 2, y: y + p.top / 100, w: p.width / 100, h: p.height / 100 })
            y += b.height / 100
        })
        var now = without(it.page), was = of[it.page]
        now[it.page] = { set: it.set, ink: it.ink, height: y, parts: parts, font: r.font || "" }
        of = now
        if (was) drop(was)
        done()
    }
    Timer { id: again; interval: 100; onTriggered: if (faces.at) faces.ask() }
}
