import QtQuick
import QtTest
import "../src/qml"
// Dropping cards and boards on the canvas: what is dropped settles at once, once, and
// nothing else moves or is made anew.
Item {
    id: top; width: 1400; height: 900
    property var calls: []; property int reads: 0; property int lat: 60
    property var nodes: []
    property string changed: ""
    Component { id: later; Timer { property var f; running: true; onTriggered: { f(); destroy() } } }
    function after(ms, f) { later.createObject(top, { interval: ms, f: f }) }
    function find(o) { for (var i = 0; i < nodes.length; i++) if (nodes[i].obj === o) return nodes[i]; return null }
    QtObject { id: mock
        function requestImage(a) {}
        function call(m, a, ok, err) { top.calls.push(m); top.after(top.lat, function() {
            var n = top.find(a.child || a.node)
            if (n && (m === "canvas_set_pos" || m === "canvas_reparent")) { n.x = a.x; n.y = a.y; n.placed = true; if (m === "canvas_reparent") n.parent = a.board }
            if (ok) ok({}); top.after(50, function() { cv.requestRefresh() }) }) }
        function direct(m, a, ok) { if (m !== "read_canvas") return; top.reads++; var c = JSON.parse(JSON.stringify({ root: "r", nodes: top.nodes })); top.after(15, function() { ok({ canvas: c }) }) }
    }
    function node(o, kind, parent) { return { obj: o, origin: o, title: o, kind: kind, parent: parent, depth: 1, x: 0, y: 0, placed: false, refs: [], outline: kind === "doc" ? [{ kind: "h2", text: "Before" }, { kind: "p", text: "Check the tide table." }, { kind: "row", text: "", children: [{ kind: "p", text: "a" }, { kind: "p", text: "b" }] }, { kind: "h2", text: "Next" }, { kind: "p", text: "More words here." }] : [], blocks: 4, comments: 0, body: kind === "doc" } }
    Component.onCompleted: {
        var ns = []
        for (var b = 0; b < 4; b++) { ns.push(node("B" + b, "board", "r")); for (var i = 0; i < 6; i++) ns.push(node("B" + b + "d" + i, "doc", "B" + b)) }
        ns.push(node("S", "board", "B0")); ns.push(node("Sd", "doc", "S")); ns.push(node("L1", "doc", "r"))
        nodes = ns
    }
    CanvasView { id: cv; anchors.fill: parent; hub: mock; ready: true; active: false; space: "s" }
    function del(key) { var r = null; (function w(it) { if (r) return; for (var i = 0; i < it.children.length; i++) { var c = it.children[i]; if (c.p && c.p.key === key || c.b && "board:" + c.b.obj === key) { r = c; return } w(c) } })(cv); return r }
    function at(key) { var d = del(key); if (!d) return null; var q = d.mapToItem(top, 0, 0); return { x: Math.round(q.x), y: Math.round(q.y), w: Math.round(d.width * d.scale * cv.zoom) } }
    TestCase { name: "drag"; when: windowShown
        // Drag `key` by (dx, dy) on screen; `still` must not move. Returns where it settled.
        function drop(key, dx, dy, still) {
            var d = del(key), a = at(key), s0 = at(still)
            var sx = a.x + a.w / 2, sy = a.y + 20
            cv.startDrag(key, key.indexOf("board:") === 0 ? key.slice(6) : "")
            for (var i = 1; i <= 20; i++) cv.moveDrag(dx * i / 20, dy * i / 20, sx + dx * i / 20, sy + dy * i / 20)
            compare(at(key).x, a.x + dx); compare(at(key).y, a.y + dy)
            cv.endDrag(false, sx + dx, sy + dy, false)
            compare(at(key).x, a.x + dx, "no jump back"); compare(at(key).y, a.y + dy, "no jump back")
            wait(220)
            var rest = JSON.stringify(at(key))
            wait(500)  // the hub answers, and the canvas is read again
            compare(JSON.stringify(at(key)), rest, "the read agrees")
            compare(del(key), d, "the same item")
            compare(JSON.stringify(at(still)), JSON.stringify(s0), "the rest stays")
            return { x: JSON.parse(rest).x - a.x - dx, y: JSON.parse(rest).y - a.y - dy }
        }
        function near(q, max) { verify(Math.abs(q.x) <= max && Math.abs(q.y) <= max, JSON.stringify(q)) }
        function init() { cv.active = false; cv.camSet = false; build(); cv.space = "s" + Math.random(); cv.active = true; wait(800) }
        function build() { var ns = []; for (var b = 0; b < 4; b++) { ns.push(node("B" + b, "board", "r")); for (var i = 0; i < 6; i++) ns.push(node("B" + b + "d" + i, "doc", "B" + b)) } ns.push(node("S", "board", "B0")); ns.push(node("Sd", "doc", "S")); ns.push(node("L1", "doc", "r")); nodes = ns }
        function test_card() { near(drop("L1", 30, 260, "board:B1"), 20) }
        function test_board() { near(drop("board:B2", 60, 40, "board:B1"), 30) }
        function test_onto_a_neighbour() {
            cv.goTo({ k: "board", id: "B1" }); wait(700)
            near(drop("B1d5", -60, -120, "B1d0"), 120)
        }
        function test_out_of_its_board() {
            cv.goTo({ k: "board", id: "B1" }); wait(700)
            drop("B1d5", 260, 90, "B1d0"); compare(del("B1d5").p.board, "r")
        }
        function test_onto_another_board() {
            var b3 = at("board:B3"), c = at("B1d0")
            drop("B1d0", b3.x + 40 - c.x, b3.y + 60 - c.y, "board:B2"); compare(del("B1d0").p.board, "B3")
        }
        function test_the_board_grows() {
            cv.goTo({ k: "board", id: "B1" }); wait(700); cv.panBy(0, -300); wait(50)
            near(drop("B1d5", 0, 60, "B1d0"), 1)
        }
        function test_zoom_stays_where_it_is_left() {
            var c = at("B1d2"), x = c.x + c.w / 2, y = c.y + 20
            for (var i = 0; i < 4; i++) mouseWheel(cv, x, y, 0, 120)
            var z = cv.zoom, tx = cv.tx
            wait(700)
            compare(cv.zoom, z); compare(cv.tx, tx)
            while (cv.zoom * cv.byKey["B1d2"].ws < 0.8 * cv.closeK) cv.zoomAt(x, y, 1.1)
            compare(cv.focusKey, "B1d2")
        }
        function test_a_scroll_out_of_the_editor_carries_on() {
            cv.arrive("B1d2")
            var z = cv.zoom
            for (var i = 0; i < 6; i++) { mouseWheel(cv, 700, 450, 0, -60, Qt.NoButton, Qt.ControlModifier); wait(16) }
            verify(cv.lensBusy, "still shrinking onto the card")
            verify(cv.zoom < z * 0.7, "and zooming out already")
            wait(400)
            verify(!cv.lensBusy)
        }
        function test_remote() { var d = del("B1d2"); top.nodes = top.nodes.map(function(n) { return n.obj === "B1d2" ? Object.assign({}, n, { title: "new title" }) : n }); cv.requestRefresh(); wait(300); compare(del("B1d2"), d); compare(d.p.title, "new title"); top.nodes = top.nodes.filter(function(n) { return n.obj !== "B1d2" }); cv.requestRefresh(); wait(300); verify(!del("B1d2")) }
    }
}
