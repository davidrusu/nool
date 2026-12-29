import QtQuick
import QtTest
import "../src/qml/Blocks.js" as Blocks
import "../src/qml/KbText.js" as KbText
// The real view against a mock hub that really edits: blocks of text, with
// splits / joins / kinds, answered after `lat` ms, events in the backend's
// order (layout, then focus).
Item {
    id: top
    width: 1100; height: 800
    property int lat: 40
    property bool refuseSplits: false
    // Called while a split or join lands: once the layout is out, and once the caret is.
    property var midway: null
    function reached(step) { if (midway) midway(step) }
    property bool failTitleEnter: false
    property var blocks: []       // [{id, text, kind}]
    property int nextId: 1
    property var calls: []
    // A block the view made has the ids it was given (`named`), the others some made of `n`.
    property var named: ({})
    function oid(n) { return named[n] ? named[n].obj : ("0b" + n + "f").padEnd(64, "0") }
    function gid(n) { return named[n] ? named[n].origin : ("0a" + n + "f").padEnd(64, "0") }
    function num(obj) {
        for (var n in named) if (named[n].obj === obj) return n
        return obj.substring(2, obj.indexOf("f", 2))
    }
    function find(obj) { for (var i = 0; i < blocks.length; i++) if (oid(blocks[i].id) === obj) return i; return -1 }
    function make(origin, text, kind, seq) {
        var b = mk(text, kind)
        named[b.id] = { origin: origin, obj: Blocks.objectId(origin) }
        applied[b.id] = seq
        return b
    }
    property double layoutSeq: 0
    // The gesture `seq` is done, for these blocks and the layout.
    function done(seq, bs) {
        layoutSeq = Math.max(layoutSeq, seq)
        bs.forEach(function(b) { applied[b.id] = Math.max(applied[b.id] || 0, seq); lastText[b.id] = undefined })
    }
    function mk(text, kind) { return { id: "" + (nextId++), text: text, kind: kind || "" } }
    function setDoc(texts) { nextId = 1; named = {}; lastText = {}; blocks = texts.map(function(t) { return mk(t) }); publish() }
    function texts() { return blocks.map(function(b) { return b.text }) }
    property var lastText: ({})
    // How long a layout is on its way after everything else it came with.
    property int lateLayout: 0
    Timer { id: lateTimer; interval: top.lateLayout; onTriggered: top.lay() }
    function publish() {
        for (var i = 0; i < blocks.length; i++) {
            var b = blocks[i]
            if (lastText[b.id] !== b.text) push(b, applied[b.id] || 0, false)
        }
        if (lateLayout > 0) lateTimer.restart(); else lay()
    }
    function lay() {
        backend.layout = { seq: layoutSeq, nodes: blocks.map(function(b) {
            return { t: "leaf", origin: gid(b.id), obj: oid(b.id), atom: "a", parent_origin: "", parent_obj: "", depth: 1,
                     conflicted: false, kind: b.kind || undefined, num: 0, text: b.text, spans: top.spansOf(b), embeds: top.embedsOf(b) }
        }) }
    }
    function push(b, seq, forced) {
        lastText[b.id] = b.text
        backend.blockUpdated({ object: oid(b.id), text: b.text, spans: spansOf(b), embeds: embedsOf(b), forced: !!forced, seq: seq })
    }
    // b.img: the block is one image (its text the object character).
    function embedsOf(b) {
        return b.img ? [{ kind: "image", index: 0, payload: gid(b.id), mime: "image/png", url: "" }] : []
    }
    // b.em = [from, to): an italic range that, like the hub's, does not grow
    // when text is typed at its edges.
    function spansOf(b) {
        if (!b.em) return [{ text: b.text, marks: [] }]
        var out = [], cut = [0, b.em[0], b.em[1], b.text.length]
        for (var i = 0; i < 3; i++)
            if (cut[i + 1] > cut[i])
                out.push({ text: b.text.substring(cut[i], cut[i + 1]), marks: i === 1 ? [{ kind: "italic" }] : [] })
        return out
    }
    property var applied: ({})
    // Undo as the hub answers it, by putting the blocks back as they were (what peers did
    // meanwhile the hub's own tests cover: nool-module, undo_tests.rs).
    property var steps: []
    property var unsteps: []
    property var group: null
    function run(p) {
        var was = JSON.stringify(blocks), r = p.fx ? p.fx() : {}, last = steps[steps.length - 1]
        if (p.m === "undo" || JSON.stringify(blocks) === was) return r
        unsteps = []
        if (group && group.made) return r
        var typed = p.m === "apply_block_edit" && !group && (p.a.removed === 0 ? "+" : p.a.inserted === "" ? "-" : "")
        var same = typed ? typed + p.a.object : "", now = Date.now(), line = same !== "" && p.a.inserted.indexOf("\n") >= 0
        if (same !== "" && !line && last && last.same === same && now - last.at < 1000) { last.at = now; return r }
        steps.push({ was: was, same: line ? "" : same, at: now })
        if (group) group.made = true
        return r
    }
    function undo(redo) {
        var from = redo ? unsteps : steps, to = redo ? steps : unsteps
        if (from.length === 0) return { did: false }
        var before = blocks, at = null
        to.push({ was: JSON.stringify(before), same: "", at: 0 })
        blocks = JSON.parse(from.pop().was)
        blocks.forEach(function(b) {
            var o = before.filter(function(x) { return x.id === b.id })[0], ch = o && o.text !== b.text ? KbText.diff(o.text, b.text) : null
            if (!at && ch) at = { object: oid(b.id), caret: ch.pos + ch.inserted.length }
        })
        for (var i = 0; !at && i < before.length; i++)
            if (find(oid(before[i].id)) < 0) at = { object: oid(before[Math.max(0, i - 1)].id), caret: 1e6 }
        publish()
        if (at) backend.focusBlock(at)
        return { did: true }
    }
    property QtObject logos: QtObject {
        signal viewModuleReadyChanged(string mod, bool isReady)
        signal viewModuleCrashed(string mod)
        function module(n) { return backend }
        function model(n, m, p) { return pagesModel }
        function isViewModuleReady(n) { return true }
        function watch(p, ok, err) {
            var t = Qt.createQmlObject("import QtQuick; Timer { }", top)
            t.interval = top.lat
            t.triggered.connect(function() {
                var r = top.run(p)
                t.destroy()
                if (r && r.error) { if (err) err(r.error) } else if (ok) ok(r)
            })
            t.start()
        }
        function request(i, params, cb) { cb({ ok: false }) }
        function streamUpload() {}
    }
    ListModel { id: pagesModel; ListElement { obj: "p1"; title: "Home"; depth: 0; orphan: false; conflicted: false }
        ListElement { obj: "p2"; title: "Specs"; depth: 0; orphan: false; conflicted: false }
        ListElement { obj: "p3"; title: "Proof of Quota"; depth: 1; orphan: false; conflicted: false } }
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
        property var layout: []
        signal blockUpdated(var ev)
        signal focusBlock(var ev)
        signal focusTitle(var ev)
        signal error(var ev)
        function rec(m, a, fx) { top.calls.push(m + " " + JSON.stringify(a)); return { m: m, a: a, fx: fx } }
        function undo(a) { return rec("undo", a, function() { return top.undo(a.redo) }) }
        function undo_group(a) { return rec("undo_group", a, function() { top.group = a.on ? { made: false } : null; return {} }) }
        function start(a) { return rec("start", a) }
        function set_handle(a) { return { fx: null } }
        function announce_presence(a) { return { fx: null } }
        function apply_block_edit(a) {
            return rec("apply_block_edit", a, function() {
                var i = top.find(a.object); if (i < 0) return { error: "gone" }
                var b = top.blocks[i]
                if (a.pos + a.removed > b.text.length) { top.applied[b.id] = Math.max(top.applied[b.id] || 0, a.seq); top.push(b, top.applied[b.id], true); return { error: "range" } }
                b.text = b.text.substring(0, a.pos) + a.inserted + b.text.substring(a.pos + a.removed)
                top.applied[b.id] = Math.max(top.applied[b.id] || 0, a.seq)
                top.push(b, top.applied[b.id], false)
                return {}
            })
        }
        function open_page(a) { return rec("open_page", a) }
        function insert_page_link(a) { return rec("insert_page_link", a) }
        function split_block(a) {
            return rec("split_block", a, function() {
                var i = top.find(a.object), b = top.blocks[i]
                if (top.refuseSplits) return { error: "no" }
                var nb = top.make(a.origin, b.text.substring(a.caret), Blocks.nextKind(b.kind), a.seq)
                b.text = b.text.substring(0, a.caret)
                top.blocks.splice(i + 1, 0, nb)
                top.done(a.seq, [b, nb])
                top.publish()
                top.reached("layout")
                return {}
            })
        }
        function join_block(a) {
            return rec("join_block", a, function() {
                var i = top.find(a.object), p = top.blocks[top.find(a.into)]
                p.text += top.blocks[i].text
                top.blocks.splice(i, 1)
                top.done(a.seq, [p])
                top.publish()
                top.reached("layout")
                return {}
            })
        }
        function delete_block(a) {
            return rec("delete_block", a, function() {
                top.blocks.splice(top.find(a.object), 1)
                top.done(a.seq, [])
                top.publish()
                return {}
            })
        }
        function delete_blocks(a) {
            return rec("delete_blocks", a, function() {
                a.objects.forEach(function(o) { top.blocks.splice(top.find(o), 1) })
                top.done(a.seq, [])
                top.publish()
                return {}
            })
        }
        function set_block_kinds(a) {
            return rec("set_block_kinds", a, function() {
                a.kinds.forEach(function(k) { top.blocks[top.find(k.object)].kind = k.kind })
                top.done(a.seq, [])
                top.publish()
                return {}
            })
        }
        function make_block_region(a) {
            return rec("make_block_region", a, function() {
                var b = top.blocks[top.find(a.object)]
                b.kind = a.kind === "eqblock" ? "equation" : "lang:"
                if (a.kind === "eqblock" && b.text === "") b.text = "a^2 + b^2 = c^2"
                top.publish()
                return {}
            })
        }
        function mark_ranges(a) { return rec("mark_ranges", a, function() { return {} }) }
        function insert_block_after(a) {
            return rec("insert_block_after", a, function() {
                if (!a.act) return { error: "act: tstr .size (1..64)" }  // as the contract
                var i = top.find(a.object), nb = top.mk("")
                top.blocks.splice(i + 1, 0, nb)
                top.publish()
                backend.focusBlock({ object: top.oid(nb.id), caret: 0 })
                return {}
            })
        }
        function add_comment(a) {
            return rec("add_comment", a, function() {
                var tag = ("c" + (top.nextId++)).padEnd(64, "0")
                backend.comments = backend.comments.concat([{ tag: tag, thread_obj: tag, fragments: [], messages: [] }])
                return {}
            })
        }
        function reply_comment(a) { return rec("reply_comment", a, function() { return {} }) }
        function resolve_comment(a) { return rec("resolve_comment", a, function() { return {} }) }
        function paste_markdown(a) { return rec("paste_markdown", a, function() { return {} }) }
        function set_block_kind(a) {
            return rec("set_block_kind", a, function() { top.blocks[top.find(a.object)].kind = a.kind; top.done(a.seq, []); top.publish(); return {} })
        }
        // A laid-out DAG like the backend's: one box per block, a place op then a chain
        // of chars, each pinning the one before.
        function page_dag(a) {
            return rec("page_dag", a, function() {
                var objects = [], nodes = [], edges = []
                for (var b = 0; b < top.blocks.length; b++) {
                    var y = 30 + b * 50
                    objects.push({ obj: top.oid(top.blocks[b].id), layer: "text", label: "block · " + top.blocks[b].text,
                                   x: 10, y: y - 20, w: 40 + 30 * (top.blocks[b].text.length + 1), h: 40, label_x: 30, label_y: y - 12 })
                    nodes.push({ id: top.gid(b), obj: b, layer: "placement", op: "place", label: "place", x: 40, y: y, w: 24, h: 18 })
                    for (var c = 0; c < top.blocks[b].text.length; c++) {
                        var x = 70 + 30 * c
                        edges.push({ from: nodes.length, to: nodes.length - 1, kind: "pin", path: [x - 12, y, x - 15, y, x - 20, y, x - 28, y] })
                        nodes.push({ id: top.gid(b + "_" + c), obj: b, layer: "text", op: "insert",
                                     label: top.blocks[b].text[c], x: x, y: y, w: 24, h: 18 })
                    }
                }
                return { dag: { objects: objects, nodes: nodes, edges: edges, width: 400, height: 40 + 50 * top.blocks.length,
                                total: nodes.length, truncated: false } }
            })
        }
        function space_dag(a) {
            return rec("space_dag", a, function() {
                return { pages: [{ obj: "p1", title: "Home", board: true, refs: [], links: [], layers: [{ layer: "text", ops: 9 }], objects: 2 },
                                 { obj: "p3", title: "Quota", board: false, parent: 0, refs: [], links: [0], objects: 4,
                                   layers: [{ layer: "text", ops: 400 }, { layer: "kind", ops: 3 }] }] }
            })
        }
        function mark_block_range(a) { return rec("mark_block_range", a, function() { return {} }) }
        function rename_page(a) { return rec("rename_page", a, function() { backend.pageTitle = a.title; return {} }) }
        function canvas_rename(a) { return rec("canvas_rename", a, function() { backend.pageTitle = a.title; return {} }) }
        function open_block(a) {
            return rec("open_block", a, function() {
                if (top.failTitleEnter) return { error: "no page" }
                var nb = top.make(a.origin, "", "", a.seq)
                top.blocks.splice(a.after ? top.find(a.after) + 1 : 0, 0, nb)
                top.done(a.seq, [nb])
                top.publish()
                return {}
            })
        }
    }
    Loader { id: win; anchors.fill: parent; source: "../src/qml/NoolView.qml" }
    QtObject { id: view; readonly property var item: win.item ? win.item.side : null }
    function findBy(it, pred) {
        if (!it) return null
        if (pred(it)) return it
        for (var i = 0; i < it.children.length; i++) { var r = findBy(it.children[i], pred); if (r) return r }
        return null
    }
    function editor(n) { var l = view.item.maps.leafRegistry[oid(n)]; return l ? findBy(l, function(it) { return it.textFormat !== undefined && typeof it.getText === "function" }) : null }
    function title() { return findBy(win.item, function(it) { return it.backendTitle !== undefined }) }
    function focused() {
        for (var o in view.item.maps.leafRegistry) { var e = editor(num(o)); if (e && e.activeFocus) return { n: num(o), caret: e.cursorPosition } }
        return null
    }

    TestCase {
        name: "flows"
        when: windowShown
        function init() { top.midway = null; top.steps = []; top.unsteps = []; top.group = null; top.lat = 40; top.calls = []; top.failTitleEnter = false; backend.pageTitle = "Home" }
        function focusTitleEnd() {
            var t = top.title(); t.forceActiveFocus(); t.cursorPosition = t.text.length
            top.calls = []
        }
        function called(m) { return top.calls.filter(function(c) { return c.indexOf(m + " ") === 0 }) }
        function settle() { wait(top.lat * 6 + 200) }
        function startAt(texts, n, caret) {
            top.setDoc(texts); wait(150)
            var e = top.editor(n); e.forceActiveFocus(); e.cursorPosition = caret
            top.calls = []
        }
        // The blocks as the page shows them, top to bottom.
        function shown() { return view.item.flatLeaves.map(function(l) { return view.item.maps.leafRegistry[l.obj].plainText() }) }
        function typeStr(s) { for (var i = 0; i < s.length; i++) keyClick(s[i]) }

        function test_open_block_then_type_fast() {
            top.lat = 300
            top.setDoc(["body"]); wait(150)
            focusTitleEnd()
            keyClick(Qt.Key_Return); typeStr("Hello")
            settle()
            compare(top.texts(), ["Hello", "body"])
            compare(top.title().text, "Home")
            compare(called("canvas_rename").length, 0)
            compare(top.focused().n, "2"); compare(top.focused().caret, 5)
        }
        // ── Emacs keys ── (Control is Meta to Qt on a Mac)
        function ctl(k) { keyClick(k, Qt.MetaModifier) }
        function alt(k) { keyClick(k, Qt.AltModifier) }
        function where(n, caret, what) { compare(JSON.stringify(top.focused()), JSON.stringify({ n: "" + n, caret: caret }), what) }
        function code(text, lang) {
            top.setDoc(["top"]); top.blocks.push(top.mk(text, "lang:" + (lang || "rust"))); top.publish(); wait(150)
            var e = top.editor("2"); e.forceActiveFocus(); e.cursorPosition = text.length
            return e
        }
        // Of a line as it is seen, not of all that is wrapped.
        function test_emacs_goes_to_the_end_of_a_wrapped_line() {
            var t = new Array(60).join("word ") + "end"
            startAt([t], "1", 7)
            var e = top.editor("1"), y = e.positionToRectangle(7).y
            ctl(Qt.Key_E); var end = e.cursorPosition
            verify(end > 20 && end < t.length && e.positionToRectangle(end).y === y, end)
            ctl(Qt.Key_E); compare(e.cursorPosition, end)
            e.cursorPosition = end + 8; ctl(Qt.Key_A)
            verify(e.cursorPosition > end && e.cursorPosition < end + 8 && e.positionToRectangle(e.cursorPosition).y > y)
            ctl(Qt.Key_E); verify(e.cursorPosition > end + 20)
        }
        function test_emacs_moves_through_the_page() {
            startAt(["one two", "three", "four"], "1", 0)
            ctl(Qt.Key_F); where(1, 1, "C-f")
            ctl(Qt.Key_E); where(1, 7, "C-e")
            ctl(Qt.Key_F); where(2, 0, "C-f at the end")
            ctl(Qt.Key_B); where(1, 7, "C-b at the start")
            alt(Qt.Key_B); where(1, 4, "M-b")
            ctl(Qt.Key_A); where(1, 0, "C-a")
            alt(Qt.Key_F); where(1, 3, "M-f")
            ctl(Qt.Key_N); compare(top.focused().n, "2")
            verify(top.focused().caret >= 2 && top.focused().caret <= 4, "the column is kept")
            ctl(Qt.Key_N); compare(top.focused().n, "3"); ctl(Qt.Key_N); compare(top.focused().n, "3")
            ctl(Qt.Key_P); ctl(Qt.Key_P); compare(top.focused().n, "1")
            ctl(Qt.Key_P); verify(top.title().activeFocus); ctl(Qt.Key_N); compare(top.focused().n, "1")
            keyClick(Qt.Key_Greater, Qt.AltModifier | Qt.ShiftModifier); where(3, 4, "M->")
            keyClick(Qt.Key_Less, Qt.AltModifier | Qt.ShiftModifier); where(1, 0, "M-<")
            ctl(Qt.Key_V); where(3, 4, "C-v on a short page"); alt(Qt.Key_V); where(1, 0, "M-v")
            compare(called("apply_block_edit").length, 0)
        }
        function test_emacs_kills_and_yanks() {
            startAt(["one two three", "x"], "1", 4)
            alt(Qt.Key_D); compare(top.editor("1").getText(0, 99), "one  three")
            alt(Qt.Key_D); where(1, 4)
            settle(); compare(top.texts()[0], "one ")
            ctl(Qt.Key_Y); settle(); compare(top.texts()[0], "one two three", "kills in a row are one"); where(1, 13)
            ctl(Qt.Key_A); ctl(Qt.Key_Space); alt(Qt.Key_F); ctl(Qt.Key_W); settle()
            compare(top.texts()[0], " two three")
            ctl(Qt.Key_E); ctl(Qt.Key_Y); settle(); compare(top.texts()[0], " two threeone")
            alt(Qt.Key_Y); settle(); compare(top.texts()[0], " two threetwo three", "M-y brings the one before")
            ctl(Qt.Key_Slash); settle()
            compare(top.texts()[0], " two threeone", "C-/ takes a step back")
            for (var i = 0; i < 4; i++) ctl(Qt.Key_Slash)
            keySequence(StandardKey.Undo)
            settle(); compare(top.texts()[0], "one two three", "to the start")
        }
        function test_emacs_kill_line_joins() {
            startAt(["ab", "cd"], "1", 1)
            ctl(Qt.Key_K); settle(); compare(top.texts(), ["a", "cd"])
            ctl(Qt.Key_K); settle(); compare(top.texts(), ["acd"]); where(1, 1)
            ctl(Qt.Key_D); settle(); compare(top.texts(), ["ad"])
            ctl(Qt.Key_T); settle(); compare(top.texts(), ["da"])
        }
        function test_emacs_region() {
            startAt(["one two"], "1", 0)
            var e = top.editor("1")
            ctl(Qt.Key_Space); alt(Qt.Key_F); compare(e.selectedText, "one")
            keyClick(Qt.Key_Right); compare(e.selectedText, "one ", "arrows carry it on")
            ctl(Qt.Key_X); ctl(Qt.Key_X); compare(e.cursorPosition, 0); compare(e.selectedText, "one ")
            alt(Qt.Key_W); compare(e.selectedText, ""); compare(called("apply_block_edit").length, 0)
            ctl(Qt.Key_Space); ctl(Qt.Key_F); ctl(Qt.Key_G); ctl(Qt.Key_F); compare(e.selectedText, "")
            ctl(Qt.Key_E); ctl(Qt.Key_Y); settle(); compare(top.texts()[0], "one twoone ", "spaces are kept")
        }
        function test_code_is_indented() {
            var e = code("fn f() {")
            keyClick(Qt.Key_Return); typeStr("a"); settle()
            compare(top.texts()[1], "fn f() {\n    a")
            keyClick(Qt.Key_Return); keyClick("}"); settle()
            compare(top.texts()[1], "fn f() {\n    a\n}")
            ctl(Qt.Key_P); ctl(Qt.Key_A); keyClick(Qt.Key_Tab); settle()
            compare(top.texts()[1], "fn f() {\n        a\n}")
            keyClick(Qt.Key_Backtab, Qt.ShiftModifier); alt(Qt.Key_Semicolon); settle()
            compare(top.texts()[1], "fn f() {\n    // a\n}")
            compare(view.item.maps.leafRegistry[top.oid("2")].plainText(), top.texts()[1])
        }
        function test_code_undoes() {
            code("ab")
            typeStr("cd"); settle(); keyClick(Qt.Key_Return); settle(); typeStr("e"); settle()
            compare(top.texts()[1], "abcd\ne")
            ctl(Qt.Key_Slash); settle(); compare(top.texts()[1], "abcd\n")
            keySequence(StandardKey.Undo); settle(); compare(top.texts()[1], "abcd")
            ctl(Qt.Key_Slash); settle(); compare(top.texts()[1], "ab")
            keyClick(Qt.Key_Question, Qt.MetaModifier | Qt.ShiftModifier); settle(); compare(top.texts()[1], "abcd")
        }
        // Undo is the page's: it goes back through its blocks, whichever has the caret, which
        // goes where the change was.
        function test_undo_goes_through_the_page() {
            startAt(["one", "two"], "1", 3)
            typeStr("X"); settle()
            keyClick(Qt.Key_Return); settle(); typeStr("new"); settle()
            var e = top.editor("2"); e.forceActiveFocus(); e.cursorPosition = 0
            keyClick(Qt.Key_Backspace); settle()
            compare(top.texts(), ["oneX", "newtwo"])
            compare(shown(), top.texts())
            top.editor("1").forceActiveFocus()
            keySequence(StandardKey.Undo); settle(); compare(shown(), ["oneX", "new", "two"])
            keySequence(StandardKey.Undo); settle(); compare(shown(), ["oneX", "", "two"]); compare(top.focused().n, "3")
            keySequence(StandardKey.Undo); settle(); compare(shown(), ["oneX", "two"]); where(1, 4)
            keySequence(StandardKey.Undo); settle(); compare(shown(), ["one", "two"]); where(1, 3)
            keySequence(StandardKey.Undo); settle(); compare(shown(), ["one", "two"])
            for (var i = 0; i < 4; i++) keySequence(StandardKey.Redo)
            settle(); compare(shown(), ["oneX", "newtwo"])
            compare(shown(), top.texts())
        }
        // What one key did, or a menu, is one step.
        function test_a_shortcut_undoes_at_once() {
            startAt(["", "x"], "1", 0)
            typeStr("- "); settle(); compare(top.blocks[0].kind, "bullet"); compare(shown()[0], "")
            keySequence(StandardKey.Undo); settle()
            compare(top.blocks[0].kind, ""); compare(shown()[0], "- "); where(1, 2)
            keySequence(StandardKey.Undo); settle(); compare(shown()[0], "")
            typeStr("a **b**"); settle(); compare(shown()[0], "a b")
            keySequence(StandardKey.Undo); settle(); compare(shown()[0], "a **b**")
        }
        // Typing that goes on before the answer: it stays, and so does the caret.
        function test_typing_on_after_undo() {
            top.lat = 200
            startAt(["one", "two"], "2", 3)
            typeStr("ab"); settle()
            top.editor("1").forceActiveFocus(); top.editor("1").cursorPosition = 3
            keySequence(StandardKey.Undo); typeStr("yz"); settle()
            compare(shown(), ["oneyz", "two"]); compare(shown(), top.texts()); where(1, 5)
        }
        // ── a selection across blocks ──
        function sel() { return findChild(win.item, "pageKeys").parent }
        function covers() {
            return sel().parts().map(function(p) { return top.num(p.obj) + ":" + p.from + "-" + p.to }).join(" ")
        }
        function key(k, mods, n) { for (var i = 0; i < (n || 1); i++) keyClick(k, mods || Qt.NoModifier) }
        function test_shift_selects_over_blocks() {
            startAt(["one", "two", "three"], "1", 1)
            key(Qt.Key_Right, Qt.ShiftModifier, 2); verify(!sel().active)
            key(Qt.Key_Right, Qt.ShiftModifier); compare(covers(), "1:1-3 2:0-0")
            key(Qt.Key_Right, Qt.ShiftModifier, 2); compare(covers(), "1:1-3 2:0-2")
            compare(top.editor("1").selectedText, "ne"); compare(top.editor("2").selectedText, "tw")
            key(Qt.Key_Down, Qt.ShiftModifier); verify(/^1:1-3 2:0-3 3:0-[1-3]$/.test(covers()), covers())
            key(Qt.Key_Up, Qt.ShiftModifier); verify(/^1:1-3 2:0-[1-3]$/.test(covers()), covers())
            compare(top.editor("3").selectedText, "")
            key(Qt.Key_Up, Qt.ShiftModifier); verify(!sel().active, "in one block again"); compare(top.focused().n, "1")
            compare(top.editor("2").selectedText, "")
            // Backwards, and where plain arrows leave it.
            startAt(["one", "two", "three"], "2", 1)
            key(Qt.Key_Left, Qt.ShiftModifier, 3); compare(covers(), "1:2-3 2:0-1")
            key(Qt.Key_Right); where(2, 1); verify(!sel().active)
            key(Qt.Key_Left, Qt.ShiftModifier, 3); key(Qt.Key_Left); where(1, 2)
            compare(called("apply_block_edit").length, 0)
        }
        function test_a_selection_is_deleted_and_typed_over() {
            startAt(["one", "two", "three", "four"], "1", 1)
            key(Qt.Key_Down, Qt.ShiftModifier, 2); key(Qt.Key_End, Qt.ShiftModifier)
            sel().set({ obj: top.oid("1"), pos: 1 }, { obj: top.oid("3"), pos: 2 })
            keyClick(Qt.Key_Backspace)
            compare(shown(), ["oree", "four"], "at once"); where(1, 1)
            settle(); compare(top.texts(), ["oree", "four"]); compare(shown(), top.texts())
            keySequence(StandardKey.Undo); settle(); compare(shown(), ["one", "two", "three", "four"], "one step"); compare(shown(), top.texts())
            // Typed over, going on typing.
            sel().set({ obj: top.oid("3"), pos: 2 }, { obj: top.oid("1"), pos: 1 })
            typeStr("XY"); compare(shown(), ["oXYree", "four"]); where(1, 3)
            settle(); compare(shown(), top.texts()); compare(shown(), ["oXYree", "four"])
            keySequence(StandardKey.Undo); keySequence(StandardKey.Undo); settle(); compare(shown(), ["one", "two", "three", "four"])
            // Enter over it splits what is left.
            sel().set({ obj: top.oid("1"), pos: 1 }, { obj: top.oid("3"), pos: 2 })
            keyClick(Qt.Key_Return); settle(); compare(shown(), ["o", "ree", "four"]); compare(shown(), top.texts())
        }
        function test_the_whole_page_is_selected_and_deleted() {
            startAt(["one", "two"], "1", 1)
            keySequence(StandardKey.SelectAll); compare(top.editor("1").selectedText, "one")
            keySequence(StandardKey.SelectAll); compare(covers(), "1:0-3 2:0-3")
            keyClick(Qt.Key_Delete); settle(); compare(shown(), [""]); compare(shown(), top.texts()); where(1, 0)
        }
        function test_selected_lines_are_a_list() {
            startAt(["one", "two", "three"], "1", 1)
            sel().set({ obj: top.oid("1"), pos: 1 }, { obj: top.oid("2"), pos: 1 })
            sel().list("bullet"); settle()
            compare(top.blocks.map(function(b) { return b.kind }), ["bullet", "bullet", ""]); compare(covers(), "1:1-3 2:0-1", "still selected")
            keyClick(Qt.Key_Tab); settle(); compare(top.blocks[1].kind, "bullet:1")
            view.item.undo(false); settle(); compare(top.blocks.map(function(b) { return b.kind }), ["bullet", "bullet", ""], "one step")
            sel().set({ obj: top.oid("1"), pos: 1 }, { obj: top.oid("2"), pos: 1 }); keyClick(Qt.Key_Tab); settle()
            sel().list("bullet"); settle(); compare(top.blocks.map(function(b) { return b.kind }), ["", "", ""])
            keyClick(Qt.Key_B, Qt.ControlModifier); settle()
            var m = JSON.parse(called("mark_ranges")[0].substring(12))
            compare(m.kind + m.value + m.ranges.map(function(r) { return r.start + "-" + r.end }), "boldon1-3,0-1")
        }
        function test_copied_over_blocks() {
            top.setDoc(["one *", "two", "x = 1", "four"])
            top.blocks[1].kind = "bullet"; top.blocks[2].kind = "lang:py"; top.blocks[0].em = [0, 3]; top.publish()
            top.blocks.forEach(function(b) { top.push(b, 0, false) }); wait(150)
            top.editor("1").forceActiveFocus()
            sel().set({ obj: top.oid("1"), pos: 1 }, { obj: top.oid("4"), pos: 2 })
            keySequence(StandardKey.Copy)
            compare(view.item.fromClipboard(), "*ne* *\n\n- two\n\n```py\nx = 1\n```\n\nfo"); verify(sel().active)
            keySequence(StandardKey.Cut); settle(); compare(shown(), ["our"]); compare(shown(), top.texts())
            top.calls = []
            sel().set({ obj: top.oid("1"), pos: 0 }, { obj: top.oid("1"), pos: 0 })
            keySequence(StandardKey.Paste); settle(); compare(called("paste_markdown").length, 1)
        }
        function test_emacs_region_over_blocks() {
            startAt(["one", "two", "three"], "1", 1)
            ctl(Qt.Key_Space); ctl(Qt.Key_N); ctl(Qt.Key_E); compare(covers(), "1:1-3 2:0-3")
            ctl(Qt.Key_F); compare(covers(), "1:1-3 2:0-3 3:0-0"); ctl(Qt.Key_B)
            ctl(Qt.Key_W); settle(); compare(shown(), ["o", "three"]); where(1, 1)
            ctl(Qt.Key_Y); settle(); compare(called("paste_markdown").length, 1)
            startAt(["one", "two"], "1", 1)
            ctl(Qt.Key_Space); ctl(Qt.Key_N); verify(sel().active); ctl(Qt.Key_G); verify(!sel().active); compare(top.focused().n, "2")
        }
        function test_the_mouse_selects_over_blocks() {
            startAt(["one one", "two two", "three three"], "1", 0)
            var a = top.editor("1"), b = top.editor("3")
            var p = a.mapToItem(top, 1, a.height / 2), q = b.mapToItem(top, 30, b.height / 2)
            mousePress(top, p.x, p.y)
            for (var i = 1; i <= 8; i++) { mouseMove(top, p.x + (q.x - p.x) * i / 8, p.y + (q.y - p.y) * i / 8, 10, Qt.LeftButton); wait(5) }
            var c = covers(); verify(/^1:0-7 2:0-7 3:0-[2-6]$/.test(c), c)
            mouseRelease(top, q.x, q.y); wait(50); compare(covers(), c)
            compare(top.editor("2").selectedText, "two two")
            verify(findChild(win.item, "pageSelBar").visible)
            mouseClick(top, p.x, p.y); wait(50); verify(!sel().active); compare(top.editor("2").selectedText, ""); compare(top.focused().n, "1")
            mouseClick(top, q.x, q.y, Qt.LeftButton, Qt.ShiftModifier); wait(50); verify(/^1:0-7 2:0-7 3:0-/.test(covers()), covers())
        }
        function test_a_peer_writes_in_a_selection() {
            startAt(["one", "two", "three"], "1", 1)
            sel().set({ obj: top.oid("1"), pos: 1 }, { obj: top.oid("3"), pos: 2 })
            top.blocks[0].text = "Xone"; top.blocks[1].text = "twoZ"; top.publish(); wait(100)
            compare(covers(), "1:2-4 2:0-4 3:0-2"); compare(top.editor("2").selectedText, "twoZ"); compare(top.editor("1").selectedText, "ne")
            top.blocks.splice(1, 1); top.publish(); wait(100); compare(covers(), "1:2-4 3:0-2")
            top.blocks.splice(1, 1); top.publish(); wait(100); verify(!sel().active); where(1, 2)
        }
        function test_undo_without_a_caret() {
            startAt(["one"], "1", 3)
            typeStr("X"); settle()
            view.item.forceActiveFocus()
            keySequence(StandardKey.Undo); settle(); compare(shown(), ["one"]); where(1, 3)
        }
        function test_undo_in_the_title_is_the_pages() {
            startAt(["one"], "1", 3)
            focusTitleEnd(); typeStr("X")
            keySequence(StandardKey.Undo); wait(300)
            compare(called("canvas_rename").length, 1); verify(called("canvas_rename")[0].indexOf('"in_page":true') > 0)
            compare(called("undo"), ['undo {"redo":false,"canvas":false}'])
        }
        function test_search_in_the_page() {
            startAt(["one two", "Two", "x"], "1", 0)
            var bar = findChild(win.item, "seeker"), f = findChild(win.item, "seekField")
            ctl(Qt.Key_S); verify(bar.visible && f.activeFocus)
            typeStr("two"); compare(bar.at.i, 0); compare(bar.at.pos, 4)
            compare(view.item.maps.leafRegistry[top.oid("1")].matchRects.length, 1)
            ctl(Qt.Key_S); compare(bar.at.i, 1); ctl(Qt.Key_S); compare(bar.at.i, 0, "round again")
            ctl(Qt.Key_R); compare(bar.at.i, 1)
            keyClick(Qt.Key_Return); where(2, 0, "backwards, the caret is at the match's start")
            ctl(Qt.Key_S); typeStr("zz"); verify(bar.missing); ctl(Qt.Key_G); verify(!bar.visible); where(2, 0)
            keyClick(Qt.Key_F, Qt.ControlModifier); verify(bar.visible); keyClick(Qt.Key_Escape)
            verify(!bar.visible && !view.item.canvasOpen)
            compare(called("apply_block_edit").length, 0)
        }
        function test_open_block_reuses_an_empty_first_block() {
            top.setDoc(["", "x"]); wait(150)
            focusTitleEnd()
            keyClick(Qt.Key_Return); typeStr("hi")
            settle()
            compare(top.texts(), ["hi", "x"])
            compare(called("open_block").length, 0)
            compare(top.focused().n, "1")
        }
        function test_the_dag_view_reads_the_page_and_follows_edits() {
            top.setDoc(["ab", "c"]); wait(150)
            var v = view.item, dv = findChild(v, "dagView")
            verify(dv && !dv.visible)
            v.dagOpen = true
            tryVerify(function() { return dv.visible && dv.dag !== null }, 2000)
            compare(dv.dag.objects.length, 2)
            compare(dv.dag.nodes.length, 5)
            // Edges index by node: the second char pins the first.
            compare(dv.outEdges[2].length, 1)
            compare(dv.dag.edges[dv.outEdges[2][0]].to, 1)
            compare(dv.inEdges[1].length, 1)
            // Hit testing finds the op under a point, and nothing between ops.
            wait(50); dv.autoFit = false; dv.zoom = 1
            var p = dv.screenOf(1)
            compare(dv.hitTest(p.x, p.y), 1)
            compare(dv.hitTest(p.x + 15, p.y), -1)
            // A peer's edit re-reads (debounced).
            var before = called("page_dag").length
            top.blocks[1].text = "cde"; top.push(top.blocks[1], 1, false)
            tryVerify(function() { return dv.dag.nodes.length === 7 }, 3000)
            verify(called("page_dag").length > before)
            // Closing goes back to the page.
            dv.selected = 2
            compare(dv.dag.nodes[dv.selected].label, "b")
            v.dagOpen = false
            verify(!dv.visible)
        }

        function test_the_space_dag_opens_from_the_canvas_and_leads_to_pages() {
            top.setDoc(["ab"]); wait(150)
            var v = view.item, sd = findChild(v, "spaceDagView"), tool = findChild(win.item, "spaceDagTool")
            verify(!tool.visible)
            v.canvasOpen = true; wait(100)
            verify(tool.visible && !sd.visible)
            mouseClick(tool)
            tryVerify(function() { return sd.visible && sd.map !== null && sd.map.pages.length === 2 }, 2000)
            // Large enough on screen: the page's own graph is read, by its id.
            sd.flyTo(1)
            tryVerify(function() { return called("page_dag").some(function(c) { return c.indexOf('"p3"') > 0 }) }, 2000)
            // Esc goes back to the boards, not out of them.
            sd.forceActiveFocus(); keyClick(Qt.Key_Escape); wait(50)
            verify(!sd.visible && v.canvasOpen)
            v.spaceDagOpen = true; wait(50)
            sd.openPageDag("p3"); wait(100)
            verify(!v.canvasOpen && !v.spaceDagOpen && v.dagOpen)
            verify(called("open_page").some(function(c) { return c.indexOf('"p3"') > 0 }))
            v.dagOpen = false
        }

        function test_the_dag_view_zooms_about_the_pointer_and_pans() {
            top.setDoc(["ab", "c"]); wait(150)
            var v = view.item, dv = findChild(v, "dagView")
            v.dagOpen = true
            tryVerify(function() { return dv.visible && dv.dag !== null }, 2000)
            wait(50)
            // Zooming keeps the op under the pointer where it was.
            var p = dv.screenOf(1), z = dv.zoom
            dv.zoomBy(2, p.x, p.y)
            compare(dv.zoom, z * 2)
            var q = dv.screenOf(1)
            fuzzyCompare(q.x, p.x, 0.01); fuzzyCompare(q.y, p.y, 0.01)
            verify(!dv.autoFit)
            // Panning moves the drawing with the hand.
            dv.panBy(12, -7)
            q = dv.screenOf(1)
            fuzzyCompare(q.x, p.x + 12, 0.01); fuzzyCompare(q.y, p.y - 7, 0.01)
            // Dragging the empty background pans too, and selects nothing.
            dv.selected = -1
            var area = findChild(dv, "panArea"), before = dv.screenOf(1)
            mouseDrag(area, 5, 5, 30, 20)
            q = dv.screenOf(1)
            fuzzyCompare(q.x, before.x + 30, 1); fuzzyCompare(q.y, before.y + 20, 1)
            compare(dv.selected, -1)
            // Clicking an op still selects it.
            q = dv.screenOf(1)
            mouseClick(area, q.x, q.y)
            compare(dv.selected, 1)
            // The drawing can't be pushed off screen, and 0 fits it again.
            dv.panBy(100000, 100000)
            verify(dv.screenOf(1).x < area.width + dv.dag.width * dv.zoom)
            dv.forceActiveFocus(); keyClick(Qt.Key_0)
            verify(dv.autoFit)
            v.dagOpen = false
        }

        function test_the_dag_view_pinches_to_zoom_about_the_fingers() {
            top.setDoc(["ab", "c"]); wait(150)
            var v = view.item, dv = findChild(v, "dagView")
            v.dagOpen = true
            tryVerify(function() { return dv.visible && dv.dag !== null }, 2000)
            wait(50)
            var area = findChild(dv, "panArea"), z = dv.zoom
            var c = Qt.point(area.width / 2, area.height / 2)
            var t = touchEvent(area)
            t.press(0, area, c.x - 20, c.y).press(1, area, c.x + 20, c.y).commit()
            for (var i = 1; i <= 10; i++) {
                t.move(0, area, c.x - 20 - 4 * i, c.y).move(1, area, c.x + 20 + 4 * i, c.y).commit()
                wait(10)
            }
            t.release(0, area, c.x - 60, c.y).release(1, area, c.x + 60, c.y).commit()
            // Fingers 40 → 120 apart: zoomed well in (the drag threshold eats the first steps).
            verify(dv.zoom > z * 1.5, "zoom " + z + " → " + dv.zoom)
            verify(!dv.autoFit)
            v.dagOpen = false
        }

        function test_an_emptied_title_keeps_its_hint() {
            var t = top.title()
            t.forceActiveFocus(); t.selectAll()
            keyClick(Qt.Key_Backspace); keyClick("a"); wait(20); keyClick(Qt.Key_Backspace)
            wait(800)  // past the save and its answer
            compare(t.text, "")
            compare(t.placeholderText, "untitled")
            compare(backend.pageTitle, "")
            keyClick("b"); wait(500)
            compare(t.text, "b")
        }
        function test_open_block_failing_keeps_the_typing_in_the_title() {
            top.failTitleEnter = true
            top.setDoc(["body"]); wait(150)
            focusTitleEnd()
            keyClick(Qt.Key_Return); typeStr("!!")
            settle()
            compare(top.texts(), ["body"])
            compare(backend.pageTitle, "Home!!")
        }
        function test_type_enter_type_fast() {
            startAt([""], "1", 0)
            typeStr("hello"); keyClick(Qt.Key_Return); typeStr("world")
            settle()
            compare(top.texts(), ["hello", "world"])
            compare(top.focused().n, "2"); compare(top.focused().caret, 5)
        }
        function test_double_enter_during_split() {
            startAt([""], "1", 0)
            typeStr("a"); keyClick(Qt.Key_Return); keyClick(Qt.Key_Return); typeStr("b")
            settle()
            compare(top.texts(), ["a", "", "b"])
            compare(top.focused().n, "3")
        }
        function test_enter_mid_block() {
            startAt(["headtail"], "1", 4)
            wait(50)
            keyClick(Qt.Key_Return); settle()
            compare(top.texts(), ["head", "tail"])
            compare(top.focused().n, "2"); compare(top.focused().caret, 0)
        }
        function test_backspace_joins() {
            startAt(["ab", "cd"], "2", 0)
            keyClick(Qt.Key_Backspace); settle()
            compare(top.texts(), ["abcd"])
            compare(top.focused().n, "1"); compare(top.focused().caret, 2)
            typeStr("X"); settle()
            compare(top.texts(), ["abXcd"])
        }
        function test_hold_backspace_across_blocks() {
            startAt(["ab", "", "", "cd"], "4", 0)
            for (var i = 0; i < 4; i++) { keyClick(Qt.Key_Backspace); wait(10) }
            settle()
            compare(top.texts(), ["acd"])
            compare(top.focused().n, "1"); compare(top.focused().caret, 1)
        }
        // A key at the very moment the hub's answer comes; not a matter of how long that takes.
        // "turn n": n times round the event loop after the hub's layout was sent on its way.
        function pressAt(step, press) {
            var turns = step.indexOf("turn") === 0 ? Number(step.split(" ")[1]) : 0
            function after(n) { if (n === 0) press(); else Qt.callLater(after, n - 1) }
            top.midway = function(at) {
                if (at !== "layout") return
                top.midway = null
                after(turns)
            }
        }
        function test_keys_at_every_step_of_a_join_or_split_data() {
            return ["layout", "turn 1", "turn 2", "turn 3", "turn 4", "turn 6", "turn 9"].map(function(s) { return { tag: s } })
        }
        function test_keys_at_every_step_of_a_join_or_split(row) {
            startAt(["ab", "", "", "cd"], "4", 0)
            pressAt(row.tag, function() { for (var i = 0; i < 3; i++) keyClick(Qt.Key_Backspace) })
            keyClick(Qt.Key_Backspace); settle()
            verify(top.midway === null, "the moment came")
            compare(top.texts(), ["acd"])
            compare(top.focused().n, "1"); compare(top.focused().caret, 1)
            startAt(["ab", "cd"], "2", 0)
            pressAt(row.tag, function() { typeStr("XY") })
            keyClick(Qt.Key_Backspace); settle()
            compare(top.texts(), ["abXYcd"])
            startAt(["abcd"], "1", 2)
            pressAt(row.tag, function() { typeStr("XY"); keyClick(Qt.Key_Return); typeStr("Z") })
            keyClick(Qt.Key_Return); settle()
            compare(top.texts(), ["ab", "XY", "Zcd"])
            compare(top.focused().caret, 1)
        }
        function test_a_refused_split_keeps_what_was_typed() {
            startAt(["abyz"], "1", 2)
            top.refuseSplits = true
            keyClick(Qt.Key_Return); typeStr("cd"); keyClick(Qt.Key_Return); typeStr("e")
            compare(shown(), ["ab", "cd", "eyz"])
            settle(); settle()
            top.refuseSplits = false
            compare(top.texts(), ["ab\ncd\neyz"]); compare(shown(), top.texts())  // Enter as a line break
            compare(top.focused().n, "1")
            typeStr("!"); settle()
            compare(shown(), top.texts())
        }
        // A joined block that comes back (a peer moved it meanwhile) reads as the hub has it.
        function test_a_block_that_comes_back_after_a_join_is_read() {
            startAt(["ab", "cd", "ef"], "2", 0)
            var gone = top.blocks[1]
            keyClick(Qt.Key_Backspace); settle()
            compare(shown(), ["abcd", "ef"])
            gone.text = "back"; top.blocks.push(gone); top.publish(); wait(100)
            compare(shown(), ["abcd", "ef", "back"])
        }
        // The peer deletes the block being written in: the caret goes to the one in its place.
        function test_a_block_deleted_by_a_peer_leaves_the_caret_on_the_page() {
            startAt(["one", "two", "three"], "2", 1)
            top.blocks.splice(1, 1); top.publish(); wait(100)
            compare(top.focused().n, "3")
        }
        // The caret waits for its block, however long the layout takes to come.
        function test_a_block_that_comes_late_still_gets_the_keys() {
            startAt(["abcd"], "1", 2)
            top.lateLayout = 700
            keyClick(Qt.Key_Return); typeStr("XY")
            wait(500)
            typeStr("Z")
            wait(700)
            top.lateLayout = 0
            compare(top.texts(), ["ab", "XYZcd"])
            compare(top.focused().n, "2"); compare(top.focused().caret, 3)
        }
        function test_keys_in_the_gap_after_a_join_still_land() {
            // The join destroys the focused block; until the caret lands in
            // the joined one, focus sits on the document. A key there must
            // still reach the page.
            startAt(["ab", "cd"], "2", 0)
            var ed = view.item.Window.activeFocusItem
            keyClick(Qt.Key_Backspace)
            ed.focus = false  // as when the block goes away
            verify(view.item.Window.activeFocusItem !== ed)
            keyClick("X")
            settle()
            compare(top.texts(), ["abXcd"])
        }
        function test_held_backspace_under_slow_hub() {
            top.lat = 900  // slower than any fixed timeout would allow
            startAt(["ab", "", "", "cd"], "4", 0)
            for (var i = 0; i < 4; i++) { keyClick(Qt.Key_Backspace); wait(10) }
            wait(5000)
            compare(top.texts(), ["acd"])
        }
        function test_type_right_after_join() {
            startAt(["ab", "cd"], "2", 0)
            keyClick(Qt.Key_Backspace); typeStr("XY")
            settle()
            compare(top.texts(), ["abXYcd"])
            compare(top.focused().caret, 4)
        }
        function test_enter_then_backspace_fast() {
            startAt(["abc"], "1", 3)
            keyClick(Qt.Key_Return); keyClick(Qt.Key_Backspace); typeStr("d")
            settle()
            compare(top.texts(), ["abcd"])
        }
        function test_enter_type_backspace_in_buffer() {
            startAt(["x"], "1", 1)
            keyClick(Qt.Key_Return); typeStr("ab"); keyClick(Qt.Key_Backspace); typeStr("c")
            settle()
            compare(top.texts(), ["x", "ac"])
        }
        function test_backspace_on_first_block() {
            startAt(["a", "b"], "1", 0)
            keyClick(Qt.Key_Backspace); typeStr("c")
            settle()
            compare(top.texts(), ["ca", "b"], "it is quiet")
            startAt(["", "b"], "1", 0)
            keyClick(Qt.Key_Backspace); typeStr("a")
            settle()
            compare(top.texts(), ["ab"], "an empty one goes")
        }
        // What was only true once the hub had answered is true at once.
        function test_enter_and_backspace_show_at_once() {
            top.lat = 2000
            startAt(["abcd"], "1", 2)
            keyClick(Qt.Key_Return); compare(shown(), ["ab", "cd"])
            typeStr("X"); compare(shown(), ["ab", "Xcd"])
            keyClick(Qt.Key_Left); keyClick(Qt.Key_Backspace); compare(shown(), ["abXcd"])
            keyClick(Qt.Key_Backspace); compare(shown(), ["aXcd"])
            tryVerify(function() { return top.texts().join() === "aXcd" }, 12000)
        }
        function test_arrows_move_between_blocks() {
            startAt(["one", "two"], "1", 3)
            keyClick(Qt.Key_Down); compare(top.focused().n, "2")
            keyClick(Qt.Key_Up); compare(top.focused().n, "1")
            keyClick(Qt.Key_Right); compare(top.focused().n, "2"); compare(top.focused().caret, 0)
            keyClick(Qt.Key_Left); compare(top.focused().n, "1"); compare(top.focused().caret, 3)
        }
        // Held Down walks the whole page, long wrapped blocks included: every press
        // lands, none is lost while focus crosses a block boundary.
        function test_held_down_walks_every_block() {
            var longText = "word ".repeat(60)
            startAt(["a", longText, "b", longText, "c"], "1", 0)
            function walk(key, stop) {
                var seen = []
                for (var i = 0; i < 40 && !stop(); i++) {
                    keyClick(key)
                    var f = top.focused()
                    var n = f ? f.n : "title"
                    if (seen[seen.length - 1] !== n) seen.push(n)
                }
                return seen.join(",")
            }
            compare(walk(Qt.Key_Down, function() { var f = top.focused(); return f && f.n === "5" }), "2,3,4,5")
            compare(walk(Qt.Key_Up, function() { return top.title().activeFocus }), "4,3,2,1,title")
        }
        // The page follows the caret: walking down a page taller than the
        // window scrolls the last block into view.
        function test_the_page_follows_the_caret() {
            var many = []
            for (var i = 0; i < 60; i++) many.push("line " + i)
            startAt(many, "1", 0)
            var f = findChild(win.item, "docScroll").contentItem
            compare(f.contentY, 0)
            for (var k = 0; k < 59; k++) keyClick(Qt.Key_Down)
            compare(top.focused().n, "60")
            var ed = top.editor("60")
            var p = ed.mapToItem(f.contentItem, 0, ed.cursorRectangle.y)
            verify(p.y >= f.contentY && p.y + ed.cursorRectangle.height <= f.contentY + f.height,
                   "caret at " + p.y + " outside [" + f.contentY + ", " + (f.contentY + f.height) + "]")
        }
        // A paste is taken from where the shortcut put it, not from a minimal
        // diff: text that repeats its surroundings would come back trimmed.
        function test_a_paste_over_itself_sends_all_of_it() {
            startAt(["| A | B | | - | - |"], "1", 0)
            var ed = top.editor("1"), leaf = view.item.maps.leafRegistry[top.oid("1")]
            ed.select(0, ed.length)
            leaf.pasteArmed = true
            leaf.pasteAt = { start: 0, end: ed.length, len: ed.length }
            var md = "| A | B |\n| - | - |\n"
            // One change, as a real paste is; <br> reads back as a newline.
            ed.text = md.replace(/\|/g, "&#124;").replace(/\n/g, "<br>")
            wait(150)
            var p = called("paste_markdown")
            compare(p.length, 1)
            var a = JSON.parse(p[0].substring("paste_markdown ".length))
            compare(a.md, md)
            compare(a.pos, 0)
            compare(called("apply_block_edit").length, 1, "the replaced text is removed first")
        }
        // With Shift, up and down select on into the blocks beside, and to the page's ends with Cmd.
        function test_modified_arrows_select_over_blocks() {
            startAt(["one", "two", "three"], "2", 3)
            keySequence(StandardKey.SelectStartOfDocument); compare(covers(), "1:0-3 2:0-3")
            keyClick(Qt.Key_Escape); where(1, 0)
            startAt(["one", "two", "three"], "2", 0)
            keySequence(StandardKey.SelectEndOfDocument); compare(covers(), "2:0-3 3:0-5")
            keyClick(Qt.Key_Escape); where(3, 5)
            startAt(["one", "two", "three"], "2", 1)
            keyClick(Qt.Key_Left, Qt.ShiftModifier); compare(top.focused().n, "2"); verify(!sel().active)
        }
        function test_hashes_make_headings_of_three_levels() {
            startAt([""], "1", 0)
            typeStr("## Where"); settle()
            compare(top.texts(), ["## Where"])
            compare(top.editor("1").cursorPosition, 8)
            compare(view.item.maps.leafRegistry[top.oid("1")].headingLevel, 2)
        }
        function test_list_items_nest_with_tab() {
            startAt(["a"], "1", 1)
            var leaf = view.item.maps.leafRegistry[top.oid("1")]
            top.blocks[0].kind = "number:1@4"; top.publish(); settle()
            compare(leaf.listLevel, 1)
            keyClick(Qt.Key_Tab); settle()
            compare(leaf.blockKind, "number:2")
            keyClick(Qt.Key_Backtab); keyClick(Qt.Key_Backtab); settle()
            compare(top.texts(), ["a"])
            verify(leaf.listLevel < 2)
        }
        function test_another_page_opens_at_its_top() {
            var many = []; for (var i = 0; i < 80; i++) many.push("line " + i)
            startAt(many, "1", 0)
            var f = findChild(win.item, "docScroll").contentItem
            f.contentY = 600
            var was = backend.currentPage
            backend.currentPage = "another"; wait(50)
            compare(f.contentY, 0)
            backend.currentPage = was; wait(50)
        }
        function test_cmd_k_finds_a_document_by_its_letters() {
            startAt(["body"], "1", 2)
            var f = findChild(win.item, "finder"), list = findChild(win.item, "foundList")
            keyClick(Qt.Key_K, Qt.ControlModifier); wait(150)
            verify(f.opened)
            compare(f.found.length, 3)
            typeStr("poq")
            compare(f.found.map(function(x) { return x.row.obj }), ["p3"])
            compare(f.found[0].row.path, "Specs")
            keyClick(Qt.Key_Return); settle()
            verify(!f.opened)
            compare(called("open_page"), ['open_page {"page":"p3"}'])
        }
        function test_leaving_the_finder_gives_the_caret_back() {
            startAt(["body"], "1", 2)
            keyClick(Qt.Key_K, Qt.ControlModifier); wait(150)
            typeStr("qqq")
            compare(findChild(win.item, "finder").found.length, 0)
            keyClick(Qt.Key_Return); keyClick(Qt.Key_Escape); wait(150)
            typeStr("X"); settle()
            compare(top.texts(), ["boXdy"])
            compare(called("open_page"), [])
        }
        function test_a_page_link_is_found_the_same_way() {
            startAt([""], "1", 0)
            typeStr("/page link"); keyClick(Qt.Key_Return); wait(150)
            verify(findChild(win.item, "finder").opened)
            typeStr("quota"); keyClick(Qt.Key_Return); settle()
            compare(called("insert_page_link").length, 1)
            verify(called("insert_page_link")[0].indexOf('"p3"') > 0)
        }
        // Return on a selected image opens a paragraph below it.
        function test_return_on_an_image_writes_below_it() {
            top.setDoc(["intro", "\uFFFC"]); top.blocks[1].img = true; top.publish(); top.push(top.blocks[1], 0, true); wait(150)
            var leaf = view.item.maps.leafRegistry[top.oid("2")]
            verify(leaf.isImageBlock)
            // Focus arriving the generic way (the scope's remembered child is the
            // hidden editor) still ends on the image itself.
            top.editor("2").forceActiveFocus(); wait(50); top.calls = []
            tryVerify(function() { return view.item.Window.activeFocusItem === leaf }, 1000, "the image itself is selected")
            keyClick(Qt.Key_Return); wait(150)
            tryVerify(function() { return called("open_block").length === 1 }, 2000,
                      JSON.stringify(top.calls))
            tryVerify(function() { return top.texts().length === 3 }, 2000)
            compare(top.texts(), ["intro", "\uFFFC", ""])
            compare(top.focused().n, "3")
        }
        // A new comment takes the keyboard: keys typed right after asking for it
        // go to the thread, never over the commented text.
        function test_a_new_comment_takes_the_keyboard() {
            backend.comments = []
            startAt(["the convergence problem"], "1", 0)
            var ed = top.editor("1")
            ed.select(4, 15)
            keyClick(Qt.Key_M, Qt.ControlModifier)
            typeStr("why")        // before the hub has answered
            tryVerify(function() { var f = view.item.Window.activeFocusItem; return f && f.objectName === "replyField" }, 2000)
            typeStr("?")
            var f = view.item.Window.activeFocusItem
            compare(f.text, "why?")
            compare(top.texts(), ["the convergence problem"], "the document is untouched")
            compare(called("apply_block_edit").length, 0)
            backend.comments = []
        }
        // A peer's comment rebuilds the rail; a reply being typed survives it.
        function test_a_reply_draft_survives_a_peers_comment() {
            backend.comments = [{ tag: "a".padEnd(64, "0"), thread_obj: "a".padEnd(64, "0"), fragments: [], messages: [{ author: "ana", text: "first" }] }]
            startAt(["text"], "1", 0)
            wait(100)
            var field = findChild(win.item, "replyField")
            field.forceActiveFocus()
            typeStr("half a tho")
            backend.comments = backend.comments.concat([{ tag: "b".padEnd(64, "0"), thread_obj: "b".padEnd(64, "0"), fragments: [], messages: [{ author: "bo", text: "peer" }] }])
            wait(100)
            var f = view.item.Window.activeFocusItem
            verify(f && f.objectName === "replyField", "still replying")
            compare(f.text, "half a tho")
            typeStr("ught")
            compare(f.text, "half a thought")
            backend.comments = []
        }
        // Return sends a comment, and with shift begins a new line in it.
        function test_shift_return_is_a_new_line_in_a_comment() {
            backend.comments = [{ tag: "c".padEnd(64, "0"), thread_obj: "c".padEnd(64, "0"), fragments: [], messages: [{ author: "ana", text: "first" }] }]
            startAt(["text"], "1", 0)
            wait(100)
            var field = findChild(win.item, "replyField")
            field.forceActiveFocus()
            typeStr("one")
            keyClick(Qt.Key_Return, Qt.ShiftModifier)
            typeStr("two")
            compare(field.text, "one\ntwo")
            compare(called("reply_comment").length, 0)
            keyClick(Qt.Key_Return)
            tryVerify(function() { return called("reply_comment").length === 1 })
            verify(called("reply_comment")[0].indexOf('"text":"one\\ntwo"') > 0, called("reply_comment")[0])
            compare(field.text, "")
            backend.comments = []
        }
        // What was begun and not sent stays, and the button beside its block goes on with it.
        function test_a_comment_begun_is_kept() {
            startAt(["text"], "1", 0)
            var v = view.item, tag = "8".padEnd(64, "0")
            v.armCommentFocus()
            backend.comments = [{ tag: tag, thread_obj: tag, fragments: [{ obj: top.oid("1"), start: 0, end: 4, quote: "text" }], messages: [] }]
            tryVerify(function() { return v.newComment === tag })
            var f = null
            tryVerify(function() { f = findChild(win.item, "replyField"); return f && f.activeFocus })
            typeStr("half")
            keyClick(Qt.Key_Escape); wait(100)
            compare(v.newComment, ""); compare(v.unsent, [tag]); compare(v.threads.length, 1)
            compare(called("resolve_comment"), [])
            v.leafOf(top.oid("1")).comment(); wait(100)
            compare(called("add_comment"), [])
            f = findChild(win.item, "replyField"); verify(f.activeFocus); compare(f.text, "half")
            f.text = ""; keyClick(Qt.Key_Escape); settle()
            compare(v.unsent, []); compare(called("resolve_comment").length, 1)
            backend.comments = []
        }
        // The comments are drawn out by their edge, to half of the window, and a double click puts that back.
        function test_the_comments_are_drawn_out() {
            backend.comments = [{ tag: "7".padEnd(64, "0"), thread_obj: "7".padEnd(64, "0"), fragments: [], messages: [{ author: "ana", text: "first" }] }]
            startAt(["text"], "1", 0)
            if (view.item.commentsShut) view.item.askComments()
            var edge = findChild(win.item, "commentsEdge"), rail = edge.parent
            tryVerify(function() { return rail.visible && rail.width > 0 })
            var was = rail.width
            function pull(by) {
                mousePress(edge, 4, 300)
                for (var i = 1; i <= 5; i++) { var to = rail.mapToItem(win.item, 0, 0).x + by / 5; mouseMove(win.item, to + 4, 400); wait(20) }
                mouseRelease(win.item, rail.mapToItem(win.item, 0, 0).x + 4, 400); wait(50)
            }
            pull(-60)
            verify(Math.abs(rail.width - was - 60) < 3, was + " " + rail.width)
            pull(-2000)
            compare(rail.width, view.item.workspace.width / 2)
            pull(2000)
            compare(rail.width, 180)
            wait(500)
            mouseDoubleClickSequence(edge, 4, 300)
            tryCompare(rail, "width", was)
            backend.comments = []
        }
        // The first comment by somebody else takes no room from who writes; it is told above the page.
        function test_a_first_comment_waits_while_one_writes() {
            backend.comments = []
            startAt(["text"], "1", 0)
            wait(100)
            view.item.pageOpenedAt = 0
            view.item.openWere = []
            backend.comments = [{ tag: "e".padEnd(64, "0"), thread_obj: "e".padEnd(64, "0"), fragments: [], messages: [{ author: "bo", text: "peer" }] }]
            tryVerify(function() { return view.item.commentsShut })
            view.item.askComments()
            verify(!view.item.commentsShut)
            backend.comments = []
        }
        // One's own message can be written again, and is taken back when nothing is left of it.
        function test_own_comments_can_be_corrected() {
            var me = view.item.whole.handle, tag = "f".padEnd(64, "0")
            backend.comments = [{ tag: tag, thread_obj: tag, fragments: [],
                                  messages: [{ author: "bo", text: "hm", lead: "1" }, { author: me, text: "wrnog", lead: "2" }] }]
            startAt(["text"], "1", 0)
            if (view.item.commentsShut) view.item.askComments()
            wait(100)
            function all(name) { var out = []; (function walk(it) { if (it.objectName === name) out.push(it); for (var i = 0; i < it.children.length; i++) walk(it.children[i]) })(view.item); return out }
            var texts = all("commentText")
            compare(texts.map(function(t) { return t.getText(0, t.length) }), ["hm", "wrnog"])
            // Its words can be chosen, which does not go to the reply.
            mouseDoubleClickSequence(texts[0], 5, 8)
            compare(texts[0].selectedText, "hm"); verify(texts[0].activeFocus)
            mouseClick(texts[0], 5, 8)
            compare(texts[0].selectedText, "")
            mouseMove(texts[0], 5, 5); wait(50)
            verify(!all("rewordButton").some(function(b) { return b.visible }), "somebody else's stays as it is")
            mouseMove(texts[1], 5, 5); wait(50)
            mouseClick(all("rewordButton")[1])
            tryVerify(function() { return all("rewordField").length === 1 && all("rewordField")[0].activeFocus })
            compare(all("rewordField")[0].text, "wrnog")
            all("rewordField")[0].text = "wrong"
            keyClick(Qt.Key_Return)
            tryVerify(function() { return called("reply_comment").length === 1 })
            verify(called("reply_comment")[0].indexOf('"text":"wrong","instead":"2"') > 0, called("reply_comment")[0])
            backend.comments = []
        }
        // Each run of one person's messages is headed by their name; unsigned
        // (older) messages show bare.
        function test_comment_messages_show_their_authors() {
            backend.comments = [{ tag: "d".padEnd(64, "0"), thread_obj: "d".padEnd(64, "0"), fragments: [],
                                  messages: [{ author: "ana", text: "one" }, { author: "ana", text: "two" },
                                             { author: "bo", text: "three" }, { author: "", text: "old" }] }]
            startAt(["text"], "1", 0)
            wait(100)
            if (view.item.commentsShut) view.item.askComments()
            wait(100)
            var shown = []
            function walk(it) {
                if (it.objectName === "commentAuthor" && it.visible) shown.push(it.text)
                for (var i = 0; i < it.children.length; i++) walk(it.children[i])
            }
            walk(view.item)
            compare(shown, ["ana", "bo"])
            backend.comments = []
        }
        function test_dash_space_makes_bullet() {
            startAt([""], "1", 0)
            typeStr("- item"); settle()
            compare(top.blocks[0].kind, "bullet")
            compare(top.texts(), ["item"])
            var leaf = view.item.maps.leafRegistry[top.oid("1")]
            compare(leaf.blockKind, "bullet")
            top.blocks[0].kind = ""; top.publish(); wait(100)
            compare(leaf.blockKind, "")  // an absent kind is plain, not stale
        }
        function test_typing_under_slow_hub() {
            top.lat = 300
            startAt(["x"], "1", 1)
            typeStr(" quick brown fox")
            settle()
            compare(top.texts(), ["x quick brown fox"])
            var n = top.calls.filter(function(c) { return c.indexOf("apply_block_edit") === 0 }).length
            console.log("16 keys under 300ms latency →", n, "calls")
            verify(n <= 3)
            compare(top.editor("1").getText(0, 100), "x quick brown fox")
        }
        function marks() { return top.calls.filter(function(c) { return c.indexOf("mark_block_range") === 0 }).map(function(c) { var a = JSON.parse(c.substring(17)); return a.kind + ":" + a.start + "-" + a.end }) }
        function test_markdown_delimiters_mark_as_you_type() {
            var cases = [["**bold** x", "bold x", ["bold:2-6"]],
                         ["*it* x", "it x", ["italic:1-3"]],
                         ["_it_ x", "it x", ["italic:1-3"]],
                         ["`co` x", "co x", ["code:1-3"]],
                         ["$x^2$ y", "x^2 y", ["math:1-4"]],
                         ["snake_case_name", "snake_case_name", []],
                         ["a * b * c", "a * b * c", []],
                         ["$5 and $10", "$5 and $10", []],
                         ["**two words**", "two words", ["bold:2-11"]]]
            for (var i = 0; i < cases.length; i++) {
                startAt([""], "1", 0)
                typeStr(cases[i][0]); settle()
                compare(top.texts()[0], cases[i][1], cases[i][0])
                compare(marks(), cases[i][2], cases[i][0])
            }
        }
        function test_bold_shortcut() {
            startAt(["hello world"], "1", 0)
            var e = top.editor("1"); e.select(6, 11)
            keyClick(Qt.Key_B, Qt.ControlModifier); settle()
            verify(top.calls.some(function(c) { return c.indexOf("mark_block_range") === 0 && c.indexOf('"start":6') !== -1 }), JSON.stringify(top.calls))
        }
    
        // Typing right after an italic run: the editor would carry the italic
        // over, the hub doesn't; the face must end up as the hub's.
        function test_typing_after_a_mark_takes_the_hubs_face() {
            top.setDoc(["say oil now"]); top.blocks[0].em = [4, 7]
            top.push(top.blocks[0], 0, false); wait(150)
            var e = top.editor(1); e.forceActiveFocus(); e.cursorPosition = 7
            typeStr("X"); settle()
            compare(top.texts(), ["say oilX now"])
            verify(e.getFormattedText(4, 7).indexOf("italic") !== -1, "oil stays italic")
            verify(e.getFormattedText(7, 8).indexOf("italic") === -1, e.getFormattedText(7, 8))
        }
        // An equation is all of its block: what is typed after the one it starts with, and
        // what is written in its place.
        function test_an_equation_is_all_that_is_typed() {
            startAt([""], "1", 0)
            typeStr("/equation"); keyClick(Qt.Key_Return); settle()
            compare(top.texts(), ["a^2 + b^2 = c^2"])
            var l = view.item.maps.leafRegistry[top.oid("1")], e = top.editor("1")
            compare(e.length, 15, "shown")
            var want = "a^2 + b^2 = c^2"
            ;[0, 7, 1e6].forEach(function(at) {
                at = Math.min(at, want.length)
                e.forceActiveFocus(); e.cursorPosition = at
                typeStr("hello"); settle()
                want = want.substring(0, at) + "hello" + want.substring(at)
                compare(top.texts(), [want]); compare(l.eqTex, want)
                compare(e.cursorPosition, at + 5)
            })
            verify(Qt.colorEqual(e.color, view.item.th.math), "in one ink")
            verify(e.getFormattedText(0, e.length).indexOf("color:") < 0, e.getFormattedText(0, e.length))
            e.selectAll(); typeStr("x"); settle()
            compare(l.eqTex, "x")
            keyClick(Qt.Key_Backspace); settle()
            verify(l.isEquation, "an empty one is one still")
            keyClick(Qt.Key_Backspace); settle()
            verify(!l.isEquation); compare(top.blocks[0].kind, ""); compare(top.texts(), [""])
        }
        function test_dollars_make_an_equation_of_a_line_or_math_in_it() {
            startAt(["", "so "], "1", 0)
            typeStr("$$x^2$$"); settle()
            compare(top.blocks[0].kind, "equation"); compare(top.texts()[0], "x^2")
            var e = top.editor("2"); e.forceActiveFocus(); e.cursorPosition = 3
            typeStr("$$y$$"); settle()
            compare(top.blocks[1].kind, ""); compare(top.texts()[1], "so y")
            compare(JSON.parse(called("mark_block_range")[0].substring(17)).kind, "math")
        }
        // "/page link": the space is part of the command.
        function test_slash_query_with_a_space() {
            startAt([""], 1, 0)
            typeStr("/page link")
            var m = findChild(win.item, "slashMenu")
            verify(m.visible)
            compare(m.filtered.length, 1)
            compare(m.filtered[0].act, "pagelink")
            typeStr("zz")
            verify(!m.visible)
        }
        // A multi-line paste into the title keeps its first line as the title and
        // pastes the rest into the page, not 15 KB of title the hub refuses.
        function test_a_paste_into_the_title_fills_the_page() {
            startAt(["body"], "1", 0)
            var t = top.title()
            t.forceActiveFocus()
            t.selectAll()
            t.remove(0, t.length)
            t.insert(0, "Guide\n\n# Intro\n\nBody")
            settle()
            compare(called("canvas_rename"), ['canvas_rename {"node":"p1","title":"Guide","in_page":true}'])
            var p = called("paste_markdown")
            compare(p.length, 1)
            compare(JSON.parse(p[0].slice("paste_markdown ".length)).md, "# Intro\n\nBody")
            compare(t.text, "Guide")
        }
        // Titles clip to the contract's 1024 UTF-8 bytes, on a character boundary.
        function test_a_huge_title_is_clipped_to_fit() {
            startAt(["body"], "1", 0)
            var t = top.title()
            t.forceActiveFocus()
            t.selectAll()
            t.remove(0, t.length)
            t.insert(0, "é".repeat(600))
            settle()
            var r = called("canvas_rename")
            compare(r.length, 1)
            compare(JSON.parse(r[0].slice("canvas_rename ".length)).title, "é".repeat(512))
        }
        // A title longer than the column wraps instead of scrolling its start away.
        function test_a_long_title_wraps() {
            backend.pageTitle = "The Strait of Hormuz: a short history of a narrow and much fought-over waterway"
            var t = top.title()
            tryVerify(function() { return t.text === backend.pageTitle })
            verify(t.lineCount > 1, "lines " + t.lineCount)
            compare(called("canvas_rename").length, 0)
        }
    }
}
