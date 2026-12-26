import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "KbText.js" as KbText
import "Blocks.js" as Blocks
import "Emacs.js" as Emacs
import "Maps.js" as Maps

// One block of the page: its text and all that is typed into it, its marks, its pictures.
// It lives as long as the block does (NoolView, adoptLeaf), wherever the page puts it.
FocusScope {
    id: leafRoot
    property var view
    property var node
    // Headings start a section: room above, except at the very top.
    readonly property real topGap: isHeading && view.flatLeaves.length > 0
                                   && view.flatLeaves[0].obj !== object ? 18 - 4 * headingLevel : 0
    implicitHeight: leafCol.implicitHeight + 4 + topGap
    readonly property real firstLineH: edFm.height + 6
    HoverHandler { id: leafHover; margin: 24 }

    readonly property string object: node ? node.obj : ""
    readonly property string origin: node ? node.origin : ""
    readonly property string blockKind: node ? (node.kind || "") : ""  // optional: absent = plain
    readonly property bool editorFocused: blockEditor.activeFocus
    function caretPos() { return blockEditor.cursorPosition }

    // Content authority: blockUpdated pushes newer text/spans/embeds
    // than the (structure-frozen) tree carries.
    // Set by hand (onNodeChanged, view.onBlockUpdated via Maps.m.leafRegistry), not bound
    // to a page-wide counter: a push then wakes only its own block, so typing
    // costs the same on a 10-block page as on a 1000-block one.
    property var auth: undefined
    readonly property string authText: auth ? auth.text : (node ? node.text || "" : "")
    readonly property var spansParsed: auth ? auth.spans : (node ? node.spans || [] : [])
    readonly property var embedsParsed: auth ? auth.embeds : (node ? node.embeds || [] : [])
    // Bumps on EVERY push for this block, text change or not.
    readonly property double authHubRev: auth ? auth.hubRev : (node ? node.rev || 0 : 0)
    readonly property int authRev: auth ? (auth.rev || 0) : 0

    // Shadow of the last hub-confirmed text; edits diff against it.
    // Set imperatively so nothing slips past onTextChanged unguarded.
    property string shadow: ""
    property bool applyingRemote: false
    // The editor shows the authority only once it includes every
    // edit we sent (view.editCaughtUp); until then a push is older
    // than the editor and waits for the next one, which the backend
    // guarantees (it reports each applied seq).
    property bool seeded: false
    property int forcedRevSeen: 0
    // Set on the paste shortcut; the next text change is the paste.
    property bool pasteArmed: false
    // Where the paste lands, taken at the shortcut: [start, end) of the
    // selection it replaces and the text length before it.
    property var pasteAt: null
    property int pendingCaret: -1

    // Heading styling is for BARE text blocks only: a code/equation
    // region starting with a "#" comment is not a title, nor is a
    // list item.
    readonly property int headingLevel: {
        if (isCodePanel || blockKind !== "") return 0
        var m = authText.match(/^(#{1,3}) /)
        return m ? m[1].length : 0
    }
    readonly property bool isHeading: headingLevel > 0
    // A list item's kind is "bullet" or "number", then ":<level>" when
    // nested and "@<n>" when its number is given (the view.hub counts).
    readonly property var listItem: blockKind.match(/^(bullet|number)(?::(\d))?(?:@\d+)?$/)
    readonly property int listLevel: listItem ? Number(listItem[2] || 0) : 0
    function indentItem(by) {
        var level = Math.max(0, Math.min(7, listLevel + by))
        if (level !== listLevel)
            view.setKind(object, listItem[1] + (level > 0 ? ":" + level : ""))
    }
    // An image block: nothing but one image (or still-fetching)
    // embed. Renders as a picture, not an editor.
    readonly property bool isImageBlock: {
        if (embedsParsed.length !== 1)
            return false
        var k = embedsParsed[0].kind
        if (k !== "image" && k !== "pending")
            return false
        return authText.replace(/\uFFFC/g, "").trim() === ""
    }
    // A block that is only a table: the table is its face.
    readonly property bool isTableBlock: embedsParsed.length === 1
                                         && embedsParsed[0].kind === "table"
                                         && authText.replace(/\uFFFC/g, "").trim() === ""

    // Nothing in it to write in or after.
    readonly property bool isFigure: isImageBlock || isTableBlock

    // What the block holds as shown: the hub's last word with the typing since.
    function content() {
        var c = { text: authText, spans: view.plainList(spansParsed), embeds: view.plainList(embedsParsed) }, t = plainText()
        return Blocks.typed(c, t, KbText.diff(authText, t))
    }
    // Shows `c` ahead of the view.hub (view.splitBlock, view.joinBlock).
    function setContent(c) {
        var ch = KbText.diff(plainText(), c.text)
        mark = mark < 0 ? -1 : KbText.shift(ch, mark)
        Maps.m.blockAuthority[object] = {
            text: c.text, spans: c.spans, embeds: c.embeds, ours: true, forced: false,
            seq: auth ? auth.seq : 0, rev: ++view.authorityRev, hubRev: Maps.m.tookRev[object] || 0,
        }
        auth = Maps.m.blockAuthority[object]
        renderAuth(true)
    }

    // Is [start,end) entirely covered by `kind`? Drives toggling:
    // fully-marked selections unmark, anything else marks.
    function rangeHasMark(start, end, kind) {
        var off = 0
        var covered = 0
        for (var i = 0; i < spansParsed.length; i++) {
            var sp = spansParsed[i]
            var s0 = off
            var s1 = off + sp.text.length
            off = s1
            var has = false
            for (var m = 0; m < sp.marks.length; m++)
                if (sp.marks[m].kind === kind)
                    has = true
            if (has)
                covered += Math.max(0, Math.min(end, s1) - Math.max(start, s0))
        }
        return covered >= end - start
    }
    function toggleMark(kind) {
        var s = blockEditor.selectionStart
        var e = blockEditor.selectionEnd
        if (s === e || !view.session.ready)
            return
        if (rangeHasMark(s, e, kind))
            view.hub.unmarkBlockRange(object, s, e, kind)
        else
            view.hub.markBlockRange(object, s, e, kind, "on")
    }

    // Inline `math` spans with editor-layout geometry: text offsets,
    // boundary points, and line box, in EDITOR coordinates. Feeds
    // the math overlay (rendered image over concealed spans; $
    // ghosts on the one being edited). Recomputes when the layout
    // reflows — including highlighter conceal changes (revision).
    readonly property var inlineMathSpans: {
        var reflowDeps = [leafRoot.textRev, blockEditor.width,
                          leafRoot.renderRev]
        var out = []
        var off = 0
        for (var i = 0; i < spansParsed.length; i++) {
            var sp = spansParsed[i]
            var isMath = false
            for (var m = 0; m < sp.marks.length; m++)
                if (sp.marks[m].kind === "math")
                    isMath = true
            if (isMath && sp.text.length > 0
                && off + sp.text.length <= blockEditor.length) {
                var r0 = blockEditor.positionToRectangle(off)
                var r1 = blockEditor.positionToRectangle(off + sp.text.length)
                out.push({ start: off, end: off + sp.text.length,
                           tex: sp.text.trim(),
                           x0: r0.x, y0: r0.y, x1: r1.x, y1: r1.y,
                           h: Math.max(r0.height, r1.height),
                           wraps: Math.abs(r0.y - r1.y) > 1 })
            }
            off += sp.text.length
        }
        return out
    }
    // One equation, drawn in full while it is not being written; or code, on a panel.
    readonly property bool isEquation: blockKind === "equation"
    readonly property bool isCode: blockKind.indexOf("lang:") === 0
    readonly property bool isCodePanel: isCode || isEquation
    readonly property string eqTex: isEquation ? authText.trim() : ""
    // The editor's face is rich text built from the spans (KbText.js);
    // its plain text is the block text exactly, so positions are
    // document positions.
    readonly property string language: isCode ? blockKind.substring(5) : ""
    function plainText() {
        return KbText.plain(blockEditor.getText(0, blockEditor.length))
    }
    // Whether `pos` sits on the block's last (or first) visual line: Down
    // (Up) there leaves the block. Waiting for the caret to reach the very
    // end first cost a press per block, and some platforms never move it there.
    // Shift/Cmd/Ctrl arrows select or jump within the block; only bare
    // arrows walk to a neighbour.
    function modded(event) {
        return (event.modifiers & (Qt.ShiftModifier | Qt.ControlModifier | Qt.MetaModifier)) !== 0
    }
    function onEdgeLine(pos, last) {
        var r = blockEditor.positionToRectangle(pos)
        var edge = blockEditor.positionToRectangle(last ? blockEditor.length : 0)
        return Math.abs(r.y - edge.y) < Math.max(2, r.height / 2)
    }
    // Whether a marked span of the authority starts or ends at `pos`.
    function atMarkEdge(pos) {
        var off = 0
        for (var i = 0; i < spansParsed.length; i++) {
            var len = spansParsed[i].text.length
            if (spansParsed[i].marks.length > 0 && (off === pos || off + len === pos))
                return true
            off += len
        }
        return false
    }
    // A search match, lit behind the text, line by line.
    property var match: null
    function showMatch(pos, n) {
        match = pos < 0 ? null : { pos: pos, n: n }
        if (!match) return
        var f = view.docScroll.contentItem, r = blockEditor.positionToRectangle(pos)
        var y = blockEditor.mapToItem(f.contentItem, 0, r.y).y
        if (y < f.contentY + 60 || y > f.contentY + f.height - 80)
            f.contentY = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), y - f.height / 3))
    }
    readonly property var matchRects: {
        if (!match) return []
        var dep = [textRev, renderRev, blockEditor.width], out = [], end = Math.min(blockEditor.length, match.pos + match.n)
        for (var i = match.pos; i < end; i++) {
            var r = blockEditor.positionToRectangle(i), e = blockEditor.positionToRectangle(i + 1), last = out[out.length - 1]
            var w = Math.abs(e.y - r.y) < 2 ? e.x - r.x : 6
            if (last && Math.abs(last.y - r.y) < 2) last.w = r.x + w - last.x
            else out.push({ x: r.x, y: r.y, w: w, h: r.height })
        }
        return out
    }

    // ── Emacs keys ──
    property int mark: -1            // -1 none
    property bool marking: false     // moves select from the mark
    property bool stepping: false    // the caret is being moved by a command
    // One edit of our own, straight to the view.hub.
    function edit(e) {
        if (!e || !view.session.ready) return false
        if (view.pageReadOnly) { view.sayReadOnly(); return false }
        if (e.removed > 0) localRemove(e.pos, e.removed)
        if (e.inserted !== "") localInsert(e.pos, e.inserted)
        forceRender = true
        marking = false
        view.hub.applyBlockEdit(object, e.pos, e.removed, e.inserted)
        stepping = true
        if (e.select) blockEditor.select(e.pos, e.pos + e.inserted.length)
        else blockEditor.cursorPosition = e.caret === undefined ? e.pos + e.inserted.length : e.caret
        stepping = false
        return true
    }
    function moveTo(p) {
        stepping = true
        if (marking && mark >= 0) blockEditor.select(Math.min(mark, blockEditor.length), p)
        else blockEditor.cursorPosition = p
        stepping = false
    }
    // The caret to the column at `x`, on the first or last line or the one at `y` (both
    // in the view's coordinates).
    function landAt(x, last, y) {
        if (isImageBlock) { focusAt(0); return }
        blockEditor.forceActiveFocus()
        var r = blockEditor.positionToRectangle(last ? blockEditor.length : 0), at = blockEditor.mapFromItem(view, x, y || 0)
        moveTo(blockEditor.positionAt(at.x, y === undefined ? r.y + r.height / 2 : at.y))
        pendingCaret = -1
    }
    // Whether the block after this one is text that can come up into it.
    function textBelow() {
        var n = view.flatLeaves[view.leafIndex(object) + 1], l = n ? Maps.m.leafRegistry[n.obj] : null
        return l && !isCodePanel && !l.isCodePanel && !l.isImageBlock ? n.obj : ""
    }
    // ── for a selection across blocks (PageSelection.qml) ──
    property bool chosen: false      // some or all of it is in one
    function choose(from, to) {
        var was = chosen
        chosen = from >= 0
        if (isFigure || (!chosen && !was)) return
        applyingRemote = true
        if (chosen) blockEditor.select(from, to)
        else blockEditor.deselect()
        applyingRemote = false
    }
    // It is all in this block after all.
    function selectFrom(from, to, on) {
        blockEditor.forceActiveFocus()
        stepping = true
        blockEditor.select(from, to)
        stepping = false
        mark = on ? from : -1
        marking = on
    }
    function selectionAnchor() {
        return blockEditor.cursorPosition === blockEditor.selectionStart ? blockEditor.selectionEnd : blockEditor.selectionStart
    }
    function inText(x, y) {
        var p = blockEditor.mapFromItem(view, x, y)
        return p.x >= 0 && p.y >= 0 && p.x <= blockEditor.width && p.y <= blockEditor.height
    }
    function posAt(x, y) { var p = blockEditor.mapFromItem(view, x, y); return blockEditor.positionAt(p.x, p.y) }
    function spotOf(pos, item) {
        var r = blockEditor.positionToRectangle(isFigure ? 0 : pos)
        return blockEditor.mapToItem(item, r.x, r.y)
    }
    function reveal(pos) { if (isFigure) view.revealRect(leafRoot, Qt.rect(0, 0, 1, height)); else view.revealRect(blockEditor, blockEditor.positionToRectangle(pos)) }
    // Lines as they are wrapped; columns are the view's.
    function columnOf(pos) { return blockEditor.mapToItem(view, blockEditor.positionToRectangle(pos).x, 0).x }
    function lineBeside(pos, column, down) {
        var r = blockEditor.positionToRectangle(pos)
        return blockEditor.positionAt(blockEditor.mapFromItem(view, column, 0).x, down ? r.y + r.height * 1.5 : r.y - r.height * 0.5)
    }
    function lineAt(column, last) {
        var r = blockEditor.positionToRectangle(last ? blockEditor.length : 0)
        return blockEditor.positionAt(blockEditor.mapFromItem(view, column, 0).x, r.y + r.height / 2)
    }
    function lineEdge(pos, end) {
        var r = blockEditor.positionToRectangle(pos)
        return blockEditor.positionAt(end ? blockEditor.width : 0, r.y + r.height / 2)
    }
    // Carries out what `event` asks for; false when it is no Emacs key.
    function emacs(event) {
        if (Emacs.isModifier(event.key)) return false
        var cmd = Emacs.command(event.key, event.modifiers, view.emacsPrefix)
        view.emacsPrefix = false
        var ed = blockEditor, bare = (event.modifiers & ~Qt.KeypadModifier) === 0
        // Plain arrows carry the region along too.
        if (cmd === "" && marking && bare)
            cmd = event.key === Qt.Key_Left ? "left" : event.key === Qt.Key_Right ? "right"
                : event.key === Qt.Key_Up ? "up" : event.key === Qt.Key_Down ? "down" : ""
        if (cmd === "" && isCode && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) cmd = "tab"
        if (cmd === "" && isCode && bare | (event.modifiers === Qt.ShiftModifier) && ")]}".indexOf(event.text) >= 0
                && event.text !== "" && ed.selectionStart === ed.selectionEnd) {
            var close = Emacs.closer(plainText(), ed.cursorPosition, event.text, KbText.langOf(language))
            view.emacsLast = ""
            return close !== null && edit(close)
        }
        var prev = view.emacsLast
        if (cmd === "") { view.emacsLast = ""; return false }
        var t = plainText(), p = ed.cursorPosition, a = ed.selectionStart, b = ed.selectionEnd
        var lang = KbText.langOf(language), here = view.leafIndex(object), last = "", q, r
        if (prev === "kill" && view.yanked && (view.yanked.obj !== object || view.yanked.pos !== p)) prev = view.emacsLast = ""
        function killed(from, to, before) {
            if (from === to) return
            view.kill(t.substring(from, to), before)
            edit({ pos: from, removed: to - from, inserted: "" })
            last = "kill"
            view.yanked = { obj: object, pos: from, len: 0 }
        }
        // The region goes on into the next block.
        if (marking && mark >= 0 && view.picked.over(leafRoot, cmd, Math.min(mark, t.length), p)) {
            view.picked.carry = true
            view.emacsLast = ""
            return true
        }
        switch (cmd) {
        case "right": if (p === t.length && !marking) view.focusNeighbor(object, 1, 0); else moveTo(Emacs.right(t, p)); break
        case "left": if (p === 0 && !marking) view.focusNeighbor(object, -1, 1e9); else moveTo(Emacs.left(t, p)); break
        case "down": case "up":
            var dn = cmd === "down"
            r = ed.positionToRectangle(p)
            if (prev !== "vertical") view.emacsX = ed.mapToItem(view, r.x, 0).x
            last = "vertical"
            if (onEdgeLine(p, dn)) {
                if (marking) moveTo(dn ? t.length : 0)
                else if (!view.landOnLeaf(here + (dn ? 1 : -1), !dn) && !dn && here === 0) view.titleField.forceActiveFocus()
            } else {
                q = ed.positionAt(ed.mapFromItem(view, view.emacsX, 0).x, dn ? r.y + r.height * 1.5 : r.y - r.height * 0.5)
                moveTo(q)
            }
            break
        case "lineStart": moveTo(Emacs.lineStart(t, p)); break
        case "lineEnd": moveTo(Emacs.lineEnd(t, p)); break
        case "indentStart": moveTo(Emacs.indentStart(t, p)); break
        case "wordRight":
            q = Emacs.wordRight(t, p)
            if (q === p && !marking) view.focusNeighbor(object, 1, 0); else moveTo(q)
            break
        case "wordLeft":
            q = Emacs.wordLeft(t, p)
            if (q === p && !marking) view.focusNeighbor(object, -1, 1e9); else moveTo(q)
            break
        case "bracketRight": moveTo(Emacs.bracket(t, p, 1)); break
        case "bracketLeft": moveTo(Emacs.bracket(t, p, -1)); break
        case "blockDown": case "blockUp":
            var dir = cmd === "blockDown" ? 1 : -1
            q = isCode ? Emacs.blankLine(t, p, dir) : dir > 0 ? t.length : 0
            if (q !== p) moveTo(q)
            else if (!marking) view.focusNeighbor(object, dir, dir > 0 ? 0 : 1e9)
            break
        case "docStart": if (marking) moveTo(0); else view.focusBlockAt(view.flatLeaves[0].obj, 0); break
        case "docEnd":
            if (marking) moveTo(t.length)
            else view.focusBlockAt(view.flatLeaves[view.flatLeaves.length - 1].obj, 1e9)
            break
        case "pageDown": case "pageUp":
            if (prev !== "vertical") view.emacsX = ed.mapToItem(view, ed.positionToRectangle(p).x, 0).x
            last = "vertical"; marking = false
            view.pageBy(cmd === "pageDown" ? 1 : -1)
            break
        case "recenter": view.centre(ed); break
        case "prefix": view.emacsPrefix = true; break
        case "mark": mark = p; marking = true; stepping = true; ed.deselect(); stepping = false; break
        case "cancel": marking = false; stepping = true; ed.cursorPosition = p; ed.deselect(); stepping = false; break
        case "exchange":
            if (mark < 0) break
            q = Math.min(mark, t.length); mark = p; marking = true
            moveTo(q)
            break
        case "markBlock": mark = t.length; marking = true; moveTo(0); break
        case "copyRegion": if (a !== b) { view.kill(t.substring(a, b)); marking = false; stepping = true; ed.cursorPosition = p; ed.deselect(); stepping = false } break
        case "killRegion": killed(a, b); break
        case "killWord": killed(p, Emacs.wordRight(t, p)); break
        case "killWordBack": killed(Emacs.wordLeft(t, p), p, true); break
        case "killLine":
            if (p < t.length) { killed(p, Emacs.killLineEnd(t, p)); break }
            // The end of a block: the next one comes up, as a line would.
            q = textBelow()
            if (q !== "") view.joinBlock(q)
            break
        case "delete":
            if (a !== b) edit({ pos: a, removed: b - a, inserted: "" })
            else if (p < t.length) edit({ pos: p, removed: Emacs.right(t, p) - p, inserted: "" })
            else if ((q = textBelow()) !== "") view.joinBlock(q)
            break
        case "yank":
            q = view.fromClipboard()
            if (q !== "" && q !== view.kills[0]) { view.kills.unshift(q); if (view.kills.length > 60) view.kills.pop() }
            view.killAt = 0
            if (q === "" || (q.indexOf("\n") >= 0 && !isCodePanel)) {
                // Not text, or text that makes blocks: as Cmd+V.
                pasteArmed = true
                pasteAt = { start: a, end: b, len: shadow.length }
                ed.paste()
            } else if (edit({ pos: a, removed: b - a, inserted: q })) {
                view.yanked = { obj: object, pos: a, len: q.length }
                last = "yank"
            }
            break
        case "yankPop":
            if (prev !== "yank" || !view.yanked || view.yanked.obj !== object || view.kills.length === 0) break
            last = "yank"
            for (r = 0; r < view.kills.length; r++) {
                view.killAt = (view.killAt + 1) % view.kills.length
                if (isCodePanel || view.kills[view.killAt].indexOf("\n") < 0) break
            }
            q = view.kills[view.killAt]
            if ((isCodePanel || q.indexOf("\n") < 0)
                    && edit({ pos: view.yanked.pos, removed: view.yanked.len, inserted: q }))
                view.yanked = { obj: object, pos: view.yanked.pos, len: q.length }
            break
        case "undo": view.undo(false); break
        case "redo": view.undo(true); break
        case "search": view.seeker.ask(1); break
        case "searchBack": view.seeker.ask(-1); break
        case "transpose": edit(Emacs.transpose(t, p)); break
        case "upper": case "lower": case "capital": edit(Emacs.recase(t, p, cmd)); break
        case "openLine": edit({ pos: p, removed: 0, inserted: "\n", caret: p }); break
        case "newline":
            if (isCodePanel) edit(isCode ? Emacs.newline(t, a, b, lang) : { pos: a, removed: b - a, inserted: "\n" })
            else ed.Keys.returnPressed(event)
            break
        case "tab": edit(Emacs.tab(t, a, b, event.key === Qt.Key_Backtab, lang)); break
        case "comment": if (isCode) edit(Emacs.comment(t, a, b, lang)); break
        }
        view.emacsLast = last
        return true
    }

    // Optimistic local edits that keep the editor's formatting.
    function localRemove(at, n) {
        applyingRemote = true
        blockEditor.remove(at, at + n)
        shadow = plainText()
        applyingRemote = false
    }
    function localInsert(at, str) {
        applyingRemote = true
        blockEditor.insert(at, "<span style=\"white-space:pre-wrap\">" + KbText.esc(str).replace(/\n/g, "<br>") + "</span>")
        shadow = plainText()
        applyingRemote = false
    }

    // Inline math the caret is outside of, by span index → the
    // rendered image's width: the span squeezes to exactly that and
    // the overlay draws the image over it. Requests renders as a
    // side effect (deferred), re-binding through mathCacheRev.
    readonly property var concealMap: {
        var rev = view.mathCacheRev
        if (isEquation) { view.requestMath(authText, true); return ({}) }
        var caret = blockEditor.activeFocus ? blockEditor.cursorPosition : -1
        var out = {}
        var off = 0
        for (var i = 0; i < spansParsed.length; i++) {
            var sp = spansParsed[i]
            var len = sp.text.length
            var isMath = false
            for (var m = 0; m < sp.marks.length; m++)
                if (sp.marks[m].kind === "math") isMath = true
            if (isMath && sp.text.trim() !== "") {
                var hit = Maps.m.mathCache[view.mathKey(sp.text, false)]
                if (!hit) view.requestMath(sp.text, false)
                else if (!(caret >= off && caret <= off + len)) out[i] = hit.w
            }
            off += len
        }
        return out
    }

    // Inline page-link chips: every U+FFFC atom pairs with its
    // embeds entry in document order; page links widen to chip width
    // (the atom is a sized transparent image, the overlay draws the
    // chip). Other embed kinds keep the strip below the block.
    function chipLabel(e) { return e.title || "untitled" }
    // Page links render inline; the rest sit in the strip below.
    readonly property var stripEmbeds: embedsParsed.filter(function(e) { return e.kind !== "page" })
    readonly property var atomWidths: {
        var out = {}
        var txt = authText
        var n = 0
        for (var i = 0; i < txt.length; i++) {
            if (txt[i] !== "\uFFFC")
                continue
            var e = embedsParsed[n]; n++
            if (e && e.kind === "page")
                out[i] = chipFm.advanceWidth(chipLabel(e)) + 16
        }
        return out
    }

    function renderOpts() {
        return { lang: language, ink: view.th, blank: view.blankImage,
                 atomW: atomWidths, conceal: concealMap,
                 dim: isHeading ? headingLevel + 1 : 0,
                 hideDim: isHeading && !(blockEditor.activeFocus && blockEditor.cursorPosition <= headingLevel),
                 advance: function(t) { return edFm.advanceWidth(t) },
                 inkKey: view.light ? "light" : "ink" }
    }
    readonly property string wantSig: KbText.signature(spansParsed, renderOpts())
    property string renderedSig: ""
    // Bumps on every render: geometry readers (chips, math, carets)
    // re-measure off it.
    property int renderRev: 0
    // Bumps on every change to the editor's text. Geometry bindings key
    // off this, never off `blockEditor.text`: reading that serialises the
    // whole rich-text document to HTML, ms per change on a long block.
    property int textRev: 0
    property bool forceRender: false
    property bool editorReady: false
    // Rewrites the editor from the authority (spans for authText),
    // keeping the caret and selection. Skipped when the face would
    // not change, so typing keeps the editor's IME state.
    function renderAuth(force) {
        // A RichText editor defers setText until it completes; a seed
        // before then would land later, unguarded, and diff as an
        // insertion of the whole block.
        if (!editorReady)
            return
        var sig = wantSig
        if (!force && sig === renderedSig)
            return
        applyingRemote = true
        var a = blockEditor.selectionStart
        var b = blockEditor.selectionEnd
        var c = blockEditor.cursorPosition
        var code = isCodePanel ? KbText.codeLines(spansParsed, renderOpts(), codeMemo) : null
        if (!code)
            blockEditor.text = KbText.html(spansParsed, renderOpts())
        else if (!spliceCode(code.lines))
            blockEditor.text = KbText.codeDoc(code.lines)
        shadow = plainText()
        view.took(object, authHubRev)
        codeShown = code ? code.lines : null
        codeMemo = code ? code.memo : null
        codeShownPlain = code ? shadow : ""
        if (a !== b)
            blockEditor.select(c === a ? Math.min(b, blockEditor.length) : Math.min(a, blockEditor.length),
                               Math.min(c, blockEditor.length))
        else
            blockEditor.cursorPosition = Math.min(c, blockEditor.length)
        applyingRemote = false
        renderedSig = sig
        seeded = true
        renderRev++
    }
    // A code panel's lines as last rendered ({text, key, html}), their
    // line HTML by key, and the plain text then: the next render
    // rewrites only the lines whose key moved (KbText.codeLines).
    property var codeShown: null
    property var codeMemo: null
    property string codeShownPlain: ""
    // Rewrites the changed lines of a code panel in place. Lines the
    // user typed into since the last render count as changed (the
    // editor's own text there carries no styling we chose). False when
    // there is nothing to splice against or the result is off, for the
    // caller to set the whole text.
    function spliceCode(lines) {
        var shown = codeShown
        if (!shown || !seeded)
            return false
        var cur = plainText()
        var curLines = cur.split("\n")
        // Lines before the typed region and after it are as rendered.
        var d = KbText.diff(codeShownPlain, cur)
        var headOk = d.removed === 0 && d.inserted === "" ? Infinity
                   : codeShownPlain.substring(0, d.pos).split("\n").length - 1
        var tailOk = d.removed === 0 && d.inserted === "" ? Infinity
                   : codeShownPlain.substring(d.pos + d.removed).split("\n").length - 1
        var nc = curLines.length, nn = lines.length, ns = shown.length
        var p = 0
        while (p < nc && p < nn && p < ns && p < headOk && shown[p].key === lines[p].key)
            p++
        var q = 0
        while (q < nc - p && q < nn - p && q < ns - p && q < tailOk
               && shown[ns - 1 - q].key === lines[nn - 1 - q].key)
            q++
        if (p + q === nc && p + q === nn)
            return cur === lines.map(function(l) { return l.text }).join("\n")
        // Both sides need a line to stand on: widen over a neighbour.
        if (p + q === nc || p + q === nn) {
            if (p > 0) p--
            else q--
        }
        var start = 0
        for (var i = 0; i < p; i++) start += curLines[i].length + 1
        var end = start
        for (i = p; i < nc - q; i++) end += curLines[i].length + 1
        blockEditor.remove(start, end - 1)
        blockEditor.insert(start, KbText.codeDoc(lines, p, nn - q))
        return plainText() === lines.map(function(l) { return l.text }).join("\n")
    }
    // Styling moved (a mark, a conceal flip, the theme) with the text
    // in agreement: restyle in place. Deferred: rendering moves the
    // caret, which wantSig itself reads.
    onWantSigChanged: Qt.callLater(restyle)
    function restyle() {
        if (node && plainText() === authText)
            renderAuth(false)
    }

    readonly property var pageChipSpots: {
        var reflowDeps = [leafRoot.textRev, blockEditor.width,
                          leafRoot.renderRev]
        var out = []
        if (!embedsParsed || embedsParsed.length === 0)
            return out
        var txt = leafRoot.plainText()
        var n = 0
        for (var i = 0; i < txt.length; i++) {
            if (txt[i] !== "\uFFFC")
                continue
            var e = embedsParsed[n]; n++
            if (!e || e.kind !== "page")
                continue
            var r = blockEditor.positionToRectangle(i)
            out.push({ x: r.x, y: r.y, h: r.height,
                       label: chipLabel(e), target: e.payload,
                       w: chipFm.advanceWidth(chipLabel(e)) + 16 })
        }
        return out
    }

    // The Loader assigns `node` AFTER Component.onCompleted fires
    // (onLoaded ordering), so registration and the editor seed hang
    // off the node assignment — keying them off onCompleted
    // registered every leaf under "" and focus targeting silently
    // found nothing (caught live: title Enter never moved focus
    // into the new block).
    onNodeChanged: {
        auth = node ? Maps.m.blockAuthority[node.obj] : undefined
        if (!node)
            return
        Maps.m.leafRegistry[node.obj] = leafRoot
        if (view.awaited && view.awaited.obj === node.obj)
            Qt.callLater(view.landCaret)
        // A structural change hands every pooled leaf a new node;
        // only an unseeded editor renders here, the rest sync (a
        // no-op when the editor already shows this text).
        if (!seeded)
            renderAuth(true)
        else
            syncAuth()
    }
    Component.onDestruction: {
        if (node && Maps.m.leafRegistry[node.obj] === leafRoot)
            Maps.m.leafRegistry[node.obj] = undefined
    }

    // Every push, text changed or not (a push may only advance the
    // seq, releasing an earlier one that was waiting).
    onAuthRevChanged: syncAuth()

    function syncAuth() {
        if (!editorReady || !node)
            return
        // FORCED: another version of the page, whatever the editor holds.
        if (auth && auth.forced && auth.rev !== forcedRevSeen) {
            forcedRevSeen = auth.rev
            applyRemote(authText)
            return
        }
        if (!view.editCaughtUp(object, auth))
            return
        if (plainText() !== authText) {
            applyRemote(authText)
        } else {
            shadow = authText
            view.took(object, authHubRev)
            renderAuth(forceRender)
        }
        forceRender = false
    }

    function focusAt(caret) {
        if (isImageBlock) {
            // The scope itself, not its (hidden) editor: a FocusScope hands
            // focus on to the child that last had it, and keys typed there
            // went into the image block's text unseen.
            blockEditor.focus = false
            leafRoot.forceActiveFocus()
            return
        }
        blockEditor.forceActiveFocus()
        blockEditor.cursorPosition = Math.max(0, Math.min(caret, blockEditor.length))
        // Text the caret belongs in may still be on its way; the end
        // (1e9) is wherever it is now.
        pendingCaret = caret > blockEditor.length && caret < 1e9 ? caret : -1
    }

    // Keyboard on a selected image block: delete + caret flow.
    Keys.onPressed: function(event) {
        if (!isImageBlock)
            return
        var cmd = view.emacsKeys ? Emacs.command(event.key, event.modifiers, false) : ""
        if (cmd === "up" || cmd === "left" || cmd === "down" || cmd === "right") {
            event.accepted = true
            view.focusNeighbor(object, cmd === "up" || cmd === "left" ? -1 : 1, cmd === "up" || cmd === "left" ? 1e9 : 0)
            return
        }
        if (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete) {
            event.accepted = true
            view.joinBlock(object)
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            // A fresh paragraph below, as under any block: an image at the
            // page's end otherwise had no way to write after it by keyboard.
            event.accepted = true
            view.openBlock(object)
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Left) {
            event.accepted = view.focusNeighbor(object, -1, 1e9)
        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
            event.accepted = view.focusNeighbor(object, +1, 0)
        }
    }

    // `t` is always authText: the editor takes the authority's face.
    // The caret follows the change (a peer's insert before it pushes
    // it along), and a focus request past the old end lands now.
    function applyRemote(t) {
        var old = plainText()
        if (old === t) {
            renderAuth(false)
            shadow = t
            view.took(object, authHubRev)
            return
        }
        var ch = KbText.diff(old, t)
        var a = KbText.shift(ch, blockEditor.selectionStart)
        var b = KbText.shift(ch, blockEditor.selectionEnd)
        var backwards = blockEditor.cursorPosition === blockEditor.selectionStart
        var was = blockEditor.cursorPosition, base = Maps.m.tookRev[object] || 0, c = KbText.shift(ch, was)
        mark = mark < 0 ? -1 : KbText.shift(ch, mark)
        view.picked.shift(object, ch)
        if (view.slashMenu.visible && view.slashMenu.target === leafRoot)
            view.slashMenu.startPos = KbText.shift(ch, view.slashMenu.startPos)
        // Someone else wrote here: a short ink mark in the gutter.
        if (seeded && view.undoing === 0 && Date.now() - view.pageOpenedAt > 1500)
            inkBar.flash(view.inkFor(origin))
        renderAuth(true)
        if (pendingCaret >= 0) {
            c = pendingCaret
            pendingCaret = -1
        }
        applyingRemote = true
        if (a !== b)
            blockEditor.select(backwards ? b : a, backwards ? a : b)
        else
            blockEditor.cursorPosition = Math.max(0, Math.min(c, blockEditor.length))
        applyingRemote = false
        // The text before the caret went: a peer deleted it, or took it to another block.
        if (blockEditor.activeFocus && a === b && ch.removed > 0 && ch.pos <= was && view.undoing === 0 && !(auth && auth.forced)) {
            view.stray(object, base, was)
            view.strayedTo()
        }
    }

    // drop-edge indicator lines (driven by view.hoverDrop)
    readonly property bool dropHovered:
        view.hoverDrop && view.hoverDrop.kind === "leaf"
        && view.hoverDrop.origin === origin
    Rectangle {
        visible: leafRoot.dropHovered && view.hoverDrop.edge === "top"
        anchors.top: parent.top; width: parent.width; height: 2; color: view.th.green
    }
    Rectangle {
        visible: leafRoot.dropHovered && view.hoverDrop.edge === "bottom"
        anchors.bottom: parent.bottom; width: parent.width; height: 2; color: view.th.green
    }
    Rectangle {
        visible: leafRoot.dropHovered && view.hoverDrop.edge === "left"
        anchors.left: parent.left; height: parent.height; width: 2; color: view.th.amber
    }
    Rectangle {
        visible: leafRoot.dropHovered && view.hoverDrop.edge === "right"
        anchors.right: parent.right; height: parent.height; width: 2; color: view.th.amber
    }

    // A picture or a table that is in a selection.
    Rectangle {
        visible: leafRoot.chosen && leafRoot.isFigure
        anchors.fill: parent
        z: 5
        radius: 6
        color: view.th.sel
        opacity: 0.45
    }

    Column {
        id: leafCol
        width: parent.width
        y: leafRoot.topGap

        RowLayout {
            id: blockRow
            width: parent.width
            spacing: 0

            // Landed ink: a peer-coloured bar beside a block that
            // just changed under someone else's hands; fades out.
            Rectangle {
                id: inkBar
                parent: leafRoot
                x: -6; y: leafRoot.topGap + 2
                width: 3; radius: 1.5
                height: Math.max(8, leafCol.height - 4)
                opacity: 0
                visible: inkAnim.running
                function flash(c) { color = c; inkAnim.restart() }
                NumberAnimation { id: inkAnim; target: inkBar; property: "opacity"; from: 0.9; to: 0
                                  duration: 900; easing.type: Easing.InQuad }
            }
            // drag handle (kb.js ⠿): out in the gutter, there when
            // the block is hovered.
            Label {
                id: handle
                visible: !view.pageReadOnly
                text: "⠿"
                parent: leafRoot
                x: -20
                width: 16
                height: 20
                y: leafRoot.topGap + Math.max(0, (leafRoot.firstLineH - height) / 2)
                   + (leafRoot.isCodePanel ? 10 : 0)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                color: handleArea.containsMouse || view.dragOrigin === leafRoot.origin
                       ? view.th.dim : view.th.handle
                opacity: leafHover.hovered || handleArea.containsMouse
                         || view.dragOrigin === leafRoot.origin ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 120 } }
                font.pixelSize: 12
                MouseArea {
                    id: handleArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.OpenHandCursor
                    preventStealing: true
                    function track(mouse) {
                        var p = handleArea.mapToItem(view, mouse.x, mouse.y)
                        view.dragGhost.x = p.x
                        view.dragGhost.y = p.y
                        return p
                    }
                    onPressed: function(mouse) {
                        track(mouse)
                        view.dragOrigin = leafRoot.origin
                    }
                    onPositionChanged: function(mouse) {
                        if (!pressed)
                            return
                        var p = track(mouse)
                        view.updateBlockDragHover(p.x, p.y)
                    }
                    onReleased: function(mouse) {
                        var p = handleArea.mapToItem(view, mouse.x, mouse.y)
                        view.finishBlockDrag(p.x, p.y)
                    }
                    onCanceled: {
                        view.dragOrigin = ""
                        view.hoverDrop = null
                    }
                }
            }

            // Contested placement: frozen at last-agreed, badged;
            // the next drag names both heads and resolves.
            Label {
                visible: leafRoot.node ? !!leafRoot.node.conflicted : false
                text: "⚑"
                color: view.th.amber
                font.pixelSize: 11
                Layout.alignment: Qt.AlignTop
                topPadding: 6
                rightPadding: 2
                ToolTip.visible: conflictHover.hovered
                ToolTip.text: "placement contested by a concurrent move — drag to resolve"
                HoverHandler { id: conflictHover }
            }

            // A quote's bar.
            Rectangle {
                visible: leafRoot.blockKind === "quote"
                Layout.fillHeight: true
                Layout.leftMargin: 6
                Layout.rightMargin: 12
                implicitWidth: 3
                radius: 1.5
                color: view.th.dimmer
                opacity: 0.5
            }

            // list bullet / number gutter
            Item {
                visible: !leafRoot.isImageBlock && !!leafRoot.listItem
                Layout.alignment: Qt.AlignTop
                Layout.leftMargin: leafRoot.listLevel * 24
                implicitWidth: 24
                implicitHeight: leafRoot.firstLineH
                Rectangle {
                    visible: !!leafRoot.listItem && leafRoot.listItem[1] === "bullet"
                    x: 6; anchors.verticalCenter: parent.verticalCenter
                    width: 5; height: 5; radius: 2.5
                    // Open dots on every other level tell them apart.
                    readonly property bool open: leafRoot.listLevel % 2 === 1
                    color: open ? "transparent" : view.th.dimmer
                    border.width: open ? 1 : 0
                    border.color: view.th.dimmer
                }
                Label {
                    textFormat: Text.PlainText
                    visible: !!leafRoot.listItem && leafRoot.listItem[1] === "number"
                    width: 16
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignRight
                    text: (leafRoot.node && leafRoot.node.num ? leafRoot.node.num : 1) + "."
                    color: view.th.dim
                    font.family: view.proseFont
                    font.pixelSize: 15
                    font.features: { "tnum": 1 }
                }
            }

            Item {
                visible: !leafRoot.isImageBlock && !leafRoot.isTableBlock
                Layout.fillWidth: true
                implicitHeight: leafRoot.isImageBlock || leafRoot.isTableBlock ? 0
                                : Math.max(blockEditor.implicitHeight,
                                           eqFace.visible ? eqFace.height + 6 : 0)
                                  + (leafRoot.isCodePanel ? (leafRoot.isEquation ? 8 : 20) : 0)

                // Code sits on a soft card; an equation is bare until
                // you reach for it.
                Rectangle {
                    anchors.fill: parent
                    visible: leafRoot.isCodePanel
                    color: view.th.card
                    radius: 8
                    opacity: !leafRoot.isEquation || leafHover.hovered || blockEditor.activeFocus ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                }

                TextArea {
                    id: blockEditor
                    readOnly: view.pageReadOnly
                    // An empty line in a selection.
                    Rectangle {
                        visible: leafRoot.chosen && blockEditor.length === 0
                        x: blockEditor.leftPadding; y: blockEditor.topPadding
                        width: 5; height: edFm.height
                        color: view.th.sel
                    }
                    Repeater {
                        model: leafRoot.matchRects
                        Rectangle {
                            required property var modelData
                            x: modelData.x - 1; y: modelData.y; width: modelData.w + 2; height: modelData.h
                            radius: 3; color: view.th.accent3; opacity: 0.35
                        }
                    }
                    width: parent.width
                    // Centred on its panel: the panel adds the same
                    // inset above as below.
                    y: leafRoot.isCodePanel ? (leafRoot.isEquation ? 4 : 10) : 0
                    textFormat: TextEdit.RichText
                    Component.onCompleted: {
                        leafRoot.editorReady = true
                        if (leafRoot.node)
                            leafRoot.renderAuth(true)
                    }
                    wrapMode: TextArea.Wrap
                    font.family: leafRoot.isCodePanel ? "Menlo" : view.proseFont
                    font.italic: leafRoot.isEquation
                    font.pixelSize: leafRoot.isHeading ? [22, 18, 16][leafRoot.headingLevel - 1]
                                    : leafRoot.isCodePanel ? 13 : 15
                    font.weight: leafRoot.isHeading ? Font.DemiBold : Font.Normal
                    color: leafRoot.isCode ? view.th.codeBlockInk
                         : leafRoot.isEquation ? view.th.math : view.th.text
                    selectionColor: view.th.sel
                    selectedTextColor: view.th.text
                    selectByMouse: true
                    persistentSelection: leafRoot.chosen
                    background: null
                    leftPadding: leafRoot.isCodePanel ? 14 : 0
                    // Code keeps clear of the language chip in the corner.
                    rightPadding: leafRoot.isCode ? 64
                                : leafRoot.isCodePanel ? 14 : 0
                    topPadding: 3; bottomPadding: 3
                    // The editor is the block's ONE face: marks are
                    // styled in-place by SpanHighlighter, so nothing
                    // swaps (or reflows) on focus/blur. Only the
                    // display-equation face still replaces it.
                    opacity: eqFace.visible ? 0 : 1
                    placeholderText: view.pageReadOnly ? "" : leafRoot.isEquation ? "an equation" : leafRoot.isCode ? "" : view.oneBlock ? view.blankLine(view.currentPage)
                                     : (activeFocus ? "type / for blocks" : "")
                    placeholderTextColor: view.th.dimmer

                    onActiveFocusChanged: if (activeFocus) {
                        view.replyFocusTag = ""
                        if (leafRoot.isImageBlock) {  // a click or a peer's edit put us here
                            Qt.callLater(leafRoot.focusAt, 0)  // not mid focus change
                            return
                        }
                        view.queueAnnounce(leafRoot.origin, cursorPosition)
                        view.revealCaret(blockEditor)
                    }
                    onCursorPositionChanged: if (activeFocus) {
                        if (!leafRoot.applyingRemote) {
                            leafRoot.pendingCaret = -1  // moved on by hand
                            if (!leafRoot.stepping) leafRoot.marking = false
                        }
                        view.queueAnnounce(leafRoot.origin, cursorPosition)
                        view.revealCaret(blockEditor)
                    }

                    onTextChanged: {
                        leafRoot.textRev++
                        if (leafRoot.applyingRemote || !leafRoot.editorReady || !view.session.ready)
                            return
                        leafRoot.pendingCaret = -1
                        if (view.echoAt === 0) view.echoAt = Date.now()
                        var newText = leafRoot.plainText()
                        if (newText === leafRoot.shadow)
                            return
                        var oldText = leafRoot.shadow
                        var dd = KbText.diff(oldText, newText)
                        var prefix = dd.pos
                        var removed = dd.removed
                        var inserted = dd.inserted
                        // A minimal diff can't tell where a paste went: text
                        // that repeats its surroundings (a table pasted over
                        // itself, "ab" pasted after "a") comes back trimmed or
                        // rotated. The selection at the shortcut anchors it.
                        var pa = leafRoot.pasteArmed ? leafRoot.pasteAt : null
                        if (pa && pa.len === oldText.length) {
                            var n = newText.length - (pa.len - (pa.end - pa.start))
                            if (n >= 0 && newText.substring(0, pa.start) === oldText.substring(0, pa.start)
                                    && newText.substring(pa.start + n) === oldText.substring(pa.end)) {
                                prefix = pa.start
                                removed = pa.end - pa.start
                                inserted = newText.substr(pa.start, n)
                            }
                        }
                        leafRoot.pasteAt = null
                        // A paste: rich content can carry formats and
                        // objects the model doesn't have. Multi-line
                        // text becomes markdown blocks (hub-side);
                        // otherwise it lands as plain text.
                        if (leafRoot.pasteArmed && inserted.length > 0) {
                            leafRoot.pasteArmed = false
                            var clean = inserted.replace(/\uFFFC/g, "")
                            var multi = clean.indexOf("\n") !== -1 && !leafRoot.isCodePanel
                            if (multi || clean !== inserted) {
                                leafRoot.applyingRemote = true
                                remove(prefix, prefix + inserted.length)
                                leafRoot.applyingRemote = false
                                leafRoot.shadow = leafRoot.plainText()
                                if (multi) {
                                    view.hub.together(function() {
                                        if (removed > 0) view.hub.applyBlockEdit(leafRoot.object, prefix, removed, "")
                                        view.hub.pasteMarkdown(leafRoot.object, prefix, clean)
                                    })
                                    return
                                }
                                leafRoot.localInsert(prefix, clean)
                                cursorPosition = prefix + clean.length
                                inserted = clean
                                newText = leafRoot.shadow
                                if (inserted === "" && removed === 0)
                                    return
                            }
                            leafRoot.forceRender = true
                        }
                        // Typed at a mark's edge, the editor gives the new
                        // text the neighbour's format (italic, a comment's
                        // highlight); the view.hub may not. The signature only
                        // tracks marked spans, so it can't see that: force
                        // the authority's face once the edit lands.
                        if (inserted.length > 0 && leafRoot.atMarkEdge(prefix))
                            leafRoot.forceRender = true
                        leafRoot.shadow = newText
                        leafRoot.marking = false
                        view.hub.applyBlockEdit(leafRoot.object, prefix, removed, inserted)
                        updateSlash()
                        maybeInputRule(inserted)
                    }

                    function updateSlash() {
                        var text = leafRoot.plainText()
                        if (!view.slashMenu.visible) {
                            // "/" opens the menu anywhere at a word
                            // start — not just in an empty block.
                            var cp = cursorPosition
                            if (cp > 0 && text[cp - 1] === "/"
                                    && (cp === 1 || text[cp - 2] === " "
                                        || text[cp - 2] === "\n"))
                                view.slashMenu.openFor(leafRoot, blockEditor, cp - 1)
                            return
                        }
                        if (view.slashMenu.target !== leafRoot
                                || view.slashMenu.startPos >= text.length
                                || text[view.slashMenu.startPos] !== "/"
                                || cursorPosition <= view.slashMenu.startPos) {
                            view.slashMenu.close()
                            return
                        }
                        var q = text.substring(view.slashMenu.startPos + 1,
                                               cursorPosition)
                        // A space may be part of a label ("page link");
                        // the menu closes on its own once nothing matches.
                        if (q.indexOf("\n") !== -1 || q.indexOf("  ") !== -1
                                || q.charAt(0) === " ") {
                            view.slashMenu.close()
                            return
                        }
                        view.slashMenu.query = q
                    }

                    // Input rules: '- ' / '* ' / 'N. ' at block start
                    // make a list item; **b**, *i*, _i_, `c` and $tex$
                    // mark their content; $$tex$$ makes an equation
                    // block. The typed delimiters tombstone; the mark
                    // carries the meaning.
                    function maybeInputRule(inserted) {
                        var text = leafRoot.plainText()
                        if (leafRoot.isCodePanel)
                            return
                        if (inserted === "$") {
                            var p0 = cursorPosition - 1
                            if (p0 >= 1 && text[p0 - 1] === "$") mathRule()
                            else delimRule("$", "math")
                            return
                        }
                        if (inserted === "`") { delimRule("`", "code"); return }
                        if (inserted === "_") { delimRule("_", "italic"); return }
                        if (inserted === "*") {
                            var p1 = cursorPosition - 1
                            if (p1 >= 1 && text[p1 - 1] === "*") delimRule("**", "bold")
                            else delimRule("*", "italic")
                            return
                        }
                        if (inserted !== " " || leafRoot.blockKind !== "")
                            return
                        var head = text.substring(0, cursorPosition)
                        var kind = ""
                        if (head === "- " || head === "* ") kind = "bullet"
                        else if (/^\d{1,2}\. $/.test(head)) kind = "number"
                        if (kind === "")
                            return
                        view.hub.together(function() {
                            view.hub.applyBlockEdit(leafRoot.object, 0, head.length, "")
                            leafRoot.localRemove(0, head.length)
                            blockEditor.cursorPosition = 0
                            view.setKind(leafRoot.object, kind)
                        })
                    }

                    function mathRule() {
                        var text = leafRoot.plainText()
                        var p = cursorPosition - 1 // the typed $
                        if (p < 1 || text[p] !== "$")
                            return
                        function bad(c) {
                            return c === "" || c.indexOf("\n") !== -1
                                   || c.indexOf("\uFFFC") !== -1
                        }
                        var start, len, content, mkind
                        if (text[p - 1] === "$") {
                            // $$content$$ → equation block
                            var k = text.lastIndexOf("$$", p - 2)
                            if (k === -1)
                                return
                            content = text.substring(k + 2, p - 1)
                            if (bad(content) || content.indexOf("$") !== -1)
                                return
                            // Beside other text it is part of the line.
                            var whole = (text.substring(0, k) + text.substring(p + 1)).trim() === ""
                            view.hub.together(function() {
                                if (whole) view.setKind(leafRoot.object, "equation")
                                else view.hub.markBlockRange(leafRoot.object, k + 2, p - 1, "math", "on")
                                view.hub.applyBlockEdit(leafRoot.object, p - 1, 2, "")
                                view.hub.applyBlockEdit(leafRoot.object, k, 2, "")
                            })
                            leafRoot.localRemove(p - 1, 2)
                            leafRoot.localRemove(k, 2)
                            start = k
                            len = 2
                        } else {
                            return
                        }
                        blockEditor.cursorPosition = start + content.length
                    }

                    // `d`content`d` just closed at the caret → `kind`
                    // over content, delimiters removed. Like markdown:
                    // no space inside either delimiter, the opener
                    // not glued to a longer run of its character,
                    // and `_` only at word boundaries.
                    function delimRule(d, kind) {
                        var text = leafRoot.plainText()
                        var close = cursorPosition - d.length
                        if (close < 1 || text.substring(close, cursorPosition) !== d)
                            return
                        var ch = d[0]
                        var open = text.lastIndexOf(d, close - 1)
                        while (open > 0 && text[open - 1] === ch && d.length === 1)
                            open = text.lastIndexOf(d, open - 2)  // part of a ** run
                        if (open < 0 || open + d.length >= close)
                            return
                        if (text[open + d.length] === ch || text[close - 1] === ch)
                            return
                        var content = text.substring(open + d.length, close)
                        if (/^\s|\s$/.test(content) || /[\n\uFFFC]/.test(content))
                            return
                        if (kind !== "math" && kind !== "code" && /[`$]/.test(content))
                            return  // a code or math span is still open
                        if (ch === "_" && open > 0 && /\w/.test(text[open - 1]))
                            return  // snake_case
                        view.hub.together(function() {
                            view.hub.markBlockRange(leafRoot.object, open + d.length, close, kind, "on")
                            view.hub.applyBlockEdit(leafRoot.object, close, d.length, "")
                            view.hub.applyBlockEdit(leafRoot.object, open, d.length, "")
                        })
                        leafRoot.localRemove(close, d.length)
                        leafRoot.localRemove(open, d.length)
                        blockEditor.cursorPosition = open + content.length
                    }

                    Keys.onEnterPressed: function(event) { Keys.returnPressed(event) }  // the keypad's
                    Keys.onReturnPressed: function(event) {
                        if (view.slashMenu.visible && view.slashMenu.target === leafRoot) {
                            event.accepted = true
                            view.slashMenu.runActive()
                            return
                        }
                        if (event.modifiers & (Qt.ShiftModifier | Qt.ControlModifier | Qt.MetaModifier)) {
                            // modifier-Enter: newline in a text block,
                            // BREAK OUT of a code/equation block.
                            if (!leafRoot.isCodePanel) {
                                event.accepted = false
                                return
                            }
                        } else if (leafRoot.isCodePanel) {
                            // plain Enter inside code: a newline, indented as
                            // the code is — code flows as one block.
                            event.accepted = leafRoot.isCode
                            if (event.accepted)
                                leafRoot.edit(Emacs.newline(leafRoot.plainText(), selectionStart, selectionEnd,
                                                            KbText.langOf(leafRoot.language)))
                            return
                        }
                        event.accepted = true
                        view.hub.together(function() {
                            if (selectionStart !== selectionEnd)
                                leafRoot.edit({ pos: selectionStart, removed: selectionEnd - selectionStart, inserted: "" })
                            view.splitBlock(leafRoot.object, cursorPosition)
                        }, selectionStart !== selectionEnd)
                    }
                    Keys.onPressed: function(event) {
                        if (event.matches(StandardKey.Undo) || event.matches(StandardKey.Redo)) {
                            event.accepted = true
                            view.undo(event.matches(StandardKey.Redo))
                            return
                        }
                        if (view.picked.goesOver(leafRoot, event, leafRoot.selectionAnchor(), cursorPosition)) {
                            event.accepted = true
                            return
                        }
                        // Once more, and it is the whole page.
                        if (event.matches(StandardKey.SelectAll) && selectionStart === 0 && selectionEnd === length
                                && view.flatLeaves.length > 1) {
                            event.accepted = true
                            view.picked.all()
                            return
                        }
                        if (view.slashMenu.visible && view.slashMenu.target === leafRoot) {
                            var ctl = view.emacsKeys && event.modifiers === Qt.MetaModifier
                            if (event.key === Qt.Key_Down || (ctl && event.key === Qt.Key_N)) {
                                event.accepted = true
                                view.slashMenu.active = (view.slashMenu.active + 1) % view.slashMenu.filtered.length
                                return
                            }
                            if (event.key === Qt.Key_Up || (ctl && event.key === Qt.Key_P)) {
                                event.accepted = true
                                view.slashMenu.active = (view.slashMenu.active + view.slashMenu.filtered.length - 1)
                                                   % view.slashMenu.filtered.length
                                return
                            }
                            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Tab || (ctl && event.key === Qt.Key_G)) {
                                event.accepted = true
                                if (event.key === Qt.Key_Tab) view.slashMenu.runActive()
                                else view.slashMenu.close()
                                return
                            }
                        }
                        if (view.emacsKeys && leafRoot.emacs(event)) {
                            event.accepted = true
                            return
                        }
                        if ((event.modifiers & Qt.AltModifier)
                                && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) {
                            event.accepted = true
                            if (view.session.ready)
                                view.hub.moveBlock(leafRoot.object,
                                                    event.key === Qt.Key_Up ? -1 : 1)
                            return
                        }
                        // Tab nests a list item, Shift-Tab brings it back out.
                        if ((event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)
                                && leafRoot.listItem) {
                            event.accepted = true
                            if (view.session.ready)
                                leafRoot.indentItem(event.key === Qt.Key_Tab ? 1 : -1)
                            return
                        }
                        if (event.key === Qt.Key_Backspace && cursorPosition === 0
                                && selectionStart === selectionEnd) {
                            event.accepted = true
                            view.joinBlock(leafRoot.object)
                        } else if (event.key === Qt.Key_Up && selectionStart === selectionEnd && !leafRoot.modded(event)
                                   && leafRoot.onEdgeLine(cursorPosition, false)) {
                            event.accepted = view.focusNeighbor(leafRoot.object, -1, 1e9)
                            if (!event.accepted && view.flatLeaves.length > 0
                                    && view.flatLeaves[0].obj === leafRoot.object) {
                                view.titleField.forceActiveFocus()
                                event.accepted = true
                            }
                        } else if (event.key === Qt.Key_Down && selectionStart === selectionEnd && !leafRoot.modded(event)
                                   && leafRoot.onEdgeLine(cursorPosition, true)) {
                            event.accepted = view.focusNeighbor(leafRoot.object, +1, 0)
                        } else if (event.key === Qt.Key_Left && cursorPosition === 0
                                   && selectionStart === selectionEnd && !leafRoot.modded(event)) {
                            event.accepted = view.focusNeighbor(leafRoot.object, -1, 1e9)
                        } else if (event.key === Qt.Key_Right && cursorPosition === length
                                   && selectionStart === selectionEnd && !leafRoot.modded(event)) {
                            event.accepted = view.focusNeighbor(leafRoot.object, +1, 0)
                        } else if (event.key === Qt.Key_V
                                   && (event.modifiers & Qt.ControlModifier)) {
                            // The editor pastes; onTextChanged sees the
                            // insertion and routes it (QML has no
                            // clipboard API of its own).
                            leafRoot.pasteArmed = true
                            leafRoot.pasteAt = { start: selectionStart, end: selectionEnd,
                                                 len: leafRoot.shadow.length }
                        } else if (event.key === Qt.Key_B
                                   && (event.modifiers & Qt.ControlModifier)
                                   && selectionStart !== selectionEnd) {
                            event.accepted = true
                            leafRoot.toggleMark("bold")
                        } else if (event.key === Qt.Key_I
                                   && (event.modifiers & Qt.ControlModifier)
                                   && selectionStart !== selectionEnd) {
                            event.accepted = true
                            leafRoot.toggleMark("italic")
                        } else if (event.key === Qt.Key_E
                                   && (event.modifiers & Qt.ControlModifier)
                                   && selectionStart !== selectionEnd) {
                            event.accepted = true
                            leafRoot.toggleMark("code")
                        } else if (event.key === Qt.Key_M
                                   && (event.modifiers & Qt.ControlModifier)
                                   && selectionStart !== selectionEnd) {
                            event.accepted = true
                            if (view.session.ready) {
                                var cs = selectionStart, ce = selectionEnd  // before focus moves
                                view.armCommentFocus()
                                view.hub.addComment(leafRoot.object, cs, ce)
                            }
                        }
                    }
                }

                // Display equations get a dedicated CENTERED face:
                // QQuickText's rich text ignores alignment around
                // <img>, so centering happens at the item level.
                Image {
                    id: eqFace
                    readonly property var hit:
                        (view.mathCacheRev,
                         Maps.m.mathCache[view.mathKey(leafRoot.eqTex, true)])
                    visible: !blockEditor.activeFocus
                             && leafRoot.eqTex !== "" && !!hit
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 7
                    source: hit ? hit.url : ""
                    // Wider than the column: scale down to fit rather
                    // than spill over the sidebar and off the right.
                    readonly property real fit: hit && hit.w > parent.width && parent.width > 0
                                                ? parent.width / hit.w : 1
                    width: hit ? hit.w * fit : 0
                    height: hit ? hit.h * fit : 0
                    fillMode: Image.PreserveAspectFit
                    smooth: true; mipmap: true
                    // The editor's raw text is left-aligned while
                    // this face is centered, so clicks on the
                    // RENDERED equation (and only it) would miss
                    // the editor — hand focus over explicitly.
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.IBeamCursor
                        onClicked: {
                            blockEditor.forceActiveFocus()
                            blockEditor.cursorPosition = blockEditor.length
                        }
                    }
                }

                // Marks styled straight into the editor's document:
                // character formats only, so text and offsets stay
                // byte-identical to the CRDT model and the editor is
                // the block's single face in view AND edit.
                FontMetrics { id: edFm; font: blockEditor.font }

                FontMetrics { id: chipFm; font.family: view.proseFont; font.pixelSize: 12 }

                // Inline math: the highlighter conceals a span the
                // caret is outside of (transparent ink, squeezed to
                // the image's width) and this overlay draws the
                // rendered image over it — text flows around the
                // equation with no gap, focused or not. Clicking the
                // image lands the caret inside the hidden span,
                // which lifts the conceal and expands the source in
                // place, with translucent ghost $ delimiters at the
                // mark's edges. Offsets can lag the editor by an
                // in-flight keystroke; they settle with the echo.
                Repeater {
                    model: leafRoot.inlineMathSpans
                    delegate: Item {
                        id: mathOverlay
                        readonly property bool editing:
                            blockEditor.activeFocus
                            && blockEditor.cursorPosition >= modelData.start
                            && blockEditor.cursorPosition <= modelData.end
                        readonly property var hit:
                            (view.mathCacheRev,
                             Maps.m.mathCache[view.mathKey(modelData.tex, false)])

                        Image {
                            visible: !mathOverlay.editing && !!mathOverlay.hit
                            x: modelData.x0
                            // renders are tight (no margins); align
                            // the render's baseline with the line's
                            y: modelData.y0 + edFm.ascent
                               - (mathOverlay.hit ? mathOverlay.hit.asc : 0)
                            source: mathOverlay.hit ? mathOverlay.hit.url : ""
                            width: mathOverlay.hit ? mathOverlay.hit.w : 0
                            height: mathOverlay.hit ? mathOverlay.hit.h : 0
                        }

                        Text {
                            visible: mathOverlay.editing
                            x: modelData.x0 - implicitWidth
                            y: modelData.y0
                            text: "$"
                            opacity: 0.4
                            color: view.th.math
                            font.family: blockEditor.font.family
                            font.pixelSize: blockEditor.font.pixelSize
                        }
                        Text {
                            visible: mathOverlay.editing
                            x: modelData.x1
                            y: modelData.y1
                            text: "$"
                            opacity: 0.4
                            color: view.th.math
                            font.family: blockEditor.font.family
                            font.pixelSize: blockEditor.font.pixelSize
                        }
                    }
                }

                // Inline page-link chips over concealed embed atoms.
                Repeater {
                    model: leafRoot.pageChipSpots
                    delegate: Rectangle {
                        required property var modelData
                        x: modelData.x + 1
                        y: modelData.y + modelData.h / 2 - height / 2
                        width: modelData.w - 2
                        height: 20
                        radius: 4
                        color: pageChipArea.containsMouse ? Qt.darker(view.th.accentSoft, view.light ? 1.04 : 0.85)
                                                          : view.th.accentSoft
                        Label {
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            text: parent.modelData.label
                            color: view.th.accent
                            font.family: view.proseFont
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                        MouseArea {
                            id: pageChipArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (view.session.ready)
                                           view.hub.openPage(parent.modelData.target)
                        }
                    }
                }

                // Remote carets: where each live peer is editing. The name
                // pops up when they move, then gets out of the way.
                Repeater {
                    model: view.presence.filter(function(p) {
                        return p.block === leafRoot.origin
                               && p.page === view.currentPage
                    })
                    delegate: Parts.RemoteCaret {
                        view: leafRoot.view
                        editor: blockEditor
                        rev: leafRoot.textRev + leafRoot.renderRev
                    }
                }

                // Floating selection toolbar: mark toggles + comment. Made for the one
                // block with a selection: in every block it was half of what a block costs.
                Loader {
                    z: 10
                    active: blockEditor.activeFocus
                            && blockEditor.selectionStart !== blockEditor.selectionEnd
                    sourceComponent: Rectangle {
                        id: selBar
                        readonly property var anchorRect:
                            (blockEditor.selectionStart,
                             blockEditor.positionToRectangle(
                                 blockEditor.selectionStart))
                        x: Math.max(0, Math.min(anchorRect.x,
                                                blockEditor.width - implicitWidth))
                        y: anchorRect.y - implicitHeight - 4
                        radius: 8
                        implicitWidth: selRow.implicitWidth + 8
                        implicitHeight: 34
                        color: view.th.bg
                        border.color: view.th.border
                        Rectangle {
                            anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                            radius: parent.radius + 1; z: -1
                            color: "#000000"; opacity: view.light ? 0.06 : 0.3
                        }
                        Row {
                            id: selRow
                            anchors.centerIn: parent
                            spacing: 2
                            Repeater {
                                model: [
                                    { t: "B",  kind: "bold" },
                                    { t: "I",  kind: "italic" },
                                    { t: "</>", kind: "code" },
                                    { t: "∑",  kind: "math" },
                                    { t: "", kind: "comment" },
                                ]
                                delegate: Rectangle {
                                    required property var modelData
                                    width: 28; height: 26; radius: 6
                                    color: selBtnArea.containsMouse ? view.th.hover
                                                                    : "transparent"
                                    Label {
                                        textFormat: Text.PlainText
                                        anchors.centerIn: parent
                                        text: parent.modelData.t
                                        color: view.th.textMid
                                        font.family: parent.modelData.kind === "code" ? "Menlo" : view.proseFont
                                        font.pixelSize: parent.modelData.kind === "code" ? 11 : 14
                                        font.bold: parent.modelData.t === "B"
                                        font.italic: parent.modelData.t === "I"
                                        visible: parent.modelData.kind !== "comment"
                                    }
                                    Parts.Bubble {
                                        view: leafRoot.view
                                        anchors.centerIn: parent
                                        visible: parent.modelData.kind === "comment"
                                        tint: view.th.textMid
                                    }
                                    MouseArea {
                                        id: selBtnArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: {
                                            var k = parent.modelData.kind
                                            if (k === "comment") {
                                                if (view.session.ready) {
                                                    var cs = blockEditor.selectionStart, ce = blockEditor.selectionEnd
                                                    view.armCommentFocus()
                                                    view.hub.addComment(leafRoot.object, cs, ce)
                                                }
                                            } else {
                                                leafRoot.toggleMark(k)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Language selector chip on code panels.
                Loader {
                    active: leafRoot.isCode
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: 8
                    anchors.rightMargin: 10
                    z: 5
                    sourceComponent: Rectangle {
                        opacity: leafHover.hovered || blockEditor.activeFocus || view.langMenu.visible ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 120 } }
                        implicitHeight: 18
                        implicitWidth: langLabel.implicitWidth + 12
                        radius: 4
                        color: langChipArea.containsMouse ? view.th.hover
                                                          : "transparent"
                        border.color: langChipArea.containsMouse
                                      ? view.th.border : "transparent"
                        Label {
                            textFormat: Text.PlainText
                            id: langLabel
                            anchors.centerIn: parent
                            text: leafRoot.language !== "" ? leafRoot.language : "plain"
                            color: view.th.dim
                            font.family: "Menlo"
                            font.pixelSize: 10
                        }
                        MouseArea {
                            id: langChipArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.langMenu.openFor(leafRoot, parent)
                        }
                    }
                }
            }

        }

        // Embedded objects (kb.js renderEmbed).
        Column {
            id: embedStrip
            x: 0
            width: parent.width - x
            spacing: 4

            Repeater {
                // Page links render INLINE (chip over the concealed
                // atom); everything else keeps the strip.
                // A count, not the array: each push is a fresh array,
                // which would recreate every embed (and the table cell
                // being edited) on every keystroke's echo.
                model: leafRoot.stripEmbeds.length
                delegate: Loader {
                    required property int index
                    readonly property var modelData: leafRoot.stripEmbeds[index] || ({ kind: "chip", payload: "" })
                    sourceComponent: modelData.kind === "image" ? imageEmbed
                                   : modelData.kind === "pending" ? pendingEmbed
                                   : modelData.kind === "page" ? pageEmbed
                                   : modelData.kind === "table" ? tableEmbed
                                   : chipEmbed
                    property string payload: modelData.payload
                    property var embedData: modelData
                }
            }

            Component {
                id: imageEmbed
                Item {
                    width: img.width + 8
                    height: img.height + 8
                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: "transparent"
                        border.width: 2
                        border.color: leafRoot.activeFocus && leafRoot.isImageBlock
                                      ? view.th.sel : "transparent"
                    }
                    Image {
                        id: img
                        x: 4; y: 4
                        source: (view.imageCacheRev, Maps.m.imageCache[payload] || "")
                        fillMode: Image.PreserveAspectFit
                        width: Math.min(implicitWidth, embedStrip.width - 8)
                        asynchronous: true
                        retainWhileLoading: true  // preview to original, no blank between
                        function ask() {
                            if (!view.session.ready)
                                return
                            if (!Maps.m.imageCache[payload])
                                view.hub.requestImage(payload)
                            view.hub.requestOriginal(payload)
                        }
                        Component.onCompleted: ask()
                        // Whoever has the original may come online later.
                        Timer { interval: 60000; repeat: true; running: view.session.bc04; onTriggered: img.ask() }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (leafRoot.isImageBlock) leafRoot.focusAt(0)
                    }
                }
            }
            Component {
                id: pendingEmbed
                Rectangle {
                    width: 180; height: 60; radius: 8
                    color: view.th.card
                    Row {
                        anchors.centerIn: parent
                        spacing: 8
                        Parts.Wave { view: leafRoot.view; running: true; loops: 10; anchors.verticalCenter: parent.verticalCenter }
                        Label { text: "fetching…"; color: view.th.dim; font.pixelSize: 12
                                font.family: view.proseFont; anchors.verticalCenter: parent.verticalCenter }
                    }
                }
            }
            Component {
                id: pageEmbed
                Rectangle {
                    width: pageEmbedLabel.implicitWidth + 16; height: 24; radius: 4
                    color: pageEmbedArea.containsMouse ? Qt.darker(view.th.accentSoft, view.light ? 1.04 : 0.85)
                                                       : view.th.accentSoft
                    Label {
                        textFormat: Text.PlainText
                        id: pageEmbedLabel
                        anchors.centerIn: parent
                        text: (embedData.title || "untitled") + "  →"
                        color: view.th.accent
                        font.family: view.proseFont; font.pixelSize: 13; font.weight: Font.Medium
                    }
                    MouseArea { id: pageEmbedArea; anchors.fill: parent; hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: view.hub.openPage(payload) }
                }
            }
            Component {
                id: chipEmbed
                Label {
                    textFormat: Text.PlainText
                    text: "⟨" + payload.substring(0, 8) + "…⟩"
                    color: view.th.dimmer; font.family: "Menlo"; font.pixelSize: 11
                }
            }
            Component {
                id: tableEmbed
                // One hairline grid: an outer rounded rule, single inner
                // lines, the first row as a quiet header. Add row / column
                // strips appear on hover.
                TableBlock { view: leafRoot.view; table: embedData; room: embedStrip.width }
            }
        }
    }
}
