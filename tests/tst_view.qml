import QtQuick
import QtTest
import "../src/qml/Maps.js" as Maps
Item {
    id: top
    width: 1100; height: 800
    property var calls: []
    property QtObject logos: QtObject {
        signal viewModuleReadyChanged(string mod, bool isReady)
        signal viewModuleCrashed(string mod)
        function module(n) { return backend }
        function model(n, m, p) { return pagesModel }
        function isViewModuleReady(n) { return true }
        function watch(p, ok, err) { if (ok) ok(p ? p.result : null) }
        function request(i, params, cb) { cb({ ok: false }) }
        function streamUpload() {}
    }
    ListModel { id: pagesModel; ListElement { obj: "p1"; title: "Home"; depth: 0; orphan: false; conflicted: false } }
    function oid(s) { return ("0b" + s).padEnd(64, "0") }
    function gid(s) { return ("0a" + s).padEnd(64, "0") }
    function leaf(s, text, depth) {
        return { t: "leaf", origin: gid(s), obj: oid(s), atom: "a" + s, parent_origin: "", parent_obj: "", depth: depth || 1,
                 conflicted: false, kind: "", text: text, spans: [{ text: text, marks: [], start: 0, end: text.length }], embeds: [] }
    }
    function cont(s, kids) {
        return { t: "cont", origin: gid(s), obj: oid(s), atom: "a" + s, parent_origin: "", parent_obj: "", depth: 1, conflicted: false, children: kids }
    }
    QtObject {
        id: backend
        property string hubStatus: "online"
        property string spaceId: "demo"
        property string currentPage: "p1"
        property string pageTitle: "Home"
        property string statusMessage: "Online"
        property bool offline: false
        property var comments: []
        property var presence: []
        property var titleConflict: []
        property var recentSpaces: []
        property var layout: [top.leaf("1", "alpha"), top.leaf("2", "beta"), top.leaf("3", "gamma")]
        signal blockUpdated(var ev)
        signal focusBlock(var ev)
        signal focusTitle(var ev)
        signal error(var ev)
        function rec(m, a) { top.calls.push(m + " " + JSON.stringify(a)); return { result: {} } }
        function start(a) { return rec("start", a) }
        function set_handle(a) { return rec("set_handle", a) }
        function apply_block_edit(a) { return rec("apply_block_edit", a) }
        function announce_presence(a) { return rec("announce_presence", a) }
        function drop_block(a) { return rec("drop_block", a) }
        function drop_to_end(a) { return rec("drop_to_end", a) }
        function set_block_kind(a) { return rec("set_block_kind", a) }
        function join_block(a) { return rec("join_block", a) }
        function split_block(a) { return rec("split_block", a) }
    }
    Loader { id: view; anchors.fill: parent; source: "../src/qml/NoolView.qml" }
    function findBy(it, pred) {
        if (!it) return null
        if (pred(it)) return it
        for (var i = 0; i < it.children.length; i++) { var r = findBy(it.children[i], pred); if (r) return r }
        return null
    }
    function editorOf(l) { return findBy(l, function(it) { return it.textFormat !== undefined && typeof it.getText === "function" }) }
    function handleOf(l) { return findBy(l, function(it) { return it.text === "⠿" }) }

    TestCase {
        name: "view"
        when: windowShown
        function v() { return view.item }
        function reset(layout) { backend.layout = layout; wait(150); top.calls = [] }

        function test_0_zoom_out_of_the_page_data() {
            return [{ tag: "ctrl", mod: Qt.ControlModifier }, { tag: "cmd", mod: Qt.MetaModifier }]
        }
        function test_0_zoom_out_of_the_page(data) {
            reset([top.leaf("1", "alpha"), top.leaf("2", "beta")])
            v().canvasOpen = false
            mouseWheel(top, 500, 400, 0, -120); mouseWheel(top, 500, 400, 0, -240)
            verify(!v().canvasOpen, "a plain scroll stays in the page")
            mouseWheel(top, 500, 400, 0, -120, Qt.NoButton, data.mod)
            mouseWheel(top, 500, 400, 0, -120, Qt.NoButton, data.mod)
            verify(v().canvasOpen)
            v().canvasOpen = false
            wait(50)
        }
        function test_1_drag_layout_change_data() {
            return [
                { tag: "peer-inserts-block", next: [top.leaf("1", "alpha"), top.leaf("9", "new"), top.leaf("2", "beta"), top.leaf("3", "gamma")] },
                { tag: "peer-deletes-dragged", next: [top.leaf("2", "beta"), top.leaf("3", "gamma")] },
                { tag: "peer-deletes-target", next: [top.leaf("1", "alpha"), top.leaf("2", "beta")] },
                { tag: "peer-wraps-in-container", next: [top.cont("c", [top.leaf("1", "alpha", 2), top.leaf("3", "gamma", 2)]), top.leaf("2", "beta")] },
            ]
        }
        function test_1_drag_layout_change(data) {
            reset([top.leaf("1", "alpha"), top.leaf("2", "beta"), top.leaf("3", "gamma")])
            var l1 = Maps.m.leafRegistry[top.oid("1")], l3 = Maps.m.leafRegistry[top.oid("3")]
            verify(l1 && l3)
            var h = top.handleOf(l1)
            verify(h)
            var t0 = Date.now()
            mousePress(h, 3, 8)
            compare(v().dragOrigin, top.gid("1"))
            var p3 = l3.mapToItem(top, l3.width / 2, l3.height - 2)
            mouseMove(top, p3.x, p3.y - 5); mouseMove(top, p3.x, p3.y)
            console.log(data.tag, "hover before", JSON.stringify(v().hoverDrop))
            backend.layout = data.next
            wait(120)
            console.log(data.tag, "after layout: dragOrigin", v().dragOrigin, "hover", JSON.stringify(v().hoverDrop), "ghost visible", v().dragOrigin !== "")
            mouseMove(top, p3.x + 1, p3.y - 3)
            mouseRelease(top, p3.x + 1, p3.y - 3)
            wait(120)
            console.log(data.tag, "after release: dragOrigin", JSON.stringify(v().dragOrigin), "hover", JSON.stringify(v().hoverDrop), "calls", JSON.stringify(top.calls), "ms", Date.now() - t0)
            // can a new drag still start?
            var l2 = Maps.m.leafRegistry[top.oid("2")]
            if (l2) { var h2 = top.handleOf(l2); mousePress(h2, 3, 8); console.log(data.tag, "second drag origin", v().dragOrigin); mouseRelease(h2, 3, 8) }
            console.log(data.tag, "final dragOrigin", JSON.stringify(v().dragOrigin), "pool", Object.keys(Maps.m.leafPool).length)
        }

        function test_2_inflight_typing_vs_layout() {
            reset([top.leaf("1", "alpha"), top.leaf("2", "beta")])
            var l1 = Maps.m.leafRegistry[top.oid("1")]
            var ed = top.editorOf(l1)
            ed.forceActiveFocus(); ed.cursorPosition = 5
            ed.insert(5, "X")
            var sent = JSON.parse(top.calls.filter(function(x){return x.indexOf("apply_block_edit")===0})[0].substring(17))
            console.log("typed:", l1.plainText(), JSON.stringify(top.calls))
            // a peer's structural change, read by the backend BEFORE our X reached the hub
            backend.layout = [top.leaf("1", "alpha"), top.leaf("2", "beta"), top.leaf("9", "peer")]
            wait(100)
            console.log("after stale layout:", l1.plainText(), "shadow", l1.shadow, "focus", ed.activeFocus)
            compare(l1.plainText(), "alphaX")
            // a stale push (read before X applied): seq 0 must not roll back
            backend.blockUpdated({ object: top.oid("1"), text: "alpha", spans: [{ text: "alpha", marks: [] }], embeds: [], forced: false, seq: 0 })
            wait(50)
            compare(l1.plainText(), "alphaX")
            // then our own echo
            // our echo, also carrying a peer's concurrent insert at the front
            backend.blockUpdated({ object: top.oid("1"), text: "PalphaX", spans: [{ text: "PalphaX", marks: [] }], embeds: [], forced: false, seq: sent.seq })
            wait(50)
            console.log("after echo:", l1.plainText(), "caret", ed.cursorPosition)
            compare(l1.plainText(), "PalphaX")
            compare(ed.cursorPosition, 7)
            top.calls = []
            ed.insert(ed.length, "Y")
            console.log("next keystroke sends:", JSON.stringify(top.calls), "editor", l1.plainText())
            verify(top.calls[0].indexOf('"pos":7') !== -1)
        }

        function test_3_layout_change_cost() {
            var n = 300, a = []
            for (var i = 0; i < n; i++) a.push(top.leaf("" + (100 + i), "Paragraph " + i + " lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor."))
            var t0 = Date.now(); backend.layout = a; wait(0); var t1 = Date.now()
            wait(300)
            var revs = 0; for (var o in Maps.m.leafPool) if (Maps.m.leafPool[o]) revs += Maps.m.leafPool[o].renderRev
            var b = a.slice(); b.splice(150, 0, top.leaf("x", ""))
            var t2 = Date.now(); backend.layout = b; wait(0); var t3 = Date.now()
            var revs2 = 0; for (var o2 in Maps.m.leafPool) if (Maps.m.leafPool[o2]) revs2 += Maps.m.leafPool[o2].renderRev
            console.log("initial", n, "blocks:", t1 - t0, "ms; one-block insert (an Enter):", t3 - t2, "ms; editor re-renders on insert:", revs2 - revs)
            var t4 = Date.now()
            for (var k = 0; k < 20; k++) backend.blockUpdated({ object: top.oid("100"), text: "k" + k, spans: [{ text: "k" + k, marks: [] }], embeds: [], forced: false })
            console.log("20 block_updated echoes with", n, "blocks:", Date.now() - t4, "ms")
        }

        // A long code panel renders line by line: a keystroke's echo and a peer's
        // edit rewrite only the lines that moved, the text stays exact, the
        // caret stays put, and the push costs a frame's sliver, not the panel.
        function test_5_code_panel_splices() {
            var lines = []
            for (var i = 0; i < 600; i++)
                lines.push(i % 7 === 3 ? "" : "    let v" + i + " = \"s\" + " + i + "; // n" + i)
            function code(s, text) {
                var l = top.leaf(s, text); l.kind = "lang:rust"
                l.spans = [{ text: text, marks: [{ kind: "codeblock" }], start: 0, end: text.length }]
                return l
            }
            function push(text, seq) {
                var t0 = Date.now()
                backend.blockUpdated({ object: top.oid("c"), text: text, spans: [{ text: text, marks: [{ kind: "codeblock" }] }],
                                       embeds: [], forced: false, seq: seq })
                wait(20)  // the restyle is deferred (callLater)
                return Date.now() - t0 - 20
            }
            reset([code("c", lines.join("\n"))])
            var l = Maps.m.leafRegistry[top.oid("c")]
            var ed = top.editorOf(l)
            compare(l.plainText(), lines.join("\n"))
            var at = 0; for (i = 0; i < 300; i++) at += lines[i].length + 1
            ed.forceActiveFocus(); ed.cursorPosition = at + 8
            ed.insert(at + 8, "x")
            lines[300] = lines[300].substring(0, 8) + "x" + lines[300].substring(8)
            var sent = JSON.parse(top.calls.filter(function(x) { return x.indexOf("apply_block_edit") === 0 })[0].substring(17))
            var echo = push(lines.join("\n"), sent.seq)
            compare(l.plainText(), lines.join("\n"))
            compare(ed.cursorPosition, at + 9)
            verify(ed.getFormattedText(at, at + 12).indexOf(v().th.kw) !== -1, "the typed line is styled")
            // A peer rewrites line 10 and deletes lines 20-21, above the caret.
            var gone = lines[20].length + lines[21].length + 2
            var grew = "    let changed = 1;".length - lines[10].length
            lines[10] = "    let changed = 1;"
            lines.splice(20, 2)
            var peer = push(lines.join("\n"), sent.seq)
            compare(l.plainText(), lines.join("\n"))
            compare(ed.cursorPosition, at + 9 + grew - gone)
            console.log("code panel: echo", echo, "ms, peer edit", peer, "ms")
            verify(echo < 16 && peer < 16, "echo " + echo + " peer " + peer)
        }


        function test_4_surrogates() {
            reset([top.leaf("1", "a😀b")])
            var l1 = Maps.m.leafRegistry[top.oid("1")]
            var ed = top.editorOf(l1)
            ed.forceActiveFocus()
            ed.insert(1, "😁")
            var c = top.calls.filter(function(x) { return x.indexOf("apply_block_edit") === 0 })
            verify(JSON.parse(c[0].substring(17)).pos === 1)
            console.log("insert emoji before emoji:", c.join(" ; "), "codes", JSON.parse(c[0].substring(17)).inserted.split("").map(function(x){return x.charCodeAt(0).toString(16)}).join(","))
            top.calls = []
            ed.select(1, 3); ed.remove(1, 3); ed.insert(1, "😂")
            var c2 = top.calls.filter(function(x) { return x.indexOf("apply_block_edit") === 0 }); console.log("codes2", JSON.parse(c2[c2.length-1].substring(17)).inserted.split("").map(function(x){return x.charCodeAt(0).toString(16)}).join(","));console.log("replace:", top.calls.filter(function(x) { return x.indexOf("apply_block_edit") === 0 }).join(" ; "))
        }
    }
}
