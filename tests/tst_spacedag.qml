import QtQuick
import QtTest
import "../src/qml"
import "../src/qml/SpaceMap.js" as SpaceMap
import "../src/qml/Maps.js" as Maps
import "../src/qml/DagPaint.js" as Paint

// The space's DAG: where pages go, how much of each is drawn at each size, and that a page's own
// graph is only read when it is large enough to see.
Item {
    id: top
    width: 1200; height: 800
    property var asked: []     // whole
    property var outlined: []
    property var waiting: []
    Timer { id: later; interval: 1; onTriggered: { var w = top.waiting; top.waiting = []; w.forEach(function(f) { f() }) } }
    readonly property var th: ({ bg: "#ffffff", panel: "#faf9f7", border: "#e5e2dc", text: "#22201c", textSoft: "#57544e",
                                 textMid: "#44413b", dim: "#8a857c", dimmer: "#aaa59b", hover: "#eeeeee", accent: "#08776a",
                                 accentSoft: "#dcf4ee", amber: "#a05a00", card: "#ffffff", handle: "#cccccc", accent2: "#d4900b" })
    // `n` pages on `boards` boards, each linking to the next.
    function pages(n, boards) {
        var out = []
        for (var i = 0; i < n; i++) {
            var p = { obj: "p" + i, title: "Page " + i, board: i < boards, refs: [], links: i + 1 < n ? [i + 1] : [], objects: 3,
                      layers: [{ layer: "layout", ops: 5 }, { layer: "text", ops: 900 + i }] }
            if (i >= boards) p.parent = i % boards
            out.push(p)
        }
        return out
    }
    function pageDag(outline) {
        var nodes = [], edges = []
        for (var i = 0; i < 40; i++) {
            nodes.push({ id: "n" + i, obj: 0, layer: "text", op: "insert", label: "w" + i, x: 40 + 40 * i, y: 60, w: 30, h: 18 })
            if (i) edges.push({ from: i, to: i - 1, kind: "pin", path: [25 + 40 * i, 60, 20 + 40 * i, 60, 18 + 40 * i, 60, 15 + 40 * i, 60] })
        }
        // As the backend merges it: a run of 40 made 20, 10, 5, 3, 2, 1.
        var levels = []
        for (var cell = 80; levels.length === 0 || levels[levels.length - 1].ops.length > 1; cell *= 2) {
            var many = Math.ceil(40 * 40 / cell), l = { cell: cell, boxes: [], ops: [], layer: [], links: [], groups: [10, 20, 1640, 80], group_layer: [0] }
            for (var m = 0; m < many; m++) {
                l.boxes.push(25 + m * cell, 51, Math.min(cell, 1640 - m * cell) - 10, 18)
                l.ops.push(Math.min(40, (m + 1) * cell / 40) - m * cell / 40); l.layer.push(0)
                if (m) l.links.push(m, m - 1)
            }
            if (!outline || cell > 100) levels.push(l)
        }
        return { objects: [{ obj: "o", layer: "text", label: "block", x: 10, y: 20, w: 1640, h: 80, label_x: 30, label_y: 30 }],
                 nodes: outline ? [] : nodes, edges: outline ? [] : edges, layers: ["text", "layout"], levels: levels,
                 width: 1660, height: 120, total: 40, truncated: false }
    }
    SpaceDagView {
        id: dag
        anchors.fill: parent
        th: top.th
        space: "s"
        readPage: function(obj, outline, ok, failed) {
            (outline ? top.outlined : top.asked).push(obj)
            top.waiting.push(function() { if (obj === "p3") failed("no"); else ok(top.pageDag(outline)) })
            later.start()
        }
    }
    SignalSpy { id: opened; target: dag; signalName: "openPage" }

    TestCase {
        name: "spacedag"
        when: windowShown
        function canvas() { return findChild(dag, "spaceDagCanvas") }
        function pan() { return findChild(dag, "spaceDagPan") }
        function init() { dag.space = "s" + Math.random(); dag.pages = null; dag.selected = -1; top.asked = []; top.outlined = []; opened.clear() }
        function shown(n, boards) { dag.pages = top.pages(n, boards); wait(60); compare(dag.map.pages.length, n) }

        function test_pages_sit_inside_their_board_and_apart() {
            var m = SpaceMap.layout(SpaceMap.plain(top.pages(60, 6)))
            compare(m.boxes.length, 6)
            m.pages.forEach(function(p, i) {
                var t = p.tile
                verify(t.x >= 0 && t.y >= 0 && t.x + t.w <= m.width && t.y + t.h <= m.height)
                var home = m.boxes.find(function(b) { return b.page === (p.board ? i : p.parent) })
                verify(t.x >= home.x && t.x + t.w <= home.x + home.w && t.y >= home.y && t.y + t.h <= home.y + home.h, p.title)
                m.pages.forEach(function(q, j) {
                    if (j <= i) return
                    verify(t.x + t.w <= q.tile.x || q.tile.x + q.tile.w <= t.x || t.y + t.h <= q.tile.y || q.tile.y + q.tile.h <= t.y)
                })
            })
            var ratio = m.width / m.height
            verify(ratio > 0.7 && ratio < 4, "a window's shape: " + ratio)
        }
        function test_a_loop_of_boards_is_still_drawn() {
            var ps = top.pages(4, 1)
            ps[2].parent = 3; ps[3].parent = 2
            var m = SpaceMap.layout(SpaceMap.plain(ps))
            verify(m.pages.every(function(p) { return p.tile !== undefined }))
        }
        // Zoomed out, what belongs together merges, a level at a time, always with room between.
        function test_a_level_is_chosen_by_the_room_there_is() {
            var d = Paint.plain(top.pageDag(false)), before = 41
            compare(d.levels.map(function(l) { return l.ops.length }), [20, 10, 5, 3, 2, 1])
            for (var z = 0.29; z > 0.001; z *= 0.9) {
                var l = Paint.levelAt(d, z)
                verify(l.cell * z >= Paint.APART || l.ops.length === 1)
                verify(l.ops.length <= before); before = l.ops.length
                compare(l.ops.reduce(function(a, b) { return a + b }, 0), 40)
            }
            compare(before, 1)
        }
        // A page's graph is read once, from afar for each page, whole only for the large ones.
        function test_outlines_first_and_every_edit_close_up() {
            shown(60, 6)
            tryVerify(function() { return top.outlined.length === 60 }, 5000)
            compare(new Set(top.outlined).size, 60)
            compare(top.asked.length, 0)
            tryVerify(function() { return canvas().drew.nodes > 60 }, 2000)
            var fit = canvas().drew.nodes
            compare(canvas().drew.pages, 60)
            pan().zoomBy(0.03, 600, 400)
            tryVerify(function() { return canvas().drew.boards >= 1 && canvas().drew.nodes < fit / 4 }, 2000)
            dag.flyTo(40)
            tryVerify(function() { return top.asked.indexOf("p40") >= 0 }, 2000)
            tryVerify(function() { return canvas().drew.edits >= 1 }, 2000)
            wait(300)
            var n = top.asked.length
            verify(n < 6, n)
            pan().panBy(3, 0); wait(300)
            compare(top.asked.length, n)
            // Again only after the page changed.
            var next = top.pages(60, 6)
            next[40].layers[1].ops++
            dag.pages = next
            tryVerify(function() { return top.asked.length === n + 1 }, 2000)
            compare(top.asked[n], "p40")
        }
        // The outline and the whole are one drawing: nothing moves when one takes over.
        function test_the_whole_graph_is_where_its_outline_was() {
            shown(8, 1)
            tryVerify(function() { return dag.outlines().size === 8 }, 3000)
            var p = dag.map.pages[5], a = dag.drawnAt(p, 0.1)
            verify(!a.full)
            dag.flyTo(5)
            tryVerify(function() { return dag.drawnAt(p, dag.zoom).full }, 2000)
            compare(dag.drawnAt(p, dag.zoom).at, a.at)
        }
        function test_a_page_that_cannot_be_drawn_is_not_asked_for_forever() {
            shown(8, 1)
            dag.flyTo(3); wait(700)
            compare(top.outlined.filter(function(o) { return o === "p3" }).length, 1)
            compare(top.asked.indexOf("p3"), -1)
        }
        function test_click_chooses_and_double_click_goes_in() {
            shown(30, 3)
            var t = dag.tileOnScreen(10), z = dag.zoom
            mouseClick(pan(), t.x + t.w / 2, t.y + t.h / 2)
            compare(dag.selected, 10)
            verify(findChild(dag, "spaceDagCard").visible)
            mouseDoubleClickSequence(pan(), t.x + t.w / 2, t.y + t.h / 2)
            tryVerify(function() { return dag.zoom > z * 2 }, 1000)
            keyClick(Qt.Key_Return)
            compare(opened.count, 1); compare(opened.signalArguments[0][0], "p10")
            keyClick(Qt.Key_0)
            fuzzyCompare(dag.zoom, z, 0.001)
        }
        function test_outlines_that_arrive_do_not_interrupt_a_move() {
            shown(200, 10)
            tryVerify(function() { return dag.outlines().size > 5 }, 2000)
            pan().panBy(1, 0); wait(20)
            var made = canvas().paints, had = dag.outlines().size
            for (var i = 0; i < 25; i++) { pan().panBy(i % 2 ? 2 : -2, 0); wait(20) }
            verify(dag.outlines().size > had)
            compare(canvas().paints, made)
            tryVerify(function() { return canvas().paints > made }, 1000)
        }
        // Moving costs no drawing: the picture there is moves along, in the right place, and is
        // made again once the view rests. Timed whole, from the move to the frame on screen.
        function test_moving_does_not_draw() {
            var one = Paint.plain(top.pageDag(true))
            shown(5000, 100)
            dag.map.pages.forEach(function(p) { dag.outlines().set(p.obj, { dag: one, ops: p.ops }) })
            dag.redraw()
            var c = canvas(), links = findChild(dag, "spaceDagLinks"), p = pan()
            wait(400)
            c.restAfter = 5000  // a busy machine's stall is not a rest
            var made = c.paints, at = c.mapToItem(dag, 300, 300), slowest = 0
            for (var i = 0; i < 20; i++) {
                var t0 = Date.now()
                p.panBy(3, 2)
                waitForRendering(dag, 1000)
                slowest = Math.max(slowest, Date.now() - t0)
            }
            compare(c.paints, made)
            var now = c.mapToItem(dag, 300, 300)
            fuzzyCompare(now.x - at.x, 60, 0.01); fuzzyCompare(now.y - at.y, 40, 0.01)
            // Zooming scales it about the pointer: what is there stays under it.
            var under = c.mapFromItem(p, 600, 400)
            p.zoomBy(1.3, 600, 400)
            var still = c.mapFromItem(p, 600, 400)
            fuzzyCompare(still.x, under.x, 0.01); fuzzyCompare(still.y, under.y, 0.01)
            compare(c.paints, made)
            c.restAfter = 120
            tryVerify(function() { return c.paints > made && links.paints > 1 }, 1000)
            fuzzyCompare(c.grown, 1, 0.0001)
            made = c.paints
            wait(400)
            compare(c.paints, made)  // at rest, nothing
            // Far enough to uncover an edge: drawn on the way, not only at the end.
            for (var k = 0; k < 20; k++) { p.panBy(-40, 0); wait(20) }
            verify(c.paints > made)
            console.log("slowest frame while moving 5000 pages:", slowest, "ms")
            verify(slowest < 80, slowest)
        }
    }
}
