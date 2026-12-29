import QtQuick
import QtTest
import "../src/qml/Blocks.js" as Blocks
// Enter, Backspace and typing at random, against a hub that answers late and a peer who writes
// in the same blocks. Each key does exactly what it would with no hub to wait for; what the page
// shows ends as what the hub has.
//
// The mock keeps every character's identity and the versions views were shown, as the hub does
// (nool-module, seen.rs), and moves text between blocks as it does.
Item {
    id: top
    width: 1100; height: 800
    property int seed: 1
    function below(n) { seed = (seed * 48271) % 2147483647; return seed % n }
    property var slowest: 60      // ms an answer may take
    property var docs: ({})       // object -> [{ id, c }]
    property var order: []        // [{ origin, obj, kind }]
    property var versions: ({})   // rev -> { obj, els }
    property var chain: ({})      // object -> { took, now }
    property var applied: ({})
    property var told: ({})       // object -> what was last pushed
    property double layoutSeq: 0
    property string toldLayout: ""
    property double lastRev: 100
    property int lastId: 0
    property var problems: []
    // A key is being pressed: the hub's answers wait, so that what it did can be told from theirs.
    property bool pressing: false

    function els(t) { return t.split("").map(function(c) { return { id: ++top.lastId, c: c } }) }
    function str(es) { return es.map(function(e) { return e.c }).join("") }
    function ids(es) { return es.map(function(e) { return e.id }).join() }
    function keep(obj, es) { versions[++lastRev] = { obj: obj, els: es }; return lastRev }
    function revOf(obj) {
        var now = ids(docs[obj])
        for (var r = lastRev; r > lastRev - 200; r--)
            if (versions[r] && versions[r].obj === obj && ids(versions[r].els) === now) return r
        return keep(obj, docs[obj].slice())
    }
    function base(obj, rev) {
        var ch = chain[obj], b = ch && ch.took === rev ? ch.now : rev
        if (!versions[b] || versions[b].obj !== obj) { problems.push("no version " + rev + " of " + obj.substr(0, 6)); return revOf(obj) }
        return b
    }
    function after(obj, seen, at) {
        for (var i = at - 1; i >= 0; i--)
            for (var j = 0; j < docs[obj].length; j++) if (docs[obj][j].id === seen[i].id) return j + 1
        return 0
    }
    function edit(obj, rev, pos, removed, inserted) {
        var seen = versions[rev].els, add = els(inserted), at = after(obj, seen, pos)
        if (pos + removed > seen.length) problems.push("an edit past the end")
        var gone = seen.slice(pos, pos + removed).map(function(e) { return e.id })
        docs[obj] = docs[obj].slice(0, at).concat(add, docs[obj].slice(at)).filter(function(e) { return gone.indexOf(e.id) < 0 })
        return keep(obj, seen.slice(0, pos).concat(add, seen.slice(pos + removed)))
    }
    // The text from `pos` of what the view saw on, with what peers wrote in it, to the end of
    // `into`: the versions of the two that the view shows now.
    function move(obj, rev, pos, into, intoRev) {
        var seen = versions[rev].els, at = after(obj, seen, pos), tail = docs[obj].slice(at)
        docs[obj] = docs[obj].slice(0, at)
        var there = versions[intoRev].els, to = after(into, there, there.length)
        docs[into] = docs[into].slice(0, to).concat(tail, docs[into].slice(to))
        return [keep(obj, seen.slice(0, pos)), keep(into, there.concat(seen.slice(pos)))]
    }
    // One in so many calls is refused (0: none).
    property int refuse: 0
    property int refusals: 0
    property bool withPeer: false
    property int mercy: 0
    property var log: []
    // All the page shows, without its blocks' edges.
    function letters() {
        return view.item.flatLeaves.map(function(l) { return view.item.maps.leafRegistry[l.obj].plainText().replace(/\n/g, "") }).join("")
    }
    // As the backend does then (module.cpp `shown_gesture`).
    function refused(objs) {
        objs.forEach(function(o) { chain[o] = null })
        tell()
    }
    function where(obj) { for (var i = 0; i < order.length; i++) if (order[i].obj === obj) return i; return -1 }
    function done(seq, objs) {
        layoutSeq = Math.max(layoutSeq, seq)
        objs.forEach(function(o) { applied[o] = Math.max(applied[o] || 0, seq) })
    }
    function spans(b) { var t = str(docs[b.obj]); return t === "" ? [] : [{ text: t, marks: [] }] }
    // What the backend sends after it has read the page again.
    function tell() {
        order.forEach(function(b) {
            var t = ids(docs[b.obj]) + "|" + (applied[b.obj] || 0)
            if (told[b.obj] === t) return
            told[b.obj] = t
            backend.blockUpdated({ object: b.obj, text: str(docs[b.obj]), rev: revOf(b.obj), spans: spans(b),
                                   embeds: [], forced: false, seq: applied[b.obj] || 0 })
        })
        var nodes = Blocks.plain(order.map(function(b) {
            return { t: "leaf", origin: b.origin, obj: b.obj, atom: "a", parent_origin: "", parent_obj: "", depth: 1, conflicted: false,
                     kind: b.kind || undefined, num: 0, text: str(docs[b.obj]), rev: revOf(b.obj), spans: spans(b), embeds: [] }
        }))
        var l = layoutSeq + order.map(function(b) { return b.obj + b.kind }).join()
        if (l !== toldLayout) { toldLayout = l; backend.layout = { nodes: Blocks.tidy(nodes), seq: layoutSeq } }
    }
    function show(texts) {
        docs = {}; versions = {}; chain = {}; applied = {}; told = {}; problems = []
        order = texts.map(function(t) {
            var origin = Blocks.newOrigin(), obj = Blocks.objectId(origin)
            docs[obj] = els(t)
            return { origin: origin, obj: obj, kind: "" }
        })
        tell()
    }
    function peer() {
        var i = below(order.length), b = order[i], n = docs[b.obj].length, what = below(10)
        if (what < 6) docs[b.obj] = docs[b.obj].slice(0, n = below(n + 1)).concat(els("pq".substr(0, 1 + below(2))), docs[b.obj].slice(n))
        else if (what < 8) { if (n > 0) docs[b.obj].splice(below(n), 1) }
        else if (what === 8) {
            var origin = Blocks.newOrigin(), obj = Blocks.objectId(origin)
            docs[obj] = els("new")
            order.splice(i + 1, 0, { origin: origin, obj: obj, kind: "" })
        } else b.kind = b.kind ? "" : "bullet"
        tell()
    }

    property QtObject logos: QtObject {
        signal viewModuleReadyChanged(string mod, bool isReady)
        signal viewModuleCrashed(string mod)
        function module(n) { return backend }
        function model(n, m, p) { return pagesModel }
        function isViewModuleReady(n) { return true }
        function watch(p, ok, err) {
            var t = Qt.createQmlObject("import QtQuick; Timer { }", top)
            t.interval = 1 + top.below(top.slowest)
            t.triggered.connect(function() {
                if (top.pressing) { t.interval = 1; t.start(); return }
                t.destroy()
                var r = {}, no = p.no && top.refuse > 0 && top.mercy-- <= 0 && top.below(top.refuse) === 0
                if (p.m) top.log = top.log.slice(-400).concat([(no ? "NOT " : "") + p.m + " " + JSON.stringify(p.a, function(k, v) {
                    return typeof v === "string" && v.length === 64 ? v.substr(0, 4) : v }) + " " + top.str(top.docs[p.a.object] || [])])
                if (no) {
                    // What the page makes of it is let through: it is told apart from this.
                    top.mercy = 10
                    top.refusals++
                    var was = top.letters()
                    p.no()
                    r = { failure: { code: "failed", detail: "no" } }
                    ok(r)
                    // (Refused twice, it is on the clipboard. With a peer, theirs come with the hub's text.)
                    if (top.letters() !== was && view.item.lostText === "" && !top.withPeer) top.problems.push("refused " + p.m + ": " + was + " became " + top.letters())
                    return
                }
                if (p.fx) p.fx()
                if (ok) ok(r)
            })
            t.start()
        }
        function request(i, params, cb) { cb({ ok: false }) }
        function streamUpload() {}
    }
    ListModel { id: pagesModel; ListElement { obj: "p1"; title: "Home"; depth: 0; orphan: false; conflicted: false } }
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
        property var layout: ({ nodes: [], seq: 0 })
        signal blockUpdated(var ev)
        signal focusBlock(var ev)
        signal focusTitle(var ev)
        signal error(var ev)
        function start(a) { return {} }
        function set_handle(a) { return {} }
        function announce_presence(a) { return {} }
        function apply_block_edit(a) {
            return { m: "edit", a: a, no: function() { top.refused([a.object]) }, fx: function() {
                var now = top.edit(a.object, top.base(a.object, a.base), a.pos, a.removed, a.inserted)
                top.chain[a.object] = { took: a.base, now: now }
                top.applied[a.object] = a.seq
                top.tell()
            } }
        }
        function split_block(a) {
            return { m: "split", a: a, no: function() { top.refused([a.object]) }, fx: function() {
                var i = top.where(a.object), made = { origin: a.origin, obj: Blocks.objectId(a.origin), kind: Blocks.nextKind(top.order[i].kind) }
                top.docs[made.obj] = []
                top.order.splice(i + 1, 0, made)
                var revs = top.move(a.object, top.base(a.object, a.base), a.caret, made.obj, top.keep(made.obj, []))
                top.chain[a.object] = { took: a.base, now: revs[0] }
                top.chain[made.obj] = { took: 0, now: revs[1] }
                top.done(a.seq, [a.object, made.obj])
                top.tell()
            } }
        }
        function join_block(a) {
            return { m: "join", a: a, no: function() { top.refused([a.into, a.object]) }, fx: function() {
                var revs = top.move(a.object, top.base(a.object, a.base), 0, a.into, top.base(a.into, a.into_base))
                top.order.splice(top.where(a.object), 1)
                top.chain[a.into] = { took: a.into_base, now: revs[1] }
                top.done(a.seq, [a.into])
                top.tell()
            } }
        }
        function delete_block(a) {
            return { m: "delete", a: a, no: function() { top.refused([]) }, fx: function() {
                top.order = top.order.filter(function(b) { return b.obj !== a.object }); top.done(a.seq, []); top.tell()
            } }
        }
        function delete_blocks(a) {
            return { m: "delete", a: a, no: function() { top.refused([]) }, fx: function() {
                top.order = top.order.filter(function(b) { return a.objects.indexOf(b.obj) < 0 }); top.done(a.seq, []); top.tell()
            } }
        }
        function set_block_kind(a) {
            return { m: "kind", a: a, no: function() { top.refused([]) }, fx: function() { top.order[top.where(a.object)].kind = a.kind; top.done(a.seq, []); top.tell() } }
        }
    }
    Loader { id: win; anchors.fill: parent; source: "../src/qml/NoolView.qml" }
    QtObject { id: view; readonly property var item: win.item ? win.item.side : null }

    TestCase {
        name: "blocks"
        when: windowShown

        // nool-module, kb_edit.rs `block_ids_are_as_views_compute_them`.
        function test_block_ids_are_the_hubs() {
            compare(Blocks.objectId("07".repeat(32)), "1c7ad3c30818e73da36ab0e125fbb26225b98918ca6a7cc8651077ec17fe9ec0")
            var o = []
            for (var i = 0; i < 32; i++) o.push((i * 8 + 3) & 255)
            compare(Blocks.objectId(Blocks.hex(o)), "64b4874a4ef22de62e7997536fea5266c280e5bd579370f0930bb65eea66923d")
        }
        function leafNode(name, kind) { return { t: "leaf", origin: "o" + name, obj: name, kind: kind, num: 0, parent_origin: "body" } }
        function sketch(nodes) {
            return nodes.map(function(n) { return n.t === "cont" ? "[" + sketch(n.children) + "]" : n.obj.substr(0, 1) + (n.num || "") }).join(" ")
        }
        function test_gestures_in_columns_and_lists() {
            var row = { t: "cont", origin: "row", obj: "row", parent_origin: "body", children: [leafNode("a"), leafNode("b")] }
            var page = [leafNode("n", "number"), leafNode("m", "number:1"), leafNode("k", "number"), row, leafNode("c")]
            page = Blocks.tidy(page)
            compare(sketch(page), "n1 m1 k2 [a b] c")
            verify(Blocks.tidy(page) === page)
            var again = Blocks.kept(JSON.parse(JSON.stringify(page)), page)
            verify(again.every(function(n, k) { return n === page[k] }), "what is as it was is the same one")
            compare(sketch(Blocks.make(page, { do: "open", after: "a", nodes: [leafNode("y"), leafNode("z")] })), "n1 m1 k2 [a y z b] c")
            compare(sketch(Blocks.make(page, { do: "open", after: "n", node: leafNode("z", "number") })), "n1 z2 m1 k3 [a b] c")
            compare(sketch(Blocks.make(page, { do: "open", after: "a", node: leafNode("z") })), "n1 m1 k2 [a z b] c")
            var deep = page.map(function(n) { return n === page[3] ? { t: "cont", origin: "row", obj: "row", parent_origin: "body", depth: 1, children: n.children.map(function(k) { return Object.assign({ depth: 2 }, k) }) } : n })
            var two = Blocks.make(deep, { do: "open", after: "a", nodes: [leafNode("y"), leafNode("z")] })
            compare(sketch(two), "n1 m1 k2 [[a y z] b] c"); compare(two[3].children[0].children[1].depth, 3)
            compare(sketch(Blocks.make(two, { do: "open", after: "y", node: leafNode("x") })), "n1 m1 k2 [[a y x z] b] c")
            compare(sketch(Blocks.make(page, { do: "open", after: "", node: leafNode("z") })), "z n1 m1 k2 [a b] c")
            compare(sketch(Blocks.make(page, { do: "kind", kinds: { n: "" } })), "n m1 k1 [a b] c")
            var left = Blocks.make(page, { do: "close", obj: "b" })
            compare(sketch(left), "n1 m1 k2 a c"); compare(left[3].parent_origin, "body")
            verify(Blocks.make(page, { do: "close", obj: "gone" }) === page)
            verify(Blocks.make(page, { do: "close", obj: "c" })[3] === page[3], "what did not change is the same")
        }
        function test_content_is_cut_and_put_together() {
            var c = { text: "ab\uFFFCcd\uFFFC", spans: [{ text: "ab", marks: [] }, { text: "\uFFFCcd\uFFFC", marks: [{ kind: "bold" }] }], embeds: [1, 2] }
            var a = Blocks.slice(c, 0, 4), b = Blocks.slice(c, 4, 6)
            compare(a.text, "ab\uFFFCc"); compare(a.embeds, [1]); compare(b.embeds, [2]); compare(b.spans.length, 1)
            compare(JSON.stringify(Blocks.concat(a, b)), JSON.stringify(c))
            var t = Blocks.typed(c, "aXb\uFFFCcd\uFFFC", { pos: 1, removed: 0, inserted: "X" })
            compare(t.spans.map(function(s) { return s.text }).join(""), t.text); compare(t.embeds, [1, 2])
        }

        // What the page shows: [[kind, text]...], and which block the caret is in, and where.
        function page() {
            var at = -1, caret = -1
            var blocks = view.item.flatLeaves.map(function(l, i) {
                var leaf = view.item.maps.leafRegistry[l.obj]
                if (leaf.editorFocused) { at = i; caret = leaf.caretPos() }
                return [leaf.blockKind, leaf.plainText()]
            })
            return { blocks: blocks, at: at, caret: caret }
        }
        // The page once `key` is pressed, with nothing to wait for.
        function pressed(p, key) {
            var bs = p.blocks.map(function(b) { return b.slice() }), at = p.at, caret = p.caret
            var b = bs[at], t = b[1]
            if (key.cut) {
                var c = key.cut
                if (c[0] > c[2] || (c[0] === c[2] && c[1] > c[3])) c = [c[2], c[3], c[0], c[1]]
                bs[c[0]][1] = bs[c[0]][1].substring(0, c[1]) + bs[c[2]][1].substring(c[3])
                bs.splice(c[0] + 1, c[2] - c[0])
                at = c[0]; caret = c[1]
            } else if (key === "Enter") {
                if (b[0] === "bullet" && t === "") b[0] = ""
                else {
                    b[1] = t.substring(0, caret)
                    bs.splice(++at, 0, [b[0], t.substring(caret)])
                    caret = 0
                }
            } else if (key === "Backspace") {
                if (caret > 0) { b[1] = t.substring(0, caret - 1) + t.substring(caret); caret-- }
                else if (b[0] === "bullet") b[0] = ""
                else if (at > 0) {
                    bs.splice(at--, 1)
                    caret = bs[at][1].length
                    bs[at][1] += t
                }
                else if (t === "" && bs.length > 1) bs.splice(0, 1)  // an empty line over the first goes
            } else if (key === "Left") {
                if (caret > 0) caret--; else if (at > 0) caret = bs[--at][1].length
            } else if (key === "Right") {
                if (caret < t.length) caret++; else if (at < bs.length - 1) { at++; caret = 0 }
            } else {
                b[1] = t.substring(0, caret) + key + t.substring(caret); caret++
                if (key === " " && b[0] === "" && b[1].substring(0, caret) === "- ") { b[0] = "bullet"; b[1] = b[1].substring(2); caret = 0 }
            }
            return { blocks: bs, at: at, caret: caret }
        }
        // Now and then the hub says no: the blocks may go back, the letters may not.
        function test_random_keys_refused_data() {
            var out = []
            for (var i = 1; i <= 8; i++) out.push({ tag: "seed " + i, seed: i * 6151, peer: i % 2 === 0, slowest: i > 5 ? 300 : 60, keys: i > 5 ? 60 : 150 })
            return out
        }
        function test_random_keys_refused(row) {
            top.pressing = false
            tryVerify(function() { return view.item.quiet }, 30000)
            top.seed = row.seed; top.slowest = row.slowest; top.refuse = 0
            top.show(["one two", "three", ""]); wait(60)
            top.withPeer = row.peer
            top.refuse = 3; top.refusals = 0; top.mercy = 0
            view.item.maps.leafRegistry[view.item.flatLeaves[1].obj].focusAt(2)
            var keys = ["Enter", "Enter", "Enter", "Backspace", "Backspace", "Backspace", "Left", "Left", "Right", "a", "b", "c", "d", "e"]
            var trail = []
            for (var n = 0; n < row.keys && top.problems.length === 0; n++) {
                var key = keys[top.below(keys.length)]
                trail = trail.slice(-30).concat([key])
                verify(page().at >= 0, "the caret is on the page: " + trail.join(" "))
                if (row.peer && key === "e") key = someCut(page())
                press(key)
                if (row.peer && top.below(6) === 0) top.peer()
                if (top.below(3) === 0) wait(top.below(2 * row.slowest))
            }
            compare(top.problems, [], trail.join(" "))
            top.refuse = 0
            for (n = 0; n < 200 && !(view.item.quiet && settled()); n++) wait(50)
            verify(settled(), "shows " + JSON.stringify(page().blocks) + ", the hub has "
                              + JSON.stringify(top.order.map(function(b) { return [b.kind, top.str(top.docs[b.obj])] })) + ": " + trail.join(" ") + "\n" + astray())
            verify(top.refusals > 0)
        }
        // The calls about the blocks that are not shown as the hub has them.
        function astray() {
            var off = top.order.filter(function(b) {
                var l = view.item.maps.leafRegistry[b.obj]
                return !l || l.plainText() !== top.str(top.docs[b.obj])
            }).map(function(b) { return b.obj.substr(0, 4) })
            return "quiet " + view.item.quiet + " " + off.join() + "\n" + top.log.filter(function(l) { return off.some(function(o) { return l.indexOf(o) >= 0 }) }).join("\n")
        }
        function settled() {
            return page().blocks.map(function(b) { return b.join(":") }).join("|")
                === top.order.map(function(b) { return b.kind + ":" + top.str(top.docs[b.obj]) }).join("|")
        }
        // Text from a place in one block to one in another, selected and deleted.
        function press(key) {
            var ls = view.item.flatLeaves, sel = findChild(win.item, "pageKeys").parent, c = key.cut
            var code = { Enter: Qt.Key_Return, Backspace: Qt.Key_Backspace, Left: Qt.Key_Left, Right: Qt.Key_Right }
            top.pressing = true
            if (c) sel.set({ obj: ls[c[0]].obj, pos: c[1] }, { obj: ls[c[2]].obj, pos: c[3] })
            keyClick(c ? Qt.Key_Backspace : code[key] || key)
            top.pressing = false
        }
        function someCut(p) {
            var i = top.below(p.blocks.length), j = Math.max(0, Math.min(p.blocks.length - 1, i + top.below(6) - 2))
            var c = [i, top.below(p.blocks[i][1].length + 1), j, top.below(p.blocks[j][1].length + 1)]
            if (i === j && c[1] === c[3]) return "a"
            return { cut: c, toString: function() { return "cut " + c.join() } }
        }
        function test_random_keys_data() {
            var out = []
            for (var i = 1; i <= 7; i++) {
                var slow = i > 5
                out.push({ tag: "alone " + i, seed: i * 7919, peer: false, slowest: slow ? 400 : 60, keys: slow ? 25 : 150 })
                out.push({ tag: "with a peer " + i, seed: i * 104729, peer: true, slowest: slow ? 400 : 60, keys: slow ? 25 : 150 })
            }
            return out
        }
        function test_random_keys(row) {
            top.pressing = false
            tryVerify(function() { return view.item.quiet }, 30000)  // after a case that failed
            top.seed = row.seed; top.slowest = row.slowest
            top.show(["one two", "three", ""]); wait(60)
            var first = view.item.maps.leafRegistry[view.item.flatLeaves[1].obj]
            first.focusAt(2)
            var keys = ["Enter", "Enter", "Backspace", "Backspace", "Backspace", "Backspace", "Left", "Left", "Right", "a", "b", "c", ["-", " "], "Cut"]
            var last = null, trail = []
            for (var n = 0; n < row.keys; n++) {
                [].concat(keys[top.below(keys.length)]).forEach(function(key) {
                    var before = page()
                    if (key === "Cut") key = someCut(before)
                    if (last && !row.peer) compare(JSON.stringify(before), last, "nothing changes by itself: " + trail.join(" "))
                    verify(before.at >= 0, "the caret is on the page: " + trail.join(" "))
                    trail = trail.slice(-12).concat([key])
                    press(key)
                    last = JSON.stringify(page())
                    compare(last, JSON.stringify(pressed(before, key)), JSON.stringify(before) + ": " + trail.join(" "))
                })
                if (row.peer && top.below(6) === 0) top.peer()
                if (top.below(3) === 0) wait(top.below(30))
            }
            tryVerify(function() { return view.item.quiet && settled() }, 20000)
            if (!row.peer) compare(JSON.stringify(page()), last)
            compare(top.problems, [])
        }
    }
}
