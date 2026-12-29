import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "KbText.js" as KbText
import "Markup.js" as Markup
import "Blocks.js" as Blocks
import "Emacs.js" as Emacs

// One block of the page: its text and all that is typed into it, its marks, its pictures.
// It lives as long as the block does (NoolView, adoptLeaf), wherever the page puts it.
FocusScope {
    id: leafRoot
    property var view
    property var node
    // A panel of Typst keeps clear of what is typeset around it.
    readonly property real panelGap: !isSource || faceOnly ? 0 : paired ? 12 : 6
    // The source under what came of it, the two in one frame.
    readonly property bool paired: isSource && !faceOnly && typstFace.height > 0
    // Headings start a section: room above, except at the very top.
    readonly property real topGap: isSource ? (hidden ? 0 : panelGap) : isHeading && view.firstObj !== "" && view.firstObj !== object ? 18 - 4 * headingLevel : 0
    // What is typeset has its own space around it.
    implicitHeight: hidden ? (strand !== "" ? 24 : 0) : leafCol.implicitHeight + (faceOnly ? 0 : 4) + topGap + panelGap
    // What it defines, in the margin, below what the blocks before it do (Typst.tidy).
    property real slide: 0
    readonly property alias defs: defs
    Defs {
        id: defs
        view: leafRoot.view
        leaf: leafRoot
        writer: blockEditor
        made: leafRoot.made || null
        visible: !!made && view.typst.roomy
        width: Math.min(320, view.typst.margin)
        // (One margin for all, also for a block that has others at its left.)
        property real inset: 0
        x: -28 - width - inset
        readonly property real beside: leafRoot.hidden || leafRoot.faceOnly ? 2 : leafRoot.topGap + 13
        y: beside + leafRoot.slide
        onHeightChanged: view.typst.tidy()
    }
    // Where there is no margin a thread stands for it, and for the hidden ones that follow.
    property string strand: ""
    Parts.Strand {
        z: 1
        view: leafRoot.view
        visible: leafRoot.hidden && leafRoot.strand !== ""
        text: leafRoot.strand
        wrong: leafRoot.hidden && view.typst.tells(leafRoot) !== null
        onClicked: view.typst.openRun(leafRoot.object)
    }
    readonly property real firstLineH: edFm.height + 6
    HoverHandler {
        id: leafHover
        enabled: !leafRoot.hidden
        onPointChanged: if (leafRoot.isSource) leafRoot.pointsAt()
        onHoveredChanged: { leafRoot.pointing(); if (leafRoot.isSource) leafRoot.pointsAt() }
    }
    // Beside it too, where its handle and its buttons are. Not above or below: that is another's.
    // Between two it is of the one the pointer came from: Qt tells only the upper one of it.
    Item {
        readonly property int more: leafRoot.under || !view.pointed ? 1 : 0
        x: -24 * more; z: -1
        width: parent.width + 56 * more; height: parent.height
        HoverHandler { id: besideHover; enabled: !leafRoot.hidden; onPointChanged: if (!view.pointed) leafRoot.pointing() }
    }
    readonly property bool under: view.pointed === leafRoot
    readonly property bool pointedAt: leafHover.hovered || besideHover.hovered || sideButtons.hovered || handleArea.containsMouse
    onPointedAtChanged: pointing()
    function pointing() {
        if (leafHover.hovered || pointedAt && !view.pointed) view.pointed = leafRoot
        else if (under && !pointedAt) Qt.callLater(leafRoot.pointedAway)
    }
    function pointedAway() { if (under && !pointedAt) view.pointed = null }
    // What the pointer rests on, in source, is told of.
    function pointsAt() {
        var pos = -1
        if (leafHover.hovered && (!faceOnly || formula)) {
            var at = ground.mapFromItem(leafRoot, leafHover.point.position.x, leafHover.point.position.y)
            pos = ground.positionAt(at.x, at.y)
            var r = ground.positionToRectangle(pos)
            if (at.y < r.y || at.y > r.y + r.height || Math.abs(at.x - r.x) > 14) pos = -1
            else if (at.x < r.x && pos > 0) pos--
        }
        if (pos === restsOn) return
        restsOn = pos
        view.hints.passed(leafRoot, pos)
        if (pos >= 0) rests.restart()
        else rests.stop()
    }
    property int restsOn: -1
    Timer { id: rests; interval: 400; onTriggered: view.hints.hover(leafRoot, leafRoot.restsOn) }

    readonly property string object: node ? node.obj : ""
    readonly property string origin: node ? node.origin : ""
    readonly property string blockKind: node ? (node.kind || "") : ""  // optional: absent = plain
    readonly property bool editorFocused: blockEditor.activeFocus
    function caretPos() { return blockEditor.cursorPosition }

    // Content authority: blockUpdated pushes newer text/spans/embeds
    // than the (structure-frozen) tree carries.
    // Set by hand (onNodeChanged, view.onBlockUpdated via view.maps.leafRegistry), not bound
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
        return Blocks.typed(c, t, KbText.diff(authText, t, blockEditor.cursorPosition))
    }
    // Shows `c` ahead of the view.hub (view.splitBlock, view.joinBlock).
    function setContent(c) {
        var ch = KbText.diff(plainText(), c.text)
        mark = mark < 0 ? -1 : KbText.shift(ch, mark)
        view.maps.blockAuthority[object] = {
            text: c.text, spans: c.spans, embeds: c.embeds, ours: true, forced: false,
            seq: auth ? auth.seq : 0, rev: ++view.authorityRev, hubRev: view.maps.tookRev[object] || 0,
        }
        auth = view.maps.blockAuthority[object]
        atEnd = false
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
        if (typeset) { formatInPlace(kind); return }
        if (s === e || !view.session.ready || isSource)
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
    readonly property bool isCode: isSource || blockKind.indexOf("lang:") === 0
    // Typst: the source while it is written, else what came of it (Typst.qml).
    readonly property bool isSource: view.typst.source
    property var made: undefined  // told when it changes (Typst.tell)
    readonly property var face: made && view.typst.document ? made.picture : null
    // Until something else is: a window that is left takes the caret with it, but not for good.
    property bool written: false
    function settle() {
        if (blockEditor.activeFocus || defs.aside) {
            // With nothing on the page to write on, it is written as code.
            if (!written && typeset && !shows) opened = true
            written = true
        }
        // A search from here may come back, or go on with what is chosen.
        else if ((!Window.window || Window.window.activeFocusItem) && !view.seeker.visible && !view.spelling.asking) written = false
    }
    // What was left without its end: lines of code get it, and a star is a star.
    function mend() {
        if (!typeset || view.pageReadOnly) return
        var t = plainText(), lone = Markup.loneMarks(t)
        if (/^```[^`]*$/.test(t)) edit({ pos: t.length, removed: 0, inserted: /\n$/.test(t) ? "```" : "\n```" })
        else if (lone.length > 0) edit({ steps: lone, caret: lone.filter(function(s) { return s.pos < blockEditor.cursorPosition }).length + blockEditor.cursorPosition })
    }
    onWrittenChanged: if (!written && isSource) { closedOn = "\n"; mend(); showResult(); leaving = view.pressing; if (!leaving) opened = false; Qt.callLater(view.typst.leave) } else leaving = false
    // Left by the mouse: what is pressed stays under it until that is done, a double click too.
    property bool leaving: false
    Timer { interval: 400; running: leafRoot.leaving && !view.pressing; onTriggered: { leafRoot.leaving = false; leafRoot.opened = false } }
    // On the page, or to be.
    readonly property bool shows: !!face || bare || !made || !made.known || Markup.speaks(textNow)
    // Of what has been written nothing is on the page, and that is no letter still on its way.
    readonly property bool choosing: view.slashMenu.visible && view.slashMenu.target === leafRoot
    Timer {
        interval: view.typst.patience / 2
        running: leafRoot.inPlace && leafRoot.written && blockEditor.activeFocus && !leafRoot.shows && !leafRoot.choosing && leafRoot.closedOn !== leafRoot.textNow
        onTriggered: leafRoot.open()
    }
    // What is wrong shows in the source, once it is not just half typed.
    Timer {
        id: wrongFor
        interval: view.typst.patience
        running: leafRoot.inPlace && leafRoot.written && !leafRoot.choosing && !!leafRoot.made && leafRoot.made.old && leafRoot.made.mistakes.length > 0 && leafRoot.closedOn !== leafRoot.textNow
        onTriggered: leafRoot.open()
    }
    function open(from, to) {
        opened = true
        blockEditor.forceActiveFocus()
        if (from === undefined) return
        // What is all of the block need not be told apart in it.
        var rest = textNow.substring(0, from) + textNow.substring(to)
        if (/^\s*(<[^>]*>)?\s*$/.test(rest)) blockEditor.cursorPosition = from
        else blockEditor.select(from, to)
    }
    // Its source, and back: what the button beside it does.
    function turnCode() {
        if (opened) { shut(); return }
        if (!blockEditor.activeFocus) blockEditor.cursorPosition = 0
        if (chosenCode || chosenPicture) open(blockEditor.selectionStart, blockEditor.selectionEnd)
        else open()
        // Under a tall table it is out of sight.
        view.follow()
    }
    property string closedOn: "\n"  // the text its source was closed on: it does not open again by itself
    function shut() {
        opened = false
        closedOn = textNow
        // There is nothing to stay on.
        if (!shows) { if (!view.focusNeighbor(object, 1, 0) && !view.focusNeighbor(object, -1, -1)) view.leaveWriting() }
        else {
            // Out of a formula it was closed in, too: what comes next is not part of it.
            var p = blockEditor.cursorPosition, f = Markup.formulaAt(plainText(), p, p)
            blockEditor.cursorPosition = f ? f.to : typstFace.settle(p, 1)
        }
    }
    readonly property bool onButtons: sideButtons.hovered
    // Its first line on a Typst page, and where something 20 px high is beside it.
    readonly property var lineOnPage: {
        var line = typstFace.visible && typstFace.lines[0], thing = typstFace.visible && typstFace.things[0]
        return line || (thing ? { y: thing.y, h: Math.min(thing.h, 40) } : null)
    }
    readonly property real byLine: !lineOnPage ? 0 : lineOnPage.y < 12 ? lineOnPage.y + (lineOnPage.h - 20) / 2 : 0
    Connections {
        target: leafRoot.written ? leafRoot.Window.window : null
        function onActiveFocusItemChanged() { leafRoot.settle() }
    }
    // A document of Typst is written on the page it makes (Face.qml, Markup.js). Its source shows
    // for what has nothing on the page, or when asked for: `opened`, until something else is written.
    readonly property bool busy: typing.running
    // The caret was put behind all there was; what is behind it now somebody else is writing.
    property bool atEnd: false
    readonly property bool typeset: isSource && view.typst.document && !view.typst.code
    property bool opened: false
    property int sign: -1         // where a "#" was just written that opened it
    readonly property bool bare: typeset && !face && Markup.bare(textNow)
    property string textNow: ""
    // The mistakes that are told: those there are, but while it is typed those from before.
    property var told: []
    readonly property var mistakes: made ? made.mistakes : []
    onMistakesChanged: if (!typing.running) told = mistakes
    // What is shown of what came of it. Over the source that is what the last whole source made:
    // one half typed changes nothing there. Nor does it come or go while something is typed.
    property var result: ({ picture: null, height: 0 })
    property var defined: []      // and in the margin
    function showResult() {
        if (made && !(written && made.broken)) {
            // A value that spoils its own block can still be put right in the margin.
            var kept = made.mistakes.length === 0 ? [] : defined.filter(function(d) {
                return d.depth === 0 && Markup.settingOf(textNow, d.path) && !made.defs.some(function(n) { return n.path === d.path })
            }).map(function(d) { return Object.assign({}, d, { value: Markup.settingOf(textNow, d.path).text }) })
            defined = kept.length > 0 ? kept.concat(made.defs) : made.defs
        }
        var now = { picture: face, height: made ? made.height : 0 }
        if (!faceOnly && written && made && !(made.flawed && !face) && (made.waits || made.mistakes.length > 0 || typing.running && !face !== !result.picture)) return
        if (now.picture !== result.picture || now.height !== result.height) result = now
    }
    onMadeChanged: showResult()
    onFaceChanged: showResult()
    onFaceOnlyChanged: showResult()
    onTextNowChanged: if (written) { typing.restart(); wroteAt = Date.now() }
    property double wroteAt: 0
    // What it comes to opens over the source: the line that is written on stays in sight.
    readonly property real above: paired ? typstFace.height : 0
    onAboveChanged: if (blockEditor.activeFocus && Date.now() - wroteAt < 5000) Qt.callLater(stayInSight)
    function stayInSight() { if (blockEditor.activeFocus) view.revealCaret(ground) }
    Timer {
        id: typing
        interval: view.typst.patience * (leafRoot.faceOnly ? 0.5 : 0.8)
        onTriggered: { leafRoot.told = leafRoot.mistakes; leafRoot.showResult() }
    }
    // The one the caret is in: it is written where it stands.
    readonly property var formula: faceOnly && inPlace && blockEditor.activeFocus && !view.pageReadOnly
                                   ? Markup.formulaAt(textNow, blockEditor.selectionStart, blockEditor.selectionEnd) : null
    onFormulaChanged: {
        view.typst.write(object, formula ? formula.from : -1)
        var was = wroteFormula, now = formula ? textNow.substring(formula.from, formula.to) : ""
        wroteFormula = formula ? { from: formula.from, raw: now } : null
        if (was && (!formula || formula.from !== was.from && now !== was.raw) && Markup.isLatex(was.raw)) fromLatex(was.raw)
    }
    property var wroteFormula: null
    // What was written as in LaTeX, by habit, is Typst once it is left.
    function fromLatex(raw) {
        view.hub.call("as_typst", { text: raw.slice(1, -1), formula: true }, function(r) {
            var i = plainText().indexOf(raw), of = r.blocks[0]
            if (i < 0 || !of || view.pageReadOnly) return
            var put = Markup.isDisplay(raw) ? "$ " + of + " $" : "$" + of + "$", c = blockEditor.cursorPosition
            edit({ pos: i, removed: raw.length, inserted: put, caret: c <= i ? c : Math.max(i + put.length, c + put.length - raw.length) })
        }, function() {})
    }
    readonly property bool inPlace: typeset && !opened && view.typst.run.indexOf(object) < 0 && (written || shows)
    readonly property bool rendered: typeset && (inPlace || !written && !opened)
    readonly property bool faceOnly: rendered && (!!face || bare || written || awaited)
    // Another that has the pointer is so near that its buttons would be on these.
    readonly property bool crowded: {
        var by = view.pointed
        if (!by || by === leafRoot || !opened) return false
        var d = by.mapToItem(leafRoot, 0, 0).y
        return d > -52 && d < 52
    }
    // Its words, while a block before it takes its time.
    readonly property bool awaited: rendered && !face && view.typst.at !== null && (made ? made.waits : written) && Markup.speaks(written ? textNow : authText)
    // What says where a place in the text is.
    readonly property Item ground: faceOnly ? typstFace : blockEditor
    // Source with nothing to show for it stays out of the document until it is written in. Not
    // what never could be made, as nothing else would tell of it, nor the one line of a new page.
    readonly property bool hidden: rendered && !face && (made ? made.old || made.mistakes.length === 0 : view.typst.trouble === "") && !(inPlace && written) && !awaited
                                   && view.typst.run.indexOf(object) < 0
                                   && (authText !== "" || !view.oneLeaf)
    onHiddenChanged: view.typst.tidy()
    // The caret passes over it. Not over what is only not drawn yet, nor over an empty one.
    readonly property bool passed: hidden && !Markup.bare(textNow) && !Markup.speaks(textNow)
    // With no place in it, a mistake is about all of the block.
    function placeOf(m) { return m.end > 0 && plainText().trim().indexOf("\n") >= 0 ? "line " + plainText().substring(0, m.start).split("\n").length + ": " : "" }
    // The caret to where `name` is given its value, behind that if it is on the line.
    function goTo(name) {
        var t = plainText(), n = name.replace(/[^\w-]/g, "\\$&")
        var m = t.match(new RegExp("let\\s+" + n + "(?![\\w-])[^\\n]*")) || t.match(new RegExp("(?:^|[^\\w-])" + n + "\\s*[-+*/]?=[^\\n]*"))
        if (typeset && !opened && !view.typst.code) open()
        if (!m) { focusAt(0); return }
        var line = m[0].replace(/\s+\/\/.*$/, "")
        var whole = line.indexOf("=") > 0 && !/[=([{,]\s*$/.test(line)
        focusAt(m.index + (whole ? line.length : line.indexOf(name) + name.length))
    }
    readonly property bool isCodePanel: isCode || isEquation
    // Text that is parted and joined.
    readonly property bool isText: typeset ? rendered && (Markup.bare(textNow) || Markup.speaks(textNow)) : !isCodePanel && !isImageBlock
    readonly property string eqTex: isEquation ? authText.trim() : ""
    // The editor's face is rich text built from the spans (KbText.js);
    // its plain text is the block text exactly, so positions are
    // document positions.
    readonly property string language: isSource ? "typst" : isCode ? blockKind.substring(5) : ""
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
        var r = ground.positionToRectangle(pos)
        var edge = ground.positionToRectangle(edgeOf(last))
        return Math.abs(r.y - edge.y) < Math.max(2, r.height / 2)
    }
    function endsInCode() { return Markup.endsInCode(plainText()) }
    function edgeOf(last) { return rendered ? typstFace.edge(last) : last ? (isSource ? Markup.fenceEnd(plainText()) : blockEditor.length) : 0 }
    // The next place for the caret after `pos` (or before it), or -1.
    function beside(pos, dir) {
        if (faceOnly) return typstFace.beside(pos, dir)
        var q = dir > 0 ? Emacs.right(plainText(), pos) : Emacs.left(plainText(), pos)
        return q === pos ? -1 : q
    }
    function wordBeside(pos, dir) {
        var t = plainText(), q = faceOnly ? Markup.word(t, pos, dir) : dir > 0 ? Emacs.wordRight(t, pos) : Emacs.wordLeft(t, pos)
        if (faceOnly && q >= 0) q = typstFace.settle(q, dir)
        return (q - pos) * dir > 0 ? q : -1
    }
    readonly property var noted: {
        if (!typeset) return []
        var off = 0, out = [], ch = authText !== textNow ? KbText.diff(authText, textNow, blockEditor.cursorPosition) : null
        for (var i = 0; i < spansParsed.length; i++) {
            var to = off + spansParsed[i].text.length
            var tags = view.plainList(spansParsed[i].marks).map(function(m) { var k = String(m.kind || m.k || m); return k.indexOf("comment:") === 0 ? k.substring(8) : "" })
            if (tags.some(function(t) { return view.threadTags[t] }))
                out.push({ tag: tags.filter(function(t) { return view.threadTags[t] })[0], on: tags.indexOf(view.threadLit) >= 0, from: ch ? KbText.shift(ch, off) : off, to: ch ? KbText.shift(ch, to) : to })
            off = to
        }
        return out
    }
    // The comment on the words at `pos`, or "".
    function threadAt(pos) {
        var on = noted.filter(function(n) { return n.from <= pos && pos <= n.to })[0]
        return on ? on.tag : ""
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
    // What a search has found (Seeker.qml), [{ from, to, on }], and where that is, line by line.
    property var found: []
    function showFound(pos) {
        var f = view.docScroll.contentItem, r = ground.positionToRectangle(pos)
        var y = ground.mapToItem(f.contentItem, 0, r.y).y
        if (y < f.contentY + 60 || y > f.contentY + f.height - 80)
            f.contentY = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), y - f.height / 3))
    }
    readonly property var matchRects: {
        var all = []
        found.forEach(function(m) {
            // Of a formula there is only all of it.
            var f = faceOnly ? Markup.formulaAt(textNow, m.from, m.to) : null
            var on = f ? typstFace.boxes(f.from, f.to).slice(-1) : boxesOn(m.from, m.to)
            on.forEach(function(r) { all.push({ x: r.x, y: r.y, w: r.w, h: r.h, on: m.on }) })
        })
        return all
    }
    function boxesOn(from, to) { return faceOnly ? typstFace.boxes(from, to) : boxesOf(from, to) }
    // The words that are in no dictionary (Spelling.qml), as they were in `spelt.text`; but the one
    // that is written is not one yet.
    readonly property bool isProse: isSource || !isCodePanel && !isImageBlock && !isTableBlock
    property var spelt: null
    readonly property var misspelt: {
        if (!spelt || spelt.words.length === 0) return []
        var t = (textRev, plainText()), ch = spelt.text !== t ? KbText.diff(spelt.text, t) : null
        if (!ch) return spelt.words
        return spelt.words.filter(function(w) { return w.to < ch.pos || w.from > ch.pos + ch.removed })
                          .map(function(w) { return { from: KbText.shift(ch, w.from), to: KbText.shift(ch, w.to) } })
    }
    readonly property var misspeltRects: {
        var p = blockEditor.activeFocus && !view.spelling.asking ? blockEditor.cursorPosition : -1
        return [].concat.apply([], misspelt.filter(function(w) { return p < w.from || p > w.to }).map(function(w) { return boxesOn(w.from, w.to) }))
    }
    onTextRevChanged: view.spelling.look(leafRoot)
    onIsProseChanged: view.spelling.look(leafRoot)
    function boxesOf(from, to) {
        var dep = [textRev, renderRev, blockEditor.width], out = [], end = Math.min(blockEditor.length, to)
        for (var i = from; i < end; i++) {
            var r = ground.positionToRectangle(i), e = ground.positionToRectangle(i + 1), last = out[out.length - 1]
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
        view.trail.stay()
        // (A key at the end of a long text needs none of that.)
        var steps = e.steps || (e.removed === 0 || e.inserted === "" ? [e] : Markup.least(e.pos, plainText().substring(e.pos, e.pos + e.removed), e.inserted))
        steps = steps.filter(function(s) { return s.removed > 0 || s.inserted !== "" })
        typedAt = Date.now()
        if (e.row) view.maps.rowed[object] = true
        view.hub.together(function() {
            steps.forEach(function(s) {
                if (s.removed > 0) localRemove(s.pos, s.removed)
                if (s.inserted !== "") localInsert(s.pos, s.inserted)
                forceRender = true
                view.hub.applyBlockEdit(object, s.pos, s.removed, s.inserted)
            })
        }, steps.length > 1)
        marking = false
        if (e.inserted && isSource && e.inserted.length === 1) Qt.callLater(view.hints.look, leafRoot)
        if (view.slashMenu.visible && view.slashMenu.target === leafRoot) Qt.callLater(offer)
        stepping = true
        if (e.select) blockEditor.select(e.pos, e.pos + e.inserted.length)
        else blockEditor.cursorPosition = e.caret === undefined ? e.pos + e.inserted.length : e.caret
        stepping = false
        return true
    }
    // Somebody changed the rows or columns of a table that was being written in: what was on its way to a
    // cell that is gone goes on below it, and a row that was new here gets the cells it misses.
    property double typedAt: 0
    // The row of a table the caret is in, and whether it was the last when it came there: { row, last }.
    property var stood: null
    function standIn(kept) {
        var on = typeset ? Markup.rowAt(plainText(), blockEditor.cursorPosition) : null
        if (on && stood && (kept || on.row === stood.row)) on.last = stood.last
        stood = on
    }
    property var torn: null       // how it was before that: { old, within }, the caret in a cell of it
    function mendTable() {
        if (!torn) return   // done already, by who could not wait
        var old = torn.old, within = torn.within
        torn = null
        var t = plainText(), p = blockEditor.cursorPosition, out = within && blockEditor.activeFocus ? Markup.outOfCells(t, p) : null
        if (out) {
            view.strayed = null
            if (out.removed > 0) edit(out)
            if (out.text === "" && Date.now() - typedAt > 1500) { moveTo(out.near); return }
            view.openBlocks(object, [out.text])
            var i = view.leafIndex(object)
            if (i >= 0 && i + 1 < view.flatLeaves.length) view.focusBlockAt(view.flatLeaves[i + 1].obj, 1e9)
            return
        }
        var e = view.maps.rowed[object] ? Markup.evened(t, p, old) : null
        if (e) view.hub.together(function() { edit(e) }, true, true)
    }
    // The menu, if what was just typed asks for it.
    // Where the page is gone on with, when it is come back to.
    function keepPlace() {
        view.maps.carets[view.currentPage] = { obj: object, pos: blockEditor.cursorPosition }
        if (view.active && view.whole.lastPage === view.currentPage) view.whole.lastCaret = object + " " + blockEditor.cursorPosition
    }
    function offer() { blockEditor.updateSlash() }
    // Just there, also before a space that is not to be seen.
    function standAt(p) { stepping = true; blockEditor.cursorPosition = p; stepping = false }
    function moveTo(p) {
        // A formula on its own line begins after its space.
        var t = faceOnly && !marking ? plainText() : "", f = t[p - 1] === "$" && t[p] === " " ? Markup.formulaAt(t, p, p) : null
        if (f && f.from === p - 1) p = blockEditor.cursorPosition === p + 1 ? p - 1 : p + 1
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
        var r = ground.positionToRectangle(edgeOf(last)), at = ground.mapFromItem(view, x, y || 0)
        moveTo(ground.positionAt(at.x, y === undefined ? r.y + r.height / 2 : at.y))
        pendingCaret = -1
    }
    // Whether the block after this one is text that can come up into it.
    function textBelow() {
        var n = view.flatLeaves[view.leafIndex(object) + 1], l = n ? view.maps.leafRegistry[n.obj] : null
        return l && isText && l.isText ? n.obj : ""
    }
    // ── on the page of a Typst document ──
    function pick(from, to) {
        stepping = true
        blockEditor.select(from, to)
        stepping = false
    }
    // What was chosen for them, to be written over: nobody asked to have it bold.
    property string given: ""
    // An edit of Markup.js: with `from` and `to`, what is chosen after it.
    function apply(e) {
        if (!e) return false
        if (e.removed === 0 && e.inserted === "") moveTo(e.caret)
        else if (!edit(e)) return false
        if (e.to !== undefined) pick(e.from, e.to)
        given = e.to !== undefined ? e.from + ":" + e.to : ""
        return true
    }
    // To a page, by its title or, up to `end`, by what is there.
    function linkTo(pos, page, title, end) {
        var t = plainText(), a = Math.min(pos, t.length), b = Math.max(a, Math.min(end || 0, t.length))
        blockEditor.forceActiveFocus()
        linkOver(a, b, "nool:" + page, a < b ? t.substring(a, b) : title.replace(/[\\\]\[#$*_`<>@~]/g, "\\$&"))
    }
    // To the address that was copied, or to a page that is asked for.
    function linkChosen() {
        var a = blockEditor.selectionStart, b = blockEditor.selectionEnd, to = view.fromClipboard().trim()
        if (/^(https?:\/\/|mailto:)[^\s"\\]+$/.test(to) && a < b && view.mayEdit()) linkOver(a, b, to, plainText().substring(a, b))
        else view.finder.ask(toLink())
    }
    function toLink() {
        var a = blockEditor.selectionStart, b = blockEditor.selectionEnd
        // (What find left chosen, or was copied, was not chosen to be linked.)
        var hit = view.seeker.chosen
        if (hit && hit.obj === object && hit.from === a && hit.to === b) return null
        return a < b && !view.pageReadOnly ? view.hub.based({ object: object, pos: a, end: b }) : null
    }
    function linkOver(a, b, to, name) {
        // Of a list, each line on its own: it stays one.
        var put = name.split("\n").map(function(line) {
            var m = /^(\s*(?:(?:=+|[-+]|\d+\.) +(?:[\u2610\u2611] +)?)?)(.*?)(\s*\\?)$/.exec(line)
            return m[2] === "" ? line : m[1] + '#link("' + to + '")[' + m[2] + "]" + m[3]
        }).join("\n")
        edit({ pos: a, removed: b - a, inserted: put })
    }
    function follow(to, beside) {
        if (to.indexOf("nool:") === 0) view.goTo(to.substring(5), beside)
        else if (to.indexOf("y:") === 0) { view.trail.leave(); view.typst.goDown(Number(to.substring(2))) }
        else if (/^(https?|mailto):/i.test(to)) {
            // Basecamp opens nothing outside itself for an app.
            view.putOnClipboard(to)
            view.toast.show("Basecamp opens no links yet: the address is copied")
        }
    }
    function formatInPlace(kind) {
        var t = plainText(), a = blockEditor.selectionStart, b = blockEditor.selectionEnd
        if (a === b) {
            // Within a word it is for the word.
            var p = Markup.isWord(t[a - 1]) ? Emacs.wordLeft(t, a) : a, q = Emacs.wordRight(t, a)
            if (faceOnly && kind !== "code" && Markup.isWord(t[a]) && p <= a && a < q && /^[^\s*_`$#]+$/.test(t.substring(p, q))) {
                var was = hasFormat(p, q, kind), e = Markup.mark(t, p, q, kind === "bold" ? "b" : "i")
                e.from = e.to = a + (was ? -1 : 1)
                apply(e)
                return
            }
            var c = { bold: "*", italic: "_", code: "`" }[kind]
            if (c && faceOnly) apply(Markup.begin(t, a, c))
            return
        }
        if (kind === "bold" || kind === "italic") apply(Markup.mark(t, a, b, kind === "bold" ? "b" : "i"))
        else if (kind === "code") apply(Markup.raw(t, a, b))
        else if (kind === "math") {
            var raw = t.substring(a, b), put = Markup.formula(raw)
            apply({ pos: a, removed: b - a, inserted: put, from: a + 1, to: a + put.length - 1 })
        }
        given = ""
    }
    function refersTo(name) {
        return view.leaves().some(function(l) { var t = l.plainText(); return t.indexOf("<" + name + ">") >= 0 || t.indexOf("#bibliography(") >= 0 })
    }
    function hasFormat(a, b, kind) { return Markup.has(plainText(), a, b, kind === "bold" ? "b" : "i") }
    function formatPart(a, b, kind, on) {
        var e = kind === "code" ? Markup.raw(plainText(), a, b) : Markup.mark(plainText(), a, b, kind === "bold" ? "b" : "i", on)
        if (e) edit(e)
        return e || { from: a, to: b }
    }
    // Takes a part out, for a selection over many blocks.
    function take(a, b) { edit(typeset ? Markup.change(plainText(), a, b, "") : { pos: a, removed: b - a, inserted: "" }) }
    function cut(a, b, put) {
        if (a === b && !put) return false
        // Whole items go with their signs, and what comes after keeps its own.
        var rows = put ? null : Markup.asLines(plainText(), a, b)
        if (rows) return apply({ pos: rows.from, removed: rows.to - rows.from, inserted: "", caret: rows.from + rows.sign })
        if (!put) b = Markup.withLabel(plainText(), a, b)
        var t = plainText(), e = Markup.change(t, a, b, put || ""), end = e.pos + e.removed
        // All of it is typed over, also when it began with the same letter: that is one step to undo.
        if (put && a < b) {
            if (e.pos > a) { e.inserted = t.substring(a, e.pos) + e.inserted; e.removed += e.pos - a; e.pos = a }
            if (end < b) { e.inserted += t.substring(end, b); e.removed += b - end }
        }
        return apply(e)
    }
    // In the place of what is chosen, and in Typst if it is Markdown or the like.
    // `own`: it was copied from a page, and is Typst.
    function paste(t, own) {
        var a = blockEditor.selectionStart, b = blockEditor.selectionEnd, c = Markup.cellAt(plainText(), a, b)
        var e = !own && c && !c.code && /[\t\n]/.test(t.trim()) ? Markup.pour(plainText(), a, t) : null
        if (e) { apply(e); return }
        if (own || c && c.code || !Markup.foreign(t) || !view.mayEdit()) { pasteText(t, own); return }
        view.hub.call("as_typst", { text: t, formula: false }, function(r) {
            // Between words, with the space it was taken with.
            pasteText((/^ +(?=[^\n]*$)/.exec(t) || [""])[0] + (Array.prototype.join.call(r.blocks, "\n\n") || t.trim()))
        }, function() { pasteText(t) })
    }
    // Paragraphs are blocks of their own.
    // `whole`: with the ends of paragraphs it begins and ends with.
    function pasteText(t, whole) {
        if (typeset || isSource) {
            var chosen = [blockEditor.selectionStart, blockEditor.selectionEnd]
            var here = view.leaves().map(function(l) { var s = l.plainText(); return l === leafRoot ? s.substring(0, chosen[0]) + s.substring(chosen[1]) : s }).join("\n")
            t = Markup.relabel(t, function(name) { return here.indexOf("<" + name + ">") >= 0 })
        }
        var before = whole && /^\s*\n\s*\n/.test(t), after = whole && /\n\s*\n\s*$/.test(t), now = plainText(), p = blockEditor.selectionStart
        var line = now.substring(Markup.lineStart(now, p), p), free = !Markup.inside(now, p) && !Markup.cellAt(now, p, p)
        // Lines of a list go above the item they are put at the start of.
        var at = whole && free && p === blockEditor.selectionEnd && Markup.areLines(t) ? Markup.lineMark(now, p) : null
        if (at && at.mark[0] !== "=" && p > at.from && p <= at.to) { apply({ pos: p - line.length, removed: 0, inserted: t, caret: at.to + t.length }); return }
        if (free && Markup.begins(t)) {
            // Before a heading, and not in it.
            var head = Markup.lineMark(now, p)
            if (head && head.mark[0] === "=" && p <= head.to && p === blockEditor.selectionEnd) { moveTo(head.from); line = "" }
            // An item goes on the list it is pasted in.
            var item = /^\s*([-+]|\d+\.) +([☐☑] *)?/, on = item.test(t) && item.test(line)
            if (on && line.replace(item, "").trim() === "") t = t.replace(item, "")
            else if (on && !/\n\s*\n/.test(t.trim())) t = "\n" + t.replace(/^\s*\n|\s+$/g, "")
            else if (line.trim() !== "") before = true
            if (!on && now.substring(blockEditor.selectionEnd).trim() !== "") after = true
        }
        if ((before || after) && view.mayEdit() && free) {
            view.hub.together(function() {
                var l = leafRoot
                if (blockEditor.selectionStart !== blockEditor.selectionEnd) l.cut(blockEditor.selectionStart, blockEditor.selectionEnd)
                if (before) { view.splitBlock(object, blockEditor.cursorPosition); l = view.caretBlock() }
                var next = null
                if (after && l.plainText().substring(l.caretPos()).trim() !== "") {
                    // (At its start, the empty one comes above.)
                    var pos = l.caretPos(), i = view.leafIndex(l.object)
                    view.splitBlock(l.object, pos)
                    next = view.flatLeaves[i + 1].obj
                    l = view.leafOf(view.flatLeaves[i].obj)
                    view.focusBlockAt(l.object, pos)
                }
                if (t.trim() !== "") { l.pasteText(t.trim()); l = view.caretBlock() }
                if (whole && after) { if (next) view.focusBlockAt(next, 0); else view.splitBlock(l.object, l.caretPos()) }
            }, true)
            return
        }
        t = t.replace(/\r\n?/g, "\n").replace(on ? /\s+$/ : /^\n+|\s+$/g, function(s) { return s.indexOf("\n") >= 0 ? "" : s })
        // An address ends where the word begins that it is put before.
        if (blockEditor.selectionStart === blockEditor.selectionEnd && /^https?:\/\/\S+$/.test(t) && /[^\s\])]/.test(now[blockEditor.selectionEnd] || " ")) t += " "
        var a = blockEditor.selectionStart, b = blockEditor.selectionEnd, parts = Markup.parts(t)
        if (a < b && /^(https?:\/\/|mailto:)[^\s"\\]+$/.test(t) && plainText().substring(a, b).indexOf("\n") < 0) { linkOver(a, b, t, plainText().substring(a, b)); return }
        if (parts.length === 0 || Markup.inside(plainText(), a)) { cut(a, b, t); return }
        if (!view.mayEdit()) return
        view.hub.together(function() {
            if (a !== b) { cut(a, b); a = blockEditor.cursorPosition }
            // The first goes on here, the last goes before what is after the caret, the others between.
            var texts = parts.map(function(p, i) { return t.substring(i > 0 ? parts[i - 1].to : 0, p.from) })
            edit({ pos: a, removed: 0, inserted: texts[0] })
            view.splitBlock(object, a + texts[0].length)
            var end = view.leafOf(view.flatLeaves[view.leafIndex(object) + 1].obj)
            end.edit({ pos: 0, removed: 0, inserted: t.substring(parts[parts.length - 1].to) })
            view.openBlocks(object, texts.slice(1))
        }, true)
    }
    function enterInPlace(soft) {
        var t = plainText(), a = blockEditor.selectionStart, b = blockEditor.selectionEnd
        var thing = typstFace.things.filter(function(x) { return x.from === a && x.to === b })[0]
        if (thing && a < b) {
            if (typstFace.isFormula(thing)) { intoFormula(thing); return }
            if (!Markup.picture(t.substring(a, b))) { open(a, b); return }
            // Below it.
            moveTo(b)
            a = b
        }
        if (a === b) a = b = Markup.pastLabel(t, Markup.pastLink(t, a))
        // A note is done, and what it is to goes on.
        if (a === b && (t[a] === "]" && /#footnote\[[^\[\]]*$/.test(t.substring(0, a)) || Markup.endsIndex(t, a))) { moveTo(a + 1); return }
        // In a line there is no other line to a formula.
        var f = a === b ? Markup.formulaAt(t, a, a) : null
        var raw = f ? t.substring(f.from, f.to) : "", next = f && /(^|[^\\])(\\\\)*\\ ?$/.test(t.substring(f.from, a)), over = f && !soft && !next && /^\$\s+\S/.test(raw) && !Markup.isDisplay(raw)
        if (f && !soft && !next && !over && !Markup.isDisplay(raw)) { moveTo(f.to); return }
        if (!view.mayEdit()) return
        // Behind a backslash is its next line.
        if (next) { apply({ pos: a, removed: 0, inserted: "\n", caret: a + 1 }); return }
        view.hub.together(function() {
            if (a !== b) { cut(a, b); t = plainText(); a = blockEditor.cursorPosition }
            if (soft) { apply({ pos: a, removed: 0, inserted: " \\\n", caret: a + 3 }); return }
            // One that begins with a space was meant to have the line to itself.
            if (over) { edit({ pos: f.to - 1, removed: 0, inserted: " " }); t = plainText(); a = f.to + 1 }
            // From an empty last line of one it goes on below it.
            var last = f && !over && a === blockEditor.cursorPosition ? /\s*\\\s*\n\s*$/.exec(t.substring(f.from, a)) : null
            if (last && t.substring(a, f.to - 1).trim() === "") {
                edit({ pos: a - last[0].length, removed: last[0].length, inserted: t[a] === " " ? "" : " " })
                t = plainText(); a = Markup.behindLabel(t, Markup.formulaAt(t, f.from + 1, f.from + 1).to)
            }
            var e = Markup.enter(t, a)
            apply(e)
            // Nothing is left of a list that has ended: here is where to go on.
            if (e.split !== undefined && (e.removed === 0 || plainText() !== "")) view.splitBlock(object, e.split)
            if (e.apart) { if (e.split > 0) view.openBlock(object); else view.focusBlockAt(object, 0) }
        }, true)
    }
    // The picture that is chosen, and nothing else.
    readonly property var chosenPicture: faceOnly && blockEditor.activeFocus && blockEditor.selectionStart < blockEditor.selectionEnd
                                         ? Markup.picture(textNow.substring(blockEditor.selectionStart, blockEditor.selectionEnd)) : null
    // Or what code makes, as a plot.
    // Begins one on what is chosen, or on all of the block.
    function comment() {
        if (!view.session.ready) return
        var some = blockEditor.activeFocus && blockEditor.selectionStart < blockEditor.selectionEnd
        var from = some ? blockEditor.selectionStart : 0, to = some ? blockEditor.selectionEnd : plainText().length
        // One that is there and put away is what is asked for, or one that is begun.
        var there = some ? null : view.plainList(view.comments).filter(function(c) {
            return !c.resolved && (view.commentsShut && c.messages.length > 0 || view.unsent.indexOf(c.tag) >= 0) && c.fragments.some(function(f) { return f.obj === object })
        })[0]
        if (there) { view.replyFocusTag = there.tag; view.askComments(); return }
        view.armCommentFocus()
        view.hub.addComment(object, from, to)
    }
    function says(from, to) { return typstFace.says(from, to) }
    readonly property bool chosenCode: faceOnly && !chosenPicture && typstFace.things.some(function(t) {
        return t.from === blockEditor.selectionStart && t.to === blockEditor.selectionEnd && !typstFace.isFormula(t)
    })
    // Where it is, if it is all there is in the block: { x, w }, in the block.
    function pictureSpan() {
        var t = faceOnly && Markup.picture(textNow) ? typstFace.things[0] : null
        return t ? { x: typstFace.mapToItem(leafRoot, t.x, 0).x, w: t.w } : null
    }
    // Its width, or a caption for it.
    function shapePicture(how) {
        var a = blockEditor.selectionStart, b = blockEditor.selectionEnd, raw = plainText().substring(a, b)
        var put = how === "caption" ? Markup.captioned(raw) : Markup.setWidth(raw, how)
        var says = a + put.lastIndexOf(Markup.CAPTION)
        apply({ pos: a, removed: b - a, inserted: put, from: how === "caption" ? says : a, to: how === "caption" ? says + Markup.CAPTION.length : a + put.length })
    }
    function halved() {
        var t = plainText(), m = /^([\d.]+)%$/.exec(Markup.picture(t).width)
        if (m) edit({ pos: 0, removed: t.length, inserted: Markup.setWidth(t, Math.min(100, 2 * m[1]) + "%") })
    }
    // To write on in it: the caret behind what is there.
    function intoFormula(f) { moveTo(f.from + Math.max(1, plainText().substring(f.from, f.to).replace(/\s*\$$/, "").length)) }
    // Backspace, or Delete, with nothing chosen.
    function eraseInPlace(dir, word) {
        var t = plainText(), p = blockEditor.cursorPosition
        // The dollars go with all of the formula, once there is nothing in it; from outside it is gone into.
        var f = Markup.formulaAt(t, p, p) || Markup.formulaAt(t, p + dir, p + dir)
        if (f) {
            var to = word ? wordBeside(p, dir) : dir > 0 ? Emacs.right(t, p) : Emacs.left(t, p)
            if (t.substring(f.from + 1, f.to - 1).trim() === "") edit({ pos: f.from, removed: f.to - f.from, inserted: "" })
            else if (p <= f.from || p >= f.to) moveTo(p + dir)
            else if (to < 0 || dir < 0 && p === f.from + 1 || dir > 0 && p === f.to - 1) moveTo(dir < 0 ? f.from : f.to)
            else { to = Math.max(f.from + 1, Math.min(f.to - 1, to)); cut(Math.min(p, to), Math.max(p, to)) }
            return
        }
        var q = word ? wordBeside(p, dir) : typstFace.beside(p, dir), cell = Markup.cellAt(t, p, p)
        // What is in a cell, or a caption, is all that goes there.
        if (cell && !cell.code) {
            if (!word) q = Markup.beside(t.substring(cell.from, cell.to), p - cell.from, dir) + cell.from
            q = Math.max(cell.from, Math.min(cell.to, q))
            if (q !== p && (q < p) === (dir < 0)) cut(Math.min(p, q), Math.max(p, q))
            return
        }
        if (dir < 0) {
            var said = q < 0 ? Markup.quoted(t) : null
            if (said !== null) { apply({ pos: 0, removed: t.length, inserted: said, caret: 0 }); return }
            // Between the two marks of an empty bold.
            if (p > 0 && t[p] === t[p - 1] && "*_`$".indexOf(t[p]) >= 0 && t[p - 2] !== "\\") { edit({ pos: p - 1, removed: 2, inserted: "" }); return }
            // Of a name that is none, but a letter.
            var ref = !word && /(?:^|[\s(])@([\w:-]*[\w-])$/.exec(t.substring(0, p))
            if (ref && ["", "@" + ref[1]].indexOf(says(p - ref[1].length - 1, p)) >= 0) { edit({ pos: p - 1, removed: 1, inserted: "" }); return }
            var m = Markup.lineMark(t, p)
            // What makes the line a heading or an item goes before the line does.
            if (m && p <= m.to) { apply(Markup.setLine(t, p, "")); return }
            // What is drawn as nothing, or as the bullet of an item to come.
            if (q < 0 && p > 0 && (p > typstFace.edge(true) || Markup.bare(t))) { edit({ pos: p - 1, removed: 1, inserted: "" }); return }
        }
        // A table or a figure is much for one key: the first shows what the next takes.
        var whole = !word && Markup.callAt(t, p + dir, p + dir)
        if (whole && p === (dir < 0 ? whole.to : whole.from) && /^#(table|figure|grid|image)\b/.test(whole.raw)) pick(whole.from, whole.to)
        else if (q >= 0) cut(Math.min(p, q), Math.max(p, q))
        else if (dir < 0) view.joinBlock(object)
        else { var below = textBelow(); if (below !== "") view.joinBlock(below) }
    }
    // Where `cmd` takes the caret, into other blocks too.
    function moveInPlace(cmd, extend) {
        var p = blockEditor.cursorPosition, a = blockEditor.selectionStart, b = blockEditor.selectionEnd
        if (!extend && a !== b && (cmd === "left" || cmd === "right")) { moveTo(cmd === "left" ? a : b); return }
        if (cmd === "right" && !extend && faceOnly && Markup.endsIndex(plainText(), p)) { moveTo(p + 1); return }
        var from = marking && mark >= 0 ? mark : a !== b ? selectionAnchor() : p, to = view.picked.step({ obj: object, pos: p }, cmd)
        if (!to) return
        // The end of a line and the start of the next are the same place in the text: the caret is on
        // the line it went along, or to.
        var along = cmd === "lineStart" || cmd === "lineEnd" || cmd === "indentStart", here = typstFace.spot(p)
        typstFace.hint = !faceOnly || to.obj !== object || !along && cmd !== "up" && cmd !== "down" ? null
            : { x: along ? (cmd === "lineEnd" ? 1e5 : 0) : typstFace.mapFromItem(view, view.picked.column, 0).x, y: along ? here.y : typstFace.landing - here.h / 2 }
        if (to.obj !== object) {
            var column = view.picked.column
            if (extend) {
                view.picked.carry = marking
                view.picked.set({ obj: object, pos: from }, to)
                view.picked.reveal()
            } else view.focusBlockAt(to.obj, to.pos)
            // With the title.
            if (cmd === "docStart") view.docScroll.contentItem.contentY = 0
            view.picked.column = column
            return
        } else if (extend) pick(from, to.pos)
        else if (to.pos === p && cmd === "up" && view.leafIndex(object) === 0) view.titleField.forceActiveFocus()
        // Below a table or a picture there is always somewhere to go on.
        else if (cmd === "down" && onEdgeLine(p, true) && goBelow()) return
        else moveTo(to.pos)
        view.revealCaret(ground)
    }
    // As if the key had been pressed here.
    function write(c) {
        if (inPlace && c === "\n") { enterInPlace(false); return }
        var key = { text: c, key: 0, modifiers: 0, matches: function() { return false } }
        if (!inPlace || !keyInPlace(key)) edit({ pos: blockEditor.selectionStart, removed: blockEditor.selectionEnd - blockEditor.selectionStart, inserted: c })
        offer()
    }
    // To a paragraph below the last block, when what is there is not text to go on with.
    function goBelow() {
        if (!typeset || view.flatLeaves[view.flatLeaves.length - 1].obj !== object || !(opened || Markup.endsAlone(plainText())) || !view.mayEdit()) return false
        view.hub.addBlockAtEnd()
        return true
    }
    function keyInPlace(event) {
        if (Emacs.isModifier(event.key) || view.emacsPrefix) return false
        if (torn) {
            mendTable()
            var on = view.caretBlock()
            if (on && on !== leafRoot) return on.press(event)
        }
        var ed = blockEditor, t = plainText(), a = ed.selectionStart, b = ed.selectionEnd, p = ed.cursorPosition
        var cmd = view.emacsKeys ? Emacs.command(event.key, event.modifiers, false) : "", m = view.picked.motion(event)
        if (m) {
            view.emacsLast = ""
            moveInPlace(m.cmd, m.extend || marking)
            return true
        }
        view.picked.column = -1
        // What is taken out of a formula is not its end.
        var f = Markup.formulaAt(t, a, b)
        function within(q) { return f && q >= 0 ? Math.max(f.from + 1, Math.min(f.to - 1, q)) : q }
        var line = cmd === "killLine" || event.matches(StandardKey.DeleteEndOfLine)
        if (line || cmd === "killWord" || cmd === "killWordBack" || cmd === "killRegion") {
            var to = a !== b && !line ? b : within(line ? lineEdge(p, true) : wordBeside(p, cmd === "killWord" ? 1 : -1)), from = a !== b && !line ? a : p
            if (to < 0 || to === from) {
                if (!line) return true
                // Where a line is only wrapped there is no end to kill.
                var on = f || Markup.cellAt(t, p, p) ? -1 : beside(p, 1)
                if (on > p && t.substring(p, on).indexOf("\n") < 0) return true
                // Of an item with nothing in it all of the line goes, and what was in it was an item too.
                var row = t[p] === "\n" ? Markup.asLines(t, p, p + 1) : null
                if (row) {
                    var sign = t.substring(row.from, p), more = view.emacsLast === "kill" && !!view.yanked && view.yanked.obj === object && view.yanked.pos === p
                    if (more) view.kills[0] = view.kills[0].replace(/[^\n]*$/, function(s) { return sign + s })
                    view.kill((more ? "" : sign) + "\n", false, true)
                    cut(p, p + 1)
                    view.emacsLast = "kill"
                    view.yanked = { obj: object, pos: blockEditor.cursorPosition, len: 0 }
                    return true
                }
                // The end of a line is killed too, and comes back with it: of an item, with the sign of the next.
                var next = t[p] === "\n" ? Markup.lineMark(t, p + 1) : null
                var ends = Markup.cellAt(t, p, p) ? "" : t[p] === "\n" ? t.substring(p, next ? next.to : p + 1) : textBelow() !== "" ? "\n\n" : ""
                if (ends !== "") view.kill(ends, false, true)
                eraseInPlace(1, false)
                var now = view.caretBlock()
                if (ends !== "" && now) { view.emacsLast = "kill"; view.yanked = { obj: now.object, pos: now.caretPos(), len: 0 } }
                return true
            }
            if (view.yanked && (view.yanked.obj !== object || view.yanked.pos !== p)) view.emacsLast = ""
            view.kill(Markup.along(t, Math.min(from, to), Math.max(from, to)).text, cmd === "killWordBack", !f)
            cut(Math.min(from, to), Math.max(from, to))
            // The next one goes on from here.
            view.emacsLast = "kill"
            view.yanked = { obj: object, pos: blockEditor.cursorPosition, len: 0 }
            return true
        }
        if (view.picked.standard(event, StandardKey.Cut) || view.picked.standard(event, StandardKey.Copy)) {
            if (a === b) return true
            // To be put elsewhere: ⌘K then goes there.
            view.seeker.chosen = { obj: object, from: a, to: b }
            var all = Markup.whole(t, a, b)
            // A part of it is but words; to its end it is that with what is there.
            b = all.to
            if (all.to === t.length) a = all.from
            view.emacsLast = ""
            var kept = Markup.along(t, a, b), first = kept.from
            view.kill(kept.text, false, !Markup.cellAt(t, a, b) || !Markup.cellAt(t, a, b).code, function(from, to) { return leafRoot.says(first + from, first + to) })
            if (event.matches(StandardKey.Cut)) cut(a, b)
            return true
        }
        // With shift, as nothing but text.
        var bare = event.key === Qt.Key_V && event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier)
        if (bare || view.picked.standard(event, StandardKey.Paste)) {
            var text = view.fromClipboard(!bare)
            if (text === "") return false
            if (bare) pasteText(f || Markup.cellAt(t, a, b) && Markup.cellAt(t, a, b).code ? text : Markup.literal(text))
            else paste(text, text !== view.fromClipboard() || text === view.kills[0])
            return true
        }
        var back = event.key === Qt.Key_Backspace
        if (back || event.key === Qt.Key_Delete || cmd === "delete") {
            if (a !== b) cut(a, b)
            else if (event.matches(StandardKey.DeleteStartOfLine) || back && (event.modifiers & Qt.ControlModifier)) cut(within(lineEdge(p, false)), p)
            else eraseInPlace(back ? -1 : 1, (event.modifiers & Qt.AltModifier) !== 0)
            return true
        }
        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
            var by = event.key === Qt.Key_Tab ? 1 : -1
            apply(Markup.nextCell(t, a, by, stood !== null && stood.last)
                  || (t.substring(a, b).indexOf("\n") >= 0 ? Markup.indentAll(t, a, b, by) : Markup.indent(t, p, by)))
            return true
        }
        if (cmd !== "" || (event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))) {
            if (event.modifiers === Qt.ControlModifier && a === b) {
                var kind = event.key === Qt.Key_B ? "bold" : event.key === Qt.Key_I ? "italic" : event.key === Qt.Key_E ? "code" : ""
                if (kind !== "") { formatInPlace(kind); return true }
            }
            return false
        }
        var c = event.text
        if (c === "" || c < " " || c === "\u007f") return false
        if (view.pageReadOnly) { view.sayReadOnly(); return true }
        view.emacsLast = ""
        // Between the cells of a table nothing is written: after an undo the caret may be there.
        var out = a === b && !opened && Markup.tableAt(t, p) && Markup.cellAt(t, p, p) && Markup.cellAt(t, p, p).code ? Markup.outOfCells(t, p) : null
        if (out) {
            p = a = b = out.near
            moveTo(p)
        }
        if (a === b && Markup.inBold(t, p) !== p) p = a = b = ed.cursorPosition = Markup.inBold(t, p)
        if (a === b && Markup.pastLink(t, p) !== p) {
            stepping = true
            p = a = b = ed.cursorPosition = Markup.pastLink(t, p)
            stepping = false
        }
        if (a !== b) {
            if ("*_`$".indexOf(c) >= 0 && !f) formatInPlace({ "*": "bold", "_": "italic", "`": "code", "$": "math" }[c])
            else cut(a, b, c)
            return true
        }
        // Not of the dollar that ends the formula.
        if (c === "\\" && f && t[p] === "$" && t[p - 1] !== "\\") return apply({ pos: p, removed: 0, inserted: "\\ ", caret: p + 1 })
        if (c === " " && Markup.endsIndex(t, p)) return apply({ pos: p + 1, removed: 0, inserted: " ", caret: p + 2 })
        if (c === "$") return apply(Markup.dollar(t, p))
        // A price: $5. Or one in other words: 5 $ each.
        if (f && f.to - f.from === 2 && (/\d/.test(c) || c === " " && /\d ?$/.test(t.substring(0, f.from))))
            return apply({ pos: f.from, removed: 2, inserted: "\\$" + c, caret: f.from + 3 })
        // After a word it may have been a function after all.
        var call = a === b && (c === "[" || c === "(") && /\\#(footnote|link|super|sub|h|cite|highlight|text|emph|strong|underline|strike)$/.exec(t.substring(0, p))
        if (call) {
            var says = call[0].substring(1) + (c === "[" ? "[]" : "()")
            return apply({ pos: call.index, removed: call[0].length, inserted: says, caret: call.index + says.length - 1 })
        }
        // Its end is there already.
        if (a === b && c === "]" && t[p] === "]" && /#[\w.-]+(\([^()]*\))?\[[^\[\]]*$/.test(t.substring(0, p))) { moveTo(p + 1); return true }
        // Code is written as code.
        if (c === "#" && Markup.inAddress(t, p)) return apply(Markup.typed(t, p, c))
        if (c === "#" && !f && Markup.isWord(t[p - 1])) return apply(Markup.change(t, p, p, "\\#"))
        if (c === "#" && !f) {
            apply({ pos: p, removed: 0, inserted: "#", caret: p + 1 })
            open()
            sign = p
            return true
        }
        // Nor does it go between an equation and its label.
        if (a === b && !f && Markup.pastLabel(t, p) !== p) { p = a = b = Markup.pastLabel(t, p); moveTo(p) }
        // Text has no place beside a table or a picture: it is what comes next.
        if (p === t.length && !f && Markup.endsAlone(t)) {
            view.hub.together(function() {
                view.splitBlock(object, p)
                view.caretBlock().edit({ pos: 0, removed: 0, inserted: c === " " ? "" : c })
            })
            view.caretBlock().offer()
            return true
        }
        // A name with nothing it could refer to: ask @Ines.
        var name = /[^\w:-]/.test(c) && !f ? /(?:^|[\s(])@([A-Za-z][\w-]*:?)$/.exec(t.substring(Markup.lineStart(t, p), p)) : null
        // (One like a label, eq-heat or fig:2, may come yet: it says so until it does.)
        if (name && !/[-\d]|:./.test(name[1]) && !Markup.inside(t, p) && !refersTo(name[1].replace(":", ""))) {
            var before = p - name[1].length - 1
            return apply({ pos: before, removed: p - before, inserted: "\\@" + name[1] + c, caret: p + 1 + c.length })
        }
        var typed = Markup.typed(t, p, c)
        if (!apply(typed)) return false
        if (typed.code) open()
        return true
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
        var p = ground.mapFromItem(view, x, y)
        return p.x >= 0 && p.y >= 0 && p.x <= ground.width && p.y <= ground.height
    }
    function posAt(x, y) { var p = ground.mapFromItem(view, x, y); return ground.positionAt(p.x, p.y) }
    function spotOf(pos, item) {
        var r = ground.positionToRectangle(isFigure ? 0 : pos)
        return ground.mapToItem(item, r.x, r.y)
    }
    function reveal(pos) { if (isFigure) view.revealRect(leafRoot, Qt.rect(0, 0, 1, height)); else view.revealRect(ground, ground.positionToRectangle(pos)) }
    // Lines as they are wrapped; columns are the view's.
    function columnOf(pos) { return ground.mapToItem(view, ground.positionToRectangle(pos).x, 0).x }
    function lineBeside(pos, column, down) {
        if (faceOnly) return typstFace.lineBeside(pos, typstFace.mapFromItem(view, column, 0).x, down)
        var r = ground.positionToRectangle(pos)
        return ground.positionAt(ground.mapFromItem(view, column, 0).x, down ? r.y + r.height * 1.5 : r.y - r.height * 0.5)
    }
    function lineAt(column, last) {
        var r = ground.positionToRectangle(edgeOf(last))
        return ground.positionAt(ground.mapFromItem(view, column, 0).x, r.y + r.height / 2)
    }
    function lineEdge(pos, end) {
        var r = ground.positionToRectangle(pos), cell = faceOnly ? Markup.cellAt(textNow, pos, pos) : null
        if (cell && !cell.code) return Math.max(cell.from, Math.min(cell.to, ground.positionAt(end ? r.x + 1e5 : r.x - 1e5, r.y + r.height / 2)))
        // The end of the last line is behind what is not drawn: a space, or letters that are on their way.
        var low = end && faceOnly ? typstFace.lines[typstFace.lines.length - 1] : null
        if (low && r.y > low.y - 4) return typstFace.last
        // A full stop may hang over the end.
        var to = ground.positionAt(end ? ground.width + 50 : 0, r.y + r.height / 2), box = faceOnly && !end ? Markup.lineMark(textNow, to) : null
        return box && box.box && to < box.to && pos > to ? Math.min(pos, box.to) : to
    }
    // As if it were pressed here.
    function press(event) { return inPlace && keyInPlace(event) || emacs(event) }
    // Carries out what `event` asks for; false when it is no Emacs key.
    function emacs(event) {
        if (Emacs.isModifier(event.key)) return false
        // A number after all, and no code.
        var was = sign
        sign = -1
        if (was >= 0 && opened && /^[\d.,;:!?)]$/.test(event.text) && blockEditor.cursorPosition === was + 1 && plainText()[was] === "#") {
            edit({ pos: was, removed: 1, inserted: "\\#" + event.text, caret: was + 3 })
            opened = false
            return true
        }
        var cmd = Emacs.command(event.key, event.modifiers, view.emacsPrefix)
        view.emacsPrefix = false
        if (view.whole.command(cmd)) return true
        var ed = blockEditor, bare = (event.modifiers & ~Qt.KeypadModifier) === 0
        // It came with the name that was offered.
        if (isSource && bare && event.text === "(" && view.hints.opened === object + ":" + ed.selectionStart + ":" + ed.selectionEnd) { view.hints.opened = ""; return true }
        // One there is already, and no more to be closed.
        if (isSource && bare && event.text === ")" && ed.selectionStart === ed.selectionEnd && plainText()[ed.cursorPosition] === ")"
                && plainText().split("(").length <= plainText().split(")").length) { ed.cursorPosition++; return true }
        // Code has its "#" already.
        if (typeset && bare && event.text === "#" && ed.cursorPosition === 1 && plainText().trim() === "#") return true
        // The fence that ends lines of code is there already: to write it is to be done with them.
        if (isSource && bare && event.text === "`" && ed.selectionStart === ed.selectionEnd) {
            var s = plainText(), c = ed.cursorPosition
            if (s.trim() === "``" && c === s.length) return edit({ pos: c, removed: 0, inserted: "`\n```", caret: c + 1 })
            if (/\n``$/.test(s.substring(0, c)) && /^\s*\n```\s*$/.test(s.substring(c)) && /^```/.test(s)) {
                view.hub.together(function() {
                    edit({ pos: c - 3, removed: s.length - c + 3, inserted: "\n```" })
                    view.splitBlock(object, plainText().length)
                }, true)
                return true
            }
        }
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
            view.kill(t.substring(from, to), before, faceOnly)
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
                else if (!view.landOnLeaf(here + (dn ? 1 : -1), !dn)) { if (dn) goBelow(); else if (here === 0) view.titleField.forceActiveFocus() }
            } else {
                q = ed.positionAt(ed.mapFromItem(view, view.emacsX, 0).x, dn ? r.y + r.height * 1.5 : r.y - r.height * 0.5)
                moveTo(q)
            }
            break
        case "lineStart": moveTo(Emacs.seenStart(ed, t, p)); break
        case "lineEnd": moveTo(Emacs.seenEnd(ed, t, p)); break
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
            if (prev !== "vertical") view.emacsX = ground.mapToItem(view, ground.positionToRectangle(p).x, 0).x
            last = "vertical"; marking = false
            view.pageBy(cmd === "pageDown" ? 1 : -1)
            break
        case "recenter": view.centre(ground); break
        case "spell": view.spelling.askHere(leafRoot); break
        case "prefix": view.emacsPrefix = true; break
        case "mark": mark = p; marking = true; stepping = true; ed.deselect(); stepping = false; break
        case "cancel": marking = false; stepping = true; ed.cursorPosition = p; ed.deselect(); stepping = false; break
        case "exchange":
            if (mark < 0) break
            q = Math.min(mark, t.length); mark = p; marking = true
            moveTo(q)
            break
        case "markBlock":  // the page, but for code, which is read as a file of its own
            if ((!isSource || faceOnly) && view.flatLeaves.length > 1) { view.picked.all(); break }
            mark = t.length; marking = true; moveTo(0); break
        case "copyRegion": if (a !== b) { var kept = faceOnly ? Markup.along(t, a, b) : { from: a, text: t.substring(a, b) }; q = kept.from; view.kill(kept.text, false, faceOnly, function(from, to) { return leafRoot.says(q + from, q + to) }); marking = false; stepping = true; ed.cursorPosition = p; ed.deselect(); stepping = false } break
        case "killRegion": killed(a, b); break
        case "killWord": killed(p, Emacs.wordRight(t, p)); break
        case "killWordBack": killed(Emacs.wordLeft(t, p), p, true); break
        case "killLine":
            if (p < t.length) { killed(p, Emacs.killLineEnd(ed, t, p)); break }
            // The end of a block: the next one comes up, as a line would.
            q = textBelow()
            if (q === "") break
            view.kill("\n\n", false)
            last = "kill"
            view.yanked = { obj: object, pos: p, len: 0 }
            view.joinBlock(q)
            break
        case "delete":
            if (a !== b) edit({ pos: a, removed: b - a, inserted: "" })
            else if (p < t.length) edit({ pos: p, removed: Emacs.right(t, p) - p, inserted: "" })
            else if ((q = textBelow()) !== "") view.joinBlock(q)
            break
        case "yank":
            q = view.fromClipboard(faceOnly)
            var own = q === view.kills[0]
            if (q !== "" && !own) { view.kills.unshift(q); if (view.kills.length > 60) view.kills.pop() }
            view.killAt = 0
            if (faceOnly && (!own || q.indexOf("\n") >= 0)) { if (own) pasteText(q, true); else paste(q) }
            else if (q === "" || (q.indexOf("\n") >= 0 && !isCodePanel)) {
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
        case "transpose": edit(faceOnly ? Markup.transpose(t, p) : Emacs.transpose(t, p)); break
        case "upper": case "lower": case "capital": edit(faceOnly ? Markup.recase(t, p, cmd) : Emacs.recase(t, p, cmd)); break
        case "openLine":
            if (faceOnly) { enterInPlace(false); view.caretBlock().moveInPlace("left", false) }
            else edit({ pos: p, removed: 0, inserted: "\n", caret: p }); break
        case "newline":
            if (faceOnly) enterInPlace(false)
            else if (isCodePanel) edit(isCode ? Emacs.newline(t, a, b, lang) : { pos: a, removed: b - a, inserted: "\n" })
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
                var hit = view.maps.mathCache[view.mathKey(sp.text, false)]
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
                 // What is typed behind hidden signs would be as they are.
                 hideDim: isHeading && authText.length > headingLevel + 1 && !(blockEditor.activeFocus && blockEditor.cursorPosition <= headingLevel),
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
        auth = node ? view.maps.blockAuthority[node.obj] : undefined
        if (!node)
            return
        view.maps.leafRegistry[node.obj] = leafRoot
        made = view.typst.made[node.obj]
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
        if (node && view.maps.leafRegistry[node.obj] === leafRoot)
            view.maps.leafRegistry[node.obj] = undefined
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
        if (isTableBlock && tableBlock) { tableBlock.go(caret > 0 ? tableBlock.nRows - 1 : 0, 0); return }
        blockEditor.forceActiveFocus()
        var at = Math.max(0, Math.min(caret, blockEditor.length))
        blockEditor.cursorPosition = inPlace && (caret === 0 || caret === 1e9 || !!face && !typstFace.change) ? typstFace.settle(at, caret === 0 ? 1 : -1) : at
        // Text the caret belongs in may still be on its way; the end
        // (1e9) is wherever it is now.
        pendingCaret = caret > blockEditor.length && caret < 1e9 ? caret : -1
    }

    property var tableBlock: null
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
        if (view.undoing > 0) atEnd = false
        if (old === t) {
            renderAuth(false)
            shadow = t
            view.took(object, authHubRev)
            return
        }
        function moved(p) { return KbText.moved(old, t, p) }
        var was = blockEditor.cursorPosition, base = view.maps.tookRev[object] || 0
        var a = moved(blockEditor.selectionStart)
        var b = moved(blockEditor.selectionEnd)
        var backwards = blockEditor.cursorPosition === blockEditor.selectionStart
        var c = moved(blockEditor.cursorPosition)
        mark = mark < 0 ? -1 : moved(mark)
        view.picked.shift(object, moved)
        if (view.slashMenu.visible && view.slashMenu.target === leafRoot)
            view.slashMenu.startPos = moved(view.slashMenu.startPos)
        if (view.cellMenu.visible && view.cellMenu.leaf === leafRoot) view.cellMenu.at = moved(view.cellMenu.at)
        // Someone else wrote here: a short ink mark in the gutter.
        if (seeded && view.undoing === 0 && Date.now() - view.pageOpenedAt > 1500)
            inkBar.flash(view.inkFor(origin))
        renderAuth(true)
        if (view.filling === object) {
            view.filling = ""
            pendingCaret = t.length
            // One goes on below a picture.
            if (Markup.picture(t)) Qt.callLater(function() { if (blockEditor.activeFocus && view.mayEdit()) view.openBlock(object) })
        }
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
        // What is before the caret is not what it was: some may be in another block now.
        if (view.undoing > 0 || auth && auth.forced) return
        var grew = t.length - old.length, alone = blockEditor.activeFocus && a === b
        // Or what came may be before it as well as behind it, for all the text tells.
        var twin = grew > 0 && was > 0 && t[was - 1] === t[was + grew - 1] && t.startsWith(old.substring(0, was)) && t.endsWith(old.substring(was))
        if (alone && (twin || !t.startsWith(old.substring(0, was)))) {
            view.stray(object, base, was)
            view.strayed.twin = twin
            view.strayedTo()
        }
        if (typeset && !view.pageReadOnly) {
            if (stood) standIn(true)
            // (More may come before it is seen to.)
            torn = { old: torn ? torn.old : old, within: torn && torn.within || alone && Markup.inTable(old, was) }
            Qt.callLater(mendTable)
        }
    }

    // drop-edge indicator lines (driven by view.hoverDrop)
    readonly property bool dropHovered:
        view.hoverDrop && view.hoverDrop.kind === "leaf"
        && view.hoverDrop.origin === origin
    Rectangle {
        visible: leafRoot.dropHovered && view.hoverDrop.edge === "top"
        anchors.top: parent.top; anchors.topMargin: -5; width: parent.width; height: 2; color: view.th.green
    }
    Rectangle {
        visible: leafRoot.dropHovered && view.hoverDrop.edge === "bottom"
        // In the gap below it, which on a page of Typst is its own.
        anchors.bottom: parent.bottom; anchors.bottomMargin: leafRoot.typeset && leafRoot.shows && view.leafIndex(leafRoot.object) < view.flatLeaves.length - 1 ? 5 : -5
        width: parent.width; height: 2; color: view.th.green
    }
    Rectangle {
        visible: leafRoot.dropHovered && view.hoverDrop.edge === "left"
        anchors.left: parent.left; height: parent.height; width: 2; color: view.th.green
    }
    Rectangle {
        visible: leafRoot.dropHovered && view.hoverDrop.edge === "right"
        anchors.right: parent.right; height: parent.height; width: 2; color: view.th.green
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
        opacity: leafRoot.hidden ? 0 : 1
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
                // Beside the lines of the page, or the source.
                readonly property var ends: typstFace.visible && typstFace.lines.length > 0 ? [typstFace.lines[0], typstFace.lines[typstFace.lines.length - 1]] : null
                x: -6; y: leafRoot.topGap + (ends ? ends[0].y : 2)
                width: 3; radius: 1.5
                height: Math.max(8, ends ? ends[1].y + ends[1].h - ends[0].y : leafCol.height - 4)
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
                objectName: "handle"
                visible: !view.pageReadOnly && !leafRoot.hidden
                text: "⠿"
                parent: leafRoot
                x: leafRoot.paired ? -15 : -20  // in the frame, if there is one, not on its line
                width: 16
                height: 20
                y: leafRoot.lineOnPage ? leafRoot.topGap + leafRoot.byLine
                   : leafRoot.topGap + Math.max(0, (leafRoot.firstLineH - height) / 2) + (leafRoot.isCodePanel ? 10 : 0)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                color: handleArea.containsMouse || view.dragOrigin === leafRoot.origin
                       ? view.th.dim : view.th.handle
                opacity: leafRoot.under || view.dragOrigin === leafRoot.origin ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 120 } }
                font.pixelSize: 12
                MouseArea {
                    id: handleArea
                    anchors.fill: parent
                    // Unseen, it is in the way of what is beside the block before it.
                    enabled: leafRoot.under || view.dragOrigin === leafRoot.origin
                    hoverEnabled: enabled
                    cursorShape: Qt.OpenHandCursor
                    preventStealing: true
                    function track(mouse) {
                        var p = handleArea.mapToItem(view, mouse.x, mouse.y)
                        view.dragGhost.x = p.x
                        view.dragGhost.y = p.y
                        return p
                    }
                    onPressed: function(mouse) {
                        view.dragFrom = track(mouse).x
                        view.dragged = view.picked.active ? view.picked.parts().map(function(p) { return p.leaf.origin }) : []
                        if (view.dragged.indexOf(leafRoot.origin) < 0) view.dragged = []
                        view.dragOrigin = leafRoot.origin
                    }
                    onPositionChanged: function(mouse) {
                        if (!pressed || view.dragOrigin === "")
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
                                : leafRoot.isSource ? (leafRoot.faceOnly ? typstFace.height : blockEditor.y + blockEditor.height + 10) + wrong.height
                                : Math.max(blockEditor.implicitHeight,
                                           eqFace.visible ? eqFace.height + 6 : 0)
                                  + (leafRoot.isCodePanel ? (leafRoot.isEquation ? 8 : 20) : 0)

                Rectangle {
                    objectName: "pair"
                    visible: leafRoot.paired
                    x: -14; y: -8
                    width: parent.width + 28; height: parent.height + 8
                    color: "transparent"
                    border.color: view.th.border
                    radius: 10
                }
                // Code sits on a soft card; an equation is bare until
                // you reach for it. Under what came of it, it is the lower part of their frame.
                Rectangle {
                    x: leafRoot.paired ? -13 : 0
                    width: parent.width - 2 * x
                    topLeftRadius: leafRoot.paired ? 0 : radius; topRightRadius: topLeftRadius
                    y: leafRoot.isSource ? blockEditor.y - 10 : 0
                    height: leafRoot.paired ? parent.height - y - 1 : leafRoot.isSource ? blockEditor.height + 20 : parent.height
                    visible: leafRoot.isCodePanel && !leafRoot.faceOnly
                    color: view.th.card
                    radius: 8
                    opacity: !leafRoot.isEquation || leafRoot.under || blockEditor.activeFocus ? 1 : 0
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
                        Found { th: view.th; z: -1 }
                    }
                    Repeater {
                        model: leafRoot.faceOnly ? [] : leafRoot.misspeltRects
                        Misspelt { light: view.light }
                    }
                    // With its first letter where those of the page start.
                    x: leafRoot.paired ? -14 : 0
                    width: parent.width - 2 * x
                    height: leafRoot.hidden || leafRoot.faceOnly ? 0 : implicitHeight
                    clip: leafRoot.hidden || leafRoot.faceOnly
                    // Centred on its panel: the panel adds the same
                    // inset above as below.
                    // Source is under what it makes, which stays where it is.
                    y: leafRoot.isCodePanel ? (leafRoot.isEquation ? 4 : 10) + (leafRoot.paired ? typstFace.height + 10 : 0) : 0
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
                    // Code keeps clear of the language chip in the corner, or of its buttons.
                    rightPadding: leafRoot.isSource ? (sideButtons.inside ? 32 : 14) : leafRoot.isCode ? 64
                                : leafRoot.isCodePanel ? 14 : 0
                    topPadding: 3; bottomPadding: 3
                    // The editor is the block's ONE face: marks are
                    // styled in-place by SpanHighlighter, so nothing
                    // swaps (or reflows) on focus/blur. Only the
                    // display-equation face still replaces it.
                    opacity: eqFace.visible || leafRoot.faceOnly ? 0 : 1
                    placeholderText: view.pageReadOnly ? "" : leafRoot.isEquation ? "an equation" : leafRoot.isSource ? "Typst" : leafRoot.isCode ? "" : view.oneLeaf ? view.blankLine(view.currentPage)
                                     : (activeFocus ? "type / for blocks" : "")
                    placeholderTextColor: view.th.dimmer

                    onActiveFocusChanged: if (activeFocus) {
                        leafRoot.settle()
                        view.replyFocusTag = ""
                        view.caretIn = leafRoot
                        leafRoot.atEnd = cursorPosition === length
                        leafRoot.keepPlace()
                        if (leafRoot.isImageBlock) {  // a click or a peer's edit put us here
                            Qt.callLater(leafRoot.focusAt, 0)  // not mid focus change
                            return
                        }
                        view.queueAnnounce(leafRoot.origin, cursorPosition, leafRoot.object)
                        view.revealCaret(leafRoot.ground)
                    } else view.hints.leave(leafRoot)
                    onCursorPositionChanged: if (activeFocus) {
                        leafRoot.keepPlace()
                        if (!leafRoot.applyingRemote) {
                            // (Or all there was to see of it, as the last letters are still being drawn.)
                            leafRoot.atEnd = cursorPosition === length || leafRoot.faceOnly && cursorPosition === typstFace.edge(true)
                            leafRoot.pendingCaret = -1  // moved on by hand
                            if (!leafRoot.stepping) leafRoot.marking = false
                            leafRoot.standIn(false)
                        }
                        view.queueAnnounce(leafRoot.origin, cursorPosition, leafRoot.object)
                        view.revealCaret(leafRoot.ground)
                        view.hints.moved(leafRoot)
                    }

                    onTextChanged: {
                        leafRoot.textRev++
                        if (leafRoot.isSource) leafRoot.textNow = leafRoot.plainText()
                        if (leafRoot.applyingRemote || !leafRoot.editorReady || !view.session.ready)
                            return
                        leafRoot.pendingCaret = -1
                        if (view.echoAt === 0) view.echoAt = Date.now()
                        var newText = leafRoot.plainText()
                        if (newText === leafRoot.shadow)
                            return
                        var oldText = leafRoot.shadow
                        var dd = KbText.diff(oldText, newText, cursorPosition)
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
                        if (leafRoot.isSource) Qt.callLater(view.hints.look, leafRoot)
                        if (leafRoot.isSource && !leafRoot.inPlace) return
                        var text = leafRoot.plainText()
                        if (leafRoot.inPlace && Markup.formulaAt(text, cursorPosition, cursorPosition)) return
                        if (!view.slashMenu.visible) {
                            // "/" opens the menu anywhere at a word
                            // start — not just in an empty block; and so
                            // does "@", with what there is to refer to.
                            var cp = cursorPosition, mark = text[cp - 1]
                            if (cp > 0 && (mark === "/" || mark === "@" && leafRoot.inPlace)
                                    && (cp === 1 || " \n(~\u00a0".indexOf(text[cp - 2]) >= 0))
                                view.slashMenu.openFor(leafRoot, blockEditor, cp - 1, mark)
                            return
                        }
                        if (view.slashMenu.target !== leafRoot
                                || view.slashMenu.startPos >= text.length
                                || text[view.slashMenu.startPos] !== view.slashMenu.mark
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
                        if (view.slashMenu.visible && view.slashMenu.none) view.slashMenu.close()
                        if (view.slashMenu.visible && view.slashMenu.target === leafRoot) {
                            // A name that is all there needs nothing more: it is a new line.
                            if (view.slashMenu.named) view.slashMenu.close()
                            else {
                                event.accepted = true
                                view.slashMenu.runActive()
                                return
                            }
                        }
                        if (view.hints.takes(leafRoot, event)) { event.accepted = true; return }
                        // Out of code, all of which stays, to a paragraph below.
                        if (leafRoot.isSource && (event.modifiers & Qt.ControlModifier) && view.mayEdit()
                                && (!leafRoot.inPlace || Markup.fencedAt(leafRoot.plainText(), cursorPosition))) {
                            event.accepted = true
                            view.hub.together(function() { leafRoot.mend(); view.splitBlock(leafRoot.object, length) }, true)
                            return
                        }
                        // And out of a table.
                        if (leafRoot.inPlace && (event.modifiers & Qt.ControlModifier) && view.mayEdit() && leafRoot.stood) {
                            event.accepted = true
                            if (view.leafIndex(leafRoot.object) + 1 < view.flatLeaves.length && Markup.endsAlone(leafRoot.plainText())) view.openBlock(leafRoot.object)
                            else view.splitBlock(leafRoot.object, length)
                            return
                        }
                        // Some code in a paragraph is done with it.
                        if (leafRoot.typeset && leafRoot.opened && event.modifiers === 0 && cursorPosition === length
                                && selectionStart === selectionEnd && Markup.isSaid(leafRoot.plainText())) leafRoot.opened = false
                        if (leafRoot.inPlace) {
                            event.accepted = true
                            leafRoot.enterInPlace((event.modifiers & Qt.ShiftModifier) !== 0)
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
                            // In Typst, one more on an empty last line begins the next block.
                            if (leafRoot.isSource && cursorPosition === length && length > 0
                                    && /\n$/.test(leafRoot.plainText()) && selectionStart === selectionEnd)
                                view.hub.together(function() {
                                    leafRoot.edit({ pos: length - 1, removed: 1, inserted: "" })
                                    leafRoot.mend()
                                    view.splitBlock(leafRoot.object, length)
                                }, true)
                            else if (event.accepted)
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
                        if (view.waits(event)) {
                            event.accepted = true
                            return
                        }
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
                        if (view.slashMenu.visible && view.slashMenu.none && event.key !== Qt.Key_Escape && event.text < " ") view.slashMenu.close()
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
                        if (view.hints.takes(leafRoot, event)) { event.accepted = true; return }
                        if (event.key === Qt.Key_Slash && event.modifiers === Qt.ControlModifier && codeButton.enabled) {
                            event.accepted = true
                            leafRoot.turnCode()
                            return
                        }
                        var among = view.typst.run.indexOf(leafRoot.object) >= 0  // those a thread was opened to
                        if (event.key === Qt.Key_Escape && (leafRoot.opened || among)) {
                            event.accepted = true
                            if (among) view.typst.run = []
                            leafRoot.shut()
                            return
                        }
                        // Of what is chosen first, then of the page.
                        if (event.key === Qt.Key_Escape && selectionStart !== selectionEnd) {
                            event.accepted = true
                            leafRoot.marking = false
                            leafRoot.moveTo(cursorPosition)
                            return
                        }
                        if (event.key === Qt.Key_Escape && leafRoot.formula) {
                            event.accepted = true
                            leafRoot.moveTo(leafRoot.formula.to)
                            return
                        }
                        if (leafRoot.inPlace && leafRoot.keyInPlace(event)) {
                            event.accepted = true
                            return
                        }
                        // In a box of code, to the top or the foot of it.
                        if (view.mac && !leafRoot.inPlace && (leafRoot.isCodePanel || leafRoot.opened) && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)
                                && (event.modifiers & ~(Qt.ShiftModifier | Qt.KeypadModifier)) === Qt.ControlModifier) {
                            event.accepted = true
                            var edge = event.key === Qt.Key_Up ? 0 : length
                            if (event.modifiers & Qt.ShiftModifier) moveCursorSelection(edge); else cursorPosition = edge
                            return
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
                            event.accepted = view.focusNeighbor(leafRoot.object, +1, 0) || leafRoot.goBelow()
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
                            leafRoot.comment()
                        }
                    }
                }

                // What came of a block of Typst, and is written on.
                Face {
                    id: typstFace
                    view: leafRoot.view
                    visible: leafRoot.isSource
                    width: parent.width
                    height: leafRoot.result.picture ? (picture ? tall : leafRoot.result.height) : leafRoot.awaited ? awaitedText.height : leafRoot.faceOnly && !leafRoot.hidden ? lineHeight : 0
                    coming: leafRoot.result.picture
                    comingHeight: leafRoot.result.height
                    old: !!leafRoot.made && leafRoot.made.old && (!leafRoot.written || leafRoot.made.mistakes.length > 0 && !leafRoot.busy)
                    text: leafRoot.textNow
                    noted: leafRoot.noted
                    found: leafRoot.matchRects
                    misspelt: leafRoot.misspeltRects
                    live: leafRoot.faceOnly
                    active: blockEditor.activeFocus
                    rests: view.whole.two && !view.active && blockEditor.focus && view.caretIn === leafRoot
                    cursor: blockEditor.cursorPosition
                    formula: leafRoot.formula
                    from: leafRoot.faceOnly && (active || leafRoot.chosen) ? blockEditor.selectionStart : 0
                    to: leafRoot.faceOnly && (active || leafRoot.chosen) ? blockEditor.selectionEnd : 0
                    words: leafRoot.awaited && leafRoot.written ? awaitedText : null
                    TextEdit {
                        id: awaitedText
                        textFormat: TextEdit.PlainText
                        visible: leafRoot.awaited
                        enabled: false
                        width: parent.width
                        wrapMode: TextEdit.Wrap
                        bottomPadding: 9
                        text: !visible ? "" : Markup.said(leafRoot.written ? leafRoot.textNow : leafRoot.authText).text.replace(/\uFFFC/g, "\u2026")
                        color: view.th.dim
                        font.family: view.typst.words
                        font.pixelSize: 16
                    }
                    Label {
                        textFormat: Text.PlainText
                        visible: leafRoot.faceOnly && blockEditor.activeFocus && !view.pageReadOnly && leafRoot.textNow === ""
                        // On the line of the caret, and clear of it.
                        x: 3; y: typstFace.cursorRectangle.y + (typstFace.cursorRectangle.height - height) / 2
                        text: view.oneLeaf ? view.blankLine(view.currentPage) : "type / for blocks"
                        color: view.th.dimmer
                        font.family: view.typst.words
                        font.pixelSize: 16
                    }
                    MouseArea {
                        anchors.fill: parent
                        // A little to each side, where the ends of lines are.
                        anchors.leftMargin: -6; anchors.rightMargin: -6
                        enabled: leafRoot.faceOnly
                        preventStealing: true
                        hoverEnabled: true
                        property var over: containsMouse ? typstFace.thingAt(mouseX - 6, mouseY) : null
                        // Another page is a click away; an address outside, one with Cmd held.
                        readonly property string link: containsMouse ? typstFace.linkAt(mouseX - 6, mouseY) : ""
                        // So is what is referred to, where one writes.
                        readonly property bool named: link.indexOf("y:") === 0 && !view.pageReadOnly && Markup.refAt(leafRoot.textNow, typstFace.positionAt(mouseX - 6, mouseY))
                        readonly property bool page: /^(nool|y):/.test(link) && !named
                        cursorShape: over && !typstFace.isFormula(over) || page ? Qt.PointingHandCursor : Qt.IBeamCursor
                        ToolTip.visible: link !== "" && !page && !pressed
                        ToolTip.delay: 500
                        ToolTip.text: (Qt.platform.os === "osx" ? "⌘" : "Ctrl") + "-click to " + (named ? "go there" : "copy " + link)
                        property int anchor: 0
                        property double last: 0
                        property int presses: 0
                        property var formula: null  // pressed, and not dragged from
                        // A picture that has the block to itself is moved by itself.
                        property var grabbed: null  // where it was pressed
                        readonly property bool dragging: pressed && grabbed !== null && view.dragOrigin === leafRoot.origin
                        function track(mouse) {
                            var p = mapToItem(view, mouse.x, mouse.y)
                            view.dragGhost.x = p.x
                            view.dragGhost.y = p.y
                            return p
                        }
                        onReleased: function(mouse) {
                            if (dragging) { var p = track(mouse); view.finishBlockDrag(p.x, p.y) }
                            grabbed = null
                        }
                        onCanceled: {
                            if (dragging) { view.dragOrigin = ""; view.hoverDrop = null }
                            grabbed = null
                        }
                        onPressed: function(mouse) {
                            formula = null
                            grabbed = null
                            var x = mouse.x - 6, pos = typstFace.positionAt(x, mouse.y), was = leafRoot.selectionAnchor()
                            var to = typstFace.linkAt(x, mouse.y), cmd = (mouse.modifiers & Qt.ControlModifier) !== 0
                            if (to !== "" && (cmd || /^(nool|y):/.test(to) && (view.pageReadOnly || to[0] !== "y" || !Markup.refAt(leafRoot.textNow, pos)))) {
                                mouse.accepted = false
                                leafRoot.follow(to, (mouse.modifiers & Qt.ShiftModifier) !== 0)
                                return
                            }
                            var tick = view.pageReadOnly ? null : Markup.ticked(leafRoot.textNow, pos)
                            if (tick) { mouse.accepted = false; leafRoot.edit(tick); return }
                            var near = typstFace.hint && Math.abs(typstFace.hint.x - x) + Math.abs(typstFace.hint.y - mouse.y) < 8
                            typstFace.hint = { x: x, y: mouse.y }
                            view.picked.column = -1
                            view.showThread("")
                            presses = near && Date.now() - last < Qt.styleHints.mouseDoubleClickInterval ? presses + 1 : 1
                            last = Date.now()
                            var focused = blockEditor.activeFocus, thing = typstFace.thingAt(x, mouse.y)
                            if (thing && typstFace.isFormula(thing)) { if (presses === 1) formula = thing; thing = null }
                            if (thing && !view.pageReadOnly && !(mouse.modifiers & Qt.ShiftModifier) && leafRoot.pictureSpan()) grabbed = { x: mouse.x, y: mouse.y }
                            blockEditor.forceActiveFocus()
                            leafRoot.marking = false
                            anchor = focused && (mouse.modifiers & Qt.ShiftModifier) ? was : pos
                            // What is wrong is there to be mended, not to be written over.
                            if (thing && presses === 1 && leafRoot.mistakes.length > 0 && !Markup.picture(leafRoot.textNow.substring(thing.from, thing.to))) {
                                leafRoot.open()
                                blockEditor.cursorPosition = thing.from
                            }
                            else if (presses === 2 && thing) leafRoot.open(thing.from, thing.to)
                            else if (thing && presses === 1 && !(mouse.modifiers & Qt.ShiftModifier)) leafRoot.pick(thing.from, thing.to)
                            else if (presses === 2) leafRoot.pick(Math.max(typstFace.first, Emacs.wordLeft(leafRoot.textNow, Math.min(leafRoot.textNow.length, pos + 1))), Emacs.wordRight(leafRoot.textNow, pos))
                            else if (presses === 3) {
                                var cell = Markup.cellAt(leafRoot.textNow, pos, pos)
                                if (cell && !cell.code) {
                                    var bold = Markup.inBold(leafRoot.textNow, cell.to) < cell.to ? 1 : 0
                                    leafRoot.pick(cell.from + bold, cell.to - bold)
                                }
                                else leafRoot.pick(typstFace.first, typstFace.last)
                            }
                            else leafRoot.pick(anchor, pos)
                        }
                        onPositionChanged: function(mouse) {
                            if (grabbed) {
                                if (view.dragOrigin === "" && Math.abs(mouse.x - grabbed.x) + Math.abs(mouse.y - grabbed.y) > 8 && presses === 1) {
                                    view.dragFrom = track(mouse).x
                                    view.dragged = []
                                    view.dragOrigin = leafRoot.origin
                                }
                                if (dragging) { var p = track(mouse); view.updateBlockDragHover(p.x, p.y) }
                                return
                            }
                            if (!pressed || presses > 1 || view.picked.active) return
                            var pos = typstFace.positionAt(mouse.x - 6, mouse.y)
                            if (pos !== anchor) { formula = null; leafRoot.pick(anchor, pos) }
                        }
                        // A click on a formula is to write in it; on words that are commented on, to read that too.
                        onClicked: {
                            if (blockEditor.selectionStart !== blockEditor.selectionEnd) return
                            view.showThread(leafRoot.threadAt(anchor))
                            if (formula) leafRoot.intoFormula(formula)
                        }
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.RightButton
                    onPressed: function(mouse) {
                        var at = mapToItem(leafRoot.ground, mouse.x, mouse.y)
                        var pos = leafRoot.ground.positionAt(at.x, at.y)
                        var cell = leafRoot.faceOnly && !view.pageReadOnly && typstFace.cellAt(at.x, at.y) ? function() { view.cellMenu.openFor(leafRoot, pos, leafRoot.ground, at.x, at.y) } : null
                        if (view.spelling.askAt(leafRoot, pos, cell)) return
                        if (cell) cell()
                        else mouse.accepted = false
                    }
                }
                Column {
                    id: wrong
                    y: leafRoot.faceOnly ? typstFace.height : blockEditor.y + blockEditor.height + 10
                    width: parent.width
                    // Over the source; in the margin, or without one under the picture, for the document.
                    visible: leafRoot.isSource && !leafRoot.hidden
                             && (!leafRoot.faceOnly || !view.typst.roomy && view.typst.tells(leafRoot) !== null)
                    height: visible ? implicitHeight : 0
                    topPadding: leafRoot.paired ? 0 : children.length > 1 ? 6 : 0
                    bottomPadding: children.length > 1 ? 10 : 0
                    Repeater {
                        model: leafRoot.told
                        Label {
                            required property var modelData
                            textFormat: Text.PlainText
                            x: leafRoot.paired ? 0 : 14; width: wrong.width - 2 * x
                            text: leafRoot.placeOf(modelData)
                                  + [modelData.what].concat(modelData.hints || []).join("\n")
                            wrapMode: Text.Wrap
                            color: view.th.amber; font.family: view.proseFont; font.pixelSize: 13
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
                         view.maps.mathCache[view.mathKey(leafRoot.eqTex, true)])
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
                             view.maps.mathCache[view.mathKey(modelData.tex, false)])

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
                                           view.readPage(parent.modelData.target)
                        }
                    }
                }

                // Remote carets: where each live peer is editing. The name
                // pops up when they move, then gets out of the way.
                Repeater {
                    id: others
                    readonly property var here: view.presence.filter(function(p) {
                        return p.block === leafRoot.origin
                               && p.page === view.currentPage
                    })
                    model: here.length
                    delegate: Parts.RemoteCaret {
                        required property int index
                        view: leafRoot.view
                        peer: others.here[index] || null
                        text: (leafRoot.textRev, leafRoot.plainText())
                        editor: leafRoot.ground
                        rev: (typstFace.lines, leafRoot.textRev + leafRoot.renderRev)
                    }
                }

                // Over what is chosen: its marks, or the size of a picture.
                Rectangle {
                    id: selBar
                    objectName: "selBar"
                    readonly property bool chosen: blockEditor.selectionStart !== blockEditor.selectionEnd
                    // Not over code: that has no looks.
                    readonly property bool words: chosen && (!leafRoot.typeset || leafRoot.faceOnly || Markup.said(leafRoot.textNow).at.some(function(p) { return p >= blockEditor.selectionStart && p < blockEditor.selectionEnd }))
                    visible: blockEditor.activeFocus && words && !leafRoot.chosenCode && view.hints.stops.length === 0
                             && (!!leafRoot.chosenPicture || leafRoot.given !== blockEditor.selectionStart + ":" + blockEditor.selectionEnd)
                    readonly property var anchorRect:
                        (blockEditor.selectionStart,
                         typstFace.lines,
                         leafRoot.ground.positionToRectangle(blockEditor.selectionStart))
                    // On the picture, where it stays as that changes its size; else over the line, or
                    // under what is chosen when it is the first there is to see.
                    readonly property var on: leafRoot.chosenPicture ? typstFace.things.filter(function(t) { return t.from === blockEditor.selectionStart })[0] || null : null
                    readonly property bool low: visible && !on && (view.docScroll.contentItem.contentY, mapToItem(view.docScroll, 0, 0).y - y + leafRoot.ground.y + anchorRect.y) < implicitHeight + 8
                    readonly property var lastRect: (typstFace.lines, leafRoot.ground.positionToRectangle(blockEditor.selectionEnd))
                    x: Math.max(0, Math.min(on ? on.x + (on.w - implicitWidth) / 2 : anchorRect.x, parent.width - implicitWidth))
                    y: leafRoot.ground.y + (on ? on.y + 8 : low ? lastRect.y + lastRect.height + 6 : anchorRect.y - implicitHeight - 4)
                    z: 10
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
                        readonly property string cmd: view.mac ? "⌘" : "Ctrl+"
                        anchors.centerIn: parent
                        spacing: 2
                        Repeater {
                            model: leafRoot.chosenPicture ? [
                                { t: "S", kind: "35%", tip: "small" }, { t: "M", kind: "60%", tip: "middling" }, { t: "L", kind: "100%", tip: "as wide as the page" },
                            ].concat(leafRoot.chosenPicture.caption ? [] : [{ t: "caption", kind: "caption", wide: 62 }]) : [
                                { t: "B",  kind: "bold", tip: "bold (" + selRow.cmd + "B)" },
                                { t: "I",  kind: "italic", tip: "italic (" + selRow.cmd + "I)" },
                                { t: "</>", kind: "code", tip: "as code (" + selRow.cmd + "E)" },
                                { t: "∑",  kind: "math", tip: "as a formula" },
                            ].concat(leafRoot.typeset ? [{ t: "link", kind: "link", wide: 38, tip: "to a page, or the address that was copied" }] : [])
                            delegate: Rectangle {
                                required property var modelData
                                width: modelData.wide || 28; height: 26; radius: 6
                                // What it is already: a picture of that size, words that are bold.
                                readonly property bool on: leafRoot.chosenPicture ? leafRoot.chosenPicture.width === modelData.kind
                                    : leafRoot.typeset && blockEditor.selectionStart < blockEditor.selectionEnd && (modelData.kind === "bold" || modelData.kind === "italic")
                                      && (leafRoot.textNow, leafRoot.hasFormat(blockEditor.selectionStart, blockEditor.selectionEnd, modelData.kind))
                                color: on ? view.th.accentSoft : selBtnArea.containsMouse ? view.th.hover : "transparent"
                                Label {
                                    textFormat: Text.PlainText
                                    anchors.centerIn: parent
                                    text: parent.modelData.t
                                    color: parent.on ? view.th.accent : view.th.textMid
                                    font.family: parent.modelData.t === "</>" ? "Menlo" : view.proseFont
                                    font.pixelSize: parent.modelData.t === "</>" ? 11 : parent.modelData.wide ? 13 : 14
                                    font.bold: parent.modelData.t === "B"
                                    font.italic: parent.modelData.t === "I"
                                }
                                ToolTip.visible: selBtnArea.containsMouse && !!modelData.tip
                                ToolTip.delay: 600
                                ToolTip.text: modelData.tip || ""
                                MouseArea {
                                    id: selBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: {
                                        var k = parent.modelData.kind
                                        if (leafRoot.chosenPicture) leafRoot.shapePicture(k)
                                        else if (k === "link") leafRoot.linkChosen()
                                        else leafRoot.toggleMark(k)
                                    }
                                }
                            }
                        }
                    }
                }

                // Beside it, at its first line, one under the other: something to say of the block, and
                // its code. Between two blocks they have the gap to themselves.
                Column {
                    id: sideButtons
                    objectName: "sideButtons"
                    readonly property bool can: !leafRoot.hidden && (leafRoot.isSource ? leafRoot.textNow : (leafRoot.textRev, leafRoot.plainText())).trim() !== ""
                    readonly property bool of: can && (leafRoot.under || leafRoot.opened && !leafRoot.crowded || !view.pointed && blockEditor.activeFocus && selBar.chosen)
                    // Another is to the right of it.
                    readonly property bool followed: leafRoot.width < view.blocksHost.width - 1
                        && (leafRoot.under, leafRoot.mapToItem(view.blocksHost, leafRoot.width, 0).x) < view.blocksHost.width - 1
                    // The room there is, beside the frame if there is one. With too little they are in the
                    // corner of its code. The page's scroll bar has the last of it.
                    readonly property real edge: leafRoot.paired ? 14 : 0
                    readonly property real room: (followed ? 32 : view.typst.beyond - 10) - edge
                    readonly property bool inside: leafRoot.paired && room < 20
                    // A button keeps it from what it is in.
                    readonly property bool hovered: sideHover.hovered || commentButton.hovered || codeButton.hovered
                    HoverHandler { id: sideHover; enabled: sideButtons.of }
                    x: parent.width + edge + (inside ? -24 : (Math.min(room, 32) - 20) / 2)
                    y: inside ? blockEditor.y - 8
                        : leafRoot.lineOnPage ? leafRoot.byLine
                        : leafRoot.isSource && !leafRoot.faceOnly && !leafRoot.paired ? blockEditor.y - 5 : 2
                    z: 5
                    SideButton {
                        id: commentButton
                        objectName: "commentButton"
                        view: leafRoot.view
                        words: "comment"
                        of: sideButtons.of && !view.pageReadOnly
                        onAct: leafRoot.comment()
                    }
                    CodeButton {
                        id: codeButton
                        objectName: "codeButton"
                        view: leafRoot.view
                        leaf: leafRoot
                        enabled: leafRoot.typeset && sideButtons.can && (leafRoot.faceOnly || leafRoot.opened)
                        of: enabled && sideButtons.of
                    }
                }

                // Language selector chip on code panels.
                Rectangle {
                    visible: leafRoot.isCode && !leafRoot.isSource
                    opacity: leafRoot.under || blockEditor.activeFocus || view.langMenu.visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: 8
                    anchors.rightMargin: 10
                    implicitHeight: 18
                    implicitWidth: langLabel.implicitWidth + 12
                    radius: 4
                    z: 5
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
                        source: (view.imageCacheRev, view.maps.imageCache[payload] || "")
                        fillMode: Image.PreserveAspectFit
                        width: Math.min(implicitWidth, embedStrip.width - 8)
                        asynchronous: true
                        retainWhileLoading: true  // preview to original, no blank between
                        function ask() {
                            if (!view.session.ready)
                                return
                            if (!view.maps.imageCache[payload])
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
                                onClicked: view.readPage(payload) }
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
                TableBlock { view: leafRoot.view; leaf: leafRoot; Component.onCompleted: leafRoot.tableBlock = this; table: embedData; room: embedStrip.width }
            }
        }
    }
}
