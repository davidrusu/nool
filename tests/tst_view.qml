import QtQuick
import QtTest
import "../src/qml/Maps.js" as Maps
import "../src/qml/Emacs.js" as Emacs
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
    // `kids` in a column beside a block.
    function column(s, kids) {
        var col = cont("7" + s, kids.map(function(k) { return leaf(k.obj.slice(2, 4), k.text, 3) }))
        col.depth = 2
        return [cont("8" + s, [col, leaf("99", "beside", 2)])]
    }
    QtObject {
        id: backend
        property string hubStatus: "online"
        property string spaceId: "demo"
        property string currentPage: "p1"
        property string pageTitle: "Home"
        property string statusMessage: "Online"
        property bool offline: false
        property bool readOnly: false
        property int asking: 0
        property string shownVersion: ""
        property var trashed: ({ on: false, author: "", at_ms: 0 })
        property var deleted: []
        function trash(a) { rec("trash", a); return { result: { pages: deleted } } }
        function put_back(a) { return rec("put_back", a) }
        function open_page(a) { return rec("open_page", a) }
        signal canvasChanged(var ev)
        property var review: ({ draft: true, commits: 0 })
        property var changes: []
        property var list: ({ me: "aa".repeat(32), guarded: false, role: "", members: [] })
        function people(a) { return { result: list } }
        function guard_space(a) { return rec("guard_space", a) }
        function connect_chain(a) { return rec("connect_chain", a) }
        function join_space(a) { return rec("join_space", a) }
        function set_member(a) { return rec("set_member", a) }
        function remove_member(a) { return rec("remove_member", a) }
        function ask_to_edit(a) { return rec("ask_to_edit", a) }
        function dismiss_asker(a) { return rec("dismiss_asker", a) }
        function page_changes(a) { rec("page_changes", a); return { result: { changes: changes } } }
        function page_commits(a) { rec("page_commits", a); return { result: { commits: review.committed ? [review.committed] : [] } } }
        function commit_page(a) { return rec("commit_page", a) }
        function mark_ready(a) { return rec("mark_ready", a) }
        function withdraw_ready(a) { return rec("withdraw_ready", a) }
        function show_version(a) { return rec("show_version", a) }
        property var comments: []
        property var presence: []
        property var titleConflict: []
        property var recentSpaces: []
        readonly property var layout: ({ nodes: nodes, seq: seq })
        property double seq: 0
        property var nodes: [top.leaf("1", "alpha"), top.leaf("2", "beta"), top.leaf("3", "gamma")]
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

        function named(n) { return top.findBy(view.item, function(it) { return it.objectName === n }) }

        // Where the caret is goes out when it will.
        function done() { return top.calls.filter(function(c) { return c.indexOf("announce_presence") !== 0 }) }
        function test_an_admin_keeps_the_list_of_editors() {
            reset([top.leaf("1", "alpha")])
            var panel = findChild(view.item, "peoplePanel"), me = "aa".repeat(32), bob = "bb".repeat(32)
            var all = function(n) { return top.findBy(panel.contentItem, function(it) { return it.objectName === n && it.visible }) }
            var title = function() { return all("peopleTitle").text }
            panel.ask()
            tryCompare(panel, "opened", true)
            tryVerify(function() { return title() === "Anyone can edit" })
            verify(!all("addMember"))
            mouseClick(all("guardButton"))
            tryVerify(function() { return top.calls.indexOf('guard_space {"guarded":true}') >= 0 })

            backend.list = { me: me, guarded: true, role: "admin", members: [
                { key: me, name: "ann", role: "admin" }, { key: "cc".repeat(32), name: "<b>eve</b>", role: "editor" }] }
            panel.read()
            tryVerify(function() { return title() === "Only the people listed can edit" && all("addMember") })
            top.calls = []
            wait(50)  // the rows find their places
            // Not a key, no name, one there already: said, and nothing sent.
            all("newKey").text = "hello"; mouseClick(all("addMember"))
            verify(panel.problem.indexOf("not a key") > 0)
            all("newKey").text = " BB".repeat(32); mouseClick(all("addMember"))
            verify(panel.problem.indexOf("name") > 0)
            all("newKey").text = me; all("newName").text = "x"; mouseClick(all("addMember"))
            verify(panel.problem.indexOf("already, as ann") > 0)
            compare(top.calls, [])
            // Pasted with spaces and in capitals it is still that key.
            all("newKey").text = " BB".repeat(32); all("newName").text = "bob"; mouseClick(all("addMember"))
            tryVerify(function() { return top.calls.indexOf('set_member {"member":{"key":"' + bob + '","name":"bob","role":"editor"}}') >= 0 })
            compare(all("newKey").text, "")

            // Opening the space again, and removing someone, take a second click.
            top.calls = []
            mouseClick(all("guardButton"))
            wait(50)
            compare(done(), [])
            compare(panel.sure, "open")
            mouseClick(all("guardButton"))
            compare(done(), [], "a double-click is not an answer")
            wait(450)
            mouseClick(all("guardButton"))
            tryVerify(function() { return top.calls.indexOf('guard_space {"guarded":false}') >= 0 })
            wait(50)
            var list = all("peopleList"), eve = list.itemAtIndex(1)
            mouseMove(eve, 60, 20)
            var remove = top.findBy(eve, function(it) { return it.objectName === "removeMember" })
            tryCompare(remove, "visible", true)
            wait(50)
            top.calls = []
            mouseClick(remove)
            wait(450)
            compare(top.calls, [])
            compare(remove.text, "Yes, remove")
            mouseClick(remove)
            tryVerify(function() { return top.calls.indexOf('remove_member {"key":"' + "cc".repeat(32) + '"}') >= 0 })

            // An editor sees the list and changes nothing.
            backend.list = { me: me, guarded: true, role: "editor", members: [{ key: bob, name: "bob", role: "admin" }, { key: me, name: "ann", role: "editor" }] }
            panel.read()
            tryVerify(function() { return panel.role === "editor" })
            verify(!all("addMember") && !all("guardButton") && !all("memberRole"))
            panel.close()
            tryCompare(panel, "visible", false)
            backend.list = { me: me, guarded: false, role: "", members: [] }
            top.calls = []
        }

        function test_a_reader_asks_and_an_admin_answers() {
            reset([top.leaf("1", "alpha")])
            var panel = findChild(view.item, "peoplePanel"), me = "aa".repeat(32), eve = "ee".repeat(32), chain = "ec".repeat(32)
            var all = function(n) { return top.findBy(panel.contentItem, function(it) { return it.objectName === n && it.visible }) }
            var note = top.findBy(view.item, function(it) { return it.objectName === "askingNote" })
            var ann = { key: "ab".repeat(32), name: "ann", role: "admin" }
            var on = { channel: "cd".repeat(32), waiting: 0, settled: false, problem: "", refused: "" }

            // Not before the list is read: one may be on it.
            backend.list = { me: me, guarded: true, role: "", members: [], chain: on }
            panel.ask()
            tryCompare(panel, "opened", true)
            tryCompare(panel, "known", true)
            verify(!all("askToEdit"))
            on = Object.assign({}, on, { settled: true })
            backend.list = { me: me, guarded: true, role: "", members: [ann], chain: on }
            panel.read()
            tryVerify(function() { return all("askToEdit") && all("askToEdit").text === "Ask to edit" })
            wait(50)
            top.calls = []
            mouseClick(all("askToEdit"))
            tryVerify(function() { return top.calls.indexOf("ask_to_edit {}") >= 0 })
            backend.list = { me: me, guarded: true, role: "", members: [ann], chain: on, asked_ms: Date.now() - 5 * 60000 }
            panel.read()
            tryVerify(function() { return all("askToEdit").text === "Ask again" && all("askNote").text.indexOf("5 min ago") > 0 })
            verify(!all("acceptAsker"))
            panel.close()
            tryCompare(panel, "visible", false)

            // An admin is told, wherever they are, and answers.
            verify(!note.visible)
            backend.asking = 1
            tryCompare(note, "visible", true)
            compare(note.text, "someone asks to edit")
            backend.list = { me: me, guarded: true, role: "admin", members: [{ key: me, name: "me", role: "admin" }], chain: on,
                             requests: [{ key: eve, chain: chain, name: "eve", asked_ms: Date.now() }] }
            mouseClick(note)
            tryVerify(function() { return all("acceptAsker") })
            verify(!all("askToEdit"))
            wait(150)
            top.calls = []
            mouseClick(all("acceptAsker"))
            tryVerify(function() { return top.calls.indexOf('set_member {"member":{"key":"' + eve + '","name":"eve","role":"editor","chain":"' + chain + '"}}') >= 0 })
            mouseClick(all("declineAsker"))
            tryVerify(function() { return top.calls.indexOf('dismiss_asker {"key":"' + eve + '"}') >= 0 })
            backend.asking = 0
            panel.close()
            tryCompare(panel, "visible", false)
            backend.list = { me: me, guarded: false, role: "", members: [] }
            top.calls = []
        }

        function test_a_list_goes_to_the_chain_and_invites_follow() {
            reset([top.leaf("1", "alpha")])
            var panel = findChild(view.item, "peoplePanel"), me = "aa".repeat(32), mine = "ab".repeat(32), channel = "cd".repeat(32)
            var all = function(n) { return top.findBy(panel.contentItem, function(it) { return it.objectName === n && it.visible }) }
            var list = function(more) {
                var l = { me: me, my_chain: mine, guarded: true, role: "admin",
                          members: [{ key: me, name: "ann", role: "admin" }] }
                for (var k in more) l[k] = more[k]
                return l
            }
            var chain = function(more) {
                var c = { channel: channel, waiting: 0, settled: true, problem: "", refused: "" }
                for (var k in more) c[k] = more[k]
                return { chain: c }
            }
            backend.list = list({})
            panel.ask()
            tryCompare(panel, "opened", true)
            tryVerify(function() { return all("toChain") })
            wait(50)
            top.calls = []
            // It costs something, so it is asked twice, and the first click does nothing yet.
            mouseClick(all("toChain"))
            tryVerify(function() { return all("listNote").text.indexOf("small fee") > 0 })
            var sent = function() { return top.calls.filter(function(c) { return /^guard_space /.test(c) }) }
            compare(sent(), [])
            wait(450)
            mouseClick(all("toChain"))
            tryVerify(function() { return sent().length > 0 })
            compare(sent(), ['guard_space {"guarded":true,"shared":true}'])

            // On its way: said, and no invite yet, for the channel might still change.
            backend.list = list(chain({ waiting: 1, settled: false, problem: "no answer from the blockchain node" }))
            panel.read()
            tryVerify(function() { return all("chainNote") && all("chainNote").text.indexOf("no answer") > 0 })
            verify(!all("copyInvite") && !all("guardButton") && !all("toChain"))
            compare(all("channelId").text, channel)
            verify(!all("channelId").truncated)
            verify(!all("copyChannel"))
            backend.list = list(chain({}))
            tryVerify(function() { return all("copyInvite") }, 4000, "the page follows by itself")
            verify(!all("chainNote"))
            compare(panel.invite, "nool:" + panel.space + "#" + channel)
            mouseClick(all("copyChannel"))
            compare(all("copyChannel").text, "Copied")
            backend.list = list(chain({ refused: "this key is not an admin of the space" }))
            panel.read()
            tryVerify(function() { return all("chainNote") && all("chainNote").text.indexOf("did not go through") > 0 })

            // A whole key carries both halves.
            top.calls = []
            all("newKey").text = "bb".repeat(32) + "bc".repeat(32); all("newName").text = "bob"; panel.add()
            tryVerify(function() { return top.calls.indexOf('set_member {"member":{"key":"' + "bb".repeat(32) + '","name":"bob","role":"editor","chain":"' + "bc".repeat(32) + '"}}') >= 0 })
            panel.close()
            tryCompare(panel, "visible", false)
            backend.list = { me: me, guarded: false, role: "", members: [] }

            // The invite, pasted where a name goes.
            var field = findChild(view.item, "spaceField"), landing = field
            while (landing && landing.spaceValid === undefined) landing = landing.parent
            field.text = " nool:book-club#" + channel + " "
            verify(landing.spaceValid)
            compare(landing.spaceText, "book-club")
            top.calls = []
            landing.join(landing.spaceText, landing.invite[2])
            tryVerify(function() { return top.calls.indexOf('join_space {"space":"book-club","channel":"' + channel + '"}') >= 0 })
            field.text = "nool:book-club#12"
            verify(!landing.spaceValid)
            field.text = ""
            top.calls = []
        }

        function test_a_draft_is_reviewed_and_committed() {
            reset([top.leaf("1", "alpha"), top.leaf("2", "beta")])
            var standing = named("standing"), v = function(c) { return String(c).repeat(64) }
            compare(standing.text, "draft")
            backend.changes = [
                { change: "changed", kind: "title", gap: 0, parts: [{ op: "removed", text: "Plan" }, { op: "added", text: "Plans <b>" }] },
                { change: "added", kind: "", gap: 3, parts: [{ op: "added", text: "a new line" }] },
                { change: "moved", kind: "", gap: 1, parts: [{ op: "same", text: "x".repeat(400) }] }]
            mouseClick(standing)
            var panel = findChild(view.item, "reviewPanel")
            tryCompare(panel, "opened", true)
            compare(panel.changes.length, 3)
            verify(panel.html(backend.changes[0]).indexOf("&lt;b&gt;") > 0, "a peer's text is text")
            verify(top.calls.indexOf("page_changes {}") >= 0)
            var inside = function(n) { return top.findBy(panel.contentItem, function(it) { return it.objectName === n }) }
            keyClick(Qt.Key_H); keyClick(Qt.Key_I)
            mouseClick(inside("readyButton"))
            tryVerify(function() { return top.calls.indexOf('mark_ready {"note":"hi"}') >= 0 })
            tryCompare(panel, "visible", false)

            // Marked: the panel compares and commits that version, whatever was typed since.
            backend.review = { draft: true, commits: 0, ready: { version: v("a"), author: "ann", at_ms: Date.now(), note: "please" } }
            compare(standing.text, "ready to commit")
            top.calls = []
            mouseClick(standing)
            tryCompare(panel, "opened", true)
            verify(top.calls.indexOf('page_changes {"to":"' + v("a") + '"}') >= 0)
            verify(!inside("readyButton").visible && inside("withdrawButton").visible)
            mouseClick(inside("commitButton"))
            tryVerify(function() { return top.calls.indexOf('commit_page {"version":"' + v("a") + '"}') >= 0 })
            tryCompare(panel, "visible", false)

            // Committed: another version on screen takes no edits, and says how to get back.
            backend.review = { draft: false, commits: 1, committed: { version: v("a"), author: "ann", at_ms: Date.now(), note: "" } }
            compare(standing.text, "committed just now")
            verify(!named("otherFace").visible)
            backend.shownVersion = v("a")
            verify(named("otherFace").visible)
            top.calls = []
            var ed = top.editorOf(Maps.m.leafRegistry[top.oid("1")])
            ed.forceActiveFocus()
            keyClick(Qt.Key_X); keyClick(Qt.Key_Return)
            compare(top.calls.filter(function(c) { return /^(apply|split)/.test(c) }), [])
            wait(60) // it is laid out a frame after it shows, and a click goes where it is
            mouseClick(named("otherFace"))
            tryVerify(function() { return top.calls.indexOf("show_version {}") >= 0 })
            backend.shownVersion = ""
            backend.review = { draft: true, commits: 0 }
            top.calls = []
        }
        // What was deleted is listed, read and put back; the open page, deleted by someone, stays and
        // says so, and takes no edits.
        function test_the_trash() {
            reset([top.leaf("1", "alpha")])
            var panel = findChild(view.item, "trashPanel")
            var inside = function(n) { return top.findBy(panel.contentItem, function(it) { return it.objectName === n }) }
            backend.deleted = []
            panel.ask()
            tryCompare(panel, "opened", true)
            compare(inside("trashNote").text, "Nothing here has been deleted.")
            backend.deleted = [
                { obj: "d1", title: "Notes", kind: "doc", author: "ann", at_ms: Date.now() - 300000, parent: "p1", edited: true, body: true },
                { obj: "d2", title: "", kind: "board", author: "", at_ms: Date.now(), parent: "", edited: false, body: false }]
            backend.canvasChanged({})
            var list = inside("trashList")
            tryCompare(list, "count", 2)
            compare(panel.about(backend.deleted[0]), "ann, 5 min ago, from Home · edited since it was deleted")
            compare(panel.about(backend.deleted[1]), "Someone, just now")
            waitForRendering(view.item)
            var row = function(i) { return list.itemAtIndex(i) }
            var back = function(i) { return top.findBy(row(i), function(it) { return it.objectName === "putBack" }) }
            top.calls = []
            mouseClick(back(1))
            tryVerify(function() { return top.calls.indexOf('put_back {"page":"d2"}') >= 0 && top.calls.indexOf("trash {}") >= 0 })
            // A board without text is not there to be read; a page is.
            mouseClick(row(1), 20, 24)
            verify(panel.opened)
            mouseClick(row(0), 20, 24)
            tryCompare(panel, "visible", false)
            tryVerify(function() { return top.calls.indexOf('open_page {"page":"d1"}') >= 0 })

            backend.trashed = { on: true, author: "ann", at_ms: Date.now() - 300000 }
            compare(named("trashedNote").text, "deleted by ann, 5 min ago")
            verify(!named("standing").visible && !named("otherFace").visible)
            top.calls = []
            var ed = top.editorOf(Maps.m.leafRegistry[top.oid("1")])
            ed.forceActiveFocus()
            keyClick(Qt.Key_X); keyClick(Qt.Key_Return)
            compare(top.calls.filter(function(c) { return /^(apply|split)/.test(c) }), [])
            wait(60)
            mouseClick(named("putBackHere"))
            tryVerify(function() { return top.calls.indexOf('put_back {"page":"p1"}') >= 0 })
            backend.trashed = { on: false, author: "", at_ms: 0 }
            verify(named("standing").visible && !named("putBackHere").visible)
            keyClick(Qt.Key_X)
            tryVerify(function() { return done().some(function(c) { return c.indexOf("apply_block_edit") === 0 }) })
            compare(ed.readOnly, false)
        }
        // A reader's keys, handle and gestures change nothing, on screen or in the hub.
        function test_a_reader_changes_nothing() {
            var v = view.item, l = null
            reset([top.leaf("1", "alpha"), top.leaf("2", "beta"), top.leaf("3", "gamma")])
            tryVerify(function() { l = Maps.m.leafRegistry[top.oid("1")]; return !!l })
            backend.readOnly = true
            top.calls = []
            var ed = top.editorOf(l), was = ed.getText(0, ed.length)
            ed.forceActiveFocus()
            ed.cursorPosition = 2
            keyClick(Qt.Key_X)
            keyClick(Qt.Key_Return)
            keyClick(Qt.Key_Backspace)
            keyClick(Qt.Key_K, Qt.MetaModifier)
            keyClick(Qt.Key_D, Qt.MetaModifier)
            keyClick(Qt.Key_Up, Qt.AltModifier)
            ed.cursorPosition = 0
            keyClick(Qt.Key_Backspace)
            ed.selectAll()
            keyClick(Qt.Key_B, Qt.ControlModifier)
            keyClick(Qt.Key_X, Qt.ControlModifier)
            wait(400)
            compare(ed.getText(0, ed.length), was)
            var sent = top.calls.filter(function(c) { return !/^(announce_presence|set_handle|start) /.test(c) })
            compare(sent, [])
            verify(!top.handleOf(l).visible)
            verify(top.findBy(v, function(it) { return it.objectName === "readOnlyNote" }).visible)
            // An editor again: the same key goes through.
            backend.readOnly = false
            ed.deselect()
            ed.cursorPosition = 2
            keyClick(Qt.Key_X)
            tryVerify(function() { return top.calls.some(function(c) { return /^apply_block_edit /.test(c) }) })
            compare(top.findBy(v, function(it) { return it.objectName === "readOnlyNote" }).visible, false)
            // As it was, for the tests after this one.
            keyClick(Qt.Key_Backspace)
            wait(300)
            top.calls = []
        }
        function v() { return view.item }
        function reset(layout) { backend.nodes = layout; wait(150); top.calls = [] }

        // Leaving a space brings the start screen back, and its logo pops out of the knot once.
        function test_the_logo_opens_on_the_start_screen() {
            var word = named("landingWord")
            verify(word); tryCompare(word, "opening", false)
            backend.spaceId = ""
            tryCompare(word, "opening", true); tryCompare(word, "opening", false)
            backend.spaceId = "demo"; wait(50)
        }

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
        // The way out shows from the first notch, goes back the way it came, and is let go of
        // by a rest; what pops is the frame where it stood.
        function test_0_the_page_draws_in_before_it_goes() {
            reset([top.leaf("1", "alpha"), top.leaf("2", "beta")])
            var f = findChild(v(), "leaveFrame")
            function scroll(dy) { mouseWheel(top, 500, 400, 0, dy, Qt.NoButton, Qt.ControlModifier) }
            verify(!f.visible)
            scroll(-60); wait(150)
            verify(f.visible); var small = f.inset
            verify(small > 5, "seen at once: " + small)
            scroll(-60); wait(150)
            verify(f.inset > small * 1.5)
            scroll(60); wait(300)
            fuzzyCompare(f.inset, small, 1)
            verify(!v().canvasOpen)
            tryVerify(function() { return !f.visible }, 2000)
            compare(v().leaving, 0)
            scroll(-60)  // a rest starts over
            verify(!v().canvasOpen)
            scroll(-60); wait(150)
            scroll(-60)
            verify(v().canvasOpen && !f.visible)
            compare(v().leaving, 0)
            v().canvasOpen = false
            wait(250)
            verify(!f.visible)
        }
        function test_0_a_pinch_draws_the_page_in() {
            reset([top.leaf("1", "alpha"), top.leaf("2", "beta")])
            var f = findChild(v(), "leaveFrame"), area = findChild(v(), "docScroll")
            var t = touchEvent(area), x = area.width / 2, y = 300
            function apart(d) { t.move(0, area, x - d, y).move(1, area, x + d, y).commit(); wait(12) }
            t.press(0, area, x - 150, y).press(1, area, x + 150, y).commit()
            for (var i = 0; i <= 25; i++) apart(150 - i)
            wait(120)
            verify(f.visible && f.p > 0.1 && f.p < 1, "part way: " + f.p)
            t.release(0, area, x - 125, y).release(1, area, x + 125, y).commit()
            tryVerify(function() { return !f.visible }, 1000)
            verify(!v().canvasOpen)
        }
        // A drop leaves the page where it is, wherever the caret was left.
        function test_1_a_drop_does_not_scroll_data() {
            var rows = []
            ;["none", "title", "1", "20", "moved", "last"].forEach(function(c) {
                ;["move", "split", "unsplit"].forEach(function(how) { rows.push({ tag: c + "-" + how, caret: c, how: how, focus: "after" }) })
            })
            ;["move", "split", "unsplit"].forEach(function(how) {
                ;["before", "at once", "with", "after"].forEach(function(f) { rows.push({ tag: "focus-" + f + "-" + how, caret: "1", how: how, focus: f }) })
            })
            rows.push({ tag: "tall-kept", caret: "1", how: "move", focus: "after", tall: "1" })
            rows.push({ tag: "tall-rebuilt", caret: "1", how: "move", focus: "after", tall: "2" })
            rows.push({ tag: "tall-rebuilt-no-caret", caret: "none", how: "move", focus: "after", tall: "2" })
            return rows
        }
        function test_1_a_drop_does_not_scroll(data) {
            var page = []
            for (var i = 1; i <= 60; i++) page.push(top.leaf(("0" + i).slice(-2), "line number " + i))
            var l = function(n) { return page[n - 1] }
            if (data.how === "unsplit") page.splice(40, 2, top.cont("c0", [top.leaf("41", "line number 41", 2), top.leaf("42", "line number 42", 2)]))
            reset(data.tall ? top.column("1", page) : page)
            var scroll = top.findBy(v(), function(it) { return it.objectName === "docScroll" }).contentItem
            var at = data.caret === "moved" ? "42" : data.caret === "last" ? "60" : ("0" + data.caret).slice(-2)
            top.forceActiveFocus()
            if (data.caret === "title") backend.focusTitle({})
            else if (data.caret !== "none") v().focusBlockAt(top.oid(at), 2)
            wait(60)
            var l42 = Maps.m.leafRegistry[top.oid("42")], l45 = Maps.m.leafRegistry[top.oid("45")]
            scroll.contentY = l42.mapToItem(scroll.contentItem, 0, 0).y - 250
            wait(30)
            var before = scroll.contentY
            verify(before > 300, "scrolled " + before)
            var low = before, high = before
            var see = function() { low = Math.min(low, scroll.contentY); high = Math.max(high, scroll.contentY) }
            scroll.contentYChanged.connect(see)
            mousePress(top.handleOf(l42), 3, 8)
            var p = l45.mapToItem(top, l45.width * (data.how === "split" ? 0.95 : 0.5), l45.height - 2)
            mouseMove(top, p.x, p.y - 4); mouseMove(top, p.x, p.y)
            mouseRelease(top, p.x, p.y)
            verify(top.calls.some(function(c) { return c.indexOf("drop_block") === 0 }))
            var next = page.slice()
            var flat = []
            next.forEach(function(n) { if (n.t === "cont") flat = flat.concat(n.children); else flat.push(n) })
            flat = flat.map(function(n) { return n.obj === top.oid("42") || n.obj === top.oid("41") ? top.leaf(n.obj.slice(2, 4), n.text) : n })
            var moved = flat.splice(41, 1)[0]
            if (data.how === "split") flat.splice(43, 1, top.cont("c1", [top.leaf("45", "line number 45", 2), top.leaf("42", "line number 42", 2)]))
            else flat.splice(44, 0, moved)
            // The same page inside one tall column, itself in a row: rebuilt whole, or not.
            if (data.tall) flat = top.column(data.tall, flat)
            // The hub puts the caret in the dropped block; that and the layout come in any order.
            var focus = function() { backend.focusBlock({ object: top.oid("42"), caret: 0 }) }
            if (data.focus === "before") { focus(); wait(30) }
            backend.nodes = flat
            // A busy page: the timer fires before the new row has a place.
            if (data.focus === "at once") v().focusBlockAt(top.oid("42"), 0)
            if (data.focus === "with") focus()
            if (data.focus === "after") { wait(30); focus() }
            wait(300)
            scroll.contentYChanged.disconnect(see)
            var inIt = top.editorOf(Maps.m.leafRegistry[top.oid("42")]).activeFocus
            verify(Math.abs(low - before) < 40 && Math.abs(high - before) < 40, "from " + before + " to " + low + ".." + high)
            verify(inIt, "the caret is in the dropped block")
            top.forceActiveFocus()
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
            backend.nodes = data.next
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
            backend.nodes = [top.leaf("1", "alpha"), top.leaf("2", "beta"), top.leaf("9", "peer")]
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

        // A long page is made a few blocks at a time, in order, and whatever needs a block
        // that is not there yet gets it.
        function test_3_a_long_page_opens_at_once() {
            reset([top.leaf("1", "alpha")])
            v().canvasOpen = false
            var many = [], i
            for (i = 0; i < 400; i++) many.push(top.leaf("c" + i + "e", "line " + i))
            var t = Date.now()
            backend.nodes = many
            var took = Date.now() - t
            verify(v().unbuilt, "the rest is still to come")
            verify(took < 150, "blocked for " + took + " ms")
            tryVerify(function() { return !Maps.m.leafRegistry[top.oid("1")] }, 1000, "the page before is gone")
            verify(v().unbuilt || Maps.m.leafRegistry[many[390].obj])
            backend.focusBlock({ object: many[390].obj, caret: 2 })
            tryVerify(function() { var l = Maps.m.leafRegistry[many[390].obj]; return l && l.editorFocused && l.caretPos() === 2 })
            verify(!v().unbuilt)
            // Changed while it is being made: ends as the last layout says.
            reset([top.leaf("1", "alpha")])
            backend.nodes = many
            verify(v().unbuilt)
            var fewer = many.filter(function(n, k) { return k % 3 !== 0 })
            fewer.splice(5, 0, top.leaf("77", "new"))
            backend.nodes = fewer
            tryVerify(function() { return !v().unbuilt }, 5000)
            var y = -1
            for (i = 0; i < fewer.length; i++) {
                var at = Maps.m.leafRegistry[fewer[i].obj].mapToItem(v(), 0, 0).y
                verify(at > y, "block " + i + " in its place"); y = at
            }
            tryVerify(function() { return !Maps.m.leafRegistry[many[0].obj] })
            reset([top.leaf("1", "alpha")])
        }
        // A table's rows: made a few at a time, all there in the end; a row more or less keeps
        // the cells that stay.
        function test_3_a_big_table_opens_at_once() {
            function table(n) {
                var rows = [], i, k
                for (i = 0; i < n; i++) { rows.push([]); for (k = 0; k < 4; k++) rows[i].push({ obj: top.oid("e" + i + "e" + k), text: "r" + i + "c" + k, rev: 1 }) }
                var l = top.leaf("5", "\uFFFC")
                l.embeds = [{ kind: "table", index: 0, payload: top.gid("5"), rows: rows }]
                return [top.leaf("1", "alpha"), l]
            }
            function cells() {
                var out = []
                ;(function w(it) { for (var i = 0; i < it.children.length; i++) { var c = it.children[i]; if (c.naturalH !== undefined && c.cell) out.push(c); w(c) } })(Maps.m.leafRegistry[top.oid("5")])
                return out
            }
            v().canvasOpen = false
            reset([top.leaf("1", "alpha")])
            var t = Date.now()
            backend.nodes = table(80)
            verify(Date.now() - t < 150, "blocked for " + (Date.now() - t) + " ms")
            tryVerify(function() { return cells().length === 320 }, 5000)
            compare(cells()[319].text, "r79c3")
            var first = cells()[0]
            backend.nodes = table(81); tryVerify(function() { return cells().length === 324 })
            compare(cells()[0], first); compare(cells()[323].text, "r80c3")
            backend.nodes = table(3); tryVerify(function() { return cells().length === 12 })
            compare(cells()[0], first)
            reset([top.leaf("1", "alpha")])
        }
        function test_3_layout_change_cost() {
            var n = 300, a = []
            for (var i = 0; i < n; i++) a.push(top.leaf("" + (100 + i), "Paragraph " + i + " lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor."))
            var t0 = Date.now(); backend.nodes = a; wait(0); var t1 = Date.now()
            wait(300)
            var revs = 0; for (var o in Maps.m.leafPool) if (Maps.m.leafPool[o]) revs += Maps.m.leafPool[o].renderRev
            var b = a.slice(); b.splice(150, 0, top.leaf("x", ""))
            var t2 = Date.now(); backend.nodes = b; wait(0); var t3 = Date.now()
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
                l.spans = [{ text: text, marks: [], start: 0, end: text.length }]
                return l
            }
            function push(text, seq) {
                var t0 = Date.now()
                backend.blockUpdated({ object: top.oid("c"), text: text, spans: [{ text: text, marks: [] }],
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


        // Code keeps no ink of the theme it was first drawn in, and languages go by any name.
        function test_5_code_follows_the_theme() {
            function code(s, lang, text) {
                var l = top.leaf(s, text); l.kind = "lang:" + lang
                l.spans = [{ text: text, marks: [], start: 0, end: text.length }]
                return l
            }
            var was = v().light
            v().light = true
            reset([code("r", "rust", "fn f<'a>(x: &'a str) {} // note\nplain"), code("p", "Proto", "message A {\n}"),
                   code("d", "diff", "-old\n+new"), code("n", "", "just text")])
            wait(50)
            function inks(s) {
                var ed = top.editorOf(Maps.m.leafRegistry[top.oid(s)])
                return ed.getFormattedText(0, ed.length)
            }
            function check(on, off) {
                var want = { r: ["kw", "cmt"], p: ["kw"], d: ["red", "green"], n: [] }
                for (var s in want) {
                    want[s].forEach(function(k) {
                        tryVerify(function() { return inks(s).indexOf(on[k]) !== -1 && inks(s).indexOf(off[k]) === -1 }, 1000, s + " " + k)
                    })
                    // The rest is in the block's own ink.
                    verify(Qt.colorEqual(top.editorOf(Maps.m.leafRegistry[top.oid(s)]).color, on.codeBlockInk), s)
                    ;[on, off].forEach(function(th) { compare(inks(s).indexOf(th.codeBlockInk), -1, s) })
                }
                compare(inks("r").indexOf(on.str), -1, "a lifetime is not a string")
            }
            check(v().themeLight, v().themeDark)
            v().light = false
            check(v().themeDark, v().themeLight)
            v().light = true
            check(v().themeLight, v().themeDark)
            v().light = was
        }

        // ── Emacs keys ── "|" marks the caret, or the two ends of the selection.
        function at(s) { var p = s.split("|"); return { t: p.join(""), a: p[0].length, b: p[0].length + (p.length > 2 ? p[1].length : 0) } }
        function after(t, e) { return e ? t.substring(0, e.pos) + e.inserted + t.substring(e.pos + e.removed) : t }
        function shown(t, e) { var r = after(t, e); return e && e.caret !== undefined ? r.substring(0, e.caret) + "|" + r.substring(e.caret) : r }
        function test_6_emacs_edits_data() {
            return [
                { tag: "return keeps the indent", f: "newline", lang: "rust", from: "  a|", to: "  a\n  |" },
                { tag: "return goes deeper", f: "newline", lang: "rust", from: "fn f() {|", to: "fn f() {\n    |" },
                { tag: "return opens a pair", f: "newline", lang: "js", from: "  f({|})", to: "  f({\n    |\n  })" },
                { tag: "return after a colon", f: "newline", lang: "python", from: "if x:|", to: "if x:\n    |" },
                { tag: "a colon is nothing in rust", f: "newline", lang: "rust", from: "x:|", to: "x:\n|" },
                { tag: "return over a selection", f: "newline", lang: "rust", from: "a|bc|d", to: "a\n|d" },
                { tag: "tab indents the line", f: "tab", lang: "rust", from: "|x", to: "    |x" },
                { tag: "tab as the code does", f: "tab", lang: "rust", from: "a {\n  b\n}\n|x", to: "a {\n  b\n}\n  |x" },
                { tag: "tab to the next stop", f: "tab", lang: "rust", from: "ab|c", to: "ab  |c" },
                { tag: "tab over lines", f: "tab", lang: "rust", from: "|a\n\nb|", to: "    a\n\n    b" },
                { tag: "shift-tab", f: "back", lang: "rust", from: "      a|", to: "  a|" },
                { tag: "shift-tab at the edge", f: "back", lang: "rust", from: "a|", to: "a" },
                { tag: "comment", f: "comment", lang: "rust", from: "|  a\n\n    b|", to: "  // a\n\n  //   b" },
                { tag: "uncomment", f: "comment", lang: "rust", from: "|  // a\n\n  //   b|", to: "  a\n\n    b" },
                { tag: "comment in python", f: "comment", lang: "python", from: "a|", to: "# a|" },
                { tag: "json has none", f: "comment", lang: "json", from: "a|", to: "a" },
                { tag: "transpose", f: "transpose", from: "ab|c", to: "acb|" },
                { tag: "transpose at the end", f: "transpose", from: "ab|", to: "ba|" },
                { tag: "transpose at the start", f: "transpose", from: "|ab", to: "ab" }
            ]
        }
        function test_6_emacs_edits(d) {
            var c = at(d.from), e = d.f === "newline" ? Emacs.newline(c.t, c.a, c.b, d.lang === "js" ? "javascript" : d.lang)
                : d.f === "tab" || d.f === "back" ? Emacs.tab(c.t, c.a, c.b, d.f === "back", d.lang)
                : d.f === "comment" ? Emacs.comment(c.t, c.a, c.b, d.lang) : Emacs.transpose(c.t, c.a)
            compare(shown(c.t, e), d.to)
        }
        function test_6_emacs_moves() {
            var t = "one, two_x\n  née 😀 z"
            compare(Emacs.wordRight(t, 0), 3); compare(Emacs.wordRight(t, 3), 8)
            compare(Emacs.wordLeft(t, 8), 5); compare(Emacs.wordLeft(t, 0), 0)
            compare(Emacs.wordRight("née x", 0), 3)
            var em = t.indexOf("😀"); compare(Emacs.right(t, em), em + 2); compare(Emacs.left(t, em + 2), em)
            compare(Emacs.lineStart(t, 14), 11); compare(Emacs.lineEnd(t, 0), 10); compare(Emacs.indentStart(t, 15), 13)
            compare(Emacs.killLineEnd(t, 0), 10); compare(Emacs.killLineEnd(t, 10), 11)
            compare(Emacs.bracket("f(a[1], b) c", 1, 1), 10); compare(Emacs.bracket("f(a[1], b) c", 10, -1), 1)
            compare(Emacs.bracket("(a", 0, 1), 0); compare(Emacs.bracket("a)", 1, 1), 1)
            compare(Emacs.blankLine("a\nb\n\nc", 0, 1), 4); compare(Emacs.blankLine("a\n\nb\nc", 6, -1), 2)
            compare(after("  }", Emacs.closer("    ", 4, "}", "rust")), "}")
            compare(Emacs.closer("  a", 3, "}", "rust"), null)
            compare(Emacs.find(["abc", "xAb"], "ab", { i: 0, pos: 1 }, 1), { i: 1, pos: 1 })
            compare(Emacs.find(["abc", "xAb"], "ab", { i: 1, pos: 2 }, 1), { i: 0, pos: 0 })
            compare(Emacs.find(["abc", "xAb"], "ab", { i: 0, pos: -1 }, -1), { i: 1, pos: 1 })
            compare(Emacs.find(["abc", "xAb"], "Ab", { i: 0, pos: 0 }, 1), { i: 1, pos: 1 })
            compare(Emacs.find(["abc"], "q", { i: 0, pos: 0 }, 1), null)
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
