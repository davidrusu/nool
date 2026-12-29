import QtQuick
import "said.js" as Said
import QtTest

// The view, the backend, the hub and the Typst engine, all real: run.sh in this folder.
// Each step leaves a picture of the window in the hub's folder.
Item {
    id: top
    width: 1280; height: 860
    property QtObject logos: Bridge { at: "http://127.0.0.1:47110/" }
    property string folder: ""
    Loader { id: loader; anchors.fill: parent; active: top.logos.backend !== null; source: "../../src/qml/NoolView.qml" }
    readonly property var win: loader.item
    readonly property var view: win ? win.side : null
    function here(name) { return String(Qt.resolvedUrl(name)).replace("file://", "") }
    function read(url) { var x = new XMLHttpRequest(); x.open("GET", url, false); x.send(); return x.responseText }

    TestCase {
        id: t
        name: "live"
        when: windowShown
        property int shot: 0
        function leaves() { return top.view.leaves() }
        function leaf(i) { var l = leaves(); return l[i < 0 ? l.length + i : i] }
        function texts() { return leaves().map(function(l) { return l.plainText() }) }
        function settled() {
            tryVerify(function() { return top.view.hub.queue.length === 0 && !top.view.hub.inflight }, 8000)
            wait(120)
        }
        function snap(name) {
            settled()
            grabImage(top).save(top.folder + "/" + ("0" + ++shot).slice(-2) + "-" + name + ".png")
        }
        function type(s) {
            for (var i = 0; i < s.length; i++) {
                if (s[i] === "\n") keyClick(Qt.Key_Return); else keyClick(s[i])
                wait(12)
            }
        }
        function init() {
            if (top.win && top.win.two) { top.win.command("closeOther"); tryVerify(function() { return top.win.canSplit }, 5000) }
            top.view.maps.lastEditSeq = {}
        }
        function initTestCase() {
            top.logos.ask("where").then(function(w) { top.folder = w })
            tryVerify(function() { return top.folder !== "" })
            top.logos.start(top.read("../../bc04/src/nool.rep"))
            tryVerify(function() { return top.view && top.view.session.ready }, 5000)
            top.view.hub.joinSpace("live")
            tryVerify(function() { return /^live~/.test(top.view.joinedSpace) }, 8000)
        }
        function fresh() {
            go(get("canvas_create_doc", { parent: "", typst: true }).node)
            mouseClick(leaf(0), 60, 10)
        }

        // From a key to its letter on the page.
        function keys(l) {
            var took = []
            tryVerify(function() { return l.ground.picture !== null })
            for (var i = 0; i < 30; i++) {
                var was = l.ground.picture.name, t0 = Date.now()
                keyClick("abcdefghij"[i % 10])
                while (l.ground.picture.name === was && Date.now() - t0 < 5000) wait(1)
                took.push(Date.now() - t0)
                if (Date.now() - t0 >= 5000) {
                    var c = top.view.caretBlock(), now = leaves().filter(function(x) { return x.object === l.object })[0]
                    fail("key " + i + " never shows: caret in " + (c && c.object === l.object ? "it at " + c.caretPos() : c ? "another" : "none") + ", its item " + (now === l ? "the same" : now ? "a new one" : "gone")
                         + ", text " + JSON.stringify((now || l).plainText().slice(0, 60)) + ", picture " + (l.ground.picture ? l.ground.picture.name + " of " + (l.made && l.made.picture ? l.made.picture.name : "-") : "none"))
                }
                wait(30)
            }
            took.sort(function(a, b) { return a - b })
            console.log("QA a key is on the page after", took[15], "ms, at worst", took[29])
        }
        function test_a_page() {
            snap("space")
            // As the canvas does.
            top.view.hub.call("canvas_create_doc", { parent: "", typst: true, x: 0, y: 0 }, function(r) { made = r })
            tryVerify(function() { return made !== null }, 5000)
            top.view.hub.openPage(made.node)
            tryVerify(function() { return top.view.currentPage === made.node && leaves().length > 0 }, 5000)
            snap("empty")
            mouseClick(leaf(0), 60, 10)
            keyClick(Qt.Key_Up); type("The first page"); keyClick(Qt.Key_Return)
            type("= Walks on a line\n")
            type("A walker takes a step to the *left* or to the *right*, each as likely, and we ask how _far_ it gets.")
            snap("typed")
            compare(texts(), ["= Walks on a line", "A walker takes a step to the *left* or to the *right*, each as likely, and we ask how _far_ it gets."])
            type("\n- one\ntwo\nthree\n\n")
            type("After the list $x^2 + y^2$ goes on")
            snap("list")
            compare(texts().slice(2), ["- one\n- two\n- three", "After the list $x^2 + y^2$ goes on"])
            keyClick(Qt.Key_Return)
            type("#let walk(n) = range(n).map(i => calc.sin(i))")
            snap("code")
            keyClick(Qt.Key_Escape)
            wait(900)
            snap("after code")
            verify(leaf(-1).hidden && !leaf(-1).written)
            compare(texts().length, 5)

            // From the slash menu, under what is there.
            mouseClick(leaf(3).ground, 150, 8)
            keyClick(Qt.Key_End)
            keyClick(Qt.Key_Return)
            type("/tab")
            snap("slash")
            keyClick(Qt.Key_Return)
            snap("table")
            type("Steps")
            snap("table typed")
            var tab = function(t) { for (var i = 0; i < t.length; i++) { keyClick(Qt.Key_Tab); type(t[i]) } }
            tab(["Left", "Right", "1", "0.5", "0.5", "2"])
            snap("table row")
            compare(texts()[4], "#table(\n  columns: (auto, auto, auto),\n  [*Steps*], [*Left*], [*Right*],\n  [1], [0.5], [0.5],\n  [2], [], [],\n)")
            // A picture, below the table.
            var table = leaf(4).object
            top.logos.ask("upload_image", { object: table, path: top.here("../../bc04/fixtures/many-hands/images/tp1-diamond.png") }).then(function(r) { up = r })
            tryVerify(function() { return up !== null }, 5000)
            snap("picture")
            // One click on a formula is to write in it.
            var f = leaf(3), sum = f.ground.things[0]
            mouseClick(f.ground, sum.x + sum.w / 2, sum.y + sum.h / 2)
            verify(f.formula && !f.opened, "a formula is written where it stands")
            type("+1")
            snap("formula")
            compare(f.ground.things.length, 0)
            verify(/\$x\^2 \+ y\^2\+1\$ goes on/.test(texts()[3]), texts()[3])
            keyClick(Qt.Key_Escape)
            snap("formula done")
            compare(f.ground.things.length, 1)
            // One on its own, with what it comes to under it, also while it is half written.
            keyClick(Qt.Key_End)
            type("\n$$frac(a, b) + alp")
            snap("equation")
            compare(texts()[4], "$ frac(a, b) + alp $")
            compare(leaf(4).ground.things.length, 0)
            type("ha$")
            snap("equation done")
            compare(leaf(4).ground.things.length, 1)
            // Bold by the key, a comment, undone.
            var l = leaf(1)
            mouseClick(l.ground, 10, 8)
            wait(600)
            mouseDoubleClickSequence(l.ground, 10 + 30, 8)
            snap("chosen")
            keyClick(Qt.Key_B, Qt.ControlModifier)
            snap("bold")
            compare(texts()[1].indexOf("A *walker* takes a step"), 0)
            keyClick(Qt.Key_Z, Qt.ControlModifier)
            settled()
            compare(texts()[1].indexOf("A walker takes a step"), 0)
            keys(l)
            for (var i = 0; i < 30; i++) keyClick(Qt.Key_Backspace)
            settled()
            top.view.hub.addComment(l.object, 2, 8)
            snap("comment")
            top.win.light = false
            snap("dark")
            top.win.light = true
            top.view.zoomOutToCanvas()
            var cv = findChild(top.win, "canvasView")
            wait(1000)
            var card = cv.cardItems.filter(function(c) { return c.key === cv.focusKey })[0], x = card.wx * cv.zoom + cv.tx
            verify(card.title !== "Formatting" && x > 100 && x < top.width / 2, "on its card, at " + x)
            snap("board")
        }
        property var up: null
        // Asks as the canvas does, and gives the answer.
        function get(method, args) {
            var r = null
            top.view.hub.call(method, args, function(a) { r = a }, function(e) { r = e })
            tryVerify(function() { return r !== null }, 5000)
            return r
        }
        function go(page) {
            top.view.canvasOpen = false
            top.view.hub.openPage(page)
            tryVerify(function() { return top.view.currentPage === page && leaves().length > 0 }, 5000)
            settled()
        }
        // Keys that come before the page is set again do what they do when it is not hurried. (But
        // for up and down, which go by where the lines are. Nor "`", which is not drawn alone.)
        function test_b_fast_is_as_slow() {
            var some = ["a", "b", " ", "n", "e", " ", "*", "_", "-", "=", "+", "1", ".", "x", "$", "\n", "\n", "\b", "\b", "<", ">"]
            top.view.typst.patience = 1e8
            var keys = { "\n": Qt.Key_Return, "\b": Qt.Key_Backspace, "<": Qt.Key_Left, ">": Qt.Key_Right }
            for (var seed = 1; seed <= 12; seed++) {
                var x = seed * 7919, typed = []
                for (var i = 0; i < 60; i++) { x = (x * 1103515245 + 12345) % 2147483648; typed.push(some[Math.floor(x / 65536) % some.length]) }
                var got = [0, 1].map(function(slow) {
                    go(get("canvas_create_doc", { parent: "", typst: true }).node)
                    mouseClick(leaf(0), 60, 10)
                    settled()
                    var trace = []
                    typed.forEach(function(k) {
                        // What is offered comes only to who waits for it.
                        top.view.hints.close()
                        if (keys[k] !== undefined) keyClick(keys[k]); else keyClick(k)
                        if (slow) settled()
                        var at = top.view.caretBlock()
                        trace.push(JSON.stringify([k, texts(), at ? top.view.leafIndex(at.object) : -1, at ? at.caretPos() : -1]))
                    })
                    settled()
                    return { texts: texts(), trace: trace }
                })
                var apart = got[1].trace.findIndex(function(l, i) { return l !== got[0].trace[i] })
                verify(JSON.stringify(got[0].texts) === JSON.stringify(got[1].texts),
                       "seed " + seed + "\nboth " + got[1].trace[apart - 1] + "\nfast " + got[0].trace[apart] + "\nslow " + got[1].trace[apart])
            }
        }
        // What is wrong is red, and all else is there: no code shows up.
        function test_d_mistakes() {
            top.view.typst.patience = 1200
            go(get("canvas_create_doc", { parent: "", typst: true }).node)
            mouseClick(leaf(0), 60, 10)
            type("= Broken\nSome text with @eq:nowhere in it\n- an item with $alp + x$ in it\nand another\n\nThe end")
            wait(1500)
            snap("mistakes")
            leaves().forEach(function(l) { verify(l.face && l.faceOnly && !l.opened, l.plainText()) })
            compare(leaf(1).made.mistakes.length + leaf(2).made.mistakes.length, 2)
            // Written on as anything is.
            keyClick(Qt.Key_Up)
            keyClick(Qt.Key_End)
            type(", done")
            settled()
            verify(/, done$/.test(leaf(2).plainText()), leaf(2).plainText())
        }
        // A space of research documents (lab/), each put on its page in one paste, as one would.
        readonly property var lab: ["Random walks", "An epidemic in three equations", "Contractions", "Notebook, week 52", "Pictures out of numbers", "Seventeen boats"]
        readonly property var boards: ({ "Reports": ["Random walks", "An epidemic in three equations", "Seventeen boats"], "Notes": ["Contractions", "Notebook, week 52", "Pictures out of numbers"] })
        function document(board, title) {
            var page = get("canvas_create_doc", { parent: board, typst: true }).node
            get("canvas_rename", { node: page, title: title })
            go(page)
            mouseClick(leaf(0), 60, 10)
            var text = top.read("lab/" + title + ".typ")
            if (text.indexOf('"boats.csv"') >= 0) {
                var up = null
                top.logos.ask("upload_image", { object: leaf(0).object, path: top.here("lab/boats.csv") }).then(function(r) { up = r })
                tryVerify(function() { return up !== null }, 5000)
                settled()
                text = text.replace("boats.csv", /"(.*)"/.exec(leaf(0).plainText())[1])
                leaf(0).edit({ pos: 0, removed: leaf(0).plainText().length, inserted: "" })
                leaf(0).focusAt(0)
            }
            leaf(0).paste(text.replace(/nool:\{(.*?)\}/g, function(_, name) { return "nool:" + pages[name] }))
            pages[title] = page
        }
        property var pages: ({})
        function formatting() { return Array.prototype.filter.call(top.logos.backend.pageRows, function(p) { return p.title === "Formatting" })[0].obj }
        // A picture of all of the page.
        function whole(name) {
            var was = top.height, host = findChild(top.win, "blocksHost")
            top.height = Math.max(was, Math.min(8000, host.height + 260))
            wait(200)
            snap(name)
            top.height = was
            wait(50)
        }
        // All is set, and drawn: until then the blocks still move.
        function allSet() { tryVerify(function() { return leaves().length > 0 && leaves().every(function(l) { return l.made && l.made.known && !l.made.waits && (!l.made.picture || !l.faceOnly || l.ground.picture) }) }, 60000) }
        function test_l_lab() {
            top.win.light = true
            var first = get("canvas_create_doc", { parent: "", typst: true }).node
            tryVerify(function() { return top.logos.backend.pageRows.length > 1 })
            pages = { "Formatting": formatting() }
            go(formatting())
            leaf(0).edit({ pos: 0, removed: leaf(0).plainText().length, inserted: top.read("lab/formatting.typ") })
            settled()
            var all = []
            for (var name in boards) {
                var board = get("canvas_create_board", { parent: "" }).node
                get("canvas_rename", { node: board, title: name })
                boards[name].forEach(function(title) { all.push([board, title]) })
            }
            all.push(["", "Start here"])
            all.forEach(function(it) {
                var t0 = Date.now()
                document(it[0], it[1])
                settled()
                allSet()
                console.log("QA", it[1], leaves().length, "blocks in", Date.now() - t0, "ms")
                top.view.leaveWriting()
                whole(it[1])
                leaves().forEach(function(l) { compare(l.made.mistakes.length, 0, it[1] + ": " + l.plainText().substring(0, 70) + ": " + JSON.stringify(l.made.mistakes)) })
                // Whatever drew it, a click on a figure is on the code for it; on a table, for the cell.
                leaves().filter(function(l) { return /^#figure\((?!\s*table)/.test(l.plainText()) }).forEach(function(l) {
                    verify(l.ground.things.some(function(t) { return t.from === 0 && t.w > 60 && t.h > 40 }), it[1] + ": " + l.plainText().substring(0, 70))
                })
            })
            go(first)
            get("delete_page", {})
            get("canvas_tidy", { board: "" })
            top.view.zoomOutToCanvas()
            wait(1000)
            var canvas = findChild(top.win, "canvasView"), faces = canvas.faces
            canvas.goTo({ k: "board", id: canvas.rootId })
            wait(1500)
            tryVerify(function() { return faces.at === null && faces.wanted.length === 0 }, 40000)
            wait(300)
            verify(boards["Reports"].concat(boards["Notes"], ["Start here"]).every(function(t) { return faces.of[pages[t]].parts.length > 0 }))
            snap("lab")
        }
        // A long page scrolls to its end and back, whatever the pointer is over.
        function test_l_scrolling() {
            go(pages["Random walks"]); allSet()
            var area = findChild(top.win, "docScroll"), page = area.contentItem, end = page.contentHeight - page.height, was = page.contentY
            verify(end > 200)
            function roll(dy, to) {
                for (var i = 0; i < 80 && Math.abs(page.contentY - to) > 1; i++) {
                    mouseWheel(area, area.width / 2, area.height / 2, 0, dy)
                    tryVerify(function() { return page.contentY !== was || Math.abs(page.contentY - to) <= 1 }, 1000, "it stands at " + was + " of " + to)
                    wait(60); was = page.contentY
                }
                fuzzyCompare(page.contentY, to, 1)
            }
            roll(-240, end); snap("the end of the page")
            roll(240, 0)
        }
        // The pictures of cards are kept no larger than they show, nor smaller.
        function test_l_small_pictures() {
            var v = top.view, cv = findChild(v, "canvasView"), faces = cv.faces
            v.zoomOutToCanvas()
            function sizes(what) {
                wait(900)
                tryVerify(function() { return faces.at === null && faces.wanted.length === 0 }, 40000)
                var seen = 0, held = 0
                ;(function look(item) {
                    for (var i = 0; i < item.children.length; i++) {
                        var c = item.children[i]
                        if (c.objectName !== "setPage") { look(c); continue }
                        ;(function each(at) {
                            for (var j = 0; j < at.children.length; j++) {
                                var p = at.children[j]
                                if (p.sourceSize === undefined) { each(p); continue }
                                tryVerify(function() { return p.status === Image.Ready }, 5000)
                                held += p.implicitWidth * p.implicitHeight * 4 / 1e6
                                if (!c.c.seen || !c.c.visible) { if (!c.c.seen) verify(c.halved === 4); continue }
                                var shown = p.width * c.c.px * Screen.devicePixelRatio, full = p.modelData.w * faces.dots
                                tryVerify(function() { return p.implicitWidth >= Math.min(shown, full) - 2 && p.implicitWidth <= Math.max(2 * shown, full / 16) + 2 }, 5000,
                                          what + ": " + p.implicitWidth + " for " + shown + " of " + full)
                                seen++
                            }
                        })(c)
                    }
                })(cv)
                verify(seen > 0, what)
                console.log("QA", what, seen, "pictures,", held.toFixed(1), "MB")
                return held
            }
            cv.goTo({ k: "root" })
            var far = sizes("the whole space")
            snap("small pictures")
            cv.goTo({ k: "card", key: Object.keys(cv.cardOf).filter(function(k) { return faces.of[cv.cardOf[k].obj] })[0] })
            sizes("one card")
            cv.goTo({ k: "root" })
            fuzzyCompare(sizes("the whole space again"), far, 0.5)
        }
        function test_l_writing() {
            // In a page that computes for a while, letters are as quick as elsewhere.
            go(pages["Random walks"])
            allSet()
            var l = leaves().filter(function(l) { return l.plainText().indexOf("*Question.*") === 0 })[0]
            mouseClick(l, 300, 10)
            keys(l)
            settled()
            var code = leaves().filter(function(l) { return l.plainText().indexOf("#let steps = 400") === 0 })[0]
            var text = code.plainText()
            code.edit({ pos: 13, removed: 3, inserted: "225" })
            var t1 = Date.now()
            settled()
            allSet()
            tryVerify(function() { return leaves().every(function(l) { return !l.made.waits }) }, 20000)
            console.log("QA other steps after", Date.now() - t1, "ms")
            verify(leaves().every(function(l) { return l.made.mistakes.length === 0 }))
            whole("fewer steps")
            keyClick(Qt.Key_Z, Qt.ControlModifier)
            settled()
            compare(code.plainText(), text)
            top.view.leaveWriting()
            go(pages["Contractions"])
            allSet()
            var t = leaves().filter(function(l) { return l.plainText().indexOf("#theorem") === 0 })[0]
            mouseClick(t, 300, 36)
            type("really ")
            wait(300)
            settled()
            verify(t.plainText().indexOf("really ") > 0)
            compare(t.made.mistakes.length, 0)
            snap("in a theorem")
            keys(t)
            top.view.leaveWriting()
            top.win.light = false
            wait(1500)
            allSet()
            whole("dark theorem")
            var w = top.width
            top.width = 560
            wait(1500)
            allSet()
            whole("narrow")
            go(pages["An epidemic in three equations"]); allSet(); whole("narrow epidemic")
            top.width = w
            wait(1200)
            allSet()
            whole("dark epidemic")
            top.view.zoomOutToCanvas()
            var faces = findChild(top.win, "canvasView").faces
            wait(1500)
            tryVerify(function() { return faces.at === null && faces.wanted.length === 0 }, 40000)
            wait(300)
            snap("dark lab")
            top.win.light = true
        }
        // What there is now, against how it is to be (said.js): the blocks, the caret, the mistakes.
        property string at: ""
        function say(what) {
            settled(); allSet()
            var c = top.view.caretBlock(), key = at + ": " + what
            var is = null
            function now() { return is = [texts(), c ? top.view.leafIndex(c.object) + ":" + c.caretPos() : "", leaves().map(function(l) { return l.made ? l.made.mistakes.length : -1 }).join("")] }
            // The page may be set once more for the last keys.
            for (var t0 = Date.now(); JSON.stringify(now()) !== JSON.stringify(Said.is[key]) && Said.is[key] !== undefined && Date.now() - t0 < 2000;) wait(20)
            if (Said.is[key] === undefined) console.log("SAID " + JSON.stringify(key) + ": " + JSON.stringify(is) + ",")
            else compare(JSON.stringify(is), JSON.stringify(Said.is[key]), key)
        }
        function clip(t) { top.view.putOnClipboard(t); top.view.whole.copied = null }  // as from elsewhere
        function test_x_latex() {
            at = "latex"
            fresh()
            type("Let $\\alpha + \\frac{a}{b}$ be"); say("latex inline")
            type("\n$$\\sum_{i=1}^{n} x_i \\leq \\sqrt{2}"); say("latex display"); snap("latex display")
            type("$"); say("left"); keyClick(Qt.Key_Return); type("next"); say("after display"); snap("latex done")
            keyClick(Qt.Key_Z, Qt.ControlModifier); keyClick(Qt.Key_Z, Qt.ControlModifier); say("undo 2")
        }
        function test_x_habits() {
            at = "habits"
            fresh()
            type("> a quote"); keyClick(Qt.Key_Return); type("more"); say("more"); keyClick(Qt.Key_Return); keyClick(Qt.Key_Return); say("out"); type("Out of it"); say("typed")
            keyClick(Qt.Key_Up); keyClick(Qt.Key_Up); keyClick(Qt.Key_Home); say("at quote start"); keyClick(Qt.Key_Backspace); say("unquoted")
            fresh()
            type("---\nA [link](https://x.org) and ~~no~~ ok, ~50 ms, C# in a//b by a@b.org, 3#."); say("habits"); snap("habits")
            keyClick(Qt.Key_Return); type("```python\nx = 1\n\ny = 2"); say("fence"); snap("fence")
            keyClick(Qt.Key_Escape); say("esc"); snap("fence done"); keyClick(Qt.Key_Down); say("down"); type("Then"); say("then"); keyClick(Qt.Key_Up); keyClick(Qt.Key_End); keyClick(Qt.Key_Return); type("z"); say("line in code"); keyClick(Qt.Key_Return); keyClick(Qt.Key_Return); say("out of code"); snap("fence then")
        }
        function test_x_refs() {
            at = "refs"
            fresh()
            type("= The first part\n$$e = m c^2$\nSee @"); snap("refs menu"); keyClick(Qt.Key_Return); say("ref 1")
            type(" and @eq"); snap("refs filter"); keyClick(Qt.Key_Return); type("."); say("ref 2"); snap("refs done")
            type(" mail a@b.org @nobody here"); say("not a ref"); keyClick(Qt.Key_Z, Qt.ControlModifier); keyClick(Qt.Key_Z, Qt.ControlModifier); say("undo")
        }
        function test_x_moving() {
            at = "moving"
            fresh()
            type("Above\n/tab"); keyClick(Qt.Key_Return); say("table")
            keyClick(Qt.Key_Down); say("down in table"); keyClick(Qt.Key_Down); say("down"); keyClick(Qt.Key_Down); say("down out of table")
            var tail = findChild(top.win, "pageTail"); mouseClick(tail, 100, 60); say("click below"); type("Below"); say("typed below"); snap("typed below")
            var up = null
            top.logos.ask("upload_image", { object: leaf(-1).object, path: top.here("../../bc04/fixtures/many-hands/images/tp1-diamond.png") }).then(function(r) { up = r })
            tryVerify(function() { return up !== null }, 5000); say("picture")
            var pic = leaf(-1); mouseClick(pic.ground, 60, 40); say("click picture"); snap("pic clicked")
            pic.shapePicture("35%"); say("narrow"); snap("pic narrow"); pic.shapePicture("caption"); say("caption"); snap("pic caption"); type("Two rings"); say("caption typed"); snap("pic captioned")
            keyClick(Qt.Key_Return); say("enter in caption"); keyClick(Qt.Key_Backspace); say("bs after caption")
            mouseClick(pic.ground, pic.ground.width / 2, 40); say("click figure"); snap("figure clicked"); keyClick(Qt.Key_Return); say("enter on figure"); type("After"); say("typed after"); snap("after figure")
            keyClick(Qt.Key_Home); keyClick(Qt.Key_Backspace); say("backspace to figure"); keyClick(Qt.Key_Left); say("left"); pic.focusAt(0); keyClick(Qt.Key_Backspace); say("backspace again"); snap("bs figure")
            mouseClick(leaf(0).ground, 10, 8); say("in first")
            keyClick(Qt.Key_A, Qt.ControlModifier); keyClick(Qt.Key_A, Qt.ControlModifier); snap("all chosen"); keyClick(Qt.Key_Backspace); say("all deleted"); snap("all deleted")
            keyClick(Qt.Key_Z, Qt.ControlModifier); say("undo all")
        }
        function test_x_menu() {
            at = "menu"
            fresh()
            type("Costs $5 and more, or $x$ of $10. No"); say("money")
            type("\n/tab"); keyClick(Qt.Key_Return); say("table")
            leaf(1).focusAt(1e9); type("/"); verify(top.view.slashMenu.visible); keyClick(Qt.Key_Escape); say("a menu after a table"); keyClick(Qt.Key_Backspace); say("and not")
        }
        // Through a page with find: the word that is lit is the one that is written over.
        function test_x_find_again() {
            fresh()
            type("One apple here.\nTwo apple there.")
            var find = function() { keyClick(Qt.Key_F, Qt.ControlModifier) }
            find(); type("apple"); keyClick(Qt.Key_Return); keyClick(Qt.Key_Escape); type("pear")
            find(); keyClick(Qt.Key_Return); keyClick(Qt.Key_Escape); type("fig")
            settled()
            compare(texts().join("|").indexOf("apple"), -1); compare(texts().join("|").match(/pear|fig/g).length, 2)
        }
        // A selection out of a table has all of it, and in a cell a name keeps its underscore.
        function test_x_a_table_goes_as_one() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#let half_of(a) = a / 2" })
            var table = "#table(columns: 2, [One], [Two], [a], [b])"
            top.view.openBlocks(leaf(0).object, [table, "The last line"])
            settled(); allSet()
            top.view.picked.set({ obj: leaf(1).object, pos: table.indexOf("b])") }, { obj: leaf(2).object, pos: 3 })
            compare(top.view.picked.markdown(), table + "\n\nThe")
            keyClick(Qt.Key_Backspace); settled()
            compare(texts().slice(1).join("|"), " last line")
            keyClick(Qt.Key_Z, Qt.ControlModifier); settled(); allSet()
            compare(leaf(1).plainText(), table)
            leaf(1).focusAt(table.indexOf("b])")); type("#half_of(8)"); settled()
            compare(leaf(1).plainText(), table.replace("[b]", "[#half_of(8)b]"))
        }
        function test_x_paste() {
            at = "paste"
            fresh()
            clip("# Title\n\nSome **bold** and *slanted* with $\\frac{1}{2}$.\n\n- a\n- b\n\n```python\nprint(1)\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nEnd [link](https://x.org)")
            keyClick(Qt.Key_V, Qt.ControlModifier); say("paste md"); snap("paste md"); keyClick(Qt.Key_Z, Qt.ControlModifier); say("undo paste")
            fresh(); type("Before ")
            clip("The \\emph{main} result is \\begin{equation} a = \\frac{b}{c} \\end{equation} as in \\cite{k}")
            keyClick(Qt.Key_V, Qt.ControlModifier); say("paste latex"); snap("paste latex")
            fresh()
            clip("a\tb\n1\t2\n3\t4"); keyClick(Qt.Key_V, Qt.ControlModifier); say("paste cells"); type("x"); say("typed after"); snap("paste cells")
        }
        // The page is put together from what each answer says is new. It is what the hub says when
        // it is asked for all of it.
        function test_x_told_piecemeal() {
            at = "piecemeal"
            fresh()
            clip("= One\n\nSome words\n\n#let k = 3\n\n#k\n\n#counter(heading).display()\n\nSome words\n\n$ x^2 $\n\n#k\n\n= Two\n\n#outline()")
            keyClick(Qt.Key_V, Qt.ControlModifier); settled()
            compare(leaves().length, 10)
            verify(top.view.caretBlock() === leaf(-1), "the caret is after what was pasted")
            var seed = 11, below = function(n) { seed = (seed * 48271) % 2147483647; return seed % n }
            var l = top.view.typst.look.split(" "), did = []
            var same = function() {
                settled()
                var r = null
                top.logos.backend.typeset({ width: Number(l[0]), scale: Number(l[1]), ink: l[2], open: [], writing: top.view.typst.writing || undefined, card: top.view.currentPage }).then(function(x) { r = x })
                tryVerify(function() { return r !== null }, 5000)
                compare(r.blocks.length, leaves().length)
                r.blocks.forEach(function(b) {
                    var m = top.view.typst.made[b.object], why = did.slice(-4).join(", ") + ": " + leaf(top.view.leafIndex(b.object)).plainText()
                    verify(m && !m.waits, why)
                    verify(m.old || Math.abs(m.height - b.height / 75) < 0.01, why)
                    if (!m.old) compare(m.picture ? m.picture.name : "", b.picture ? b.picture.name : "", why)
                    compare(m.mistakes.length, b.mistakes.length, why)
                    verify(top.view.leafOf(b.object).made === m, why)
                })
            }
            same()
            for (var i = 0; i < 60; i++) {
                var at = leaf(below(leaves().length)), what = below(6)
                at.focusAt(below(at.plainText().length + 1))
                did.push(["letter", "letter", "Enter", "Backspace", "undo", "k"][what] + " in " + at.plainText())
                if (what < 2) keyClick("a")
                else if (what === 2) keyClick(Qt.Key_Return)
                else if (what === 3) keyClick(Qt.Key_Backspace)
                else if (what === 4) keyClick(Qt.Key_Z, Qt.ControlModifier)
                else { at.setContent({ text: "#let k = " + i, spans: [{ text: "#let k = " + i, marks: [] }], embeds: [] }); at.focusAt(0); keyClick(Qt.Key_Space) }
                if (i % 3 === 2) same()
            }
            same()
        }
        // As one step, however many blocks.
        function test_x_a_long_paste() {
            at = "long paste"
            fresh(); type("ab"); keyClick(Qt.Key_Left)
            var many = []
            for (var i = 0; i < 250; i++) many.push("Paragraph " + i)
            clip(many.join("\n\n")); keyClick(Qt.Key_V, Qt.ControlModifier); settled()
            // (A long page is made a few blocks at a time.)
            tryVerify(function() { return leaves().length === 250 }, 5000)
            compare([leaf(0).plainText(), leaf(1).plainText(), leaf(-1).plainText()], ["aParagraph 0", "Paragraph 1", "Paragraph 249b"])
            compare([top.view.caretBlock() === leaf(-1), leaf(-1).caretPos()], [true, 13])
            var y = function() { return leaf(-1).mapToItem(top.view.docScroll, 0, 0).y }
            tryVerify(function() { return y() > 0 && y() < top.view.docScroll.height }, 2000, "and is in sight")
            keyClick(Qt.Key_Z, Qt.ControlModifier)
            tryVerify(function() { return leaves().length === 1 && leaf(0).plainText() === "ab" }, 5000)
        }
        // What every block shows, frame by frame, while `keys` are written: nothing goes away or
        // moves only to come back.
        property var frames: []
        FrameAnimation {
            id: camera
            running: false
            onTriggered: {
                var f = {}
                t.leaves().forEach(function(l) {
                    var p = t.findChild(l, "facePicture"), at = l.mapToItem(top.view.blocksHost, 0, 0)
                    f[l.object] = {
                        shown: !p || !p.visible ? "none" : p.status === Image.Ready || p.status === Image.Loading && p.retainWhileLoading ? "ready" : "blank",
                        opacity: p ? p.opacity.toFixed(2) : "", y: Math.round(at.y), height: Math.round(l.height),
                        source: !l.faceOnly && !l.hidden, defs: l.defs.height, mistake: l.defs.mistake,
                    }
                })
                t.frames.push(f)
            }
        }
        function flickers(what, act) {
            settled(); allSet()
            frames = []
            camera.start()
            act()
            settled()
            camera.stop()
            var out = {}, n = 0
            for (var i = 1; i < frames.length; i++) for (var o in frames[i]) for (var k in frames[i][o]) {
                var a = frames[i - 1][o], b = frames[i][o][k]
                if (k === "shown" && b === "blank") { out[k + " blank"] = (out[k + " blank"] || 0) + 1; n++; continue }
                if (!a || a[k] === b) continue
                for (var j = i + 1; j < frames.length && j < i + 40; j++) if (frames[j][o] && frames[j][o][k] === a[k]) {
                    var of = top.view.leafIndex(o) + " " + k + " " + a[k] + ">" + b + " for " + (j - i)
                    out[of] = (out[of] || 0) + 1; n++
                    break
                }
            }
            console.log("QA flicker,", what + ":", frames.length, "frames", JSON.stringify(out))
            return n
        }
        function test_x_flicker() {
            var slowly = function(s) { for (var i = 0; i < s.length; i++) { keyClick(s[i]); wait(45) } }
            fresh()
            type("= A title\nSome words that go on for a while, so that this has more than one line of them, and then some.\n")
            type("#let size = 4\n\nThe size is #size and that is that.\nThe last one")
            settled()
            var n = 0
            mouseClick(leaf(1).ground, 200, 10)
            n += flickers("words", function() { slowly("hello there you ") })
            n += flickers("a new line", function() { slowly("and so on until there is another line of it, which moves the rest down") })
            n += flickers("bold", function() { slowly(" *bold* and _more_ ") })
            n += flickers("a formula", function() { slowly(" $x^2 + alpha$ then") })
            n += flickers("a call", function() { slowly(" #size there") })
            n += flickers("parting", function() { for (var i = 0; i < 4; i++) { keyClick(Qt.Key_Return); wait(150); keyClick("a"); wait(100) } })
            n += flickers("joining", function() { for (var i = 0; i < 4; i++) { keyClick(Qt.Key_Backspace); wait(100); keyClick(Qt.Key_Backspace); wait(150) } })
            var code = leaves().filter(function(l) { return l.plainText().indexOf("#let") === 0 })[0]
            code.focusAt(13)
            wait(300)
            n += flickers("code", function() { slowly(" + 12 * 3 ") })
            verify(n === 0, n + " flickers")
        }
        // Clicks a button in a block's margin.
        function beside(l, name) {
            var b = findChild(l, name), p = b.mapToItem(top, b.width / 2, b.height / 2)
            verify(b.visible, name)
            mouseMove(top, p.x, p.y); wait(150); mouseClick(top, p.x, p.y); settled()
        }
        // What code of another block draws is a thing too: a click chooses it, and its code is beside it.
        function test_x_figure() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#let draw(it) = box(width: 200pt, height: 90pt, stroke: 1pt, it)" })
            top.view.openBlocks(leaf(0).object, ["#figure(draw[], caption: [So it is])", "The end"])
            settled(); allSet()
            var l = leaf(1), f = l.ground
            verify(f.things.length > 0, "the figure is a thing")
            var it = f.things[0]
            mouseClick(f, it.x + it.w / 2, it.y + it.h / 2)
            verify(l.chosenCode)
            snap("figure chosen")
            compare(findChild(l, "selBar").visible, false, "all there is to do is in the margin")
            beside(l, "codeButton")
            verify(l.opened && !l.faceOnly)
            compare(findChild(l, "selBar").visible, false)
            snap("figure code")
            var c = l.plainText().length
            l.edit({ pos: c, removed: 0, inserted: " #nope" }); wait(900); snap("figure code wrong")
            l.edit({ pos: c, removed: 6, inserted: "" }); wait(700); settled()
            keyClick(Qt.Key_Escape)
            settled(); wait(600)
            // Its caption is still text.
            f = leaf(1).ground
            var on = f.lines[0]
            mouseClick(f, on.stops[on.stops.length - 1].x + 1, on.y + on.h / 2)
            verify(!leaf(1).chosenCode)
            type(" now")
            settled()
            verify(leaf(1).plainText().indexOf("[So it is now]") > 0, leaf(1).plainText())
        }
        // Every block has its code a click away, and only by that.
        function test_x_show_code() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#let many = 40\n#let twice = many * 2" })
            var srcs = ["= A heading", "Some *bold* words, and #many of them.", "- one\n- two", "$ x^2 + y^2 = 1 $", "#figure(box(width: 200pt, height: 60pt, stroke: 1pt), caption: [So it is])", "Last"]
            top.view.openBlocks(leaf(0).object, srcs)
            settled(); allSet(); top.view.leaveWriting(); mouseMove(top, 5, 5); wait(300)
            function button(i) { return findChild(leaf(i), "codeButton") }
            function shown() { return leaves().filter(function(l) { return findChild(l, "codeButton").visible || findChild(l, "defsCode").visible }).length }
            function press(b) {
                var p = b.mapToItem(top, b.width / 2, b.height / 2)
                mouseMove(top, p.x, p.y); wait(200)
                verify(b.visible)
                mouseClick(top, p.x, p.y); settled()
            }
            compare(shown(), 0, "nothing stands there unasked")
            for (var i = 1; i <= 5; i++) {
                var l = leaf(i), h = l.height, on = l.mapToItem(top, 80, h / 2)
                mouseMove(top, on.x, on.y); wait(250)
                verify(button(i).visible, srcs[i - 1]); compare(shown(), 1); compare(l.height, h)
                if (i === 2) snap("offered")
                press(button(i))
                verify(l.opened && !l.faceOnly && l.paired && l.written, srcs[i - 1])
                compare(l.plainText(), srcs[i - 1])
                wait(200); snap("code " + i)
                if (i === 5) { top.win.light = false; wait(400); snap("code dark"); top.win.light = true; wait(300) }
                press(button(i))
                verify(!l.opened && l.faceOnly && l.editorFocused, "put away, and still written in")
                top.view.leaveWriting(); mouseMove(top, 5, 5); wait(300)
                compare(shown(), 0); compare(l.height, h)
            }
            // By a key, with the caret where it was; a click on the words is no more than that.
            var w = leaf(2)
            mouseMove(w.ground, 60, 8); wait(250); mouseClick(w.ground, 60, 8); settled()
            verify(!w.opened && w.faceOnly); verify(button(2).visible, "the pointer is there")
            var c = w.caretPos()
            keyClick(Qt.Key_Slash, Qt.ControlModifier); settled()
            verify(w.opened); compare(w.caretPos(), c)
            keyClick(Qt.Key_Slash, Qt.ControlModifier); settled()
            verify(!w.opened && w.faceOnly && w.editorFocused)
            // What only defines has it in the margin.
            top.view.leaveWriting(); settled()
            var d = leaf(0), m = d.defs.mapToItem(top, 30, 8)
            verify(d.hidden)
            mouseMove(top, m.x, m.y); wait(250)
            snap("offered in the margin")
            top.win.light = false; wait(400); snap("offered dark"); top.win.light = true; wait(300)
            press(findChild(d, "defsCode"))
            verify(d.opened && !d.hidden)
            wait(200); snap("code of definitions")
            press(button(0))
            verify(d.hidden && !d.written)
            // Beside little room it is a sign.
            var wide = top.width
            top.width = 640; wait(500); allSet()
            var n = leaf(2).mapToItem(top, 80, 8)
            mouseMove(top, n.x, n.y); wait(300)
            verify(button(2).visible); snap("offered narrow")
            press(button(2)); verify(leaf(2).opened); snap("code narrow")
            press(button(2)); verify(!leaf(2).opened)
            top.width = wide; wait(300)
        }
        // In a table a click is to write in the cell; how to see the code is said above it.
        function test_x_table_code() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "Words" })
            top.view.openBlocks(leaf(0).object, ["#figure(table(columns: 2, [One], [Two], [a], [#(1 + 2)]), caption: [So it is])"])
            settled(); allSet()
            var l = leaf(1), f = l.ground, bar = findChild(l, "selBar"), code = l.plainText()
            var one = f.lines[0]
            mouseMove(f, one.stops[1].x + 3, one.y + one.h / 2)
            mouseClick(f, one.stops[1].x, one.y + one.h / 2)
            settled()
            verify(!bar.visible && findChild(l, "codeButton").visible && !l.opened && !l.chosenCode)
            compare(code.substring(l.caretPos() - 2, l.caretPos() + 2), "[One")
            snap("table pointed")
            type("x")
            keyClick(Qt.Key_Backspace); settled()
            // A number that is worked out is all there is to choose there.
            var sum = f.things.filter(function(t) { return code.substring(t.from, t.to) === "#(1 + 2)" })[0]
            mouseClick(f, sum.x + sum.w / 2, sum.y + sum.h / 2)
            verify(!bar.visible && l.chosenCode)
            mouseClick(f, one.stops[1].x, one.y + one.h / 2)
            beside(l, "codeButton")
            verify(l.opened && !l.faceOnly && l.plainText() === code)
            verify(findChild(l, "pair").visible)
            snap("table code")
            top.win.light = false; wait(400); settled(); snap("table code dark"); top.win.light = true; wait(300)
            mouseClick(leaf(0).ground, 10, 8)
            settled()
            verify(!bar.visible)
        }
        // A number in the margin is dragged, and the page goes along.
        function test_x_turned() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#let many = 40\n#let part = 0.25cm // wide\n#let twice = many * 2" })
            top.view.openBlocks(leaf(0).object, ["There are #many of them, twice that is #twice."])
            settled(); allSet()
            top.view.leaveWriting()
            settled()
            var l = leaf(0), code = l.plainText()
            var drag = function(name, up, mod) {
                var row = findChild(l.defs, "def:" + name), at = row.mapToItem(top, row.width - 6, 8)
                mouseMove(top, at.x, at.y); wait(30)
                mousePress(top, at.x, at.y)
                for (var i = 1; i <= 10; i++) { mouseMove(top, at.x, at.y - up * i / 10, 20, Qt.LeftButton, mod || Qt.NoModifier) }
                snap("turning " + name)
                mouseRelease(top, at.x, at.y - up)
                settled(); allSet()
            }
            drag("many", 30)
            compare(l.plainText(), code.replace("40", "47"))
            verify(l.hidden && !l.written && !top.view.picked.active, "it is not gone into")
            tryVerify(function() { return l.made.defs[2].value === "94" }, 3000)
            drag("part", -20)
            compare(l.plainText(), code.replace("40", "47").replace("0.25cm", "0.20cm"))
            drag("many", -400)
            compare(l.plainText(), code.replace("40", "-53").replace("0.25cm", "0.20cm"))
            drag("many", 30)
            compare(l.plainText(), code.replace("40", "-46").replace("0.25cm", "0.20cm"))
            // What is worked out is not dragged.
            drag("twice", 30)
            compare(l.plainText(), code.replace("40", "-46").replace("0.25cm", "0.20cm"))
            top.view.undo(false); settled(); top.view.undo(false); settled()
            compare(l.plainText(), code.replace("40", "47").replace("0.25cm", "0.20cm"))
            top.view.undo(false); settled(); top.view.undo(false); settled()
            compare(l.plainText(), code)
            // Twice in a row, with Shift the second time; and a click on the name goes to it.
            drag("many", 20); drag("many", 20, Qt.ShiftModifier)
            compare(l.plainText(), code.replace("40", "95"))
            var row = findChild(l.defs, "def:many")
            mouseClick(row, 16, 8); settled()
            verify(l.written && !l.hidden)
            compare(l.plainText().substring(0, l.caretPos()), "#let many = 95")
        }
        // A value in the margin is set in a field: typed, or by the arrows.
        function test_x_set() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#let many = 40\n#let part = 0.25cm // wide\n#let who = \"Ada\"\n#let twice = many * 2" })
            top.view.openBlocks(leaf(0).object, ["#who has #many of them, twice that is #twice."])
            settled(); allSet(); top.view.leaveWriting(); settled()
            var l = leaf(0), was = l.plainText(), field = findChild(l, "valueField")
            function on(name) {
                var row = findChild(l.defs, "def:" + name), at = row.mapToItem(top, row.width - 6, 8)
                mouseMove(top, at.x, at.y); wait(60); mouseClick(top, at.x, at.y); settled()
            }
            on("many"); verify(field.visible && field.activeFocus && l.hidden); compare(field.text, "40"); snap("value field")
            keyClick(Qt.Key_Up); keyClick(Qt.Key_Up); keyClick(Qt.Key_Down); settled()
            compare(field.text, "41"); compare(l.plainText(), was.replace("40", "41")); verify(field.visible && field.activeFocus)
            keyClick(Qt.Key_Up, Qt.ShiftModifier); settled(); compare(field.text, "51")
            type("12"); keyClick(Qt.Key_Return); settled(); allSet()
            verify(!field.visible && !l.written && l.hidden); compare(l.plainText(), was.replace("40", "12"))
            tryVerify(function() { return l.made.defs[3].value === "24" }, 3000)
            top.view.undo(false); settled(); compare(l.plainText(), was, "all of it is one step")
            // With a unit, which is kept, or another; what is no value is not taken; Escape puts it back.
            on("part"); compare(field.text, "0.25cm"); keyClick(Qt.Key_Down); type("2"); settled(); compare(field.text, "2cm")
            field.selectAll(); type("3 +"); keyClick(Qt.Key_Return); verify(field.visible && !field.good); snap("value wrong")
            field.selectAll(); type("3mm"); keyClick(Qt.Key_Return); settled(); compare(l.plainText(), was.replace("0.25cm", "3mm"))
            on("part"); keyClick(Qt.Key_Up); keyClick(Qt.Key_Up); keyClick(Qt.Key_Escape); settled(); compare(l.plainText(), was.replace("0.25cm", "3mm"))
            // A text; and leaving by a click takes it.
            on("who"); compare(field.text, "\"Ada\""); field.selectAll(); type("\"Eve\"")
            mouseClick(leaf(1).ground, 30, 8); settled(); allSet()
            verify(!field.visible); compare(l.plainText(), was.replace("0.25cm", "3mm").replace("Ada", "Eve"))
            // What is worked out has no field.
            top.view.leaveWriting(); settled(); on("twice"); verify(!field.visible && l.written)
            // From the block, and back to it.
            on("many"); verify(field.visible && !l.hidden, "it stays open"); type("7"); keyClick(Qt.Key_Return); settled()
            verify(l.written && l.editorFocused && !field.visible)
        }
        // On a page that takes its time each number that is given is seen, and the next is the one
        // the pointer is at by then.
        function test_x_turned_slowly() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#let many = 40\n#let sum = range(many * 6000).map(i => calc.sin(i) * calc.cos(i)).sum()" })
            top.view.openBlocks(leaf(0).object, ["There are #many of them, to #sum."])
            settled(); allSet()
            top.view.leaveWriting(); settled()
            var l = leaf(0), given = [], seen = [], t0 = 0
            var note = function() { var n = l.plainText().match(/many = (\d+)/)[1]; if (given[given.length - 1] !== n) given.push(n) }
            var see = function() { var n = l.made.defs[0].value; if (!l.made.waits && !leaf(1).made.waits && seen[seen.length - 1] !== n) seen.push(n) }
            var row = findChild(l.defs, "def:many"), at = row.mapToItem(top, row.width - 6, 8)
            mouseMove(top, at.x, at.y); wait(30)
            mousePress(top, at.x, at.y)
            for (var i = 1; i <= 150; i++) { mouseMove(top, at.x, at.y + i, 8); note(); see() }
            var late = Date.now();
            for (i = 149; i >= 100; i--) { mouseMove(top, at.x, at.y + i, 8); note(); see() }
            mouseRelease(top, at.x, at.y + 100)
            t0 = Date.now()
            compare(l.plainText().indexOf("#let many = 15\n"), 0)
            tryVerify(function() { return l.made.defs[0].value === "15" && !l.made.waits && !leaf(1).made.waits }, 5000)
            console.log("QA given", given.join(" "), "seen", seen.join(" "), "the last after", Date.now() - t0, "ms")
            verify(given.length > 3 && given.length <= seen.length + 2, "none is given before the last is seen")
        }
        // An agent works on a page with somebody: each sees what the other does, and undoes their own.
        function agent(tool, args) {
            var r = null
            logos.ask("agent", { name: "Claude Code", tool: tool, args: Object.assign({ space: top.view.joinedSpace }, args) }).then(function(a) { r = a })
            tryVerify(function() { return r !== null }, 20000)
            return r.closed ? "" : r.content.map(function(c) { return c.text || c.mimeType }).join("\n")
        }
        function test_x_agents() {
            var panel = top.view.agentsPanel
            compare(agent("list_spaces", {}), "", "nobody is let in at first")
            panel.ask(); tryVerify(function() { return panel.known }); wait(200); snap("agents off")
            var toggle = findChild(panel.contentItem, "agentsToggle")
            mouseClick(toggle); tryVerify(function() { return panel.on }, 3000)
            // Into this space, for that is what was on the screen; and what they may do there is chosen.
            function may() { var s = panel.spaces.find(function(s) { return s.space === top.view.joinedSpace }); return s ? s.may : "" }
            tryVerify(function() { return may() === "edit" }, 3000)
            function choose(what) { mouseClick(findChild(panel.contentItem, "may " + what)); tryVerify(function() { return may() === what }, 3000) }
            choose("read"); verify(agent("list_spaces", {}).indexOf("only read it") > 0)
            choose("nothing"); verify(agent("list_spaces", {}).indexOf("not let agents") > 0)
            choose("edit"); wait(200)
            // The last cursor it was given, which every change is made at.
            function cursor(said) { at = /cursor (\w+)/.exec(said)[1]; return said }
            var at = "", id = cursor(agent("create_page", { title: "Tides", blocks: ["= A first look", "#let heights = (1.2, 2.4, 3.1)", "The highest is #calc.max(..heights) m.", "Written by both"] })).split(" ")[1]
            tryVerify(function() { return panel.agents.length === 1 }, 4000); wait(200); snap("agents on")
            top.win.light = false; wait(200); snap("agents dark"); top.win.light = true
            panel.close(); wait(200)
            var page = ""
            tryVerify(function() { var p = logos.backend.pageRows.filter(function(p) { return p.title === "Tides" })[0]; page = p ? p.obj || p.object || p.page : ""; return page.indexOf(id) === 0 }, 5000)
            go(page); allSet()
            compare(texts().length, 4)
            // It writes where the user does, before the caret, which stays where it is in the words.
            var l = leaf(3); l.focusAt(l.plainText().length); type(", now")
            settled()
            // Since it read the page the user has written on in this block.
            var said = cursor(agent("edit", { cursor: at, steps: [{ do: "replace", block: l.object, old: "Written by both", new: "This is written by both" }] }))
            verify(said.indexOf("changed this block since your cursor too") > 0 && said.indexOf("This is written by both, now") > 0, said)
            tryVerify(function() { return leaf(3).plainText() === "This is written by both, now" }, 5000)
            // Its caret is by the last letter it wrote, and stays there while the user writes before it.
            var its = null
            tryVerify(function() { its = findChild(leaf(3), "remoteCaret"); return its !== null }, 8000)
            function by() { return leaf(3).plainText().substring(0, its.at) }
            compare(by(), "This is written"); wait(300); snap("its caret")
            leaf(3).focusAt(0); type("Oh. ")
            compare(by(), "Oh. This is written", "at once")
            settled(); wait(3500)
            compare(by(), "Oh. This is written", "as the hub has it")
            leaf(3).focusAt(4); for (var i = 0; i < 4; i++) keyClick(Qt.Key_Backspace)
            compare(by(), "This is written")
            settled(); leaf(3).focusAt(leaf(3).plainText().length)
            type("!"); settled()
            compare(leaf(3).plainText(), "This is written by both, now!")
            said = cursor(agent("edit", { cursor: at, steps: [{ do: "insert", blocks: ["#table(columns: 3, ..heights.map(str))"], after: leaf(2).object }] }))
            verify(said.indexOf("wait_for_changes") > 0, "the user wrote on: " + said)
            verify(cursor(agent("wait_for_changes", { cursor: at })).indexOf("now!") > 0)
            tryVerify(function() { return texts().length === 5 }, 5000)
            compare(top.view.leafIndex(top.view.caretBlock().object), 4)
            tryVerify(function() { return top.view.presence.some(function(p) { return p.name === "Claude Code" && p.block === leaf(3).origin }) }, 8000, "it is seen")
            allSet(); wait(300); snap("agent here")
            verify(agent("read_page", { page: id }).indexOf("This is written by both, now!") > 0)
            var wrote = agent("page_history", { page: id })
            verify(/Claude Code, for \S/.test(wrote), "whose it is: " + wrote); verify(/: (?!Claude Code).* wrote in/.test(wrote), "the user too: " + wrote)
            verify(agent("list_spaces", {}).indexOf("your user") > 0)
            // All the user wrote, and nothing of the agent's.
            for (var u = 0; u < 6 && leaf(4).plainText() !== "This is written by both"; u++) { keyClick(Qt.Key_Z, Qt.ControlModifier); settled() }
            compare([texts().length, leaf(4).plainText()].join(), "5,This is written by both")
            compare(cursor(agent("undo", { cursor: at })).indexOf("undone"), 0); compare(cursor(agent("undo", { cursor: at })).indexOf("undone"), 0)
            tryVerify(function() { return texts().length === 4 && leaf(3).plainText() === "Written by both" }, 5000)
            panel.ask(); tryVerify(function() { return panel.known }); wait(200); mouseClick(toggle); tryVerify(function() { return !panel.on }, 3000)
            panel.close()
            compare(agent("list_spaces", {}), "")
        }
        // Made on the landing page, its link copied, left, and opened by the link.
        function test_x_private() {
            fresh()
            var live = top.view.joinedSpace
            top.view.hub.leaveSpace(); tryVerify(function() { return top.view.joinedSpace === "" }, 5000); wait(900)
            var field = findChild(top.win, "spaceField"), join = findChild(top.win, "joinButton")
            snap("landing")
            field.text = "lab"; snap("landing new")
            mouseClick(join)
            tryVerify(function() { return /^lab~[0-9a-f]{16}$/.test(top.view.joinedSpace) }, 5000)
            var space = top.view.joinedSpace
            fresh(); type("only for us"); settled()
            var panel = findChild(top.win, "peoplePanel"); panel.ask(); tryVerify(function() { return panel.known }, 3000); snap("people private")
            var link = panel.invite; verify(/^nool:lab~[0-9a-f]{64}$/.test(link))
            panel.close(); top.view.hub.leaveSpace(); tryVerify(function() { return top.view.joinedSpace === "" }, 5000); wait(600)
            field.text = link; snap("landing link"); verify(join.enabled); mouseClick(join)
            tryVerify(function() { return top.view.joinedSpace === space }, 5000)
            tryVerify(function() { return texts().join("").indexOf("only for us") >= 0 }, 5000); snap("back by the link")
            top.view.hub.leaveSpace(); tryVerify(function() { return top.view.joinedSpace === "" }, 5000); wait(300); snap("landing after")
            top.view.hub.joinSpace(live); tryVerify(function() { return top.view.joinedSpace === live }, 5000)
        }
        // From the margin, on what is chosen or on the whole block; what is typed next is the comment.
        function test_x_comment() {
            fresh()
            top.view.openBlocks(leaf(0).object, ["Some words to talk about", "#figure(box(width: 200pt, height: 60pt, stroke: 1pt), caption: [So it is])"])
            settled(); allSet()
            function ask(i, x, y, says, once) {
                var l = leaf(i), n = top.view.comments.length
                mouseMove(l.ground, x, y); wait(700); if (once) mouseClick(l.ground, x, y); else mouseDoubleClickSequence(l.ground, x, y); wait(300)
                snap("comment offered " + i)
                beside(l, "commentButton")
                tryVerify(function() { return top.view.comments.length === n + 1 }, 3000, "it is there")
                tryVerify(function() { var f = top.view.Window.activeFocusItem; return f && f.objectName === "replyField" }, 3000)
                type(says); keyClick(Qt.Key_Return); settled()
                tryVerify(function() { return top.view.comments.some(function(t) { return t.messages.some(function(m) { return m.text === says }) }) }, 3000)
                snap("comment said " + i)
            }
            ask(1, 60, 8, "which ones?")
            compare(top.view.comments[0].fragments.length, 1); compare(leaf(1).plainText(), "Some words to talk about")
            ask(2, leaf(2).ground.width / 2, 30, "wider please", true)
            // With nothing chosen, on the whole block; and in little room.
            top.view.leaveWriting(); top.width = 760; wait(500); allSet()
            var w = leaf(1).mapToItem(top, 80, 8); mouseMove(top, w.x, w.y); wait(300); snap("comment narrow")
            beside(leaf(1), "commentButton")
            tryVerify(function() { return top.view.comments.length === 3 }, 3000)
            compare(top.view.comments.filter(function(t) { return t.fragments[0].quote === "Some words to talk about" }).length, 1)
            top.width = 1280; wait(400); allSet()
            // What it is on is told in a line, however long that is, with the check beside it.
            leaf(2).edit({ pos: 8, removed: 0, inserted: "\n  // a long one\n".repeat(20) }); settled(); allSet(); wait(300)
            var quotes = [], checks = []
            ;(function walk(it) {
                if (it.objectName === "commentQuote") quotes.push(it)
                if (it.objectName === "resolveButton") checks.push(it)
                for (var i = 0; i < it.children.length; i++) walk(it.children[i])
            })(top.view)
            compare(quotes.map(function(q) { return q.text }).sort(), ["So it is", "Some words to talk about", "words"])
            quotes.concat(checks).forEach(function(q) { verify(q.height <= 26, q.height) })
            snap("comments in a line")
        }
        // Emacs keys go by what the page says, not by its source.
        // A page's title is in the font of its text, and so is its card's.
        function test_x_title_font() {
            var v = top.view, f = v.titleField.font
            fresh(); allSet()
            compare(v.typst.font, "Libertinus Serif"); compare(f.family, "Libertinus Serif")
            var page = v.currentPage
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#set text(font: \"New Computer Modern\")\nSome words" })
            settled(); allSet()
            tryCompare(v.typst, "font", "New Computer Modern"); compare(v.titleField.font.family, v.typst.face("New Computer Modern"))
            verify(v.typst.face("New Computer Modern") !== v.typst.face("Libertinus Serif"))
            v.hub.renamePage(page, "A page of its own"); settled(); snap("title font")
            v.zoomOutToCanvas()
            var faces = findChild(v, "canvasView").faces
            tryVerify(function() { return faces.of[page] && faces.of[page].font === "New Computer Modern" }, 20000)
            snap("title font on a card")
        }
        // `=` is text until there is a space after it.
        function test_x_a_mark_begins() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#set heading(numbering: \"1.\")" }); settled()
            top.view.openBlocks(leaf(0).object, ["x"]); settled(); allSet()
            var l = leaf(1), high = l.made.height
            l.focusAt(1); keyClick(Qt.Key_Backspace); settled()
            type("="); say(); compare(l.plainText(), "="); compare(l.made.height, high, "no heading yet")
            type("S"); say(); compare(l.made.height, high)
            keyClick(Qt.Key_Backspace); type(" "); say(); type("S"); say(); compare(l.plainText(), "= S"); verify(l.made.height > high, "a heading")
            snap("a heading begins")
        }
        // Two sides of the window: each a whole Nool, of one space and one person.
        function test_x_two_sides() {
            var w = top.win, one = w.side
            fresh(); one.hub.renamePage(one.currentPage, "Shared"); type("= Together\nwords"); settled(); allSet()
            var page = one.currentPage
            verify(!findChild(w, "sidePath").visible)
            type(" here"); keyClick(Qt.Key_X, Qt.MetaModifier); keyClick(Qt.Key_3)
            verify(w.two, "C-x 3"); compare(w.side, one, "the keys stay")
            tryVerify(function() { return w.other && w.other.currentPage === page && w.other.leaves().length === 2 }, 8000)
            var two = w.other
            verify(two !== one && two.maps !== one.maps)
            tryVerify(function() { return two.typst.made[two.leaves()[1].object] }, 8000)
            compare(one.leaves()[1].plainText(), "words here"); compare(two.leaves()[1].plainText(), "words here")
            verify(two.x === 0 && Math.abs(two.width - w.width / 2) < 2 && Math.abs(one.width - two.width) < 2)
            snap("two sides")
            // What is written on one shows on the other, set there too.
            type(", now"); settled()
            tryVerify(function() { return two.leaves()[1].plainText() === "words here, now" }, 5000)
            compare(texts()[1], "words here, now")
            // Across, and undone there: it is the page's, not the side's.
            keyClick(Qt.Key_X, Qt.MetaModifier); keyClick(Qt.Key_O)
            compare(w.side, two); compare(one.leaves()[1].written, false)
            var l = two.leaves()[1]; l.focusAt(1e9); wait(1100); type("!"); settled()
            tryVerify(function() { return one.leaves()[1].plainText() === "words here, now!" }, 5000)
            two.undo(false); settled();
            tryVerify(function() { return one.leaves()[1].plainText() === "words here, now" }, 5000)
            // Others are none: the two are one person.
            wait(1500)
            compare(one.presence.length, 0); compare(two.presence.length, 0)
            // Another page there, and the boards; here the page stays.
            var second = get("canvas_create_doc", { parent: "", typst: true }).node
            two.hub.openPage(second)
            tryVerify(function() { return two.currentPage === second }, 5000); compare(one.currentPage, page)
            two.zoomOutToCanvas(); tryVerify(function() { return two.canvasOpen }); verify(!one.canvasOpen)
            wait(600); snap("two sides, a canvas")
            // A click goes over to the other.
            mouseClick(one.leaves()[1].ground, 30, 8); compare(w.side, one)
            type("x"); settled(); verify(/x/.test(one.leaves()[1].plainText()))
            // Closed: the other has the window, and all of it is kept.
            keyClick(Qt.Key_X, Qt.MetaModifier); keyClick(Qt.Key_0)
            verify(!w.two); compare(w.side, two)
            tryVerify(function() { return w.canSplit }, 5000, "the first seat is free")
            compare(two.width, w.width); verify(two.canvasOpen); compare(two.joinedSpace.indexOf("live~"), 0)
            // Its place is there again, with what was on it when it comes back.
            two.readPage(page); tryVerify(function() { return two.leaves().length === 2 }, 5000)
            verify(/x/.test(two.leaves()[1].plainText()))
            w.split(); tryVerify(function() { return w.other && w.other.currentPage === page && w.other.leaves().length === 2 }, 8000)
            w.command("closeSide"); tryVerify(function() { return w.canSplit }, 5000)
            tryVerify(function() { return top.view.currentPage === page }, 5000)
        }
        // A page is set again when what all pages start with changes on the other side.
        // A space is opened again as it was left, also what was beside: here a page, and the boards.
        function test_x_both_sides_again() {
            var w = top.win, space = top.view.joinedSpace
            fresh(); type("one"); settled(); var one = w.side.currentPage
            fresh(); type("two"); settled(); var two = w.side.currentPage
            w.split(); tryVerify(function() { return w.other && w.other.leaves().length === 1 }, 8000)
            w.other.readPage(one); tryVerify(function() { return w.other.currentPage === one }, 5000)
            function again() {
                w.leaveSpace(); tryVerify(function() { return top.view.joinedSpace === "" && !w.two }, 8000); wait(300)
                w.side.hub.joinSpace(space); tryVerify(function() { return w.two && w.other.leaves().length === 1 }, 12000)
            }
            again(); compare(w.side.currentPage, two); tryVerify(function() { return w.other.currentPage === one }, 5000); compare(w.onLeft, w.here)
            w.across(); wait(1000); again()
            tryVerify(function() { return w.side.currentPage === one && w.other.currentPage === two }, 5000); compare(w.onLeft, 1 - w.here, "it is on the right still")
            w.command("closeOther"); wait(300); w.leaveSpace(); tryVerify(function() { return top.view.joinedSpace === "" }, 8000); wait(300)
            w.side.hub.joinSpace(space); tryVerify(function() { return w.side.currentPage === one }, 8000); wait(800); verify(!w.two)
            // In its first seat again, for those that come after.
            if (w.here === 1) { w.split(); tryVerify(function() { return w.other && w.other.leaves().length > 0 }, 8000); w.across(); w.command("closeOther"); tryVerify(function() { return w.canSplit }, 5000) }
        }
        function test_x_formatting_beside() {
            var w = top.win, one = w.side
            fresh(); type("words"); settled(); allSet()
            var page = one.currentPage
            w.split(); tryVerify(function() { return w.other && w.other.leaves().length === 1 }, 8000)
            var other = w.other
            tryVerify(function() { return other.typst.font === "Libertinus Serif" }, 8000)
            other.hub.openPage(formatting())
            tryVerify(function() { return other.currentPage === formatting() && other.leaves().length > 0 }, 5000)
            var l = other.leaves()[0], was = l.plainText()
            l.edit({ pos: was.length, removed: 0, inserted: "\n#set text(font: \"New Computer Modern\")" })
            tryVerify(function() { return one.typst.font === "New Computer Modern" }, 8000, "the page beside is set again")
            snap("formatting beside")
            l.edit({ pos: 0, removed: l.plainText().length, inserted: was })
            tryVerify(function() { return one.typst.font === "Libertinus Serif" }, 8000)
            w.command("closeOther"); tryVerify(function() { return w.canSplit }, 5000)
        }
        // Files dropped on the page go where the line shows, in their order.
        function test_x_dropped_files() {
            fresh(); type("one\ntwo"); settled(); allSet()
            var area = findChild(top.win, "fileDrop"), url = "file://" + top.here("lab/boats.csv")
            function at(l, low) { var p = l.mapToItem(area, 40, low ? l.height - 2 : 2); return area.place(p.x, p.y) }
            compare(at(leaf(0), false).edge, "top"); verify(at(leaf(0), false).first); compare(at(leaf(0), true).object, leaf(0).object)
            compare(at(leaf(1), false).object, leaf(0).object); compare(at(leaf(1), false).edge, "top"); compare(at(leaf(1), true).object, leaf(1).object)
            var p = leaf(1).mapToItem(area, 40, 2); area.over(p.x, p.y); wait(50); snap("where a file goes"); top.view.hoverDrop = null
            var other = "file://" + top.here("../../bc04/fixtures/many-hands/images/tp1-diamond.png")
            area.put(leaf(0).object, [url, other])
            // The host of the test does not say when it is done.
            tryCompare(leaves(), "length", 2); tryVerify(function() { return leaves().length === 4 }, 8000); settled(); allSet()
            compare(top.view.uploading, false); verify(/^#let boats = csv/.test(texts()[1]), texts()[1]); verify(/diamond/.test(texts()[2]), texts()[2]); snap("dropped")
        }
        // With Shift a link, a card, or what was found is on the other side.
        function test_x_the_other_side() {
            var w = top.win, one = w.side
            fresh(); one.hub.renamePage(one.currentPage, "Goal"); type("there"); settled()
            var goal = one.currentPage
            fresh(); leaf(0).edit({ pos: 0, removed: 0, inserted: "See #link(\"nool:" + goal + "\")[goal] now" }); settled(); one.titleField.forceActiveFocus(); allSet(); tryVerify(function() { return leaf(0).ground.picture && leaf(0).faceOnly })
            var page = one.currentPage, l = leaf(0), r = l.ground.positionToRectangle(l.plainText().indexOf("goal]") + 2), p = l.ground.mapToItem(top, r.x, r.y + 8)
            mouseClick(top, p.x, p.y, Qt.LeftButton, Qt.ShiftModifier)
            tryVerify(function() { return w.two && w.side !== one && w.side.currentPage === goal }, 8000); compare(one.currentPage, page)
            var two = w.side
            tryVerify(function() { return two.leaves().length === 1 && two.typst.made[two.leaves()[0].object] }, 5000)
            two.leaves()[0].focusAt(2); w.across(); compare(w.side, one); wait(100)
            // The caret there stands still.
            var caret = findChild(two.leaves()[0], "faceCaret"); verify(caret.visible && Qt.colorEqual(caret.color, two.th.faint)); snap("a caret at rest")
            // Found.
            one.finder.ask(null); keyClick(Qt.Key_F); keyClick(Qt.Key_O); keyClick(Qt.Key_R); keyClick(Qt.Key_M); wait(200)
            keyClick(Qt.Key_Return, Qt.ShiftModifier)
            tryVerify(function() { return w.side === two && two.currentPage === formatting() }, 5000)
            // Its card.
            w.across(); one.canvasView && one.zoomOutToCanvas(); wait(700)
            one.canvasView.openBeside({ obj: goal }); tryVerify(function() { return w.side === two && two.currentPage === goal && !two.canvasOpen }, 5000)
            // From Formatting to where it shows.
            w.command("closeSide"); tryVerify(function() { return w.canSplit }, 5000); compare(w.side, one)
            one.readPage(page); tryVerify(function() { return one.currentPage === page }, 5000)
            one.readPage(formatting()); tryVerify(function() { return one.currentPage === formatting() }, 5000)
            var see = findChild(one, "seeOnPage"); tryVerify(function() { return see.visible }); mouseClick(see)
            tryVerify(function() { return w.other && w.other.currentPage === page }, 8000); compare(w.side, one); wait(400); snap("see it on a page")
        }
        // What is beside something is as wide as its place, and goes back by its handle.
        function test_x_beside_and_back() {
            var v = top.view, file = "file://" + top.here("../../bc04/fixtures/many-hands/images/tp1-diamond.png")
            fresh(); type("one\ntwo " + "words ".repeat(30) + "\nthree"); settled(); allSet()
            findChild(top.win, "fileDrop").put(leaf(1).object, [file]); tryVerify(function() { return leaves().length === 4 }, 4000); settled()
            var pic = leaf(2).object, two = leaf(1).object; allSet()
            leaf(2).edit({ pos: leaf(2).plainText().length - 2, removed: 0, inserted: ", width: 60%" }); settled(); allSet()
            function inIt(o, what) {
                tryVerify(function() {
                    var l = v.leafOf(o), f = l.ground, p = f.picture
                    return p && l.made.known && f.things.concat(f.lines.map(function(n) { return { x: n.stops[0].x, w: n.stops[n.stops.length - 1].x - n.stops[0].x } }))
                        .every(function(t) { return t.x >= -1 && t.x + t.w <= l.width + 2 }) && Math.abs(p.w - 32 - l.width) < 3
                }, 5000, what + ": " + v.leafOf(o).width + " " + JSON.stringify(v.leafOf(o).ground.things))
            }
            v.hub.dropBlock(v.leafOf(pic).origin, v.leafOf(two).origin, "right"); settled(); allSet()
            verify(v.leafOf(pic).width < 400); inIt(pic, "a picture"); inIt(two, "text")
            var t = v.leafOf(pic).ground.things[0]; verify(Math.abs(t.x + t.w / 2 - v.leafOf(pic).width / 2) < 3 && Math.abs(t.w - 0.6 * v.leafOf(pic).width) < 3)
            snap("side by side")
            // By its handle, which nothing covers.
            var l = v.leafOf(pic), q = l.mapToItem(top, 60, 30); mouseMove(top, q.x, q.y); wait(200)
            var h = findChild(l, "handle"); tryCompare(h, "opacity", 1); q = h.mapToItem(top, 8, 10)
            var to = leaf(-1).mapToItem(top, 200, leaf(-1).height - 3)
            mousePress(top, q.x, q.y); mouseMove(top, q.x + 20, q.y + 20); mouseMove(top, to.x, to.y - 4); mouseMove(top, to.x, to.y); wait(50); mouseRelease(top, to.x, to.y); settled(); allSet()
            compare(v.leafIndex(pic), 3); compare(v.leafOf(pic).width, v.leafOf(two).width); inIt(pic, "back"); inIt(two, "text again"); snap("and back")
        }
        // The buttons of a block that is beside another are in the gap, and stay while the pointer goes there.
        function test_x_buttons_in_the_gap() {
            var v = top.view
            fresh(); type("one\ntwo\nthree\nfour\nlast"); settled(); allSet()
            var at = leaves().slice(0, 4).map(function(l) { return l.object })
            function l(i) { return v.leafOf(at[i]) }
            function mid(it, x, y) { return it.mapToItem(top, x === undefined ? it.width / 2 : x, y === undefined ? it.height / 2 : y) }
            function go(p) { mouseMove(top, p.x, p.y); wait(60) }
            function signs(i) { return findChild(l(i), "sideButtons") }
            function code(i) { return findChild(l(i), "codeButton") }
            function on() { return at.map(function(_, i) { return code(i).visible ? i : "" }).join("") }
            function rows(n) {
                allSet(); settled(); wait(300)
                for (var i = 0; i < n; i++) {
                    go(mid(l(i))); wait(200); compare(on(), String(i))
                    var s = signs(i), x = s.mapToItem(top, 0, 0).x
                    verify(x >= mid(l(i), l(i).width).x, "not on it")
                    if (i < n - 1) { verify(x + s.width <= mid(l(i + 1), 0).x, "nor on the next"); compare(s.width, 20) }
                    // Straight there, a few pixels at a time, and down to the second.
                    var from = mid(l(i)), to = mid(findChild(l(i), "commentButton"))
                    for (var k = 1; k <= 10; k++) go({ x: from.x + (to.x - from.x) * k / 10, y: from.y + (to.y - from.y) * k / 10 })
                    to = mid(code(i)); go({ x: to.x, y: to.y - 10 }); go(to); wait(200)
                    compare(on(), String(i), "still its own"); verify(code(i).hovered)
                    // The other way it is the next one's handle.
                    if (i < n - 1) {
                        go(mid(l(i + 1), 40)); go(mid(l(i + 1), 2)); go(mid(findChild(l(i + 1), "handle"))); wait(200)
                        compare(on(), String(i + 1)); compare(findChild(l(i + 1), "handle").opacity, 1); compare(v.pointed, l(i + 1))
                    }
                }
            }
            for (var i = 1; i < 4; i++) { v.hub.dropBlock(l(i).origin, l(i - 1).origin, "right"); settled() }
            tryVerify(function() { return l(3).width < 200 }); rows(4); go(mid(code(2))); go(mid(l(2))); go(mid(code(2))); wait(800); snap("four in a row")
            // One under the other in a row: the second button passes the next line.
            v.hub.dropBlock(l(1).origin, l(0).origin, "bottom"); settled(); allSet(); wait(300)
            go(mid(l(0))); go(mid(findChild(l(0), "commentButton"))); go(mid(code(0))); wait(200); compare(on(), "0"); snap("stacked")
            mouseClick(top, mid(code(0)).x, mid(code(0)).y); settled(); allSet(); wait(400)
            verify(l(0).opened); var pair = findChild(l(0), "pair"), b = signs(0)
            verify(b.inside && b.x + b.width <= pair.x + pair.width && b.y + b.height <= pair.y + pair.height, "in its code"); snap("code in a row")
            mouseClick(top, mid(code(0)).x, mid(code(0)).y); settled(); verify(!l(0).opened)
            go({ x: 5, y: 5 }); wait(300); compare(v.pointed, null); compare(on(), "")
        }
        // A new picture is in the middle; a click takes it with what puts it there, so that it can be sized.
        function test_x_a_picture_in_the_middle() {
            fresh(); type("one"); settled(); allSet()
            findChild(top.win, "fileDrop").put(leaf(0).object, ["file://" + top.here("../../bc04/fixtures/many-hands/images/tp1-diamond.png")])
            tryVerify(function() { return leaves().length === 2 }, 4000); settled(); allSet()
            var pic = leaf(1), g = pic.ground
            verify(/^#align\(center, image\("[^"]+"\)\)$/.test(pic.plainText()), pic.plainText())
            mouseClick(g, g.width / 2, 40); settled()
            verify(pic.chosenPicture, "taken: " + pic.plainText().substring(pic.caretPos()) + JSON.stringify(g.things))
            pic.shapePicture("35%"); settled(); allSet()
            verify(/^#align\(center, image\("[^"]+", width: 35%\)\)$/.test(pic.plainText()), pic.plainText())
            verify(pic.chosenPicture && pic.chosenPicture.width === "35%")
            var t = g.things[0]; verify(Math.abs(t.x + t.w / 2 - g.width / 2) < 3, "in the middle: " + t.x + " " + t.w + " " + g.width); snap("picture in the middle")
            pic.shapePicture("60%"); settled(); allSet(); compare(pic.chosenPicture.width, "60%")
            // Its code open, what is in the margin is beside the frame.
            pic.open(0, 0); settled(); wait(300)
            var b = findChild(pic, "sideButtons"), pair = findChild(pic, "pair")
            verify(pair.visible && b.x >= pair.x + pair.width, "beside the frame"); snap("beside the frame")
        }
        // An address is copied: Basecamp opens none.
        function test_x_an_address() {
            fresh(); type("See https://logos.co now"); settled(); allSet()
            var l = leaf(0), r = l.ground.positionToRectangle(12), p = l.ground.mapToItem(top, r.x, r.y + 8)
            mouseClick(top, p.x, p.y, Qt.LeftButton, Qt.ControlModifier); wait(300)
            compare(top.view.fromClipboard(), "https://logos.co"); verify(findChild(top.win, "toast").visible); snap("an address")
        }
        // Words that are in no dictionary are marked, on the page and in its source.
        function test_x_spelling() {
            fresh(); type("We recieve $xzy$ and nooly wlak "); settled(); allSet()
            var l = leaf(0), menu = findChild(top.win, "spellingMenu"), alt = function(k) { keyClick(k, Qt.AltModifier) }
            function wrong() { return l.misspelt.map(function(w) { return l.plainText().substring(w.from, w.to) }).join(" ") }
            tryVerify(function() { return wrong() === "recieve nooly wlak" })
            compare(l.misspeltRects.length, 3); snap("misspelt")
            // A right click offers what was meant.
            var r = l.ground.positionToRectangle(6), p = l.ground.mapToItem(top, r.x, r.y + 8)
            mouseClick(top, p.x, p.y, Qt.RightButton); tryVerify(function() { return menu.opened })
            compare(top.view.spelling.offers[0], "receive"); snap("what it may be")
            keyClick(Qt.Key_Return); settled(); allSet()
            compare(l.plainText(), "We receive $xzy$ and nooly wlak "); tryVerify(function() { return wrong() === "nooly wlak" })
            // It is written on where it was put.
            verify(l.editorFocused); compare(l.caretPos(), 10)
            // One of one's own, from the keys; and out again.
            keyClick(Qt.Key_End); alt(Qt.Key_B); alt(Qt.Key_B); keyClick(Qt.Key_Dollar, Qt.AltModifier); tryVerify(function() { return menu.opened })
            compare(top.view.spelling.word.text, "nooly"); mouseClick(findChild(menu.contentItem, "keepWord")); tryVerify(function() { return wrong() === "wlak" })
            keyClick(Qt.Key_Dollar, Qt.AltModifier); tryVerify(function() { return menu.opened }); compare(top.view.spelling.own, true)
            mouseClick(findChild(menu.contentItem, "keepWord")); tryVerify(function() { return wrong() === "nooly wlak" })
            // In the source as well, and nowhere when it is turned off.
            l.open(); wait(300); compare(l.misspeltRects.length, 1); snap("misspelt in the source")
            top.win.checksSpelling = false; tryVerify(function() { return l.misspelt.length === 0 }); top.win.checksSpelling = true
        }
        // After a heading the caret is where the letter then is.
        function test_x_enter_after_a_heading() {
            fresh(); type("= Venezuela"); settled(); allSet()
            keyClick(Qt.Key_Return); settled(); allSet()
            function at() { var g = leaf(1).ground, r = g.positionToRectangle(0), p = g.mapToItem(top, r.x, r.y); return Math.round(p.x) + "," + Math.round(p.y) + " " + Math.round(r.height) }
            compare(top.view.caretBlock().object, leaf(1).object); compare(leaf(1).plainText(), "")
            var empty = at(), high = leaf(1).height; snap("after a heading")
            type("A"); settled(); allSet()
            compare(leaf(1).plainText(), "A"); compare(at(), empty); compare(leaf(1).height, high); snap("its first letter")
            keyClick(Qt.Key_Backspace); settled(); allSet(); compare(at(), empty)
            // One more goes on below, and Backspace comes back.
            keyClick(Qt.Key_Return); settled(); allSet(); compare(leaves().length, 3); keyClick(Qt.Key_Backspace); settled(); compare(leaves().length, 2)
        }
        // The keys of the page, in every field.
        function test_x_emacs_in_fields() {
            var v = top.view, ctl = function(k) { keyClick(k, Qt.MetaModifier) }, alt = function(k) { keyClick(k, Qt.AltModifier) }
            function works(f, what, edited) {
                f.forceActiveFocus(); tryVerify(function() { return f.activeFocus }, 1000, what)
                f.selectAll(); keyClick(Qt.Key_Backspace); type("one two three")
                compare(f.text, "one two three", what)
                ctl(Qt.Key_A); compare(f.cursorPosition, 0, what + " C-a"); alt(Qt.Key_F); compare(f.cursorPosition, 3, what + " M-f")
                ctl(Qt.Key_F); ctl(Qt.Key_Space); alt(Qt.Key_F); compare(f.selectedText, "two", what + " the region")
                ctl(Qt.Key_W); compare(f.text, "one  three", what + " C-w"); ctl(Qt.Key_E); ctl(Qt.Key_Y); compare(f.text, "one  threetwo", what + " C-y")
                /* M-backspace is "undo" where there is no Mac */ alt(Qt.Key_B); alt(Qt.Key_D); compare(f.text, "one  ", what + " M-d")
                ctl(Qt.Key_Y); alt(Qt.Key_Y); compare(f.text, "one  two", what + " M-y")
                ctl(Qt.Key_A); ctl(Qt.Key_D); compare(f.text, "ne  two", what + " C-d"); ctl(Qt.Key_K); compare(f.text, "", what + " C-k")
                type("ab"); ctl(Qt.Key_T); compare(f.text, "ba", what + " C-t"); ctl(Qt.Key_X); keyClick(Qt.Key_H); compare(f.selectedText, "ba", what + " C-x h")
                ctl(Qt.Key_G); compare(f.selectedText, "", what + " C-g"); ctl(Qt.Key_Space); ctl(Qt.Key_B); type("c"); alt(Qt.Key_B); compare(f.selectedText, "", what + " typing ends the region")
            }
            fresh()
            works(v.titleField, "the title"); settled()
            ctl(Qt.Key_N); compare(v.caretBlock().object, leaf(0).object)
            v.finder.ask(); var find = null; tryVerify(function() { find = findChild(v.finder, "findField") || findChild(v.finder.contentItem, "findField"); return find && find.activeFocus })
            works(find, "Find"); v.finder.close()
            var cv = findChild(v, "canvasView")
            verify(v.fields === cv.fields)
        }
        function test_x_emacs() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "= The first part" })
            top.view.openBlocks(leaf(0).object, ["#let table-size = 4\n#let other = 2", "Some *bold* words and a #link(\"https://table.org\")[link] to see, with $x^2$ in it, for table-size is #table-size here.", "#table(columns: 2, [*One*], [Two], [three], [four])", "- first item\n- second item\n- third", "The last words here. The end."].concat(Array.from({ length: 30 }, function(_, i) { return "Line number " + i + " of the rest" })).concat(["Finally a zebra."]))
            settled(); allSet()
            var v = top.view, f = v.docScroll.contentItem, field = findChild(v, "seekField"), count = findChild(v, "seekCount")
            var ctl = function(k) { keyClick(k, Qt.MetaModifier); wait(20) }, alt = function(k, s) { keyClick(k, Qt.AltModifier | (s ? Qt.ShiftModifier : 0)); wait(20) }
            var put = function(i, p) { leaf(i).focusAt(p); settled() }
            // Where the caret is, as the text around it.
            var is = function(i, around, what) { var c = v.caretBlock(), t = c.plainText(), p = c.caretPos(); compare(v.leafIndex(c.object) + " " + t.substring(Math.max(0, p - around.indexOf("|")), p) + "|" + t.substring(p, p + around.length - around.indexOf("|") - 1), i + " " + around, what) }
            var lit = function(i, name) { return leaf(i).matchRects.filter(function(r) { return r.on === (name === "found") }).length }
            var chosen = function() { return v.picked.active ? v.picked.markdown() : v.caretBlock().plainText().substring(v.caretBlock().ground.from, v.caretBlock().ground.to) }

            // ── search ──
            put(0, 0)
            ctl(Qt.Key_S); type("table"); wait(50)
            compare(v.seeker.at.i, 2, "neither code nor an address"); compare(count.text, "1 of 1, 4 in code"); compare(lit(2, "found"), 1)
            verify(findChild(leaf(2).ground, "found").visible, "it is seen"); snap("search")
            keyClick(Qt.Key_Return); settled(); is(2, "for table|-size")
            put(0, 0)
            ctl(Qt.Key_S); type("the"); wait(50); compare(v.seeker.at.i, 0); compare(count.text, "1 of 33, 1 in code")
            verify(lit(5, "alsoFound") === 2 && lit(5, "found") === 0, "so are the others")
            ctl(Qt.Key_S); compare(v.seeker.at.i, 5); compare(v.seeker.at.pos, 0); ctl(Qt.Key_S); compare(v.seeker.at.pos, 21); snap("search next")
            ctl(Qt.Key_R); compare(v.seeker.at.pos, 0)
            // Another command is for the page.
            ctl(Qt.Key_E); verify(!v.seeker.visible); settled(); is(5, "The end.|"); compare(leaf(5).matchRects.length, 0)
            put(0, 0)
            ctl(Qt.Key_S); type("bold words"); compare(count.text, "1 of 1"); compare(lit(2, "found") > 0, true); keyClick(Qt.Key_Return); settled(); is(2, "words| and")
            ctl(Qt.Key_S); type("one"); keyClick(Qt.Key_Return); settled(); is(3, "[*One|*]")
            ctl(Qt.Key_S); type("x^2"); compare(lit(2, "found"), 1); keyClick(Qt.Key_Escape); settled(); is(3, "[*One|*]")
            ctl(Qt.Key_S); type("zebra"); wait(50); verify(f.contentY > 300); snap("search far"); keyClick(Qt.Key_Return); settled(); is(36, "a zebra|."); verify(f.contentY > 300)
            ctl(Qt.Key_S); type("nowhere"); verify(v.seeker.missing); compare(count.text, "none"); ctl(Qt.Key_G); settled(); is(36, "a zebra|.")
            // What only the source says: that shows, for as long as it takes.
            ctl(Qt.Key_S); type("#let other"); wait(100); compare(v.seeker.at.i, 1); verify(leaf(1).opened && lit(1, "found") === 1); snap("search code")
            ctl(Qt.Key_G); settled(); verify(!leaf(1).opened)
            ctl(Qt.Key_S); type("#let other"); keyClick(Qt.Key_Return); settled(); is(1, "#let other| = 2"); verify(leaf(1).opened)

            // ── the region ──
            put(5, 4); ctl(Qt.Key_Space); alt(Qt.Key_F); compare(chosen(), "last"); snap("region"); ctl(Qt.Key_F); compare(chosen(), "last ")
            ctl(Qt.Key_S); type("end"); wait(50); snap("region search"); keyClick(Qt.Key_Return); settled(); compare(chosen(), "last words here. The end")
            ctl(Qt.Key_B); compare(chosen(), "last words here. The en"); ctl(Qt.Key_G); settled(); compare(chosen(), "")
            put(5, 4); ctl(Qt.Key_Space); ctl(Qt.Key_S); type("number 1 "); wait(50); snap("region search over"); keyClick(Qt.Key_Return); settled()
            compare(chosen(), "last words here. The end.\n\nLine number 0 of the rest\n\nLine number 1 ")
            ctl(Qt.Key_S); type("number 2"); keyClick(Qt.Key_Escape); settled(); compare(chosen().slice(-14), "Line number 1 ", "as it was")
            ctl(Qt.Key_P); ctl(Qt.Key_P); compare(v.picked.active, false); ctl(Qt.Key_G); settled()
            put(2, 8); ctl(Qt.Key_Space); ctl(Qt.Key_N); ctl(Qt.Key_N); verify(v.picked.active); ctl(Qt.Key_G); settled(); verify(!v.picked.active)

            // ── moving ──
            put(2, 0)
            var stops = []; for (var i = 0; i < 9; i++) { alt(Qt.Key_F); stops.push(leaf(2).plainText().substring(0, v.caretBlock().caretPos()).split(/[^a-z0-9]+/i).pop()) }
            compare(stops.join(" "), "Some bold words and a link to see with")
            for (i = 0; i < 9; i++) alt(Qt.Key_B)
            compare(v.leafIndex(v.caretBlock().object) + ":" + v.caretBlock().caretPos(), "2:0")
            put(3, 0); ctl(Qt.Key_F); verify(v.leafIndex(v.caretBlock().object) === 3, "into the cells"); is(3, "[*|One")
            ctl(Qt.Key_N); compare(v.leafIndex(v.caretBlock().object), 3); verify(v.caretBlock().caretPos() > 30)
            alt(Qt.Key_Greater, true); settled(); is(36, "zebra.|"); verify(f.contentY > 300, "the page goes along")
            alt(Qt.Key_Less, true); settled(); is(0, "= |The"); verify(f.contentY < 50)

            // ── changing ──
            var five = function() { settled(); return leaf(5).plainText() }
            put(5, 4); alt(Qt.Key_D); alt(Qt.Key_D); compare(five(), "The  here. The end."); ctl(Qt.Key_Y); compare(five(), "The last words here. The end.", "kills in a row are one")
            ctl(Qt.Key_Space); alt(Qt.Key_F); ctl(Qt.Key_W); ctl(Qt.Key_Y); alt(Qt.Key_Y); compare(five(), "The last wordslast words. The end.")
            v.undo(false); v.undo(false); v.undo(false); compare(five(), "The last words here. The end.")
            put(5, 4); alt(Qt.Key_U); compare(five(), "The LAST words here. The end."); v.undo(false); five()
            put(2, 23); alt(Qt.Key_C); settled(); verify(leaf(2).plainText().indexOf("[Link] to") > 0, leaf(2).plainText()); v.undo(false); settled()
            var n = leaves().length
            put(5, 4); ctl(Qt.Key_J); settled(); compare(leaves().length, n + 1); is(6, "|last"); v.undo(false); settled(); compare(leaves().length, n)
            put(5, 4); ctl(Qt.Key_O); settled(); compare(leaves().length, n + 1); compare(v.leafIndex(v.caretBlock().object), 5); v.undo(false); settled()
            put(5, 9); ctl(Qt.Key_K); ctl(Qt.Key_K); settled(); compare(leaves().length, n - 1); compare(leaf(5).plainText(), "The last Line number 0 of the rest")
            top.view.leaveWriting(); settled(); ctl(Qt.Key_S); verify(v.seeker.visible, "also with nothing written"); keyClick(Qt.Key_Escape)
        }
        // Code is written with nothing coming and going over it.
        // What can be written is offered, and what is there is told.
        function test_x_hints() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#let walks = range(100000)\n#let boat = (name: \"Ada\", metres: 9)\n/// So many steps.\n#let step(n, wide: 2) = n * wide" })
            top.view.openBlocks(leaf(0).object, ["Some words here", "#step(3)"])
            settled(); allSet()
            var h = top.view.hints, l = leaf(1)
            var some = function() { tryVerify(function() { return h.offering && !h.asked }, 3000) }, none = function(why) { wait(150); verify(!h.offering, why) }
            var last = function(n) { var t = top.view.caretBlock().plainText(); return t.substring(t.length - n) }
            var clear = function() { var c = top.view.caretBlock(); c.edit({ pos: 0, removed: c.plainText().length, inserted: "" }); h.leave(c); settled() }
            l.focusAt(1e9); type(" and walks"); none("words are only words")
            type("\n#wal"); some(); snap("a name")
            var c = top.view.caretBlock()
            compare(h.offers[0].label, "walks"); verify(h.offers[0].says.indexOf("(0, 1, 2") === 0)
            keyClick(Qt.Key_Return); compare(c.plainText(), "#walks"); none("it is all there")
            type(".sli"); some(); compare(h.offers[0].label, "slice"); keyClick(Qt.Key_Tab)
            compare(c.plainText(), "#walks.slice()"); compare(c.caretPos(), 13)
            tryVerify(function() { return h.call !== null }, 3000); snap("a call")
            type("0, "); tryVerify(function() { return h.call && h.call.at === 1 }, 3000)
            type("8"); keyClick(Qt.Key_Tab); compare(c.caretPos(), c.plainText().length, "past what is filled in")
            tryVerify(function() { return h.call === null }, 3000)
            clear()
            // A builtin, with its arguments by name.
            type("#rect"); some(); keyClick(Qt.Key_Down); keyClick(Qt.Key_Up); snap("a builtin"); keyClick(Qt.Key_Tab); compare(c.plainText(), "#rect()")
            some(); compare(h.active, -1, "nothing is chosen yet"); type("fi"); some(); compare(h.offers[0].label, "fill"); keyClick(Qt.Key_Return); compare(c.plainText(), "#rect(fill: )")
            some(); snap("values"); type("gre"); some(); compare(h.offers[0].label, "green"); keyClick(Qt.Key_Return); compare(c.plainText(), "#rect(fill: green)")
            clear()
            // Of the page, with what is said above it. Escape puts all of it away, and then leaves.
            type("#st"); some(); verify(h.offers.some(function(o) { return o.label === "step" && o.says === "So many steps." })); keyClick(Qt.Key_Escape); none("put away"); verify(c.opened)
            type("e"); some(); keyClick(Qt.Key_Return); compare(c.plainText(), "#step()"); type("3, w"); some(); keyClick(Qt.Key_Return); compare(c.plainText(), "#step(3, wide: )")
            clear()
            // What has parts to fill in: Tab goes on through them. A new line is a new line.
            type("#let a = 1"); none("a number"); keyClick(Qt.Key_Return); compare(last(1), "\n")
            type("#fo"); some(); snap("a loop")
            var loop = h.offers.filter(function(o) { return o.kind === "syntax" && o.put.indexOf("for ") === 0 })[0]
            h.put(loop); snap("filled in"); type("i"); keyClick(Qt.Key_Tab); type("walks"); none("all there"); keyClick(Qt.Key_Tab); type("[x]")
            compare(c.plainText(), "#let a = 1\n#for i in walks {\n  [x]\n}")
            clear()
            // A formula where it stands.
            keyClick(Qt.Key_Escape); l = leaf(1); l.focusAt(1e9); type(" $alp"); some(); snap("a formula"); compare(h.offers[0].label, "alpha"); keyClick(Qt.Key_Return); verify(l.plainText().indexOf("$alpha$") > 0, l.plainText())
            none("done"); top.view.leaveWriting(); settled()
            // Asked for.
            var s = leaf(-1); s.open(0); s.focusAt(6); keyClick(Qt.Key_Slash, Qt.AltModifier); some(); keyClick(Qt.Key_Escape)
            // What the pointer rests on.
            var r = s.ground.positionToRectangle(3)
            mouseMove(s.ground, r.x, r.y + 4); mouseMove(s.ground, r.x + 1, r.y + 5)
            tryVerify(function() { return h.about !== null }, 3000); snap("told"); compare(h.about.name, "step(n, wide: 2)"); compare(h.about.says, "So many steps.")
            mouseMove(s.ground, r.x + 300, r.y + 200); tryVerify(function() { return h.about === null }, 1000)
            // How long it takes.
            s.focusAt(1e9); type("\n#")
            var all = []
            "rectan".split("").forEach(function(k) { var t0 = Date.now(), n = h.said; keyClick(k); tryVerify(function() { return h.said > n && !h.asked }, 3000, ""); all.push(Date.now() - t0) })
            console.log("QA offers after a key, ms:", all.join(" "))
        }
        function test_x_code_is_quiet() {
            fresh()
            leaf(0).edit({ pos: 0, removed: 0, inserted: "#let high = 100\n#let most = 17\n#let f(x) = x * most" })
            top.view.openBlocks(leaf(0).object, ["#figure(box(width: 60pt, height: 40pt, stroke: 1pt), caption: [So])", "It is #f(2)."])
            settled(); allSet()
            var l = leaf(0), slowly = function(s) { for (var i = 0; i < s.length; i++) { if (s[i] === "\n") keyClick(Qt.Key_Return); else keyClick(s[i]); wait(60) } }
            top.view.leaveWriting(); settled()
            l.focusAt(30); settled()
            verify(l.opened && !l.paired)
            var seen = 0, n = flickers("a definition", function() {
                slowly("\n#"); wait(1100); seen += l.paired ? 1 : 0; snap("half a definition")
                slowly("le"); wait(1100); seen += l.paired ? 1 : 0
                slowly("t wide = high"); wait(1100); seen += l.paired ? 1 : 0
            })
            compare(seen, 0)
            compare(n, 0)
            verify(l.plainText().indexOf("#let most = 17\n#let wide = high\n") > 0, l.plainText())
            // Nor is anything taken for a heading, a number or the end of a formula in it.
            slowly("\n# x #5 $a$ "); settled()
            verify(l.opened && l.plainText().indexOf("\n# x #5 $a$ \n") > 0, l.plainText())
            for (var k = 0; k < 12; k++) keyClick(Qt.Key_Backspace)
            settled()
            // What does show something shows it, once the typing rests.
            slowly("\n#wide")
            verify(!l.paired)
            tryVerify(function() { return l.paired }, 3000)
            for (var i = 0; i < 6; i++) keyClick(Qt.Key_Backspace)
            tryVerify(function() { return !l.paired }, 3000)
            // On the page too `#` is code whatever comes after it; a heading is `=`.
            leaf(2).focusAt(1e9); slowly("\n# "); settled()
            verify(top.view.caretBlock().opened)
            compare(top.view.caretBlock().plainText(), "# ")
            for (var j = 0; j < 3; j++) keyClick(Qt.Key_Backspace)
            settled()
            // A figure stays while its code is half written.
            var fig = leaf(1)
            fig.open(); settled()
            fig.ground.cursorPosition = fig.plainText().indexOf("60pt") + 4
            slowly(" "); wait(1100); settled()
            var was = fig.result.picture.name
            verify(fig.paired)
            slowly("+ "); wait(1100)
            verify(fig.paired && fig.made.mistakes.length > 0 && fig.result.picture.name === was)
            slowly("9pt"); settled()
            tryVerify(function() { return fig.result.picture.name !== was && fig.made.mistakes.length === 0 }, 3000)
            top.view.leaveWriting(); settled()
        }
        function test_x_trail() {
            var v = top.view, cv = findChild(v, "canvasView"), one = get("canvas_create_doc", { parent: "", typst: true }).node
            var two = get("canvas_create_doc", { parent: "", typst: true }).node, board = get("canvas_create_board", { parent: "" }).node
            var at = function(page) { tryVerify(function() { return !v.canvasOpen && v.currentPage === page }, 3000); settled() }
            go(one)
            v.openBlocks(leaf(0).object, Array.from({ length: 60 }, function(_, i) { return "Line " + i }))
            settled(); allSet()
            v.trail.forget()
            verify(!v.trail.back && !v.trail.forward)
            var f = v.docScroll.contentItem
            f.contentY = 700
            leaf(0).follow("nool:" + two); at(two)
            compare(f.contentY, 0)
            verify(v.trail.back)
            v.zoomOutToCanvas()
            tryVerify(function() { return cv.boards[board] && cv.boards[board].ws !== undefined && !cv.lensBusy }, 5000); wait(500)
            var card = cv.looking()
            cv.goTo({ k: "board", id: board }); wait(600)
            var on = cv.looking()
            verify(Math.abs(on.z - card.z) > 0.01 || Math.abs(on.x - card.x) > 1)
            cv.goTo({ k: "card", key: cv.homeKeys[one] }); wait(600)
            cv.enterEditor(cv.byKey[cv.homeKeys[one]]); at(one)
            tryVerify(function() { return !cv.lensBusy }, 3000)
            // All the way back, and on again.
            v.trail.goBack(); wait(700); verify(v.canvasOpen)
            v.trail.goBack(); wait(700); verify(v.canvasOpen); fuzzyCompare(cv.looking().z, on.z, 0.01); fuzzyCompare(cv.looking().x, on.x, 1)
            v.trail.goBack(); wait(700); verify(v.canvasOpen); fuzzyCompare(cv.looking().x, card.x, 1)
            v.trail.goBack(); at(two)
            v.trail.goBack(); at(one)
            tryVerify(function() { return Math.abs(f.contentY - 700) < 2 }, 3000, "where it was read, not " + f.contentY)
            verify(!v.trail.back && v.trail.forward)
            v.trail.goForward(); at(two)
            for (var i = 0; i < 3; i++) { v.trail.goForward(); wait(700); verify(v.canvasOpen) }
            v.trail.goForward(); at(one)
            verify(!v.trail.forward)
            // Two at once, as fast as one likes.
            v.trail.goBack(); v.trail.goBack(); v.trail.goBack(); v.trail.goBack(); at(two)
            snap("trail")
            leaf(0).follow("nool:" + one); at(one)
            verify(!v.trail.forward, "a new way")
            keyClick(Qt.Key_BracketLeft, Qt.ControlModifier); at(two)
            keyClick(Qt.Key_BracketRight, Qt.ControlModifier); at(one)
            v.leaveWriting(); keyClick(Qt.Key_Backspace); wait(300)
            verify(v.currentPage === one && !v.canvasOpen, "Backspace is no way back")
        }
        // To a heading: linked by a person from the finder, and gone to on this page and from another.
        // Basecamp keeps so many pictures for an app, and the space has more: whatever is looked at
        // is there all the same, also what many pages say in the same words.
        function test_x_little_room() {
            var v = top.view, there = [], most = 60, made = []
            var was = [v.pictures.store, v.pictures.most]
            v.pictures.store = {
                sourceFor: function(d) {
                    if (there.indexOf(d) < 0) { if (there.length >= most) return ""; there.push(d) }
                    return d
                },
                release: function(u) { there = there.filter(function(d) { return d !== u }) },
            }
            v.pictures.most = most
            for (var i = 0; i < 9; i++) {
                made.push(get("canvas_create_doc", { parent: "", typst: true }).node)
                go(made[i])
                v.openBlocks(leaf(0).object, ["= Revision History", "The same on each."].concat(Array.from({ length: 14 }, function(_, k) { return "Page " + i + ", line " + k })))
                settled()
            }
            function all(what) {
                allSet(); settled()
                leaves().forEach(function(l, n) {
                    if (l.plainText() === "") return
                    var f = l.ground.picture
                    verify(f && f.url !== "" && there.indexOf(f.url) >= 0, what + ", block " + n + ": " + l.plainText() + " " + there.length)
                })
            }
            for (var round = 0; round < 2; round++) made.forEach(function(page, n) { go(page); all(round + ", page " + n) })
            v.zoomOutToCanvas()
            var faces = findChild(v, "canvasView").faces
            wait(900)
            keyClick(Qt.Key_0)
            wait(900)
            tryVerify(function() { return faces.at === null && faces.wanted.length === 0 }, 40000)
            var cards = made.filter(function(page) { return faces.of[page] })
            console.log("QA", cards.length, "cards of", made.length, "and", there.length, "pictures")
            verify(cards.length > 3)
            cards.forEach(function(page) { compare(faces.of[page].parts.length, 1); verify(there.indexOf(faces.of[page].parts[0].url) >= 0) })
            snap("little room")
            made.slice(0, 3).forEach(function(page, n) { go(page); all("after the cards, page " + n) })
            compare(v.pictures.kept.size, there.length)
            verify(there.length <= most)
            v.pictures.store = was[0]; v.pictures.most = was[1]
            v.pictures.kept.clear(); v.pictures.all.size = 0
        }
        function test_x_links() {
            var v = top.view, f = v.docScroll.contentItem
            var far = get("canvas_create_doc", { parent: "", typst: true }).node, near = get("canvas_create_doc", { parent: "", typst: true }).node
            var at = function(page) { tryVerify(function() { return !v.canvasOpen && v.currentPage === page }, 3000); settled() }
            var shows = function(l) { return Math.abs(l.mapToItem(f.contentItem, 0, 0).y - f.contentY - 60) < 3 }
            go(far)
            var lines = Array.from({ length: 80 }, function(_, i) { return i === 50 ? "= Zebra stripes" : "Line " + i + " of a page that goes on" })
            v.openBlocks(leaf(0).object, lines); settled(); allSet()
            var there = v.leaves().filter(function(l) { return l.plainText() === "= Zebra stripes" })[0].object
            go(near); leaf(0).focusAt(0); type("See "); settled()
            v.finder.ask(v.hub.based({ object: leaf(0).object, pos: 4 }))
            tryVerify(function() { return v.finder.rows.some(function(r) { return r.block === there }) }, 3000)
            type("zebra"); tryCompare(v.finder.found, "length", 1); wait(150); snap("links finder")
            keyClick(Qt.Key_Return)
            tryVerify(function() { return leaf(0).plainText() === 'See #link("nool:' + far + "/" + there + '")[Zebra stripes]' }, 3000, leaf(0).plainText())
            settled(); v.trail.forget()
            leaf(0).follow("nool:" + far + "/" + there); at(far)
            tryVerify(function() { return shows(v.leafOf(there)) }, 4000, "the heading is at the top")
            snap("links there"); wait(3200)
            verify(shows(v.leafOf(there)), "and stays there")
            f.contentY = 0; wait(300); compare(f.contentY, 0, "and lets go")
            leaf(0).follow("nool:" + far + "/" + there); tryVerify(function() { return shows(v.leafOf(there)) }, 1000, "on the page itself")
            v.trail.goBack(); tryVerify(function() { return f.contentY < 2 }, 1000)
            v.trail.goBack(); at(near)
            leaf(0).follow("nool:" + far + "/" + "ab".repeat(32)); at(far); wait(300); compare(f.contentY, 0, "one that is gone")
        }
        function test_c_patience() { top.view.typst.patience = 1200 }
        function test_q_an_old_document_as_typst() {
            top.win.light = true
            var old = get("canvas_create_doc", { parent: "", x: 600, y: 600 }).node
            go(old)
            mouseClick(leaf(0), 60, 10)
            type("= Notes\nSome **bold** words and `code` here\n- first\nsecond\n\n$$\\frac{a}{b} \\leq \\sqrt{x}")
            settled()
            var up = null
            top.logos.ask("upload_image", { object: leaf(-1).object, path: top.here("../../bc04/fixtures/many-hands/images/tp1-diamond.png") }).then(function(r) { up = r })
            tryVerify(function() { return up !== null }, 5000)
            snap("old")
            var page = get("canvas_create_doc", { parent: "", typst: true, like: old }).node
            go(page)
            compare(top.view.caretBlock(), null, "a page opens at its top")
            snap("old as typst")
            leaves().forEach(function(l) { compare(l.made.mistakes.length, 0, l.plainText()) })

            // What is chosen leads to the first page, and there.
            var l = leaf(1)
            mouseClick(l.ground, 20, 8)
            wait(600)
            mouseDoubleClickSequence(l.ground, 20, 8)
            keyClick(Qt.Key_K, Qt.ControlModifier)
            tryVerify(function() { return top.view.finder.opened })
            type("the first")
            snap("finder")
            keyClick(Qt.Key_Return)
            settled()
            compare(texts()[1], "#link(\"nool:" + made.node + "\")[Some] *bold* words and `code` here")

            // As in Markdown, on lines of their own.
            keyClick(Qt.Key_End)
            type("\n== Data\nis **very** good")
            compare(texts().slice(2, 4), ["== Data", "is *very* good"])
            // A table of data, and a sum over it.
            keyClick(Qt.Key_Return)
            settled()
            up = null
            top.logos.ask("upload_image", { object: leaf(4).object, path: top.folder + "/../boats.csv" }).then(function(r) { up = r })
            tryVerify(function() { return up !== null }, 5000)
            verify(!up.failure, JSON.stringify(up))
            settled()
            compare(leaf(4).plainText().replace(/-[0-9a-f]{8}\./, "."), "#let boats = csv(\"boats.csv\")\n#table(columns: 2, table.header(..boats.first().map(strong)), ..boats.slice(1).flatten())")
            leaf(4).setContent({ text: leaf(4).plainText().split("\n")[0], spans: [], embeds: [] }); leaf(4).focusAt(0); keyClick(Qt.Key_Space); keyClick(Qt.Key_Backspace); settled()
            mouseClick(leaf(3).ground, 10, 8)
            top.view.openBlock(leaf(4).object)
            settled()
            type("#table(columns: 2, ..boats.flatten())")
            keyClick(Qt.Key_Escape)
            snap("data")
            leaves().forEach(function(l) { compare(l.made.mistakes.length, 0, l.plainText()) })
        }
        property var made: null
    }
}
