import QtQuick
import QtTest
import "../src/qml"
// Dropping cards and boards on the canvas: what is dropped settles at once, once, and
// nothing else moves or is made anew.
Item {
    id: top; width: 1400; height: 900
    property var calls: []; property int reads: 0; property int lat: 60
    property var nodes: []
    property var done: []; property var undone: []   // { id, was }
    property string changed: ""
    Component { id: later; Timer { property var f; running: true; onTriggered: { f(); destroy() } } }
    function after(ms, f) { later.createObject(top, { interval: ms, f: f }) }
    function find(o) { for (var i = 0; i < nodes.length; i++) if (nodes[i].obj === o) return nodes[i]; return null }
    QtObject { id: mock
        property var view: null
        function together(f) { f() }
        function requestImage(a) {}
        function call(m, a, ok, err) { top.calls.push(m); top.after(top.lat, function() {
            if (m === "undo") {
                var to = a.redo ? top.undone.pop() : top.done.pop()
                if (to) { (a.redo ? top.done : top.undone).push({ id: to.id, was: JSON.stringify(top.find(to.id)) }); Object.assign(top.find(to.id), JSON.parse(to.was)) }
                ok(to ? { did: true, node: to.id } : { did: false }); top.after(50, function() { cv.requestRefresh() }); return
            }
            if (m === "canvas_keep") a.at.forEach(function(k) { Object.assign(top.find(k.child), { x: k.x, y: k.y, placed: true }) })
            var n = top.find(a.child || a.node)
            if (n && m.indexOf("canvas_") === 0) top.done.push({ id: n.obj, was: JSON.stringify(n) })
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
        function init() { top.calls = []; cv.active = false; cv.camSet = false; build(); cv.space = "s" + Math.random(); cv.active = true; wait(800) }
        function build() { var ns = []; for (var b = 0; b < 4; b++) { ns.push(node("B" + b, "board", "r")); for (var i = 0; i < 6; i++) ns.push(node("B" + b + "d" + i, "doc", "B" + b)) } ns.push(node("S", "board", "B0")); ns.push(node("Sd", "doc", "S")); ns.push(node("L1", "doc", "r")); nodes = ns }
        // Out of view, a card is not drawn and its face waits; on the way in it catches up.
        function test_out_of_view() {
            cv.goTo({ k: "card", key: "B1d0" }); wait(700)
            compare(del("B1d0").lod, "near"); verify(del("B1d0").visible)
            var far = del("B2d5")
            verify(!far.visible); verify(far.lod !== "near", far.lod)
            cv.goTo({ k: "card", key: "B2d5" }); wait(700)
            verify(far.visible); compare(far.lod, "near"); verify(!del("B1d0").visible)
        }
        // What is made later takes a free corner, and nothing that stood there moves for it.
        function test_new_things_move_nothing() {
            var before = {}
            cv.boards["B1"].kids.concat(cv.boards["r"].kids).forEach(function(k) { before[k.obj] = k.x + " " + k.y })
            nodes = nodes.concat([node("new1", "doc", "B1"), node("new2", "board", "r"), node("new3", "doc", "r")])
            cv.requestRefresh(); wait(400)
            var now = cv.boards["B1"].kids.concat(cv.boards["r"].kids)
            compare(now.length, Object.keys(before).length + 3)
            now.forEach(function(k) { if (before[k.obj] !== undefined) compare(k.x + " " + k.y, before[k.obj], k.obj) })
        }
        function test_read_again_unchanged() {
            var before = cv.byKey["B1d0"], boards = cv.boards
            cv.requestRefresh(); wait(300)
            compare(cv.byKey["B1d0"], before); verify(cv.boards === boards, "laid out again for nothing")
        }
        function ctl(k) { keyClick(k, Qt.MetaModifier) }
        function test_keys_walk_the_canvas() {
            cv.goTo({ k: "board", id: "B1" }); wait(700); cv.forceActiveFocus()
            var ring = findChild(cv, "pickRing"), all = cv.itemsOn("B1").map(function(q) { return q.id })
            verify(!ring.visible); compare(all.length, 6)
            keyClick(Qt.Key_Less, Qt.AltModifier | Qt.ShiftModifier); compare(cv.pick, all[0]); verify(ring.visible)
            for (var i = 1; i < 6; i++) { ctl(Qt.Key_F); compare(cv.pick, all[i]) }
            ctl(Qt.Key_F); compare(cv.pick, all[5], "the last is the last")
            ctl(Qt.Key_A); var first = cv.pick; ctl(Qt.Key_E); compare(cv.pick, all[5]); ctl(Qt.Key_A); compare(cv.pick, first)
            ctl(Qt.Key_P); compare(cv.pick, all[0], "straight up"); ctl(Qt.Key_N); compare(cv.pick, first)
            keyClick(Qt.Key_Up); compare(cv.pick, all[0], "arrows too")
            keyClick(Qt.Key_Return); wait(600); compare(cv.level, 2); verify(!ring.visible)
            ctl(Qt.Key_F); wait(600); compare(cv.level, 2); compare("card:" + cv.closeKey, all[1], "on to the next card")
            ctl(Qt.Key_G); wait(600); compare(cv.level, 1); compare(cv.pick, all[1]); verify(ring.visible)
            ctl(Qt.Key_G); wait(600); compare(cv.level, 0); compare(cv.pick, "board:B1")
            ctl(Qt.Key_M); wait(600); compare(cv.curBoard, "B1"); compare(cv.pick, all[0])
            keyClick(Qt.Key_B, Qt.AltModifier); compare(top.calls.length, 0, "M-b makes no board")
            mouseClick(cv, 5, 450); compare(cv.pick, "", "a click on a board"); wait(600)
            ctl(Qt.Key_F); verify(cv.pick !== ""); mouseClick(cv, 700, 60); compare(cv.pick, "", "a click on nothing")
        }
        // Alt and an arrow: to the next free place that way, past what stands there.
        function test_keys_move_the_picked() {
            cv.goTo({ k: "board", id: "B1" }); wait(700); cv.forceActiveFocus()
            var all = cv.itemsOn("B1"), was = cv.byKey["B1d0"]
            cv.setPick("card:B1d0")
            var x = was.lx, y = was.ly
            keyClick(Qt.Key_Right, Qt.AltModifier); wait(300)
            var now = cv.byKey["B1d0"]
            compare(top.calls.length, 1); compare(now.ly, y); verify(now.lx > x, "to the right")
            compare(cv.pick, "card:B1d0"); compare(all.length, cv.itemsOn("B1").length)
            now = cv.boards["B1"].kids
            now.forEach(function(a) { now.forEach(function(b) { verify(a === b || cv.apart(a, b, false), a.key + " over " + b.key) }) })
            cv.pick = ""
        }
        // A picture is one item, in one place on its card, from the close view to the farthest.
        function pics(key) { var out = []; (function w(it) { for (var i = 0; i < it.children.length; i++) { var c = it.children[i]; if (c.objectName === "cardPicture") out.push(c); w(c) } })(del(key)); return out }
        function test_pictures_stay_put_data() {
            var p = { kind: "p", text: "Some words that go on for a while, long enough to take up a second line on the card when it is seen close up." }
            var h = { kind: "h1", text: "A heading" }, img = { kind: "img", text: "", artifact: "a" }
            return [{ tag: "first", o: [img, h, p], n: 1 }, { tag: "between", o: [h, p, img, h, p], n: 1 }, { tag: "last", o: [h, p, h, p, h, p, p, img], n: 1 },
                    { tag: "after long text", o: [h, p, h, p, h, p, h, p, h, p, img], n: 1 },
                    { tag: "side by side", o: [p, { kind: "row", text: "", children: [{ kind: "col", text: "", children: [img, p] }, img] }, p], n: 2 }]
        }
        function test_pictures_stay_put(d) {
            cv.shapes = {}
            find("B1d0").outline = d.o; find("B1d0").title = "A title that is long enough to need two lines"
            cv.requestRefresh(); wait(300)
            var c = del("B1d0"), mine = pics("B1d0")
            compare(mine.length, d.n)
            cv.shapeSeen("a", 0.6); wait(50)
            compare(pics("B1d0").length, d.n)
            var was = JSON.stringify(mine.map(function(q) { return [q.x, q.y, q.width, q.height] }))
            mine.forEach(function(q) { verify(q.height >= 100 && q.y + q.height <= cv.faceEnd + 1, was) })
            var levels = ["near", "mid", "far", "dot"]
            for (var i = 0; i < 4; i++) {
                c.lod = levels[i]; wait(30)
                compare(pics("B1d0").length, d.n); verify(pics("B1d0")[0] === mine[0], "made anew at " + levels[i])
                compare(JSON.stringify(mine.map(function(q) { return [q.x, q.y, q.width, q.height] })), was, levels[i])
            }
        }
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
        function test_undo_on_the_canvas() {
            top.done = []; top.undone = []
            var home = JSON.stringify(at("B1d0")), b3 = at("board:B3"), c = at("B1d0"), ring = findChild(cv, "pickRing")
            drop("B1d0", b3.x + 40 - c.x, b3.y + 60 - c.y, "board:B2"); compare(del("B1d0").p.board, "B3")
            cv.goTo({ k: "board", id: "B2" }); wait(700); cv.forceActiveFocus()
            keySequence(StandardKey.Undo); wait(900)
            compare(del("B1d0").p.board, "B1"); compare(cv.pick, "card:B1d0"); verify(ring.visible)
            var r = at("B1d0"); verify(r.x >= 0 && r.x < 1400 && r.y >= 0 && r.y < 900, "in view: " + JSON.stringify(r))
            keySequence(StandardKey.Redo); wait(900); compare(del("B1d0").p.board, "B3")
            keySequence(StandardKey.Undo); wait(900); compare(del("B1d0").p.board, "B1")
            keySequence(StandardKey.Undo); wait(900); compare(del("B1d0").p.board, "B1", "nothing more to undo")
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
        // The card that is seen close up is still seen when somebody else moves it.
        function test_somebody_moves_the_card_in_view() {
            cv.goTo({ k: "card", key: "L1" }); wait(700)
            compare(cv.closeKey, "L1")
            var was = JSON.stringify(at("L1"))
            Object.assign(top.find("L1"), { x: 5000, y: 3000, placed: true })
            cv.requestRefresh(); wait(400)
            compare(cv.byKey["L1"].lx, 5000); compare(JSON.stringify(at("L1")), was); compare(cv.closeKey, "L1")
            Object.assign(top.find("L1"), { parent: "B3", x: 40, y: 2000 })
            cv.requestRefresh(); wait(400)
            compare(cv.byKey["L1"].board, "B3"); compare(JSON.stringify(at("L1")), was); compare(cv.closeKey, "L1")
        }
        // Two were put on one spot, and one made room: it stays there when the other goes.
        function test_what_made_room_stays_when_the_other_goes() {
            mock.view = { session: { backend: { canvas_keep: function() {} } } }
            top.nodes = top.nodes.concat(["T1", "T2"].map(function(o) { return Object.assign(node(o, "doc", "r"), { x: 6000, y: 100, placed: true }) }))
            cv.requestRefresh(); wait(400)
            cv.goTo({ k: "root" }); wait(700)
            var other = cv.byKey["T1"].lx === 6000 && cv.byKey["T1"].ly === 100 ? "T2" : "T1", goes = other === "T1" ? "T2" : "T1"
            var is = cv.byKey[other], x = is.lx, y = is.ly
            verify(x !== 6000 || y !== 100)
            drop(goes, 0, 330, other)
            compare(cv.byKey[other].lx, Math.ceil(x)); compare(cv.byKey[other].ly, Math.ceil(y))
            mock.view = null
        }
        function test_remote() { var d = del("B1d2"); top.nodes = top.nodes.map(function(n) { return n.obj === "B1d2" ? Object.assign({}, n, { title: "new title" }) : n }); cv.requestRefresh(); wait(300); compare(del("B1d2"), d); compare(d.p.title, "new title"); top.nodes = top.nodes.filter(function(n) { return n.obj !== "B1d2" }); cv.requestRefresh(); wait(300); verify(!del("B1d2")) }
    }
}
