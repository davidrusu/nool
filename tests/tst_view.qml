import QtQuick
import QtTest
import "../src/qml/Emacs.js" as Emacs
import "../src/qml/Blocks.js" as Blocks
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
    function leafText(obj) { var l = view.item.maps.leafRegistry[obj]; return l ? l.plainText() : textOf(obj) }
    // As the hub's: letters 6 points wide, lines 20 high, the marks not drawn, `$..$` and `#..` things,
    // but for the formula at `writing`.
    function pictureOf(text, writing) {
        var lines = [], things = [], links = [], line = null, x = 0, y = 0, i = 0
        function stop(at) { if (!line) lines.push(line = { top: y * 100, height: 1100, x: [], at: [] }); line.x.push(x * 100); line.at.push(at) }
        while (i < text.length) {
            var m = /^(- |= )/.exec(text.substring(i))
            if (m && (i === 0 || text[i - 1] === "\n")) { x = m[0] === "- " ? 12 : 0; i += 2; if (m[0] === "- ") stop(i); continue }
            if (text[i] === "\n") { line = null; x = 0; y += 20; i++; continue }
            if (text[i] === "*" || text[i] === "_") { i++; continue }
            m = /^#link\("([^"]*)"\)\[([^\]]*)\]/.exec(text.substring(i))
            if (m) {
                links.push({ to: m[1], x: x * 100, y: y * 100, width: m[2].length * 600, height: 1100 })
                for (var k = 0, from = i + m[0].length - 1 - m[2].length; k <= m[2].length; k++) { stop(from + k); if (k < m[2].length) x += 6 }
                i += m[0].length
                continue
            }
            m = /^(\$[^$]*\$|#\w+)/.exec(text.substring(i))
            if (m && i === writing) { m[0].split("").forEach(function() { stop(i); x += 6; i++; stop(i) }); continue }
            if (m) { things.push({ start: i, end: i + m[0].length, x: x * 100, y: y * 100, width: 3000, height: 1100 }); x += 30; i += m[0].length; continue }
            // A space at the end is not drawn.
            if (text[i] === " " && /^ *$/.test(text.substring(i))) break
            stop(i); x += 6; i++; stop(i)
        }
        return { name: "p" + text + (writing >= 0 ? writing : ""), top: -900, width: 30000, height: 7800, data_url: "data:image/png;base64,x", text: text, lines: lines, things: things, links: links }
    }
    QtObject {
        id: backend
        property string hubStatus: "online"
        property string spaceId: "demo"
        property string currentPage: "p1"
        property string pageTitle: "Home"
        property string pageKind: ""
        property bool broken: false
        property string slow: ""   // the block that is not done yet when next asked about
        property bool stuck: false  // nor after that
        property string doing: "xs"
        property bool laying: false
        // The fake hub: a block with "let" in it only defines, one with "bad" is wrong.
        // It says only what is not as it was in the answer before, `since`.
        property int said: 0
        property var lastSaid: ({})
        function typeset(a) {
            rec("typeset", a)
            var all = Blocks.leaves(nodes).map(function(n) {
                var text = v_text(n.obj), b = { object: n.obj, height: 6000, mistakes: [], defs: [], took: 4, waits: false,
                                                 limit: Number((n.kind || "typst:3").substring(6)) }
                if (n.obj === slow) { if (!stuck) slow = ""; b.waits = true; b.took = 1200; b.doing = doing; return b }
                if (laying) b.waits = true
                if (text.indexOf("let") >= 0) {
                    var on = a.open.length > 0
                    b.defs = [{ path: "xs", depth: 0, name: "xs", value: on ? "" : "(0, 1, \u2026)", count: 100, open: on }]
                    if (text.indexOf("fns") >= 0)
                        ["_f0", "f1", "f2", "f3", "f4", "f5"].forEach(function(n) { b.defs.push({ path: n, depth: 0, name: n + "(a, b)", value: "", count: 0, open: false }) })
                    for (var i = 0; on && i < 30; i++) b.defs.push({ path: "xs/" + i, depth: 1, name: "" + i, value: "" + i, count: 0, open: false })
                }
                if (broken || text.indexOf("bad") >= 0) b.mistakes = [{ start: 2, end: 3, what: "unknown variable: bad", hints: [] }]
                else if (text.indexOf("let") < 0 && !(top.leafText(n.obj) === "")) b.picture = top.pictureOf(top.leafText(n.obj), a.writing && a.writing.object === n.obj ? a.writing.at : -1)
                return b
            }), now = {}, had = a.since > 0 && a.since === said ? lastSaid : {}
            all.forEach(function(b) { now[b.object] = JSON.stringify(b) })
            if (!a.card) { said++; lastSaid = now }
            return { result: { page: a.card || currentPage, formatting: [], said: said, laying: laying ? 800 : undefined,
                               blocks: all.filter(function(b) { return now[b.object] !== had[b.object] }),
                               gone: Object.keys(had).filter(function(o) { return !now[o] }) } }
        }
        function v_text(obj) { return top.textOf(obj) }
        property string statusMessage: "Online"
        property bool offline: false
        property bool readOnly: false
        property bool locked: false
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
        property var list: ({ me: "aa".repeat(32), secret: "5e".repeat(32), guarded: false, role: "", members: [] })
        function people(a) { return { result: list } }
        function attach_list(a) { return rec("attach_list", a) }
        function merge_space(a) { rec("merge_space", a); return { result: { changed: true } } }
        function connect_chain(a) { return rec("connect_chain", a) }
        property string shut: ""   // why no space opens
        function join_space(a) { var r = rec("join_space", a); return shut ? { result: { failure: { code: "failed", detail: shut } } } : r }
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
    Loader { id: win; anchors.fill: parent; source: "../src/qml/NoolView.qml" }
    QtObject { id: view; readonly property var item: win.item ? win.item.side : null }
    function findBy(it, pred) {
        if (!it) return null
        if (pred(it)) return it
        for (var i = 0; i < it.children.length; i++) { var r = findBy(it.children[i], pred); if (r) return r }
        return null
    }
    function textOf(obj) { var l = view.item.leafOf(obj); return l ? l.plainText() : "" }
    function editorOf(l) { return findBy(l, function(it) { return it.textFormat !== undefined && typeof it.getText === "function" }) }
    function handleOf(l) { return findBy(l, function(it) { return it.text === "⠿" }) }

    TestCase {
        name: "view"
        when: windowShown

        // By its handle, which is there for the pointer that is on the block.
        function take(l) {
            var h = top.handleOf(l)
            mouseMove(l, 10, Math.min(8, l.height / 2)); mouseMove(l, 12, Math.min(8, l.height / 2)); wait(20)
            mousePress(h, 3, 8)
            return h
        }
        function named(n) { return top.findBy(win.item, function(it) { return it.objectName === n }) }

        // Where the caret is goes out when it will.
        function done() { return top.calls.filter(function(c) { return c.indexOf("announce_presence") !== 0 }) }
        readonly property string me: "aa".repeat(32)
        readonly property string channel: "cd".repeat(32)
        readonly property var open: ({ me: me, my_chain: "ab".repeat(32), secret: "5e".repeat(32), guarded: false, role: "", members: [] })
        // The people page over a space with such a list, and what is on it.
        function listed(more, chain) {
            return Object.assign({ me: me, my_chain: "ab".repeat(32), guarded: true, role: "admin", members: [{ key: me, name: "ann", role: "admin" }],
                                   chain: Object.assign({ channel: channel, waiting: 0, settled: true, problem: "", refused: "" }, chain) }, more)
        }
        function people(list) {
            var panel = findChild(win.item, "peoplePanel")
            backend.list = list
            if (panel.opened) panel.read(); else panel.ask()
            tryCompare(panel, "opened", true)
            tryCompare(panel, "known", true)
            wait(50)  // the rows find their places
            top.calls = []
            return panel
        }
        function onPeople(n) {
            return top.findBy(findChild(win.item, "peoplePanel").contentItem, function(it) { return it.objectName === n && it.visible })
        }
        function sent(c) { tryVerify(function() { return top.calls.indexOf(c) >= 0 }, 3000, c) }
        function closePeople(panel) {
            panel.close()
            tryCompare(panel, "visible", false)
            backend.list = open
            top.calls = []
        }

        // On a Mac Qt has control+E and control+A at the ends of a block, control+K as cut and control+Y
        // as paste. The tests run where it does not, so the event says it here.
        function test_emacs_keys_come_before_those_of_the_mac() {
            function ctl(key, standard, shift) {
                return { key: key, modifiers: Qt.MetaModifier | (shift ? Qt.ShiftModifier : 0), text: "", matches: function(k) { return k === standard } }
            }
            var p = v().picked
            compare(p.motion(ctl(Qt.Key_E, StandardKey.MoveToEndOfBlock)), { cmd: "lineEnd", extend: false })
            compare(p.motion(ctl(Qt.Key_A, StandardKey.MoveToStartOfBlock)), { cmd: "lineStart", extend: false })
            compare(p.motion(ctl(Qt.Key_E, StandardKey.SelectEndOfBlock, true)), { cmd: "lineEnd", extend: true })
            compare(p.motion(ctl(Qt.Key_K, StandardKey.Cut)), null)
            verify(!p.standard(ctl(Qt.Key_K, StandardKey.Cut), StandardKey.Cut))
            verify(!p.standard(ctl(Qt.Key_Y, StandardKey.Paste), StandardKey.Paste))
            verify(p.standard({ key: Qt.Key_V, modifiers: Qt.ControlModifier, matches: function(k) { return k === StandardKey.Paste } }, StandardKey.Paste))
        }
        function test_an_admin_keeps_the_list_of_people() {
            reset([top.leaf("1", "alpha")])
            var bob = "bb".repeat(32), eve = "cc".repeat(32), all = onPeople
            var panel = people(listed({ members: [{ key: me, name: "ann", role: "admin" }, { key: eve, name: "<b>eve</b>", role: "editor" }] }))
            compare(all("peopleTitle").text, "only the people listed can open this")
            // Not a key, no name, one there already: said, and nothing sent.
            all("newKey").text = "hello"; mouseClick(all("addMember"))
            verify(panel.problem.indexOf("not a key") > 0)
            all("newKey").text = " BB".repeat(32); mouseClick(all("addMember"))
            verify(panel.problem.indexOf("name") > 0)
            all("newKey").text = me; all("newName").text = "x"; mouseClick(all("addMember"))
            verify(panel.problem.indexOf("already, as ann") > 0)
            compare(done(), [])
            // Pasted with spaces and in capitals it is still that key, and a whole one has both halves.
            all("newKey").text = " BB".repeat(32) + "bc".repeat(32); all("newName").text = "bob"; mouseClick(all("addMember"))
            sent('set_member {"member":{"key":"' + bob + '","name":"bob","role":"editor","chain":"' + "bc".repeat(32) + '"}}')
            compare(all("newKey").text, "")

            // Removing someone takes a second click, and a double-click is not an answer.
            wait(50)
            var row = all("peopleList").itemAtIndex(1)
            var inRow = function(n) { return top.findBy(row, function(it) { return it.objectName === n && it.visible }) }
            mouseMove(row, 60, 20)
            tryVerify(function() { return inRow("removeMember") })
            wait(50)
            top.calls = []
            mouseClick(inRow("removeMember"))
            mouseClick(inRow("removeMember"))
            compare(done(), [])
            wait(450)
            compare(inRow("removeMember").text, "yes, remove")
            mouseClick(inRow("removeMember"))
            sent('remove_member {"key":"' + eve + '"}')

            // Their role is one of three.
            tryVerify(function() { return inRow("memberRole") })
            wait(50)
            mouseClick(inRow("memberRole"))
            tryVerify(function() { return inRow("role-reader") && inRow("role-admin") && !inRow("memberRole") })
            wait(450)
            mouseClick(inRow("role-reader"))
            sent('set_member {"member":{"key":"' + eve + '","name":"<b>eve</b>","role":"reader"}}')

            // An editor sees the list and changes nothing.
            people(listed({ role: "editor", members: [{ key: bob, name: "bob", role: "admin" }, { key: me, name: "ann", role: "editor" }] }))
            tryVerify(function() { return panel.role === "editor" })
            verify(!all("addMember") && !all("attachButton") && !all("memberRole") && !all("askToEdit"))
            closePeople(panel)
        }

        function test_one_asks_and_an_admin_answers() {
            reset([top.leaf("1", "alpha")])
            var eve = "ee".repeat(32), chain = "ec".repeat(32), all = onPeople
            var note = named("askingNote"), out = { role: "", members: [], locked: true, on_list: false }

            // Not before the list is read: one may be on it.
            var panel = people(listed(out, { settled: false }))
            verify(!all("askToEdit"))
            compare(all("peopleTitle").text, "you are not in yet")
            people(listed(out))
            tryVerify(function() { return all("askToEdit") && all("askToEdit").text === "ask to join" })
            wait(50)
            mouseClick(all("askToEdit"))
            sent("ask_to_edit {}")
            people(listed(Object.assign({ asked_ms: Date.now() - 5 * 60000 }, out)))
            tryVerify(function() { return all("askToEdit").text === "ask again" && all("askNote").text.indexOf("5 min ago") > 0 })
            verify(!all("acceptAsker"))
            // On the list, and only the key is missing: nothing to ask of anyone.
            people(listed({ role: "", members: [], locked: true, on_list: true }))
            tryVerify(function() { return !all("askToEdit") })
            // In, as a reader.
            people(listed({ role: "reader", members: [{ key: eve, name: "eve", role: "admin" }, { key: me, name: "ann", role: "reader" }] }))
            tryVerify(function() { return all("askToEdit") && all("askToEdit").text === "ask to edit" })
            closePeople(panel)

            // The bar and the empty boards say it too.
            backend.readOnly = true
            compare(named("readOnlyNote").text, "read only")
            backend.locked = true
            compare(named("readOnlyNote").text, "waiting to be let in")
            backend.readOnly = false; backend.locked = false

            // An admin is told, wherever they are, and answers.
            verify(!note.visible)
            backend.asking = 1
            tryCompare(note, "visible", true)
            compare(note.text, "someone asks to join")
            var asker = { key: eve, chain: chain, name: "eve", asked_ms: Date.now(), reads: false }
            backend.list = listed({ requests: [asker] })
            mouseClick(note)
            tryVerify(function() { return all("acceptAsker") && all("acceptReader") })
            verify(!all("askToEdit"))
            wait(150)
            top.calls = []
            mouseClick(all("acceptReader"))
            sent('set_member {"member":{"key":"' + eve + '","name":"eve","role":"reader","chain":"' + chain + '"}}')
            mouseClick(all("acceptAsker"))
            sent('set_member {"member":{"key":"' + eve + '","name":"eve","role":"editor","chain":"' + chain + '"}}')
            mouseClick(all("declineAsker"))
            sent('dismiss_asker {"key":"' + eve + '"}')
            people(listed({ requests: [Object.assign({}, asker, { reads: true })] }))
            tryVerify(function() { return all("acceptAsker") && !all("acceptReader") })
            backend.asking = 0
            closePeople(panel)
        }

        function test_an_open_space_parts_and_is_brought_together() {
            reset([top.leaf("1", "alpha")])
            var all = onPeople, was = backend.spaceId, id = "0123456789abcdef", line = "lab~" + id + "~" + channel.slice(0, 16)
            backend.spaceId = "lab~" + id
            backend.recentSpaces = ["lab~" + id, line, "lab~fedcba9876543210"]
            wait(100)  // a new space closes the page
            var panel = people(Object.assign({}, open, { my_chain: "" }))
            compare(all("peopleTitle").text, "anyone with the link can edit")
            compare(panel.invite, "nool:lab~" + "5e".repeat(32))
            verify(all("copyInvite") && !all("attachButton") && all("listNote").text.indexOf("blockchain module") > 0)
            people(open)
            tryVerify(function() { return all("attachButton") })
            wait(50)
            // It costs something, so it is asked twice, and the first click does nothing yet.
            mouseClick(all("attachButton"))
            tryVerify(function() { return all("listNote").text.indexOf("small fee") > 0 })
            compare(done(), [])
            wait(450)
            mouseClick(all("attachButton"))
            sent("attach_list {}")
            backend.spaceId = line
            backend.list = listed({}, { waiting: 1, settled: false, problem: "no answer from the blockchain node" })
            tryVerify(function() { return panel.opened && panel.guarded }, 3000, "it is shown where one went")

            // On its way: said, and no invite yet, for the channel might still be someone else's.
            tryVerify(function() { return all("chainNote") && all("chainNote").text.indexOf("no answer") > 0 })
            verify(!all("copyInvite") && !all("attachButton") && !all("copyChannel"))
            compare(all("channelId").text, channel)
            verify(!all("channelId").truncated)
            backend.list = listed({})
            tryVerify(function() { return all("copyInvite") }, 4000, "the page follows by itself")
            verify(!all("chainNote"))
            compare(panel.invite, "nool:lab~" + id + "#" + channel)
            mouseClick(all("copyChannel"))
            compare(all("copyChannel").text, "copied")
            people(listed({}, { refused: "this key is not an admin of the space" }))
            tryVerify(function() { return all("chainNote") && all("chainNote").text.indexOf("did not go through") > 0 })

            // What the open space has since is brought in, when asked twice.
            compare(panel.kin, ["lab~" + id])
            wait(50)
            mouseClick(all("mergeSpace"))
            compare(done(), [])
            wait(450)
            mouseClick(all("mergeSpace"))
            sent('merge_space {"from":"lab~' + id + '"}')
            tryVerify(function() { return all("mergedNote") })
            closePeople(panel)

            // And in the open space, others find the copy.
            backend.spaceId = "lab~" + id
            wait(100)
            people(Object.assign({ offers: [{ channel: channel, by: "ann", at_ms: Date.now() }] }, open))
            tryVerify(function() { return all("takeOffer") && all("takeOffer").text === "ask to join" })
            wait(50)
            mouseClick(all("takeOffer"))
            sent('join_space {"space":"lab","origin":"' + id + '","channel":"' + channel + '"}')
            people(Object.assign({ offers: [{ channel: channel, by: "ann", at_ms: Date.now(), line: line }] }, open))
            tryVerify(function() { return all("takeOffer").text === "open" })
            wait(50)
            mouseClick(all("takeOffer"))
            sent('join_space {"space":"' + line + '"}')
            closePeople(panel)
            backend.recentSpaces = []
            backend.spaceId = was
            wait(100)
        }

        function test_a_link_pasted_where_a_name_goes() {
            var field = findChild(win.item, "spaceField"), landing = field
            while (landing && landing.spaceValid === undefined) landing = landing.parent
            var secret = "5e".repeat(32), id = "0123456789abcdef"
            top.calls = []
            field.text = " nool:book-club~" + id + "#" + channel + " "
            verify(landing.spaceValid)
            compare(landing.spaceText, "book-club")
            landing.go()
            sent('join_space {"space":"book-club","origin":"' + id + '","channel":"' + channel + '"}')
            field.text = "nool:lab~" + secret; landing.go()
            sent('join_space {"space":"lab","secret":"' + secret + '"}')
            // Cut short it is no link, and no name either.
            ;["nool:lab~" + secret.slice(1), "nool:lab~" + secret + "#" + channel, "nool:lab~" + id + "#12", "nool:lab~" + id, "nool:lab#" + channel, "nool:lab", "lab~1234", "x".repeat(48)]
                .forEach(function(t) { field.text = t; verify(!landing.spaceValid, t) })
            field.text = "lab"; landing.go()
            sent('join_space {"space":"lab"}')
            // One that does not open says why, here, until something else is written.
            var hint = findChild(win.item, "spaceHint"), was = hint.text
            backend.shut = "this link is damaged"
            landing.go()
            tryCompare(hint, "text", "this link is damaged")
            landing.refused = ""
            compare(hint.text, was)
            backend.shut = ""
            var name = view.item.spaceName, open = "lab~" + id
            compare(name(open), "lab")
            compare(name(open, [open, "labs~fedc456789abcdef"]), "lab")
            compare(name(open, [open, "lab~fedc456789abcdef"]), "lab 0123")
            compare(name(open + "~" + "cd".repeat(8), [open, open + "~" + "cd".repeat(8)]), "lab cdcd")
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
            var panel = findChild(win.item, "reviewPanel")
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
            tryVerify(function() { return top.calls.indexOf('commit_page {"version":"' + v("a") + '","note":"please"}') >= 0 })
            tryCompare(panel, "visible", false)

            // What somebody writes meanwhile is shown before it is committed.
            backend.review = { draft: true, commits: 1, committed: { version: v("a"), author: "ann", at_ms: Date.now(), note: "" } }
            backend.changes = [{ change: "added", kind: "", gap: 0, parts: [{ op: "added", text: "one" }] }]
            mouseClick(standing)
            tryCompare(panel, "opened", true)
            compare(panel.changes.length, 1)
            backend.changes = backend.changes.concat([{ change: "added", kind: "", gap: 0, parts: [{ op: "added", text: "two" }] }])
            top.calls = []
            panel.commit()
            tryCompare(panel.changes, "length", 2)
            verify(panel.problem !== "" && panel.opened)
            verify(!top.calls.some(function(c) { return /^commit_page/.test(c) }))
            panel.commit()
            tryVerify(function() { return top.calls.some(function(c) { return /^commit_page/.test(c) }) })
            tryCompare(panel, "visible", false)

            // Committed: another version on screen takes no edits, and says how to get back.
            backend.review = { draft: false, commits: 1, committed: { version: v("a"), author: "ann", at_ms: Date.now(), note: "" } }
            compare(standing.text, "committed just now")
            verify(!named("otherFace").visible)
            backend.shownVersion = v("a")
            verify(named("otherFace").visible)
            top.calls = []
            var ed = top.editorOf(view.item.maps.leafRegistry[top.oid("1")])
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
            var panel = findChild(win.item, "trashPanel")
            var inside = function(n) { return top.findBy(panel.contentItem, function(it) { return it.objectName === n }) }
            backend.deleted = []
            panel.ask()
            tryCompare(panel, "opened", true)
            compare(inside("trashNote").text, "nothing here has been deleted.")
            backend.deleted = [
                { obj: "d1", title: "Notes", kind: "doc", author: "ann", at_ms: Date.now() - 300000, parent: "p1", edited: true, body: true },
                { obj: "d2", title: "", kind: "board", author: "", at_ms: Date.now(), parent: "", edited: false, body: false }]
            backend.canvasChanged({})
            var list = inside("trashList")
            tryCompare(list, "count", 2)
            compare(panel.about(backend.deleted[0]), "ann, 5 min ago, from Home · edited since it was deleted")
            compare(panel.about(backend.deleted[1]), "someone, just now")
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
            var ed = top.editorOf(view.item.maps.leafRegistry[top.oid("1")])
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
            tryVerify(function() { l = view.item.maps.leafRegistry[top.oid("1")]; return !!l })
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
            verify(top.findBy(win.item, function(it) { return it.objectName === "readOnlyNote" }).visible)
            // An editor again: the same key goes through.
            backend.readOnly = false
            ed.deselect()
            ed.cursorPosition = 2
            keyClick(Qt.Key_X)
            tryVerify(function() { return top.calls.some(function(c) { return /^apply_block_edit /.test(c) }) })
            compare(top.findBy(win.item, function(it) { return it.objectName === "readOnlyNote" }).visible, false)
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
            tryVerify(function() { return !!view.item.maps.leafRegistry[top.oid("60")] })
            var l42 = view.item.maps.leafRegistry[top.oid("42")], l45 = view.item.maps.leafRegistry[top.oid("45")]
            scroll.contentY = l42.mapToItem(scroll.contentItem, 0, 0).y - 250
            wait(30)
            var before = scroll.contentY
            verify(before > 300, "scrolled " + before)
            var low = before, high = before
            var see = function() { low = Math.min(low, scroll.contentY); high = Math.max(high, scroll.contentY) }
            scroll.contentYChanged.connect(see)
            take(l42)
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
            var inIt = top.editorOf(view.item.maps.leafRegistry[top.oid("42")]).activeFocus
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
            var l1 = view.item.maps.leafRegistry[top.oid("1")], l3 = view.item.maps.leafRegistry[top.oid("3")]
            verify(l1 && l3)
            var h = top.handleOf(l1)
            verify(h)
            var t0 = Date.now()
            take(l1)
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
            var l2 = view.item.maps.leafRegistry[top.oid("2")]
            if (l2) { var h2 = take(l2); console.log(data.tag, "second drag origin", v().dragOrigin); mouseRelease(h2, 3, 8) }
            console.log(data.tag, "final dragOrigin", JSON.stringify(v().dragOrigin), "pool", Object.keys(view.item.maps.leafPool).length)
        }

        function test_2_inflight_typing_vs_layout() {
            reset([top.leaf("1", "alpha"), top.leaf("2", "beta")])
            var l1 = view.item.maps.leafRegistry[top.oid("1")]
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
            tryVerify(function() { return !view.item.maps.leafRegistry[top.oid("1")] }, 1000, "the page before is gone")
            verify(v().unbuilt || view.item.maps.leafRegistry[many[390].obj])
            backend.focusBlock({ object: many[390].obj, caret: 2 })
            tryVerify(function() { var l = view.item.maps.leafRegistry[many[390].obj]; return l && l.editorFocused && l.caretPos() === 2 })
            verify(!v().unbuilt)
            // Changed while it is being made: ends as the last layout says.
            reset([top.leaf("1", "alpha")])
            backend.nodes = many
            verify(v().unbuilt)
            var fewer = many.filter(function(n, k) { return k % 3 !== 0 })
            fewer.splice(5, 0, top.leaf("77", "new"))
            backend.nodes = fewer
            tryVerify(function() { return !v().unbuilt }, 5000)
            // Laid out by the next frame.
            tryVerify(function() {
                var y = -1
                return fewer.every(function(n) { var was = y; return (y = view.item.maps.leafRegistry[n.obj].mapToItem(v(), 0, 0).y) > was })
            }, 2000, "each block in its place")
            tryVerify(function() { return !view.item.maps.leafRegistry[many[0].obj] })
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
                ;(function w(it) { for (var i = 0; i < it.children.length; i++) { var c = it.children[i]; if (c.naturalH !== undefined && c.cell) out.push(c); w(c) } })(view.item.maps.leafRegistry[top.oid("5")])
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
            var revs = 0; for (var o in view.item.maps.leafPool) if (view.item.maps.leafPool[o]) revs += view.item.maps.leafPool[o].renderRev
            var b = a.slice(); b.splice(150, 0, top.leaf("x", ""))
            var t2 = Date.now(); backend.nodes = b; wait(0); var t3 = Date.now()
            var revs2 = 0; for (var o2 in view.item.maps.leafPool) if (view.item.maps.leafPool[o2]) revs2 += view.item.maps.leafPool[o2].renderRev
            console.log("initial", n, "blocks:", t1 - t0, "ms; one-block insert (an Enter):", t3 - t2, "ms; editor re-renders on insert:", revs2 - revs)
            var t4 = Date.now()
            for (var k = 0; k < 20; k++) backend.blockUpdated({ object: top.oid("100"), text: "k" + k, spans: [{ text: "k" + k, marks: [] }], embeds: [], forced: false })
            console.log("20 block_updated echoes with", n, "blocks:", Date.now() - t4, "ms")
        }

        // Where a line is wrapped, the end of one and the start of the next are drawn apart, and are one place.
        function test_the_end_of_a_wrapped_line() {
            backend.pageKind = "typst"
            reset([top.leaf("w1", "one two")])
            var l = v().leafOf(top.oid("w1")), face = top.findBy(l, function(it) { return it.lineBeside !== undefined && it.boxes !== undefined })
            tryVerify(function() { return l.face && face.lines.length > 0 })
            function line(y, from, to) { var s = []; for (var i = from; i <= to; i++) s.push({ at: i, x: Math.min(3, i - from) * 6 }); return { y: y, h: 12, stops: s } }
            face.picture = Object.assign({}, face.picture, { lines: [line(0, 0, 4), line(20, 4, 7)] })
            compare(face.beside(3, 1), 4)
            compare(face.spot(4).y, 20)
            // To the end of what is seen of it: there is nothing to cut there but the space.
            v().focusBlockAt(l.object, 3)
            l.press({ key: Qt.Key_K, modifiers: Qt.MetaModifier, text: "", matches: function() { return false } })
            compare(l.plainText(), "one two")
            backend.pageKind = ""
        }
        // After the first word of an item is gone it begins with a space, which is not drawn.
        function test_the_caret_stays_in_an_item_that_begins_with_a_space() {
            backend.pageKind = "typst"
            reset([top.leaf("d1", "- red\n-  pear")])
            var l = v().leafOf(top.oid("d1")), face = top.findBy(l, function(it) { return it.lineBeside !== undefined && it.boxes !== undefined })
            tryVerify(function() { return l.face && face.lines.length === 2 })
            face.picture = Object.assign({}, face.picture, { lines: face.picture.lines.map(function(n, i) { return Object.assign({}, n, { stops: n.stops.filter(function(s) { return i === 0 || s.at >= 9 }) }) }) })
            compare(face.spot(8).y, face.lines[1].y)
            compare(face.spot(5).y, face.lines[0].y)
            backend.pageKind = ""
        }
        // Whole items are cut with their signs, and what comes after them keeps its own; put before another they are above it.
        function test_items_are_cut_as_lines_data() {
            return [
                { tag: "the one after is of another level", t: "- pa\n  - a1\n  - |a2\n- pb\n- pc", keys: "KK", to: "- pa\n  - a1\n- |pb\n- pc" },
                { tag: "and comes back", t: "- pa\n  - a1\n  - |a2\n- pb", keys: "KKY", to: "- pa\n  - a1\n  - a2\n- |pb" },
                { tag: "a region", t: "- pa\n  - a1\n  - |a2\n- ^pb\n- pc", keys: "W", to: "- pa\n  - a1\n- |pb\n- pc" },
                { tag: "nested ones stay beside each other", t: "- one\n  - |ka\n  - kb\n- ^two\n- three", keys: "WEFY", to: "- one\n- two\n  - ka\n  - kb\n- |three" },
                { tag: "one with children", t: "- |top\n  - k1\n  - k2", keys: "KK", to: "  - |k1\n  - k2" },
                { tag: "to-dos", t: "- ☐ aa\n- ☐ |bb\n- ☐ cc\n- ☐ dd", keys: "KKEFY", to: "- ☐ aa\n- ☐ cc\n- ☐ bb\n- ☐ |dd" },
                { tag: "several", t: "- |a\n- b\n- c\n- d", keys: "KKKKEFY", to: "- c\n- a\n- b\n- |d" },
                { tag: "a part of one", t: "- one |two\n- ^three", keys: "W", to: "- one |three" }
            ]
        }
        function test_items_are_cut_as_lines(d) {
            backend.pageKind = "typst"
            var t = d.t.replace("^", ""), at = t.indexOf("|"), from = d.t.replace("|", "").indexOf("^")
            var name = "c" + test_items_are_cut_as_lines_data().findIndex(function(o) { return o.tag === d.tag })
            reset([top.leaf(name, t.replace("|", ""))])
            var l = v().leafOf(top.oid(name))
            tryVerify(function() { return l.face })
            v().focusBlockAt(l.object, at)
            if (from >= 0) l.pick(at, from)
            for (var i = 0; i < d.keys.length; i++) { l.press({ key: Qt["Key_" + d.keys[i]], modifiers: Qt.MetaModifier, text: "", matches: function() { return false } }); wait(30) }
            var p = l.caretPos(), is = l.plainText()
            compare(JSON.stringify(is.substring(0, p) + "|" + is.substring(p)), JSON.stringify(d.to))
            backend.pageKind = ""
        }
        // A space at the end of a line is not drawn: what is typed after it does not take the caret back over it.
        function test_the_caret_only_goes_on_after_a_space() {
            backend.pageKind = "typst"
            reset([top.leaf("a1", "one two")])
            var l = v().leafOf(top.oid("a1")), face = top.findBy(l, function(it) { return it.lineBeside !== undefined && it.boxes !== undefined })
            tryVerify(function() { return l.face && face.lines.length > 0 })
            v().focusBlockAt(l.object, 7)
            var before = face.cursorRectangle.x
            // As it comes from Typst: the last place is before the space.
            keyClick(" ")
            face.picture = Object.assign({}, face.picture, { text: "one two ", lines: face.picture.lines.map(function(n) { return Object.assign({}, n, { stops: n.stops.filter(function(s) { return s.at <= 7 }) }) }) })
            var on = face.cursorRectangle.x
            verify(on > before, on)
            var went = [], note = function() { went.push(face.cursorRectangle.x) }
            face.cursorRectangleChanged.connect(note)
            keyClick("m")
            face.cursorRectangleChanged.disconnect(note)
            verify(went.every(function(x) { return x >= on }), on + ": " + went)
            backend.pageKind = ""
        }
        // Those a thread was opened to are closed at once, and one writes on below them.
        function test_escape_closes_the_definitions_of_a_thread() {
            backend.pageKind = "typst"
            reset([top.leaf("a1", "First"), top.leaf("a2", "#let hidden = 1"), top.leaf("a3", "#let hidden = 2"), top.leaf("a4", "Last")])
            var l = function(o) { return v().leafOf(top.oid(o)) }
            tryVerify(function() { return l("a1").face && l("a4").face && l("a2").hidden && l("a3").hidden })
            v().typst.openRun(top.oid("a2"))
            compare(v().typst.run.length, 2)
            tryVerify(function() { return l("a2").editorFocused })
            keyClick(Qt.Key_Escape)
            compare(v().typst.run.length, 0)
            tryVerify(function() { return l("a2").hidden && l("a3").hidden && l("a4").editorFocused })
            backend.pageKind = ""
        }
        // The comment on words that are clicked is there beside them; of two clicks it is not opened.
        function test_a_click_on_words_shows_their_comment() {
            backend.pageKind = "typst"
            reset([Object.assign(top.leaf("a1", "one two three four"), { spans: [{ text: "one ", marks: [] }, { text: "two three", marks: [{ kind: "comment:T1", value: "on" }] }, { text: " four", marks: [] }] })])
            var l = v().leafOf(top.oid("a1")), face = top.findBy(l, function(it) { return it.lineBeside !== undefined && it.boxes !== undefined })
            tryVerify(function() { return l.face && face.lines.length > 0 })
            backend.comments = [{ tag: "T1", resolved: false, fragments: [{ obj: top.oid("a1"), quote: "two three" }], messages: [{ text: "which?", author: "bob", at_ms: 1 }] }]
            v().whole.commentsShut = true
            function at(pos) { var r = face.positionToRectangle(pos); return { x: r.x + 6, y: r.y + r.height / 2 } }
            tryVerify(function() { return l.threadAt(6) === "T1" })
            compare([l.threadAt(2), l.threadAt(16)], ["", ""])
            mouseClick(face, at(16).x, at(16).y); wait(300)
            verify(v().commentsShut)
            wait(500)
            mouseDoubleClickSequence(face, at(6).x, at(6).y); wait(300)
            verify(v().commentsShut)
            wait(500)
            mouseClick(face, at(6).x, at(6).y)
            tryVerify(function() { return !v().commentsShut })
            compare(v().threadLit, "T1")
            verify(l.editorFocused, "and one writes on")
            backend.comments = []
            backend.pageKind = ""
        }
        function test_typst_is_written_on_its_page() {
            backend.pageKind = "typst"
            reset([top.leaf("a1", "Some *bold* words"), top.leaf("a2", "#let hidden = 1"), top.leaf("a3", "x $y^2$ z")])
            var l = function(o) { return v().leafOf(top.oid(o)) }
            tryVerify(function() { return l("a1").face && l("a3").face && l("a2").made && l("a2").hidden })
            var face = top.findBy(l("a1"), function(it) { return it.lineBeside !== undefined && it.boxes !== undefined })
            var caret = top.findBy(l("a1"), function(it) { return it.objectName === "faceCaret" })
            var is = function(o, text, at) { compare(l(o).plainText(), text); if (at !== undefined) compare(l(o).caretPos(), at) }
            // A click puts the caret between the letters, and shows no code.
            v().docScroll.contentItem.contentY = 0
            mouseClick(face, 6 * 8 * 4 / 3 + 6 + 6, 8)
            tryVerify(function() { return caret.visible })
            verify(l("a1").inPlace && l("a1").faceOnly)
            is("a1", "Some *bold* words")
            var b = l("a1").caretPos()
            verify(b >= 9 && b <= 10, b)
            // Typed in the bold, it is bold; the star is stepped over.
            v().focusBlockAt(top.oid("a1"), 10)
            keyClick("e"); keyClick("r")
            is("a1", "Some *bolder* words", 12)
            tryVerify(function() { return l("a1").face.text === "Some *bolder* words" })
            keyClick(Qt.Key_Right)
            is("a1", "Some *bolder* words", 14)
            keyClick(Qt.Key_Left); keyClick(Qt.Key_Backspace)
            is("a1", "Some *bolde* words")
            tryVerify(function() { return l("a1").face.text === "Some *bolde* words" })
            // Chosen across the end of the bold and taken out, the rest stays bold.
            l("a1").pick(8, 14)
            verify(!caret.visible)
            keyClick(Qt.Key_Backspace)
            is("a1", "Some *bo*ords".replace("*bo*o", "#strong[bo]o"))
            // Bold on and off.
            l("a1").setContent({ text: "one two three", spans: [{ text: "one two three", marks: [] }], embeds: [] })
            v().typst.ask()
            tryVerify(function() { return l("a1").face.text === "one two three" })
            l("a1").pick(4, 7)
            keyClick(Qt.Key_B, Qt.ControlModifier)
            is("a1", "one *two* three")
            compare([l("a1").selectionAnchor(), l("a1").caretPos()], [5, 8])
            keyClick(Qt.Key_B, Qt.ControlModifier)
            is("a1", "one two three")
            // Past the definition, which is out of the document, and back.
            v().focusBlockAt(top.oid("a1"), 1e9)
            keyClick(Qt.Key_Right)
            verify(l("a3").editorFocused && l("a2").hidden)
            keyClick(Qt.Key_Right); keyClick(Qt.Key_Right)
            keyClick(Qt.Key_Right)
            is("a3", "x $y^2$ z", 3)
            // Its source is there as long as the caret is in it.
            tryVerify(function() { return l("a3").face.things.length === 0 })
            keyClick(Qt.Key_Left); keyClick(Qt.Key_Left)
            tryVerify(function() { return l("a3").face.things.length === 1 })
            // A click on it is to write at its end.
            var f3 = top.findBy(l("a3"), function(it) { return it.lineBeside !== undefined && it.boxes !== undefined })
            mouseClick(f3, (12 + 10) * 4 / 3 + 6, 8)
            verify(l("a3").faceOnly && !l("a3").opened)
            compare([l("a3").selectionAnchor(), l("a3").caretPos()], [6, 6])
            tryVerify(function() { return l("a3").face.things.length === 0 })
            keyClick("+"); keyClick("z")
            is("a3", "x $y^2+z$ z", 8)
            keyClick(Qt.Key_Backspace); keyClick(Qt.Key_Backspace)
            is("a3", "x $y^2$ z", 6)
            keyClick(Qt.Key_Escape)
            is("a3", "x $y^2$ z", 7)
            tryVerify(function() { return l("a3").face.things.length === 1 })
            verify(l("a3").faceOnly && l("a3").editorFocused)
            // From behind, Backspace goes into it, and takes only what is there.
            keyClick(Qt.Key_Backspace)
            is("a3", "x $y^2$ z", 6)
            keyClick(Qt.Key_Backspace); keyClick(Qt.Key_Backspace); keyClick(Qt.Key_Backspace)
            is("a3", "x $$ z", 3)
            keyClick("$"); keyClick("a"); keyClick("$")
            is("a3", "x $ a $ z", 7)
            l("a3").setContent({ text: "x $y^2$ z", spans: [{ text: "x $y^2$ z", marks: [] }], embeds: [] })
            v().typst.ask()
            tryVerify(function() { return l("a3").face.text === "x $y^2$ z" })
            // Enter in the middle parts the block, without code showing up.
            v().focusBlockAt(top.oid("a1"), 4)
            keyClick(Qt.Key_Return)
            is("a1", "one ")
            var two = v().flatLeaves[1].obj
            compare(v().leafOf(two).plainText(), "two three")
            verify(v().leafOf(two).faceOnly && !v().leafOf(two).hidden && v().leafOf(two).editorFocused)
            keyClick(Qt.Key_Backspace)
            is("a1", "one two three", 4)
            // Over two blocks.
            keyClick(Qt.Key_Down, Qt.ShiftModifier)
            verify(v().picked.active)
            keyClick(Qt.Key_Escape)
            // A new line with nothing on it has a caret, and a list begins and ends.
            v().focusBlockAt(top.oid("a3"), 1e9)
            keyClick(Qt.Key_Return)
            var n = v().leafOf(v().flatLeaves[v().leafIndex(top.oid("a3")) + 1].obj)
            compare(n.plainText(), "")
            tryVerify(function() { return n.faceOnly && !n.hidden && n.height > 10 })
            "- a".split("").forEach(function(c) { keyClick(c) })
            keyClick(Qt.Key_Return)
            compare(n.plainText(), "- a\n- ")
            keyClick("b"); keyClick(Qt.Key_Tab)
            compare(n.plainText(), "- a\n  - b")
            // "/" writes Typst: the line a heading, or a table, with its first words to write over.
            n.setContent({ text: "", spans: [], embeds: [] })
            keyClick("a"); keyClick("b"); keyClick(" ")
            "/head".split("").forEach(function(c) { keyClick(c) })
            tryVerify(function() { return v().slashMenu.visible && v().slashMenu.filtered.length === 1 })
            keyClick(Qt.Key_Return)
            compare(n.plainText(), "= ab ")
            "/table".split("").forEach(function(c) { keyClick(c) })
            keyClick(Qt.Key_Return)
            verify(n.plainText().indexOf("= ab \n#table(\n") === 0, n.plainText())
            compare(n.plainText().substring(n.selectionAnchor(), n.caretPos()), "One")
            // A link to a page is followed by a click, also where it is written.
            // (One that the hub has: it makes the picture.)
            n = l("a3")
            n.setContent({ text: "to ", spans: [{ text: "to ", marks: [] }], embeds: [] })
            n.linkTo(3, top.oid("a9"), "A #1")
            compare(n.plainText(), 'to #link("nool:' + top.oid("a9") + '")[A \\#1]')
            v().typst.ask()
            var fn = top.findBy(n, function(it) { return it.lineBeside !== undefined && it.boxes !== undefined })
            tryVerify(function() { return fn.picture && fn.linkAt(30, 8) !== "" })
            top.calls = []
            mouseClick(fn, 30, 8)
            tryVerify(function() { return top.calls.some(function(c) { return c.indexOf("open_page") === 0 }) })
            // An outline leads down the page, by what each block takes of it.
            v().docScroll.contentItem.contentY = 0
            v().typst.goDown(1e6)
            verify(v().docScroll.contentItem.contentY >= 0)
            // Pasted paragraphs are blocks, and a list is made of the lines of many.
            n.setContent({ text: "[]", spans: [{ text: "[]", marks: [] }], embeds: [] })
            v().focusBlockAt(n.object, 2)
            var count = v().flatLeaves.length, i = v().leafIndex(n.object)
            n.pasteText("one\n\n#let f(x) = [\n\n  a]\n\ntwo *b*\n")
            compare(v().flatLeaves.length, count + 2)
            var at = function(k) { return v().leafOf(v().flatLeaves[i + k].obj) }
            compare([0, 1, 2].map(function(k) { return at(k).plainText() }), ["[]one", "#let f(x) = [\n\n  a]", "two *b*"])
            verify(at(2).editorFocused)
            compare(at(2).caretPos(), 7)
            reset([top.leaf("b1", "[]one"), top.leaf("b2", "#let f = 1"), top.leaf("b3", "two *b*")])
            at = function(k) { return l("b" + (k + 1)) }
            tryVerify(function() { return at(0).face && at(1).made && at(2).face })
            v().picked.set({ obj: at(0).object, pos: 0 }, { obj: at(2).object, pos: 7 })
            v().picked.list("bullet")
            compare([at(0).plainText(), at(2).plainText()], ["- []one", "- two *b*"])
            v().picked.indent(1)
            compare(at(2).plainText(), "  - two *b*")
            v().picked.indent(-1)
            v().picked.list("bullet")
            compare([at(0).plainText(), at(2).plainText()], ["[]one", "two *b*"])
            verify(v().picked.markdown().indexOf("[]one\n\n") === 0)
            v().picked.clear()
            backend.pageKind = ""
        }

        function test_a_typst_page_shows_what_its_blocks_make() {
            backend.pageKind = "typst"
            win.item.pagesWithCode = ""  // it is remembered between runs
            reset([top.leaf("c1", "= Title"), top.leaf("c2", "#let x = 1"), top.leaf("c3", "x\nbad")])
            var l = function(s) { return view.item.maps.leafRegistry[top.oid(s)] }
            var says = function(leaf, t) { return top.findBy(leaf, function(it) { return it.text === t && it.visible }) }
            v().typst.margin = 120
            v().titleField.forceActiveFocus()
            tryVerify(function() { return l("c1").made && l("c1").faceOnly })
            verify(l("c2").hidden && l("c2").height === 0, "what makes nothing is not in the document")
            verify(!l("c3").hidden && !l("c3").faceOnly, "what never was made shows its source")
            verify(says(l("c3"), "line 2: unknown variable: bad"))
            tryCompare(l("c1"), "implicitHeight", 80)  // 60 points, and nothing else
            // What a block defines is in its margin, and opens there. The document stays as it is.
            var xs = function() { return top.findBy(l("c2"), function(it) { return it.def !== undefined && it.def.path === "xs" }) }
            tryVerify(function() { return xs() && xs().parent.visible })
            verify(xs().mapToItem(l("c2"), xs().width, 0).x <= -20, "clear of the handle")
            mouseClick(xs(), 6, 8)
            tryVerify(function() { return l("c2").made.defs.length === 31 && l("c2").defs.height > 500 })
            compare(l("c2").height, 0)
            tryVerify(function() { return v().docScroll.contentItem.contentHeight > v().typst.reach })
            // Every line starts at the one edge, a step in for each thing it is in.
            var starts = function(path) {
                var row = top.findBy(l("c2"), function(it) { return it.def !== undefined && it.def.path === path })
                return top.findBy(row, function(it) { return it.text === row.def.name }).mapToItem(l("c2"), 0, 0).x
            }
            tryVerify(function() { return starts("xs") === -148 + 12 && starts("xs/3") === starts("xs") + 12 })
            mouseClick(xs(), 6, 8)
            tryVerify(function() { return l("c2").made.defs.length === 1 && l("c2").defs.height < 40 })
            // A press on its name goes to it in the source, which is there while it is written in.
            mouseClick(xs(), 20, 8)
            tryVerify(function() { return l("c2").editorFocused && !l("c2").hidden && l("c2").height > 40 })
            // How long it may run is beside it, and written there.
            var limit = top.findBy(l("c2"), function(it) { return it.objectName === "limit" })
            compare(limit.text, "3")
            mouseMove(l("c2").defs, 20, 6); wait(50); mouseMove(l("c2").defs, 22, 8)
            tryVerify(function() { return limit.parent.parent.visible })
            top.calls = []
            mouseClick(limit)
            tryVerify(function() { return limit.activeFocus })
            keyClick(Qt.Key_1); keyClick(Qt.Key_0); keyClick(Qt.Key_Return)
            var kind = top.calls.filter(function(c) { return c.indexOf("set_block_kind") === 0 })
            verify(kind.length === 1 && kind[0].indexOf("typst:10") > 0, kind)
            // While one runs the page is as it was, and is asked for until it is done.
            var face = l("c1").made.picture.name, told = 0
            var watch = function() { if (l("c1").made.running && l("c1").made.took === 1.2 && l("c1").made.picture.name === face) told++ }
            v().typst.madeChanged.connect(watch)
            backend.slow = top.oid("c1")
            v().typst.ask()
            tryVerify(function() { return told === 1 && !l("c1").made.waits })
            v().typst.madeChanged.disconnect(watch)
            // Broken by another block it keeps what it made, faded.
            backend.broken = true
            backend.blockUpdated({ object: top.oid("c2"), text: "#let x =", spans: [], embeds: [], seq: 0, rev: 1 })
            tryVerify(function() { return l("c1").made.old })
            verify(l("c1").faceOnly && l("c1").made.mistakes.length === 1)
            backend.broken = false
            backend.blockUpdated({ object: top.oid("c2"), text: "#let x = 1", spans: [], embeds: [], seq: 0, rev: 2 })
            tryVerify(function() { return !l("c1").made.old })
            // The source, with what it makes under it, for as long as it is written.
            top.editorOf(l("c1")).forceActiveFocus()
            verify(l("c1").faceOnly)
            l("c1").open()
            tryVerify(function() { return !l("c1").faceOnly && l("c1").implicitHeight > 110 })
            // Hidden until it is written in, and the page stays put under the block that is gone to.
            var defs = "#let xs = (\n" + new Array(40).join("  1,\n") + ")"
            var many = [top.leaf("d1", defs)]
            for (var i = 0; i < 30; i++) many.push(top.leaf("e" + i, "= Part " + i))
            reset(many)
            v().titleField.forceActiveFocus()
            tryVerify(function() { return l("d1").hidden && l("e29").made && l("d1").height === 0 })
            var f = v().docScroll.contentItem
            top.editorOf(l("d1")).forceActiveFocus()
            tryVerify(function() { return !l("d1").hidden && l("d1").height > 400 })
            // Its margin is part of writing it: its limit, and the space around. Beside it is not.
            f.contentY = 0
            var beside = v().docScroll, lim = top.findBy(l("d1"), function(it) { return it.objectName === "limit" })
            var at = l("d1").mapToItem(beside, 0, 60), right = l("d1").mapToItem(beside, l("d1").width, 60)
            verify(beside.width - right.x > 8 && at.x > 8)
            mouseClick(beside, at.x - 6, at.y)
            verify(l("d1").editorFocused)
            mouseMove(l("d1").defs, 20, 6); wait(50); mouseMove(l("d1").defs, 22, 8)
            tryVerify(function() { return lim.parent.parent.visible })
            mouseClick(lim)
            tryVerify(function() { return lim.activeFocus && !l("d1").hidden })
            keyClick(Qt.Key_Escape)
            tryVerify(function() { return l("d1").editorFocused && !l("d1").hidden })
            mouseClick(beside, right.x + 6, right.y)
            tryVerify(function() { return l("d1").hidden && v().caretBlock() === null })
            l("d1").goTo("xs")
            // From one block to another the caret goes along.
            tryVerify(function() { return l("d1").editorFocused })
            f.contentY = l("e0").mapToItem(f.contentItem, 0, 0).y - 300
            mouseClick(l("e0"), 60, 14)
            tryVerify(function() { return l("e0").editorFocused && l("d1").hidden })
            // What is set in the margin of another gives the keys back to the block that had them.
            l("d1").defs.here(); v().titleField.forceActiveFocus(); l("d1").defs.back()
            verify(l("e0").editorFocused)
            f.contentY = 0
            l("d1").goTo("xs")
            tryVerify(function() { return !l("d1").hidden && l("d1").height > 400 })
            wait(50)
            f.contentY = 1000
            wait(50)
            var y = l("e8").mapToItem(v(), 0, 0).y
            top.editorOf(l("e8")).forceActiveFocus()
            tryVerify(function() { return l("d1").hidden && l("d1").height === 0 })
            wait(50)
            fuzzyCompare(l("e8").mapToItem(v(), 0, 0).y, y, 2)
            // Definitions in a row: each beside its place, below those before it.
            reset([top.leaf("m0", "= Title"), top.leaf("m1", "#let xs = 1"), top.leaf("m2", "#let many = 1 // fns"), top.leaf("m3", "= End")])
            v().titleField.forceActiveFocus()
            tryVerify(function() { return l("m1").hidden && l("m2").hidden && l("m3").faceOnly && l("m2").slide > 0 })
            var y1 = l("m1").defs.mapToItem(v(), 0, 0).y, y2 = l("m2").defs.mapToItem(v(), 0, 0).y
            fuzzyCompare(y2 - y1, l("m1").defs.height + 7, 0.5)
            compare(l("m3").mapToItem(v(), 0, 0).y - l("m0").mapToItem(v(), 0, 0).y, 80)
            // Side by side they share the one margin, as they come down the page.
            reset([top.cont("w1", [top.leaf("w2", "= Left", 2), top.leaf("w3", "#let xs = 1", 2)]), top.leaf("w4", "#let many = 1 // fns")])
            tryVerify(function() { return l("w3").made && l("w4").made && l("w3").defs.inset > 100 && l("w4").defs.visible && l("w4").defs.height > 0 })
            wait(50)
            var place = function(s) { return l(s).defs.mapToItem(v(), 0, 0) }
            fuzzyCompare(place("w3").x, place("w4").x, 0.5)
            verify(place("w3").x + l("w3").defs.width < l("w2").mapToItem(v(), 0, 0).x)
            verify(place("w4").y >= place("w3").y + l("w3").defs.height)
            reset([top.leaf("m0", "= Title"), top.leaf("m1", "#let xs = 1"), top.leaf("m2", "#let many = 1 // fns"), top.leaf("m3", "= End")])
            v().titleField.forceActiveFocus()
            tryVerify(function() { return l("m2") && l("m2").made && l("m2").hidden && l("m1").hidden && l("m3").faceOnly })
            // Functions have their parameters, and of many there are the first, helpers last.
            verify(says(l("m2"), "f1(a, b)") && says(l("m2"), "f3(a, b)") && !says(l("m2"), "_f0(a, b)") && !says(l("m2"), "f4(a, b)"))
            mouseClick(says(l("m2"), "3 more"))
            tryVerify(function() { return says(l("m2"), "_f0(a, b)") && says(l("m2"), "f5(a, b)") && !says(l("m2"), "3 more") })
            // The caret goes behind the value.
            l("m2").goTo("many")
            compare(l("m2").caretPos(), "#let many = 1".length)
            v().leaveWriting()
            tryVerify(function() { return l("m2").hidden })
            // With all the code everything is source, what it makes under it.
            v().typst.toggleCode()
            tryVerify(function() { return !l("m1").hidden && !l("m0").faceOnly && l("m0").height > 110 })
            verify(win.item.pagesWithCode.indexOf(v().currentPage) >= 0)
            v().typst.toggleCode()
            tryVerify(function() { return l("m1").hidden && l("m0").faceOnly && win.item.pagesWithCode === "" })
            // A name nobody knows is told in the margin of each block that has it.
            backend.broken = true
            v().typst.ask()
            tryVerify(function() { return l("m1").made.old && says(l("m0"), "unknown variable: bad") })
            verify(l("m1").hidden && l("m1").defs.mistake !== "" && l("m3").faceOnly)
            backend.broken = false
            v().typst.ask()
            tryVerify(function() { return !l("m1").made.old && l("m0").defs.mistake === "" })
            // What is being computed is told at its line, while that can be seen.
            var working = named("working")
            backend.slow = top.oid("m2"); backend.stuck = true
            v().typst.ask()
            tryVerify(function() { return l("m2").made.running && l("m2").defs.doing === 0 && says(l("m2"), "1.2 of ") })
            wait(400)
            verify(!working.visible)
            backend.doing = "y, z"
            tryVerify(function() { return l("m2").defs.doing === -1 && says(l("m2"), "y, z  1.2 of ") })
            v().typst.margin = 60
            tryVerify(function() { return working.visible && says(working, "y, z  1.2 of 3 s") })
            v().typst.margin = 120
            tryVerify(function() { return !working.visible })
            backend.slow = ""; backend.stuck = false; backend.laying = true
            tryVerify(function() { return working.visible && says(working, "laying out the page  0.8 s") })
            backend.laying = false
            tryVerify(function() { return !working.visible && v().typst.status === "" })
            // No room for a margin: one thread for both, which opens both, until they are left.
            v().typst.margin = 60
            tryVerify(function() { return l("m2").height === 0 && l("m3").mapToItem(l("m1"), 0, 0).y === 24 })
            verify(l("m1").strand.indexOf("xs") === 0 && l("m1").strand.indexOf("f5(a, b)") > 0, l("m1").strand)
            mouseClick(l("m1"), 20, 12)
            tryVerify(function() { return l("m1").editorFocused && l("m1").height > 30 && l("m2").height > 30 })
            top.editorOf(l("m2")).forceActiveFocus()
            wait(50)
            verify(!l("m1").hidden && !l("m2").hidden)
            top.editorOf(l("m3")).forceActiveFocus()
            tryVerify(function() { return l("m1").hidden && l("m2").hidden })
            reset([top.leaf("c1", "= Title")])
            top.editorOf(l("c1")).forceActiveFocus()
            l("c1").open()
            // Return is a line; one more on the empty last line is a block.
            var ed = top.editorOf(l("c1"))
            ed.cursorPosition = ed.length
            top.calls = []
            keyClick(Qt.Key_Return)
            compare(l("c1").plainText(), "= Title\n")
            compare(top.calls.filter(function(c) { return c.indexOf("split_block") === 0 }).length, 0)
            keyClick(Qt.Key_Return)
            compare(l("c1").plainText(), "= Title")
            tryVerify(function() { return top.calls.filter(function(c) { return c.indexOf("split_block") === 0 }).length === 1 })
            backend.pageKind = ""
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
            var l = view.item.maps.leafRegistry[top.oid("c")]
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
            var was = win.item.light
            win.item.light = true
            reset([code("r", "rust", "fn f<'a>(x: &'a str) {} // note\nplain"), code("p", "Proto", "message A {\n}"),
                   code("d", "diff", "-old\n+new"), code("n", "", "just text")])
            wait(50)
            function inks(s) {
                var ed = top.editorOf(view.item.maps.leafRegistry[top.oid(s)])
                return ed.getFormattedText(0, ed.length)
            }
            function check(on, off) {
                var want = { r: ["kw", "cmt"], p: ["kw"], d: ["red", "green"], n: [] }
                for (var s in want) {
                    want[s].forEach(function(k) {
                        tryVerify(function() { return inks(s).indexOf(on[k]) !== -1 && inks(s).indexOf(off[k]) === -1 }, 1000, s + " " + k)
                    })
                    // The rest is in the block's own ink.
                    verify(Qt.colorEqual(top.editorOf(view.item.maps.leafRegistry[top.oid(s)]).color, on.codeBlockInk), s)
                    ;[on, off].forEach(function(th) { compare(inks(s).indexOf(th.codeBlockInk), -1, s) })
                }
                compare(inks("r").indexOf(on.str), -1, "a lifetime is not a string")
            }
            check(win.item.themeLight, win.item.themeDark)
            win.item.light = false
            check(win.item.themeDark, win.item.themeLight)
            win.item.light = true
            check(win.item.themeLight, win.item.themeDark)
            win.item.light = was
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
                { tag: "return behind what ends two levels", f: "newline", lang: "typst", from: "#f(\n  g({\n  }))|", to: "#f(\n  g({\n  }))\n|" },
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
            var f = { width: 1000, positionToRectangle: function(p) { return { x: 0, y: t.substring(0, p).split("\n").length * 20, height: 20 } },
                      positionAt: function(x, y) { return x > 0 ? Emacs.lineEnd(t, 0) : 0 } }
            compare(Emacs.killLineEnd(f, t, 0), 10); compare(Emacs.killLineEnd(f, t, 10), 11)
            compare(Emacs.bracket("f(a[1], b) c", 1, 1), 10); compare(Emacs.bracket("f(a[1], b) c", 10, -1), 1)
            compare(Emacs.bracket("(a", 0, 1), 0); compare(Emacs.bracket("a)", 1, 1), 1)
            compare(Emacs.blankLine("a\nb\n\nc", 0, 1), 4); compare(Emacs.blankLine("a\n\nb\nc", 6, -1), 2)
            compare(after("  }", Emacs.closer("    ", 4, "}", "rust")), "}")
            compare(Emacs.closer("  a", 3, "}", "rust"), null)
        }

        function test_4_surrogates() {
            reset([top.leaf("1", "a😀b")])
            var l1 = view.item.maps.leafRegistry[top.oid("1")]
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
