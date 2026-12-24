import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "Blocks.js" as Blocks
import "Emacs.js" as Emacs
import "KbText.js" as KbText

// What is selected across blocks. Inside one block the editor's own selection does; over its edge
// this one takes over, with the keyboard, and gives both back when it is in one block again.
//
// It is two places in the page, `anchor` and `head` ({ obj, pos }), and each block it covers
// shows its part (leaf `choose`). Everything done to it is made of the page's own gestures, and
// is one step to undo.
Item {
    id: sel
    property var page: null     // NoolView's root
    property var th: page ? page.th : ({})
    property var anchor: null
    property var head: null
    readonly property bool active: anchor !== null
    // Emacs: moves carry it along (after C-Space).
    property bool carry: false
    property real column: -1    // what up and down keep to
    property var shown: []      // the objects of the blocks that show a part

    // ── what it covers ────────────────────────────────────────────────────
    function at(p) { return page.leafIndex(p.obj) }
    function end(obj) { var l = page.leafOf(obj); return l ? l.plainText().length : 0 }
    // [{ obj, leaf, from, to, whole }], as the page reads. `whole`: all of it goes, as there is
    // no part of it to keep (a picture, a table, code that is all covered).
    function parts() {
        if (!active) return []
        var i = at(anchor), j = at(head), a = anchor, b = head
        if (i < 0 || j < 0) return []
        if (i > j || (i === j && a.pos > b.pos)) { var t = i; i = j; j = t; a = head; b = anchor }
        var out = []
        for (var k = i; k <= j; k++) {
            var obj = page.flatLeaves[k].obj, leaf = page.leafOf(obj)
            if (!leaf) continue
            var n = leaf.plainText().length
            var from = k === i ? Math.min(a.pos, n) : 0, to = k === j ? Math.min(b.pos, n) : n
            out.push({ obj: obj, leaf: leaf, from: from, to: to,
                       whole: leaf.isFigure || (leaf.isCodePanel && from === 0 && to === n) })
        }
        return out
    }
    function set(a, h) {
        var one = a.obj === h.obj ? page.leafOf(a.obj) : null
        if (one && !one.isFigure) {
            var on = carry
            clear()
            one.selectFrom(a.pos, h.pos, on)
            return
        }
        anchor = a
        head = h
        paint()
        if (!keys.activeFocus) keys.forceActiveFocus()
    }
    function all() {
        var l = page.flatLeaves
        if (l.length > 1) set({ obj: l[0].obj, pos: 0 }, { obj: l[l.length - 1].obj, pos: end(l[l.length - 1].obj) })
    }
    function clear() {
        anchor = head = null
        carry = false
        column = -1
        paint()
    }
    function paint() {
        var ps = parts(), now = ps.map(function(p) { return p.obj })
        shown.forEach(function(o) { if (now.indexOf(o) < 0) { var l = page.leafAt(o); if (l) l.choose(-1, -1) } })
        ps.forEach(function(p) { p.leaf.choose(p.from, p.to) })
        shown = now
        bar.place(ps)
    }
    // Where it goes to one caret: its start or its end.
    function collapse(toEnd) {
        var ps = parts(), p = toEnd ? ps[ps.length - 1] : ps[0]
        clear()
        if (p) page.focusBlockAt(p.obj, toEnd ? p.to : p.from)
    }
    function collapseToHead() { var h = head; clear(); page.focusBlockAt(h.obj, h.pos) }

    // The text of a block changed under it (`ch`, KbText.diff), or the blocks did.
    function shift(obj, ch) {
        if (!active || (anchor.obj !== obj && head.obj !== obj)) return
        if (anchor.obj === obj) anchor = { obj: obj, pos: KbText.shift(ch, anchor.pos) }
        if (head.obj === obj) head = { obj: obj, pos: KbText.shift(ch, head.pos) }
        Qt.callLater(paint)
    }
    function relaid() {
        if (!active) return
        if (at(anchor) >= 0 && at(head) >= 0) { Qt.callLater(paint); return }
        // A peer took the block one end was in.
        var left = at(anchor) >= 0 ? anchor : at(head) >= 0 ? head : null
        clear()
        if (left) page.focusBlockAt(left.obj, left.pos)
    }

    // ── moving its head ───────────────────────────────────────────────────
    // Where `cmd` (Emacs.js) takes a caret at `p`, over the edges of blocks.
    function step(p, cmd) {
        var leaf = page.leafOf(p.obj), i = at(p), ls = page.flatLeaves
        if (!leaf || i < 0) return p
        var t = leaf.plainText(), n = t.length, fig = leaf.isFigure, q
        function next() { return i + 1 < ls.length ? { obj: ls[i + 1].obj, pos: 0 } : { obj: p.obj, pos: n } }
        function prev() { return i > 0 ? { obj: ls[i - 1].obj, pos: end(ls[i - 1].obj) } : { obj: p.obj, pos: 0 } }
        function to(q) { return { obj: p.obj, pos: q } }
        if (cmd !== "up" && cmd !== "down") column = -1
        switch (cmd) {
        case "right": return fig || p.pos >= n ? next() : to(Emacs.right(t, p.pos))
        case "left": return fig || p.pos <= 0 ? prev() : to(Emacs.left(t, p.pos))
        case "wordRight": q = Emacs.wordRight(t, p.pos); return fig || q === p.pos ? next() : to(q)
        case "wordLeft": q = Emacs.wordLeft(t, p.pos); return fig || q === p.pos ? prev() : to(q)
        case "lineStart": case "indentStart": return to(fig ? 0 : leaf.lineEdge(p.pos, false))
        case "lineEnd": return to(fig ? n : leaf.lineEdge(p.pos, true))
        case "blockDown": return p.pos < n && !fig ? to(n) : i + 1 < ls.length ? { obj: ls[i + 1].obj, pos: end(ls[i + 1].obj) } : to(n)
        case "blockUp": return p.pos > 0 && !fig ? to(0) : i > 0 ? { obj: ls[i - 1].obj, pos: 0 } : to(0)
        case "docStart": return { obj: ls[0].obj, pos: 0 }
        case "docEnd": return { obj: ls[ls.length - 1].obj, pos: end(ls[ls.length - 1].obj) }
        case "down": case "up":
            var dn = cmd === "down"
            if (column < 0) column = fig ? 0 : leaf.columnOf(p.pos)
            if (!fig && !leaf.onEdgeLine(p.pos, dn)) return to(leaf.lineBeside(p.pos, column, dn))
            var beside = ls[i + (dn ? 1 : -1)], l = beside ? page.leafOf(beside.obj) : null
            if (!l) return to(dn ? n : 0)
            return { obj: beside.obj, pos: l.isFigure ? 0 : l.lineAt(column, !dn) }
        }
        return null
    }
    readonly property var motions: [
        ["right", StandardKey.SelectNextChar, StandardKey.MoveToNextChar], ["left", StandardKey.SelectPreviousChar, StandardKey.MoveToPreviousChar],
        ["wordRight", StandardKey.SelectNextWord, StandardKey.MoveToNextWord], ["wordLeft", StandardKey.SelectPreviousWord, StandardKey.MoveToPreviousWord],
        ["down", StandardKey.SelectNextLine, StandardKey.MoveToNextLine], ["up", StandardKey.SelectPreviousLine, StandardKey.MoveToPreviousLine],
        ["lineStart", StandardKey.SelectStartOfLine, StandardKey.MoveToStartOfLine], ["lineEnd", StandardKey.SelectEndOfLine, StandardKey.MoveToEndOfLine],
        ["docStart", StandardKey.SelectStartOfDocument, StandardKey.MoveToStartOfDocument], ["docEnd", StandardKey.SelectEndOfDocument, StandardKey.MoveToEndOfDocument],
        ["blockUp", StandardKey.SelectStartOfBlock, StandardKey.MoveToStartOfBlock], ["blockDown", StandardKey.SelectEndOfBlock, StandardKey.MoveToEndOfBlock]]
    // { cmd, extend } for a key that moves the caret; null for any other.
    function motion(event) {
        for (var i = 0; i < motions.length; i++) {
            if (event.matches(motions[i][1])) return { cmd: motions[i][0], extend: true }
            if (event.matches(motions[i][2])) return { cmd: motions[i][0], extend: false }
        }
        return null
    }
    // A key in block `leaf` that would take its selection over the edge: it goes on here.
    // `from`, `to`: that selection, from where it was begun.
    function goesOver(leaf, event, from, to) {
        var m = motion(event)
        return m !== null && m.extend && over(leaf, m.cmd, from, to)
    }
    function over(leaf, cmd, from, to) {
        var h = step({ obj: leaf.object, pos: to }, cmd)
        if (!h || h.obj === leaf.object) return false
        set({ obj: leaf.object, pos: from }, h)
        reveal()
        return active
    }
    function reveal() { if (active) page.revealAt(head) }

    // ── what is done to it ────────────────────────────────────────────────
    function markdown() {
        return Blocks.markdown(parts().map(function(p) {
            var n = page.flatLeaves[page.leafIndex(p.obj)], all = p.leaf.content()
            return { kind: n.kind || "", num: n.num || 0, code: p.leaf.isCode, eq: p.leaf.isCodePanel && !p.leaf.isCode,
                     lang: p.leaf.language, c: Blocks.slice(all, p.from, p.to) }
        }))
    }
    function copy() { page.emacsLast = ""; page.kill(markdown()) }
    function cut() { copy(); remove() }
    // Takes it out: the caret stands where it was, which is answered ({ obj, pos }).
    function remove() {
        if (!page.mayEdit()) return null
        var ps = parts()
        clear()
        if (ps.length === 0) return null
        var a = ps[0], b = ps[ps.length - 1], caret = null
        page.together(function() {
            var gone = ps.filter(function(p, i) { return p.whole || (i > 0 && i < ps.length - 1) })
                         .map(function(p) { return p.obj })
            // A page keeps a block.
            if (gone.length === page.flatLeaves.length) caret = { obj: page.openBlock(b.obj), pos: 0 }
            else if (!a.whole) caret = { obj: a.obj, pos: a.from }
            else if (!b.whole) caret = { obj: b.obj, pos: 0 }
            else {
                var i = page.leafIndex(a.obj) - 1, j = page.leafIndex(b.obj) + 1
                caret = i >= 0 ? { obj: page.flatLeaves[i].obj, pos: 1e9 } : { obj: page.flatLeaves[j].obj, pos: 0 }
            }
            // First of all, so that nothing the page does looks for a caret meanwhile.
            page.focusBlockAt(caret.obj, caret.pos)
            if (!a.whole && a.from < a.to) a.leaf.edit({ pos: a.from, removed: a.to - a.from, inserted: "" })
            if (b !== a && !b.whole && b.to > 0) b.leaf.edit({ pos: 0, removed: b.to, inserted: "" })
            if (gone.length > 0) page.deleteBlocks(gone)
            if (a !== b && !a.whole && !b.whole && !a.leaf.isCodePanel && !b.leaf.isCodePanel) page.joinInto(b.obj, a.obj)
            page.focusBlockAt(caret.obj, caret.pos)
        })
        return caret
    }
    // `t` in its place.
    function typeOver(t) {
        page.together(function() {
            var c = remove(), leaf = c ? page.leafOf(c.obj) : null
            if (!leaf) return
            if (leaf.isFigure) { c = { obj: page.openBlock(c.obj), pos: 0 }; leaf = page.leafOf(c.obj) }
            var pos = Math.min(c.pos, leaf.plainText().length)
            if (t.indexOf("\n") >= 0 && !leaf.isCodePanel) page.pasteAt(c.obj, pos, t)
            else { leaf.edit({ pos: pos, removed: 0, inserted: t }); page.focusBlockAt(c.obj, pos + t.length) }
        })
    }
    function texts() { return parts().filter(function(p) { return !p.leaf.isFigure && !p.leaf.isCodePanel }) }
    // On all of it, or, when all of it has the mark, off.
    function format(kind) {
        if (!page.mayEdit()) return
        var ps = texts().filter(function(p) { return p.from < p.to })
        var on = !ps.every(function(p) { return p.leaf.rangeHasMark(p.from, p.to, kind) })
        page.markRanges(ps.map(function(p) { return { obj: p.obj, start: p.from, end: p.to } }), kind, on ? "on" : "")
    }
    // Its blocks as a list, or, when they all are one of that kind, plain.
    function list(kind) {
        if (!page.mayEdit()) return
        var ps = texts(), all = ps.every(function(p) { return p.leaf.listItem && p.leaf.listItem[1] === kind }), to = {}
        ps.forEach(function(p) {
            to[p.obj] = all ? "" : kind + (p.leaf.listItem && p.leaf.listLevel > 0 ? ":" + p.leaf.listLevel : "")
        })
        page.setKinds(to)
    }
    function indent(by) {
        if (!page.mayEdit()) return
        var to = {}
        texts().forEach(function(p) {
            var level = Math.max(0, Math.min(7, p.leaf.listLevel + by))
            if (p.leaf.listItem && level !== p.leaf.listLevel) to[p.obj] = p.leaf.listItem[1] + (level > 0 ? ":" + level : "")
        })
        page.setKinds(to)
    }

    // ── its keys ──────────────────────────────────────────────────────────
    // What is typed, or composed, or pasted, comes in as this one's text.
    TextEdit {
        id: keys
        objectName: "pageKeys"
        width: 1; height: 1
        opacity: 0
        textFormat: TextEdit.PlainText
        onTextChanged: if (text !== "") { var t = text; text = ""; if (sel.active) sel.typeOver(t) }
        // To another place in Nool, that is, not to another window.
        onActiveFocusChanged: if (!activeFocus && sel.active) Qt.callLater(function() {
            if (sel.active && !keys.activeFocus && sel.Window.active) sel.clear()
        })
        Keys.onPressed: function(event) { event.accepted = sel.active && sel.key(event) }
    }
    // Whether `event` was for it. Text that is typed is not: it comes to `keys`.
    function key(event) {
        if (Emacs.isModifier(event.key)) return false
        var em = page.emacsKeys ? Emacs.command(event.key, event.modifiers, page.emacsPrefix) : "", m = motion(event)
        page.emacsPrefix = em === "prefix"
        if (em === "prefix") return true
        if (event.matches(StandardKey.Undo) || em === "undo") { collapseToHead(); page.undo(false); return true }
        if (event.matches(StandardKey.Redo) || em === "redo") { collapseToHead(); page.undo(true); return true }
        if (event.matches(StandardKey.SelectAll)) { all(); return true }
        if (event.matches(StandardKey.Copy)) { copy(); return true }
        if (em === "copyRegion") { copy(); collapseToHead(); return true }
        if (event.matches(StandardKey.Cut) || em === "killRegion") { cut(); return true }
        if (event.matches(StandardKey.Paste)) return false
        if (em === "yank") { keys.paste(); return true }
        if (event.key === Qt.Key_Escape || em === "cancel") { collapseToHead(); return true }
        if (em === "exchange") { var a = anchor; anchor = head; head = a; reveal(); return true }
        if (em === "newline" || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            page.together(function() { var c = remove(); if (c) page.splitBlock(c.obj, Math.min(c.pos, end(c.obj))) })
            return true
        }
        if (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete || em === "delete" || em === "killWord" || em === "killWordBack") {
            remove()
            return true
        }
        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) { indent(event.key === Qt.Key_Tab ? 1 : -1); return true }
        var plain = event.modifiers === Qt.ControlModifier
        if (plain && event.key === Qt.Key_B) { format("bold"); return true }
        if (plain && event.key === Qt.Key_I) { format("italic"); return true }
        if (plain && event.key === Qt.Key_E) { format("code"); return true }
        if (!m && em !== "" && step(head, em)) m = { cmd: em, extend: false }
        if (m) {
            if (m.extend || carry) {
                set(anchor, step(head, m.cmd))
                reveal()
            } else if (m.cmd === "left" || m.cmd === "right") collapse(m.cmd === "right")
            else {
                var h = step(head, m.cmd)
                clear()
                page.focusBlockAt(h.obj, h.pos)
            }
            return true
        }
        return em !== ""
    }

    // ── the mouse ─────────────────────────────────────────────────────────
    // `x`, `y` in the page view. A press in a block's text, and where it is dragged to.
    property var pressed: null
    function press(x, y, shift) {
        if (bar.visible && bar.contains(bar.mapFromItem(page, x, y))) return
        var leaf = page.leafUnder(x, y), was = active ? anchor : page.caretAnchor()
        pressed = leaf && !leaf.isFigure && leaf.inText(x, y) ? { obj: leaf.object, pos: leaf.posAt(x, y) } : null
        if (shift && pressed && was && (active || was.obj !== pressed.obj)) {
            var to = pressed
            pressed = was
            // Once the block pressed has done with it.
            Qt.callLater(function() { sel.set(was, to) })
        } else if (active) clear()
    }
    function drag(x, y) {
        if (!pressed) return
        var leaf = page.leafNear(x, y)
        if (!leaf || (leaf.object === pressed.obj && !active)) return
        set(pressed, { obj: leaf.object, pos: leaf.isFigure ? 0 : leaf.posAt(x, y) })
        // The editor pressed selects along; it has its part back before anything is drawn.
        if (active) Qt.callLater(paint)
    }
    function release() { pressed = null }

    // ── its toolbar ───────────────────────────────────────────────────────
    Rectangle {
        id: bar
        objectName: "pageSelBar"
        visible: sel.active && sel.pressed === null && sel.page && !sel.page.pageReadOnly
        z: 10
        radius: 8
        implicitWidth: row.implicitWidth + 8
        implicitHeight: 34
        width: implicitWidth; height: implicitHeight
        color: sel.th.bg
        border.color: sel.th.border
        // Above where it starts.
        function place(ps) {
            if (ps.length === 0) return
            var p = ps[0].leaf.spotOf(ps[0].from, sel)
            x = Math.max(0, Math.min(p.x, sel.width - width))
            y = p.y - height - 4
        }
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 2
            Repeater {
                model: [{ t: "B", tip: "bold", go: function() { sel.format("bold") } },
                        { t: "I", tip: "italic", go: function() { sel.format("italic") } },
                        { t: "</>", tip: "code", go: function() { sel.format("code") } },
                        { t: "•", tip: "bullet list", go: function() { sel.list("bullet") } },
                        { t: "1.", tip: "numbered list", go: function() { sel.list("number") } }]
                delegate: Rectangle {
                    id: tool
                    required property var modelData
                    width: 28; height: 26; radius: 6
                    color: toolArea.containsMouse ? sel.th.hover : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: tool.modelData.t
                        textFormat: Text.PlainText
                        color: sel.th.textMid
                        font.family: tool.modelData.t === "</>" ? "Menlo" : sel.page.proseFont
                        font.pixelSize: tool.modelData.t === "</>" ? 11 : 14
                        font.bold: tool.modelData.t === "B"
                        font.italic: tool.modelData.t === "I"
                    }
                    ToolTip.visible: toolArea.containsMouse
                    ToolTip.delay: 600
                    ToolTip.text: tool.modelData.tip
                    MouseArea { id: toolArea; anchors.fill: parent; hoverEnabled: true; onClicked: tool.modelData.go() }
                }
            }
        }
    }
}
