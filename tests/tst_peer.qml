import QtQuick
import QtTest
// Editing text that a peer is changing. The mock hub keeps versions, as the
// real one does: a position counts in the version the view took, with the
// view's own edits since (nool_backend's chain, nool_module's seen.rs).
Item {
    id: top
    width: 1100; height: 800
    property int lat: 40
    property bool hold: false     // pushes wait (a busy hub)
    property var calls: []
    property var docs: ({})       // object -> [{ id, c }]
    property var kinds: ({})
    property var order: []        // the page's blocks
    property var versions: ({})
    property var chain: ({})
    property var applied: ({})
    property double lastRev: 100
    property int lastId: 0
    function oid(n) { return ("0b" + n + "f").padEnd(64, "0") }
    property var mine: ({})
    function els(t) { return t.split("").map(function(c) { return { id: ++top.lastId, c: c } }) }
    function text(n) { return docs[oid(n)].map(function(e) { return e.c }).join("") }
    function revOf(obj) {
        var ids = docs[obj].map(function(e) { return e.id }).join()
        for (var r in versions)
            if (versions[r].obj === obj && versions[r].ids === ids) return Number(r)
        versions[++lastRev] = { obj: obj, els: docs[obj].slice(), ids: ids }
        return lastRev
    }
    function base(a) {
        var ch = chain[a.object]
        return ch && ch.took === a.base ? ch.now : a.base
    }
    // The edit as its author saw it, onto the text as it is.
    function edit(obj, rev, pos, removed, inserted) {
        var seen = versions[rev].els
        var gone = seen.slice(pos, pos + removed).map(function(e) { return e.id })
        var left = pos > 0 ? seen[pos - 1].id : 0
        var add = els(inserted)
        var now = docs[obj], at = 0
        for (var i = 0; i < now.length; i++) if (now[i].id === left) at = i + 1
        now = now.slice(0, at).concat(add, now.slice(at))
        docs[obj] = now.filter(function(e) { return gone.indexOf(e.id) < 0 })
        var after = seen.slice(0, pos).concat(add, seen.slice(pos + removed))
        versions[++lastRev] = { obj: obj, els: after, ids: after.map(function(e) { return e.id }).join() }
        return lastRev
    }
    function peer(n, pos, removed, inserted) {
        edit(oid(n), revOf(oid(n)), pos, removed, inserted)
        push(n)
    }
    function embeds(n) {
        if (n !== 9) return []
        return [{ kind: "table", idx: 0, payload: oid(90), rows: [[7, 8].map(function(c) {
            return { obj: oid(c), text: text(c), rev: revOf(oid(c)), seq: applied[oid(c)] || 0 }
        })] }]
    }
    function push(n) {
        if (hold) return
        if (n === 7 || n === 8) n = 9  // a cell's text rides its block's push
        var o = oid(n)
        backend.blockUpdated({ object: o, text: text(n), rev: revOf(o), spans: [{ text: text(n), marks: [] }],
                               embeds: embeds(n), forced: false, seq: applied[o] || 0 })
    }
    function show(blocks) {
        docs = {}; versions = {}; chain = {}
        order = Object.keys(blocks).map(Number)
        order.forEach(function(n) { docs[oid(n)] = els(blocks[n]) })
        docs[oid(7)] = els("cell"); docs[oid(8)] = els("other")
        layout()
        order.forEach(push)
    }
    function layout() {
        backend.nodes = order.map(function(n) {
            return { t: "leaf", origin: oid("a" + n), obj: oid(n), atom: "a", parent_origin: "", parent_obj: "", depth: 1,
                     conflicted: false, num: 0, text: text(n), rev: revOf(oid(n)),
                     spans: [{ text: text(n), marks: [] }], embeds: embeds(n) }
        })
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
                var r = p.fx ? p.fx() : {}
                t.destroy()
                if (ok) ok(r || {})
            })
            t.start()
        }
        function request(i, params, cb) { cb({ ok: false }) }
        function streamUpload() {}
    }
    ListModel { id: pagesModel
        ListElement { obj: "p1"; title: "Home"; depth: 0; orphan: false; conflicted: false }
        ListElement { obj: "p2"; title: "Specs"; depth: 0; orphan: false; conflicted: false } }
    QtObject {
        id: backend
        property string hubStatus: "online"
        property string spaceId: "demo"
        property string currentPage: "p1"
        property string pageTitle: "Home"
        property string statusMessage: "Online"
        property bool offline: false
        property bool readOnly: false
        property var comments: []
        property var presence: []
        property var titleConflict: []
        property var recentSpaces: []
        readonly property var layout: ({ nodes: nodes, seq: seq })
        property double seq: 0
        property var nodes: []
        signal blockUpdated(var ev)
        signal focusBlock(var ev)
        signal focusTitle(var ev)
        signal error(var ev)
        function rec(m, a, fx) { top.calls.push([m, a]); return { fx: fx } }
        function start(a) { return rec("start", a) }
        function set_handle(a) { return {} }
        function announce_presence(a) { return {} }
        function apply_block_edit(a) {
            return rec("apply_block_edit", a, function() {
                var from = top.lastId, now = top.edit(a.object, top.base(a), a.pos, a.removed, a.inserted)
                for (var i = from + 1; i <= top.lastId; i++) top.mine[i] = true
                top.chain[a.object] = { took: a.base, now: now }
                top.applied[a.object] = a.seq
                top.push(Number(a.object.substring(2, a.object.indexOf("f", 2))))
            })
        }
        function mark_block_range(a) { return rec("mark_block_range", a) }
        function set_block_kind(a) { return rec("set_block_kind", a, function() { top.done(a) }) }
        function insert_block_after(a) { return rec("insert_block_after", a) }
        function split_block(a) { return rec("split_block", a, function() { top.done(a) }) }
        function join_block(a) {
            return rec("join_block", a, function() {
                top.docs[a.into] = top.docs[a.into].concat(top.docs[a.object])
                top.order = top.order.filter(function(n) { return top.oid(n) !== a.object })
                top.applied[a.into] = a.seq; top.done(a); top.layout(); top.order.forEach(top.push)
            })
        }
        // Which element is which is all the hub goes by, here as there (moved.rs): what was typed here
        // where the text was that went goes after it.
        function follow_caret(a) {
            return rec("follow_caret", a, function() {
                var rev = top.base(a), seen = (top.versions[rev] || { els: [] }).els, here = top.docs[a.object]
                function on(e) { for (var o in top.docs) if (top.docs[o].indexOf(e) >= 0) return { object: o, at: top.docs[o].indexOf(e) } }
                var late = [], to = null, stays = { now: rev, rev: here ? top.revOf(a.object) : 0, caret: 0 }
                // After the nearest to its left that is still here, in the text as it is by now.
                for (var j = here ? a.caret - 1 : -1; j >= 0 && !stays.caret; j--) stays.caret = here.indexOf(seen[j]) + 1
                for (var i = a.caret - 1; i >= 0 && !to; i--) {
                    var at = on(seen[i])
                    if (at && at.object === a.object && top.mine[seen[i].id]) late.unshift(seen[i])
                    else if (at && at.object === a.object) return stays
                    else if (at) to = { object: at.object, at: at.at + 1 }
                }
                if (!to && !top.order.some(function(n) { return top.oid(n) === a.object }) && seen[a.caret]) to = on(seen[a.caret])
                if (!to) return stays
                function typed(e) { return !!e && !!top.mine[e.id] && seen.indexOf(e) < 0 }
                while (typed(top.docs[to.object][to.at])) to.at++
                var left = seen.slice(0, a.caret).filter(function(e) { return here.indexOf(e) >= 0 }).pop()
                for (var n = left ? here.indexOf(left) + 1 : 0; typed(here[n]); n++) late.push(here[n])
                top.docs[a.object] = here.filter(function(e) { return late.indexOf(e) < 0 })
                top.docs[to.object] = top.docs[to.object].slice(0, to.at).concat(late, top.docs[to.object].slice(to.at))
                if (late.length) top.order.forEach(top.push)
                return { now: rev, object: to.object, caret: to.at + late.length }
            })
        }
        function open_block(a) { return rec("open_block", a) }
        function open_page(a) {
            return rec("open_page", a, function() { backend.currentPage = a.page; backend.pageTitle = a.page === "p2" ? "Specs" : "Home" })
        }
        function canvas_rename(a) { return rec("canvas_rename", a, function() { if (a.node === backend.currentPage) backend.pageTitle = a.title }) }
        function resolve_comment(a) {
            return rec("resolve_comment", a, function() { backend.comments = backend.comments.filter(function(c) { return c.tag !== a.tag }) })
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
    function all(it, pred, out) {
        if (pred(it)) out.push(it)
        for (var i = 0; i < it.children.length; i++) all(it.children[i], pred, out)
        return out
    }
    function leaf(n) { return view.item.maps.leafRegistry[oid(n)] }
    // Answered, and nothing came of it.
    function done(a) { applied[a.object] = a.seq; backend.seq = a.seq }
    function editor(n) { return findBy(leaf(n), function(it) { return it.textFormat !== undefined && typeof it.getText === "function" }) }

    TestCase {
        name: "peer"
        when: windowShown
        function init() {
            top.lat = 40; top.hold = false
            backend.comments = []; backend.currentPage = "p1"; backend.pageTitle = "Home"
        }
        function settle() { wait(top.lat * 6 + 200) }
        function called(m) { return top.calls.filter(function(c) { return c[0] === m }).map(function(c) { return c[1] }) }
        function start(blocks, n, caret) {
            top.show(blocks); wait(150)
            var e = top.editor(n); e.forceActiveFocus(); e.cursorPosition = caret
            top.findBy(win.item, function(it) { return it.strayed !== undefined }).strayed = null   // of the last test's texts
            top.calls = []
            return e
        }
        function typeStr(s, gap) { for (var i = 0; i < s.length; i++) { keyClick(s[i]); if (gap) wait(gap) } }

        // Every key landed inside the word: "PPP aSRlphaXYZWVUT".
        function test_typing_while_a_peer_types_stays_in_place() {
            top.lat = 100
            var e = start({ 1: "alpha" }, 1, 5)
            typeStr("X"); wait(30)
            top.peer(1, 0, 0, "PPP ")
            typeStr("YZWVUTSR", 40)
            settle(); settle()
            compare(top.text(1), "PPP alphaXYZWVUTSR")
            compare(top.leaf(1).plainText(), "PPP alphaXYZWVUTSR")
            compare(e.cursorPosition, 18)
        }
        // The peer's text has not even been pushed yet.
        function test_a_selection_deleted_behind_the_hub_takes_what_was_selected() {
            var e = start({ 1: "keep drop keep" }, 1, 0)
            e.select(5, 10)
            top.hold = true
            top.peer(1, 0, 0, "PEER ")
            keyClick(Qt.Key_Backspace); settle()
            compare(top.text(1), "PEER keep keep")
            keyClick(Qt.Key_Backspace); settle()  // and on from there
            compare(top.text(1), "PEER keepkeep")
            top.hold = false; top.push(1); wait(50)
            compare(top.leaf(1).plainText(), "PEER keepkeep")
            compare(e.cursorPosition, 9)
        }
        function test_a_selection_moves_with_its_text() {
            var e = start({ 1: "keep drop" }, 1, 0)
            e.select(5, 9)
            top.peer(1, 0, 0, "PEER "); wait(50)
            compare(e.selectedText, "drop")
            keyClick(Qt.Key_Backspace); settle()
            compare(top.text(1), "PEER keep ")
        }
        function test_a_mark_goes_on_the_version_it_was_made_on() {
            var e = start({ 1: "bold" }, 1, 0)
            var rev = top.revOf(top.oid(1))
            top.hold = true
            top.peer(1, 0, 0, "PEER ")
            e.select(0, 4); top.leaf(1).toggleMark("bold"); settle()
            var m = called("mark_block_range")
            compare(m.length, 1)
            compare([m[0].start, m[0].end, m[0].base], [0, 4, rev])
        }
        function test_the_slash_menu_follows_its_text() {
            start({ 1: "hello " }, 1, 6)
            typeStr("/bul"); settle()
            top.peer(1, 0, 0, "PEER "); wait(50)
            var m = findChild(win.item, "slashMenu")
            verify(m.visible)
            keyClick(Qt.Key_Return); settle()
            compare(top.text(1), "PEER hello ")
        }
        // Where the hub says the caret stands it counts in its text, which may be further than the one shown.
        function test_the_caret_stays_by_its_letters_while_a_peer_types_before_it() {
            var e = start({ 1: "soft. fast." }, 1, 11)
            top.lat = 40
            top.peer(1, 5, 0, " A"); wait(10);
            top.edit(top.oid(1), top.revOf(top.oid(1)), 7, 0, "BCDE")   // told only later
            wait(100)
            compare([e.cursorPosition, e.length], [13, 13])
            e.cursorPosition = 8; top.peer(1, 0, 0, "x"); wait(10)
            top.edit(top.oid(1), top.revOf(top.oid(1)), 1, 0, "yz"); wait(100)
            typeStr("Q"); settle()
            compare(top.text(1), "xyzsoft. ABCDE Qfast.")
            compare(e.getText(0, e.cursorPosition), "xyzsoft. ABCDE Q")
        }
        // What a peer splits off or joins comes as a push for each text and one for the blocks.
        function split(n, at, into, textFirst) {
            var tail = top.docs[top.oid(n)].slice(at)
            top.docs[top.oid(n)] = top.docs[top.oid(n)].slice(0, at); top.docs[top.oid(into)] = tail
            top.order.splice(top.order.indexOf(n) + 1, 0, into)
            if (textFirst) { top.push(n); wait(30); top.layout(); top.push(into) }
            else { top.layout(); wait(30); top.push(n); top.push(into) }
            wait(50)
        }
        function join(n, into, textFirst) {
            top.docs[top.oid(into)] = top.docs[top.oid(into)].concat(top.docs[top.oid(n)])
            top.order.splice(top.order.indexOf(n), 1)
            if (textFirst) { top.push(into); wait(30); top.layout() } else { top.layout(); wait(30); top.push(into) }
            wait(50)
        }
        function test_the_caret_goes_with_text_a_peer_splits_off_data() {
            return [{ tag: "text first", first: true, lat: 40 }, { tag: "blocks first", first: false, lat: 40 },
                    { tag: "the answer before the block", first: true, lat: 5 }]
        }
        function test_the_caret_goes_with_text_a_peer_splits_off(d) {
            start({ 1: "one two", 2: "two more" }, 1, 7)
            typeStr("X"); settle()
            top.lat = d.lat
            split(1, 4, 3, d.first); settle()
            typeStr("YZ"); settle()
            compare([top.text(1), top.text(3), top.text(2)], ["one ", "twoXYZ", "two more"])
            compare(top.editor(3).cursorPosition, 6)
        }
        // While one types on, what a peer does is only seen at the next rest: what was typed since
        // goes along.
        function test_what_was_typed_since_goes_along_with_a_split() {
            start({ 1: "one two", 2: "two more" }, 1, 7)
            top.hold = true
            var two = top.docs[top.oid(1)].slice(4)
            typeStr("XYZ"); settle()
            top.docs[top.oid(1)] = top.docs[top.oid(1)].filter(function(e) { return two.indexOf(e) < 0 }); top.docs[top.oid(3)] = two
            top.order = [1, 3, 2]; top.hold = false; top.layout(); top.push(3); top.push(1); settle()
            typeStr("W"); settle()
            compare([top.text(1), top.text(3), top.text(2)], ["one ", "twoXYZW", "two more"])
            compare([1, 3, 2].map(function(n) { return top.leaf(n).plainText() }), ["one ", "twoXYZW", "two more"])
        }
        function test_what_was_typed_since_goes_along_with_a_join() {
            start({ 1: "one ", 2: "two", 3: "three" }, 2, 3)
            top.hold = true
            var two = top.docs[top.oid(2)].slice()
            typeStr("XYZ"); settle()
            top.docs[top.oid(1)] = top.docs[top.oid(1)].concat(two)
            top.docs[top.oid(2)] = top.docs[top.oid(2)].filter(function(e) { return two.indexOf(e) < 0 })
            top.hold = false; top.push(1); top.push(2); settle()
            typeStr("W"); settle()
            compare([top.text(1), top.text(2), top.text(3)], ["one twoXYZW", "", "three"])
            compare(called("join_block").length, 0)
        }
        // Not taken for a join, though a peer has just written the very text at the end of the
        // block above.
        function test_the_caret_stays_when_a_peer_deletes_the_start() {
            start({ 1: "one ", 2: "two more" }, 2, 8)
            top.peer(1, 4, 0, "two"); top.peer(2, 0, 3, ""); settle()
            compare(top.calls.filter(function(c) { return c[0] !== "follow_caret" }).length, 0)
            typeStr("X"); settle()
            compare([top.text(1), top.text(2)], ["one two", " moreX"])
        }
        function test_the_caret_stays_with_the_half_it_is_in() {
            start({ 1: "one two" }, 1, 2)
            split(1, 4, 3, true); settle()
            typeStr("X"); settle()
            compare([top.text(1), top.text(3)], ["onXe ", "two"])
        }
        // Not taken for a split, though a new block below begins with the very text.
        function test_the_caret_stays_when_a_peer_deletes_the_end() {
            start({ 1: "one two" }, 1, 7)
            top.docs[top.oid(3)] = top.els("two"); top.order = [1, 3]; top.layout(); top.push(3)
            top.peer(1, 4, 3, ""); settle()
            typeStr("X"); settle()
            compare([top.text(1), top.text(3)], ["one X", "two"])
        }
        function test_the_caret_goes_with_text_a_peer_joins_data() {
            return [{ tag: "text first", first: true, caret: 2 }, { tag: "blocks first", first: false, caret: 2 },
                    { tag: "at its start", first: true, caret: 0 }]
        }
        function test_the_caret_goes_with_text_a_peer_joins(d) {
            start({ 1: "one ", 2: "two", 3: "three" }, 2, d.caret)
            join(2, 1, d.first); settle()
            compare(top.calls.filter(function(c) { return c[0] !== "follow_caret" }).length, 0)
            typeStr("X"); settle()
            compare([top.text(1), top.text(3)], [d.caret ? "one twXo" : "one Xtwo", "three"])
        }
        // Emptied and gone in two steps, as a peer's join is.
        function test_a_caret_in_an_emptied_block_goes_when_the_block_does() {
            start({ 1: "one ", 2: "two", 3: "three" }, 2, 2)
            top.docs[top.oid(1)] = top.docs[top.oid(1)].concat(top.docs[top.oid(2)]); top.docs[top.oid(2)] = []
            top.hold = true; top.layout(); top.hold = false
            top.push(2); wait(5); top.order = [1, 3]; top.layout(); wait(5); top.push(1); settle()
            typeStr("X"); settle()
            compare([top.text(1), top.text(3)], ["one twXo", "three"])
        }
        // Whoever goes elsewhere before the answer comes stays there; who types on is taken along.
        function test_the_caret_is_left_alone_once_it_is_moved_data() { return [{ tag: "moved", key: Qt.Key_Left }, { tag: "typed", key: Qt.Key_X }] }
        function test_the_caret_is_left_alone_once_it_is_moved(d) {
            var e = start({ 1: "one two" }, 1, 7)
            top.lat = 150
            split(1, 4, 3, true)
            compare(called("follow_caret").length, 1)
            keyClick(d.key); settle(); settle()
            if (d.key !== Qt.Key_X) verify(e.activeFocus)
            compare([top.text(1), top.text(3)], ["one ", d.key === Qt.Key_X ? "twox" : "two"])
        }
        // One who may only read has a caret too, and changes nothing.
        function test_a_readers_caret_goes_along() {
            backend.readOnly = true
            start({ 1: "one ", 2: "two" }, 2, 2)
            join(2, 1, true); settle()
            var e = top.editor(1), at = [e.activeFocus, e.cursorPosition]
            backend.readOnly = false
            compare(top.calls.filter(function(c) { return c[0] !== "follow_caret" }).length, 0)
            compare(top.text(1), "one two")
            compare(at, [true, 6])
        }
        // Walking up into a block left a caret "still to come": the next peer
        // edit threw the caret to the end.
        function test_walking_into_a_block_leaves_no_caret_behind() {
            start({ 1: "one", 2: "two" }, 2, 0)
            keyClick(Qt.Key_Left)
            var e = top.editor(1)
            verify(e.activeFocus)
            compare(e.cursorPosition, 3)
            e.cursorPosition = 1
            top.peer(1, 3, 0, " more"); wait(50)
            compare(e.cursorPosition, 1)
        }
        function cell(n) { return top.findBy(win.item, function(it) { return it.cell !== undefined && it.cell && it.cell.obj === top.oid(n) }) }
        function test_a_table_cell_being_edited_takes_a_peers_text() {
            top.show({ 9: "\uFFFC" }); wait(200)
            var c = cell(7)
            verify(c); compare(c.text, "cell")
            c.forceActiveFocus(); c.cursorPosition = 4
            top.peer(7, 0, 0, "a "); wait(50)
            compare(c.text, "a cell"); compare(c.cursorPosition, 6)
            // Typed before the peer's next edit shows, sent after it.
            typeStr("s")
            top.peer(7, 0, 1, "the"); wait(600)
            compare(top.text(7), "the cells"); compare(c.text, "the cells"); compare(c.cursorPosition, 9)
            typeStr("!"); wait(600)
            compare(top.text(7), "the cells!")
            compare(cell(8).text, "other")
        }
        function test_a_title_goes_to_the_page_it_was_typed_on() {
            top.show({ 1: "a" }); wait(100)
            var t = top.findBy(win.item, function(it) { return it.backendTitle !== undefined })
            t.forceActiveFocus(); t.cursorPosition = t.length; top.calls = []
            typeStr("!!")
            var was = view.item.sidebarOpen
            view.item.sidebarOpen = true; wait(100)
            mouseClick(top.findBy(win.item, function(it) { return it.pageObj === "p2" }), 60, 15)
            wait(900)
            view.item.sidebarOpen = was
            compare(called("canvas_rename").map(function(a) { return a.node + ":" + a.title }), ["p1:Home!!"])
            compare(backend.currentPage, "p2"); compare(t.text, "Specs")
        }
        // What is typed where there is no caret does not come out on another page.
        function test_letters_without_a_caret_stay_out_of_other_pages() {
            top.show({ 1: "a" }); wait(100)
            view.item.leaveWriting()
            verify(view.item.typeAhead({ text: "s", key: Qt.Key_S, modifiers: 0 }))
            wait(50); compare(view.item.ahead, "s")
            backend.currentPage = "p2"; wait(300)
            compare(view.item.ahead, "")
            view.item.leaveWriting(); view.item.typeAhead({ text: "s", key: Qt.Key_S, modifiers: 0 })
            tryCompare(view.item, "ahead", "", 2500)
        }
        function test_the_keypads_enter_is_enter() {
            start({ 1: "headtail" }, 1, 4)
            keyClick(Qt.Key_Enter); wait(700)  // past the split's own wait for keys
            compare(called("split_block").length, 1)
            compare(called("split_block")[0].caret, 4)
        }
        function test_comments_resolved_quickly_all_go() {
            top.show({ 1: "t" })
            backend.comments = ["a", "b", "c"].map(function(x) {
                return { tag: x.padEnd(64, "0"), thread_obj: "x", fragments: [], messages: [{ author: "ana", text: x }] }
            })
            wait(200); top.calls = []
            var b = top.all(view.item, function(it) { return it.objectName === "resolveButton" }, [])
            compare(b.length, 3)
            mouseClick(b[0]); wait(250); mouseClick(b[1]); wait(2000)
            compare(called("resolve_comment").length, 2)
            compare(backend.comments.length, 1)
        }
        function test_resolved_comments_are_reached_past_an_open_one() {
            top.show({ 1: "t" })
            backend.comments = ["a", "b"].map(function(x) {
                return { tag: x.padEnd(64, "0"), thread_obj: "x", fragments: [], resolved: x === "b", messages: [{ author: "ana", text: x }] }
            })
            wait(200)
            compare(view.item.threads.length, 1)
            var more = top.all(view.item, function(it) { return it.objectName === "resolvedToo" }, [])[0]
            compare(more.text, "1 resolved"); mouseClick(more)
            tryCompare(view.item.threads, "length", 2)
            mouseClick(more); compare(view.item.threads.length, 1)
        }
        function test_peer_text_is_never_markup() {
            top.show({ 1: "t" })
            backend.comments = [{ tag: "a".padEnd(64, "0"), thread_obj: "x", fragments: [],
                                  messages: [{ author: "<b>e</b>", text: "<img src='http://127.0.0.1/x.png'>" }] }]
            wait(200)
            var bad = top.all(view.item, function(it) {
                return typeof it.text === "string" && /<(b|img)/.test(it.text) && it.textFormat === Text.AutoText
            }, [])
            compare(bad.length, 0)
        }
        // A restarted backend counts none of the edits sent before it.
        function test_a_restarted_backend_is_listened_to() {
            start({ 1: "abc" }, 1, 3)
            typeStr("d"); settle()
            logos.viewModuleReadyChanged("nool_backend", false)
            logos.viewModuleReadyChanged("nool_backend", true); wait(100)
            top.applied = ({}); top.chain = ({})
            top.peer(1, 0, 0, "peer "); wait(100)
            compare(top.leaf(1).plainText(), "peer abcd")
        }
    }
}
