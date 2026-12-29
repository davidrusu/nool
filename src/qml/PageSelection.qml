import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "Markup.js" as Markup
import "Blocks.js" as Blocks
import "Emacs.js" as Emacs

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
        var out = [], one = false
        for (var k = i; k <= j; k++) {
            var obj = page.flatLeaves[k].obj, leaf = page.leafOf(obj)
            if (!leaf) continue
            one = false
            var n = leaf.plainText().length
            var from = k === i ? Math.min(a.pos, n) : 0, to = k === j ? Math.min(b.pos, n) : n
            // What there is no more to see of goes along: a note at the end, the sign of a heading.
            if (leaf.typeset && !leaf.isFigure) {
                var t = leaf.plainText()
                // A table is taken as one: a part of its code is no part of it.
                var first = k === i && k < j ? Markup.tableAt(t, from) : null, last = k === j && k > i ? Markup.tableAt(t, to) : null
                one = !!first || !!last
                if (first && first.from < from) from = first.from
                if (last && last.from < to) to = last.from + last.raw.length
                if (k === i && k < j && from === Markup.edge(t, false)) from = 0
                if (k === j && k > i && to <= Markup.edge(t, false)) to = 0
                else if (to >= Markup.seenTo(t)) to = n
            }
            out.push({ obj: obj, leaf: leaf, from: from, to: to,
                       whole: leaf.isFigure || one && from === 0 && to === n || (leaf.isCodePanel && (leaf.typeset ? from === 0 && to === n : from <= leaf.edgeOf(false) && to >= leaf.edgeOf(true))) })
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
    // As `set`, with the keys staying where they are.
    function show(a, h) {
        anchor = a
        head = h
        carry = true
        paint()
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

    // The text of a block changed under it (`moved` says where a place went), or the blocks did.
    function shift(obj, moved) {
        if (!active || (anchor.obj !== obj && head.obj !== obj)) return
        if (anchor.obj === obj) anchor = { obj: obj, pos: moved(anchor.pos) }
        if (head.obj === obj) head = { obj: obj, pos: moved(head.pos) }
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
        var n = leaf.plainText().length, fig = leaf.isFigure, q, l
        // Blocks out of the document are passed over.
        function shown(k, dir) {
            for (k += dir; k >= 0 && k < ls.length; k += dir) { var l = page.leafOf(ls[k].obj); if (l && l.passed && l.told.length > 0) l.open(); if (l && (!l.passed || l.told.length > 0)) return l }
            return null
        }
        function next() { var l = shown(i, 1); return l ? { obj: l.object, pos: l.edgeOf(false) } : { obj: p.obj, pos: p.pos } }
        function prev() { var l = shown(i, -1); return l ? { obj: l.object, pos: l.edgeOf(true) } : { obj: p.obj, pos: p.pos } }
        function to(q) { return { obj: p.obj, pos: q } }
        if (cmd !== "up" && cmd !== "down") column = -1
        switch (cmd) {
        case "right": q = fig ? -1 : leaf.beside(p.pos, 1); return q < 0 ? next() : to(q)
        case "left": q = fig ? -1 : leaf.beside(p.pos, -1); return q < 0 ? prev() : to(q)
        case "wordRight": q = fig ? -1 : leaf.wordBeside(p.pos, 1); return q < 0 ? next() : to(q)
        case "wordLeft": q = fig ? -1 : leaf.wordBeside(p.pos, -1); return q < 0 ? prev() : to(q)
        case "lineStart": case "indentStart": return to(fig ? 0 : leaf.lineEdge(p.pos, false))
        case "lineEnd": return to(fig ? n : leaf.lineEdge(p.pos, true))
        case "blockDown": q = leaf.edgeOf(true); if (p.pos < q && !fig) return to(q); l = shown(i, 1); return l ? { obj: l.object, pos: l.edgeOf(true) } : to(q)
        case "blockUp": q = leaf.edgeOf(false); if (p.pos > q && !fig) return to(q); l = shown(i, -1); return l ? { obj: l.object, pos: l.edgeOf(false) } : to(q)
        case "docStart": l = shown(-1, 1); return l ? { obj: l.object, pos: l.edgeOf(false) } : p
        case "docEnd": l = shown(ls.length, -1); return l ? { obj: l.object, pos: l.edgeOf(true) } : p
        case "down": case "up":
            var dn = cmd === "down"
            if (column < 0) column = fig ? 0 : leaf.columnOf(p.pos)
            if (!fig && !leaf.onEdgeLine(p.pos, dn)) return to(leaf.lineBeside(p.pos, column, dn))
            l = shown(i, dn ? 1 : -1)
            if (!l) return to(leaf.edgeOf(dn))
            return { obj: l.object, pos: l.isFigure ? 0 : l.lineAt(column, !dn) }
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
    function emacs(event) { return page.emacsKeys && !Emacs.isModifier(event.key) ? Emacs.command(event.key, event.modifiers, false) : "" }
    // Whether it is the standard key `key`, and no Emacs key, some of which Qt takes for others on a Mac.
    function standard(event, key) { return event.matches(key) && emacs(event) === "" }
    function moves(cmd) { return cmd !== "" && motions.some(function(m) { return m[0] === cmd }) }
    // { cmd, extend } for a key that moves the caret; null for any other.
    function motion(event) {
        // (Which keys those are on a Mac not every platform plugin says.)
        if (page.mac && (event.key === Qt.Key_Up || event.key === Qt.Key_Down) && (event.modifiers & ~(Qt.ShiftModifier | Qt.KeypadModifier)) === Qt.ControlModifier)
            return { cmd: event.key === Qt.Key_Up ? "docStart" : "docEnd", extend: (event.modifiers & Qt.ShiftModifier) !== 0 }
        // (On a Mac control+E is the end of the line here, and of the block to Qt.)
        var em = emacs(event)
        if (moves(em)) return { cmd: em, extend: (event.modifiers & Qt.MetaModifier) !== 0 && (event.modifiers & Qt.ShiftModifier) !== 0 }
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
        var some = parts().filter(function(p) { return p.whole || p.from < p.to })
        if (some.length > 0 && some[0].leaf.typeset) return some.map(function(p) { return p.whole ? p.leaf.plainText() : p.leaf.plainText().substring(p.from, p.to) }).join("\n\n")
        return Blocks.markdown(parts().map(function(p) {
            var n = page.flatLeaves[page.leafIndex(p.obj)], all = p.leaf.content()
            return { kind: n.kind || "", num: n.num || 0, code: p.leaf.isCode, eq: p.leaf.isEquation,
                     lang: p.leaf.language, c: Blocks.slice(all, p.from, p.to) }
        }))
    }
    function copy() {
        page.emacsLast = ""
        // Up to where the next paragraph begins, or from where the one before ends: the break is taken too.
        var ps = parts(), a = ps[0], b = ps[ps.length - 1], t = markdown(), two = ps.length > 1 && a.leaf.typeset
        ahead = two && !a.whole && a.from === a.to ? 2 : 0
        page.kill((ahead > 0 ? "\n\n" : "") + t + (two && !b.whole && b.to === 0 ? "\n\n" : ""), false, ps.some(function(p) { return p.leaf.typeset }), says)
    }
    property int ahead: 0
    // What the code at `from` to `to` in `markdown()` comes to.
    function says(from, to) {
        var at = ahead, some = parts().filter(function(p) { return p.whole || p.from < p.to })
        for (var i = 0; i < some.length; i++) {
            var p = some[i], begin = p.whole ? 0 : p.from, n = (p.whole ? p.leaf.plainText().length : p.to) - begin
            if (from <= at + n) return p.leaf.says(begin + from - at, begin + to - at)
            at += n + 2
        }
        return ""
    }
    function cut() { copy(); remove(true) }
    // Takes it out: the caret stands where it was, which is answered ({ obj, pos }).
    // `stay`: where whole blocks were an empty one is left, to put them back in.
    function remove(stay) {
        if (!page.mayEdit()) return null
        var ps = parts()
        clear()
        if (ps.length === 0) return null
        var a = ps[0], b = ps[ps.length - 1], caret = null
        page.together(function() {
            // What is not on the page to be seen is not taken either, but if it is copied, or there is nothing else.
            var every = stay || ps.length === page.flatLeaves.length && a.from === 0 && b.to === page.leafOf(b.obj).plainText().length
            var gone = ps.filter(function(p, i) { return (every || !p.leaf.hidden) && (p.whole || (i > 0 && i < ps.length - 1)) })
                         .map(function(p) { return p.obj })
            // A page keeps a block.
            if (gone.length === page.leaves().filter(function(l) { return every || !l.hidden }).length) caret = { obj: page.openBlock(b.obj), pos: 0 }
            // Paragraphs leave one, for what comes in their place.
            else if (a.whole && b.whole && a.leaf.typeset && (stay || a.leaf.isText || b.leaf.isText)) caret = { obj: page.openBlock(b.obj), pos: 0 }
            else if (!a.whole) caret = { obj: a.obj, pos: a.from }
            else if (!b.whole) caret = { obj: b.obj, pos: 0 }
            else {
                var i = page.leafIndex(a.obj) - 1, j = page.leafIndex(b.obj) + 1
                caret = i >= 0 ? { obj: page.flatLeaves[i].obj, pos: 1e9 } : { obj: page.flatLeaves[j].obj, pos: 0 }
            }
            // First of all, so that nothing the page does looks for a caret meanwhile.
            page.focusBlockAt(caret.obj, caret.pos)
            if (!a.whole && a.from < a.to) a.leaf.take(a.from, a.to)
            // (A figure goes whole, wherever in it that begins.)
            if (!a.whole) caret.pos = Math.min(caret.pos, a.leaf.plainText().length)
            if (b !== a && !b.whole && b.to > 0) b.leaf.take(0, b.to)
            if (gone.length > 0) page.deleteBlocks(gone)
            if (a !== b && !a.whole && !b.whole && a.leaf.isText && b.leaf.isText) page.joinInto(b.obj, a.obj)
            page.focusBlockAt(caret.obj, caret.pos)
        })
        return caret
    }
    // `t` in its place; `own`: that is Typst.
    function typeOver(t, own) {
        var first = parts()[0]
        if (!first || own || !first.leaf.typeset || !Markup.foreign(t)) { replace(t); return }
        // Asked for before anything goes, so that it is one step to undo.
        page.hub.call("as_typst", { text: t, formula: false }, function(r) { replace(Array.prototype.join.call(r.blocks, "\n\n") || t) }, function() { replace(t) })
    }
    function replace(t) {
        page.together(function() {
            var c = remove(), leaf = c ? page.leafOf(c.obj) : null
            if (!leaf) return
            if (leaf.isFigure) { c = { obj: page.openBlock(c.obj), pos: 0 }; leaf = page.leafOf(c.obj) }
            var pos = Math.min(c.pos, leaf.plainText().length)
            if (leaf.typeset) { page.focusBlockAt(c.obj, pos); leaf.standAt(pos); leaf.pasteText(t) }
            else if (t.indexOf("\n") >= 0 && !leaf.isCodePanel) page.pasteAt(c.obj, pos, t)
            else { leaf.edit({ pos: pos, removed: 0, inserted: t }); page.focusBlockAt(c.obj, pos + t.length) }
        })
    }
    function texts() { return parts().filter(function(p) { return p.leaf.isText }) }
    // On all of it, or, when all of it has the mark, off.
    function format(kind) {
        if (!page.mayEdit()) return
        var ps = texts().filter(function(p) { return p.from < p.to })
        if (ps.length > 0 && ps[0].leaf.typeset) {
            var all = ps.every(function(p) { return p.leaf.hasFormat(p.from, p.to, kind) })
            page.together(function() {
                ps.forEach(function(p) {
                    var now = p.leaf.hasFormat(p.from, p.to, kind) === all ? p.leaf.formatPart(p.from, p.to, kind, !all) : p
                    p.start = now.from
                    p.end = now.to
                })
            })
            // It stays chosen: the marks are not part of it.
            set({ obj: ps[0].obj, pos: ps[0].start }, { obj: ps[ps.length - 1].obj, pos: ps[ps.length - 1].end })
            return
        }
        var on = !ps.every(function(p) { return p.leaf.rangeHasMark(p.from, p.to, kind) })
        page.markRanges(ps.map(function(p) { return { obj: p.obj, start: p.from, end: p.to } }), kind, on ? "on" : "")
    }
    // In a Typst document: each line in it as `change` answers it, told whether all are items of
    // `mark`. False in another.
    function lines(change, mark) {
        var ps = texts()
        if (ps.length === 0 || !ps[0].leaf.typeset) return false
        var all = true
        if (mark) ps.forEach(function(p) { Markup.eachLine(p.leaf.plainText(), p.from, p.to, function(line) { if (!Markup.isItem(line, mark)) all = false; return line }) })
        page.together(function() {
            ps.forEach(function(p) {
                var e = Markup.eachLine(p.leaf.plainText(), p.from, p.to, function(line) { return change(line, all) })
                if (e.removed > 0 || e.inserted !== "") p.leaf.edit(e)
            })
        })
        return true
    }
    // Its blocks as a list, or, when they all are one of that kind, plain.
    function list(kind) {
        if (!page.mayEdit()) return
        var mark
        if (lines(function(line, all) { return Markup.asItem(line, all ? "" : mark) }, mark = kind === "number" ? "+" : "-")) return
        var ps = texts(), all = ps.every(function(p) { return p.leaf.listItem && p.leaf.listItem[1] === kind }), to = {}
        ps.forEach(function(p) {
            to[p.obj] = all ? "" : kind + (p.leaf.listItem && p.leaf.listLevel > 0 ? ":" + p.leaf.listLevel : "")
        })
        page.setKinds(to)
    }
    function indent(by) {
        if (!page.mayEdit()) return
        if (lines(function(line) { return !Markup.isItem(line, "-") && !Markup.isItem(line, "+") ? line : by > 0 ? "  " + line : line.replace(/^ {1,2}/, "") })) return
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
        if (em === "prefix" || page.whole.command(em)) return true
        if (em === "search" || em === "searchBack") { page.seeker.ask(em === "search" ? 1 : -1); return true }
        if (event.matches(StandardKey.Undo) || em === "undo") { collapseToHead(); page.undo(false); return true }
        if (event.matches(StandardKey.Redo) || em === "redo") { collapseToHead(); page.undo(true); return true }
        if (event.matches(StandardKey.SelectAll)) { all(); return true }
        if (standard(event, StandardKey.Copy)) { copy(); return true }
        if (em === "copyRegion") { copy(); collapseToHead(); return true }
        if (standard(event, StandardKey.Cut) || em === "killRegion") { cut(); return true }
        if (standard(event, StandardKey.Paste) || em === "yank") {
            var t = page.fromClipboard(true)
            if (t !== "") typeOver(t, t !== page.fromClipboard() || t === page.kills[0])
            return true
        }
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
        // By the handle of one of them all are moved.
        if (active && leaf && leaf.mapFromItem(page, x, y).x < -4 && parts().some(function(p) { return p.leaf === leaf })) return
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
        visible: sel.active && !sel.page.seeker.visible && sel.pressed === null && sel.page && !sel.page.pageReadOnly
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
