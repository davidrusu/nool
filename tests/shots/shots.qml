import QtQuick
import QtTest
import QtQuick.Window
import "../../src/qml/KbText.js" as KbText
// Design review: the real view against a mock backend holding a page that uses
// every block kind, one PNG per scene in tests/shots/out/ (tests/shots/run.sh).
Item {
    id: top
    width: 1280; height: 820

    // "f" ends the tag, so "1" and "10" stay distinct after the padding.
    function oid(s) { return ("0b" + s + "f").padEnd(64, "0") }
    function gid(s) { return ("0a" + s + "f").padEnd(64, "0") }
    function sp(text, kinds) {
        return { text: text, marks: (kinds || []).map(function(k) { return { kind: k, value: "on" } }) }
    }
    function leaf(s, spans, kind, num, embeds) {
        var text = spans.map(function(x) { return x.text }).join("")
        return { t: "leaf", origin: gid(s), obj: oid(s), atom: "a" + s, parent_origin: "", parent_obj: "",
                 depth: 1, conflicted: false, kind: kind || undefined, num: num || 0, text: text,
                 spans: spans, embeds: embeds || [] }
    }
    function cont(s, kids) {
        return { t: "cont", origin: gid(s), obj: oid(s), atom: "a" + s, parent_origin: "", parent_obj: "",
                 depth: 1, conflicted: false, children: kids }
    }
    readonly property var richPage: [
        leaf("1", [sp("# Welcome to the garden")]),
        leaf("2", [sp("Notes that "), sp("sync", ["bold"]), sp(" between friends, with "),
                   sp("inline code", ["code"]), sp(", "), sp("emphasis", ["italic"]), sp(" and a little math: "),
                   sp("a^2+b^2=c^2", ["math"]), sp(".")]),
        leaf("3", [sp("Write together, online or off")], "bullet"),
        leaf("4", [sp("Every edit is a small, signed op")], "bullet"),
        leaf("5", [sp("Make a page")], "number", 1),
        leaf("6", [sp("Invite a friend to the space")], "number", 2),
        leaf("7", [sp("def greet(name):\n    # say hi\n    return f\"hi {name}\" * 3")], "lang:python"),
        leaf("8", [sp("e^{i\\pi} + 1 = 0")], "equation"),
        leaf("9", [sp("See "), sp("￼"), sp(" for the backlog.")], "", 0,
             [{ index: 0, kind: "page", payload: "p2", title: "Ideas" }]),
        leaf("10", [sp("This sentence has a "), sp("comment", ["comment:c1"]), sp(" on it.")]),
        cont("11", [
            leaf("12", [sp("Left column: side-by-side blocks split the layout.")]),
            leaf("13", [sp("Right column, written by a peer.")])
        ]),
        leaf("14", [sp("￼")], "", 0,
             [{ index: 0, kind: "table", payload: gid("t1"),
                rows: [[{ obj: oid("c1"), text: "Plant" }, { obj: oid("c2"), text: "Water" }],
                       [{ obj: oid("c3"), text: "Fern" }, { obj: oid("c4"), text: "Weekly" }],
                       [{ obj: oid("c5"), text: "Cactus" }, { obj: oid("c6"), text: "Rarely" }]] }]),
        leaf("15", [sp("")])
    ]
    function fixDepth(nodes, depth) {
        for (var i = 0; i < nodes.length; i++) {
            nodes[i].depth = depth
            if (nodes[i].children) fixDepth(nodes[i].children, depth + 1)
        }
        return nodes
    }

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
    ListModel {
        id: pagesModel
        ListElement { obj: "p1"; title: "Welcome to the garden"; depth: 0; orphan: false; conflicted: false }
        ListElement { obj: "p2"; title: "Ideas"; depth: 1; orphan: false; conflicted: false }
        ListElement { obj: "p3"; title: "Reading list"; depth: 1; orphan: false; conflicted: false }
        ListElement { obj: "p4"; title: "Trip to the coast"; depth: 0; orphan: false; conflicted: false }
        ListElement { obj: "p5"; title: ""; depth: 0; orphan: false; conflicted: false }
    }
    QtObject {
        id: backend
        property string hubStatus: "online"
        property string spaceId: "garden"
        property string currentPage: "p1"
        property string pageTitle: "Welcome to the garden"
        property string statusMessage: "Online · 2 peers"
        property bool offline: false
        property var comments: []
        property var presence: []
        property var titleConflict: []
        property var recentSpaces: ["garden", "book-club", "work-notes"]
        property var layout: []
        signal blockUpdated(var ev)
        signal focusBlock(var ev)
        signal focusTitle(var ev)
        signal error(var ev)
        function rec(m, a) { return { result: {} } }
        function start(a) { return rec("start", a) }
        function set_handle(a) { return rec("set_handle", a) }
        function announce_presence(a) { return rec("announce_presence", a) }
        function apply_block_edit(a) { return rec("apply_block_edit", a) }
        function page_dag(a) { return { result: { dag: top.dagSample } } }
    }
    property var dagSample: null

    Loader { id: win; anchors.fill: parent; source: "../../src/qml/NoolView.qml" }
    QtObject { id: view; readonly property var item: win.item ? win.item.side : null }

    TestCase {
        name: "shots"
        when: windowShown
        function shot(name) {
            wait(500)
            var done = false
            // The window, not the item: popups (menus) live in its overlay.
            top.Window.window.contentItem.grabToImage(function(r) {
                r.saveToFile(Qt.resolvedUrl("out/" + name + ".png").toString().replace("file://", ""))
                done = true
            })
            tryVerify(function() { return done }, 3000)
        }
        function v() { return view.item }
        function setPage(nodes) {
            backend.layout = top.fixDepth(JSON.parse(JSON.stringify(nodes)), 1)
            wait(200)
        }
        function editorOf(obj) {
            var leaf = v().leafRegistry[obj]
            return leaf ? findChild(leaf, "") : null
        }
        function initTestCase() {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", Qt.resolvedUrl("dag.json"), false)
            xhr.send()
            if (xhr.responseText) top.dagSample = JSON.parse(xhr.responseText)
            win.item.light = true
            win.item.handle = "plucky-otter"
        }

        function test_01_landing() {
            backend.spaceId = ""
            wait(200)
            shot("01-landing")
            win.item.light = false
            shot("02-landing-dark")
            win.item.light = true
            backend.spaceId = "garden"
        }
        function test_03_page() {
            backend.comments = [{ tag: "c1", fragments: [{ quote: "comment", obj: top.oid("10"), start: 20 }],
                                  messages: ["Should we say more here?", "Maybe a picture of the fern!"] }]
            backend.presence = [{ name: "velvet-heron", color: "#e8590c", block: top.gid("13"), page: "p1", caret: 6 },
                                { name: "minty-lynx", color: "#7048e8", block: top.gid("2"), page: "p1", caret: 30 }]
            setPage(top.richPage)
            shot("03-page")
            win.item.light = false
            shot("04-page-dark")
            win.item.light = true
        }
        function test_05_scrolled() {
            var sv = findChild(v(), "docScroll")
            var flick = sv ? sv.contentItem : null
            if (flick) { flick.contentY = 520; wait(200) }
            shot("05-page-scrolled")
            if (flick) flick.contentY = 0
        }
        function test_06_slash_and_selection() {
            var leaf = v().leafRegistry[top.oid("15")]
            leaf.focusAt(0)
            wait(100)
            keyClick("/")
            wait(300)
            shot("06-slash-menu")
            keyClick(Qt.Key_Escape)
            var para = v().leafRegistry[top.oid("2")]
            para.focusAt(0)
            wait(100)
            keyClick(Qt.Key_Right, Qt.ShiftModifier)
            for (var i = 0; i < 9; i++) keyClick(Qt.Key_Right, Qt.ShiftModifier)
            wait(200)
            shot("07-selection-bar")
        }
        function test_08_empty_page() {
            backend.comments = []
            backend.presence = []
            backend.pageTitle = ""
            setPage([top.leaf("e1", [top.sp("")])])
            v().leafRegistry[top.oid("e1")].focusAt(0)
            shot("08-empty-page")
            backend.currentPage = ""
            wait(200)
            shot("09-no-page")
            backend.currentPage = "p1"
            backend.pageTitle = "Welcome to the garden"
        }
        function test_10_offline_and_error() {
            backend.offline = true
            backend.hubStatus = "offline"
            backend.statusMessage = "Offline · edits are kept and sync later"
            setPage(top.richPage)
            backend.error({ message: "Could not reach delivery: retrying" })
            shot("10-offline-error")
            backend.offline = false
            backend.hubStatus = "online"
            backend.statusMessage = "Online · 2 peers"
        }
        function test_11_dag() {
            if (!top.dagSample) return
            v().dagOpen = true
            wait(600)
            shot("11-dag")
            v().dagOpen = false
        }
    }
}
