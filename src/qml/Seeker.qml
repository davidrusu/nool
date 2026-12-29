import QtQuick
import QtQuick.Controls
import "Emacs.js" as Emacs
import "Markup.js" as Markup

// Finds words in the open page. Each key looks on from where it began, and all there are of them
// are lit. On the page of a Typst document it is what the page says that is looked through, and
// after the last of those, or when there are none, its source.
Rectangle {
    id: seeker
    property var view
    objectName: "seeker"
    property var from: null      // { i, pos }: where the caret was, and with C-Space
    property var mark: null      // { obj, pos }: what is chosen from
    property var chosen: null    // what it left chosen, or was copied: no words to make a link of
    property real scrolled: 0    // and how far down
    property var at: null        // the match shown: { i, pos, end, n }, the n-th
    property var texts: []       // of each block { said: { text, at }, source: the same of all of it }
    property var all: []         // the matches: { i, pos, end, k }, `k`: where in the text looked through
    property bool inSource: false
    property int inCode: 0       // how many more there are in the source
    property bool stays: false   // Return goes to the next match, and Esc stays there: it is not Emacs' search
    property string before: ""   // the last search
    readonly property bool missing: seekField.text !== "" && !at
    visible: false
    z: 5
    anchors.right: parent.right; anchors.top: parent.top
    anchors.rightMargin: 20; anchors.topMargin: 10
    width: 270; height: 34; radius: 9
    color: view.th.bg; border.color: view.th.border

    function leaf(i) { var n = view.flatLeaves[i]; return n ? view.maps.leafRegistry[n.obj] || null : null }
    function read() {
        texts = view.flatLeaves.map(function(n) {
            var l = view.maps.leafRegistry[n.obj], au = view.maps.blockAuthority[n.obj]
            var t = l && l.seeded ? l.plainText() : au ? au.text : n.text || ""
            var typeset = l ? l.typeset && (!l.opened || l === lit) : view.typst.document && !view.typst.code
            var source = { text: t, at: null }
            return { said: typeset ? Markup.said(t, false, l && l.faceOnly ? l.says : null) : source, source: source }
        })
    }
    // `stays`: with cmd+F.
    function ask(dir, stays) {
        seeker.stays = stays === true
        if (visible) { seekField.forceActiveFocus(); seekField.selectAll(); return }
        var p = view.picked, l = view.caretBlock()
        from = p.active ? { i: view.leafIndex(p.head.obj), pos: p.head.pos } : l ? { i: view.leafIndex(l.object), pos: l.caretPos() } : { i: 0, pos: 0 }
        mark = p.active && p.carry ? p.anchor : l && l.marking && l.mark >= 0 ? { obj: l.object, pos: l.mark } : null
        scrolled = view.docScroll.contentItem.contentY
        read()
        at = null
        visible = true
        seekField.dir = dir
        seekField.text = ""
        seekField.forceActiveFocus()
    }
    // A capital is one; but if there is none like it, any will do.
    function find() {
        var q = seekField.text, as = found(q, q === q.toLowerCase())
        return as.length > 0 || q === q.toLowerCase() ? as : found(q.toLowerCase(), true)
    }
    function found(q, fold) {
        var out = []
        if (q === "") return out
        texts.forEach(function(t, i) {
            var s = inSource ? t.source : t.said, low = fold ? s.text.toLowerCase() : s.text
            if (low.length !== s.text.length) low = s.text  // a letter whose small form is longer
            for (var k = low.indexOf(q); k >= 0; k = low.indexOf(q, k + q.length))
                out.push({ i: i, pos: s.at ? s.at[k] : k, end: s.at ? s.at[k + q.length - 1] + 1 : k + q.length })
        })
        return inSource ? out.filter(function(m) { return !saying[m.i + ":" + m.pos] }) : out
    }
    property var saying: ({})    // what was found on the page, by block and place
    // The first match from `begin` on, or back.
    function look(begin, dir) {
        inSource = false
        all = find()
        saying = {}
        all.forEach(function(m) { seeker.saying[m.i + ":" + m.pos] = true })
        inSource = true
        // (What the page says is in the source as well, and was found there.)
        var source = find()
        inCode = source.length
        if (all.length === 0) all = source; else inSource = false
        var n = -1
        function past(m) { return m.i !== begin.i ? m.i > begin.i : m.pos >= begin.pos }
        if (dir > 0) n = Math.max(0, all.findIndex(past))
        else { n = all.length - 1; while (n >= 0 && past(all[n]) && !(all[n].i === begin.i && all[n].pos === begin.pos)) n--; if (n < 0) n = all.length - 1 }
        go(all.length > 0 ? n : -1)
    }
    property var lit: null       // a block whose source is shown for what is in it
    function go(n) {
        at = n >= 0 ? Object.assign({ n: n }, all[n]) : null
        if (at && view.unbuilt && !leaf(at.i)) view.build(0)
        var l = at ? leaf(at.i) : null
        var open = l && inSource && l.typeset && (!l.opened || l === lit) ? l : null
        if (lit && lit !== open) lit.opened = false
        lit = open
        if (lit) lit.opened = true
        light()
        var p = view.picked
        if (mark && at) p.show(mark, point())
        if (l) { l.showFound(at.pos); if (lit) Qt.callLater(function() { if (seeker.at) l.showFound(seeker.at.pos) }) }
    }
    function light() {
        var by = {}
        if (visible) all.forEach(function(m, n) { (by[m.i] = by[m.i] || []).push({ from: m.pos, to: m.end, on: !!seeker.at && seeker.at.n === n }) })
        for (var i = 0; i < view.flatLeaves.length; i++) { var l = leaf(i); if (l && (by[i] || l.found.length > 0)) l.found = by[i] || [] }
    }
    function next(dir) {
        if (seekField.text === "") { seekField.dir = dir; seekField.text = before; return }
        seekField.dir = dir
        if (!at) return
        var to = at.n + dir
        if (to < 0 || to >= all.length) {
            // Round the end of what the page says, into its source, and back.
            if (inSource || inCode > 0) { inSource = !inSource; all = find(); if (all.length === 0) { inSource = true; all = find() } }
            to = dir > 0 ? 0 : all.length - 1
        }
        go(to)
    }
    // Where the caret goes: over the match, in the direction looked.
    function point() { return { obj: view.flatLeaves[at.i].obj, pos: seekField.dir > 0 ? at.end : at.pos } }
    function away() {
        chosen = null
        visible = false
        light()
        at = null; all = []; lit = null
    }
    // Leaves the caret at the match, or where it was.
    function done(keep) {
        if (!at) keep = false
        var n = view.flatLeaves[from.i], to = keep && at ? point() : n ? { obj: n.obj, pos: from.pos } : null
        var open = keep ? lit : null, m = mark, word = keep && at && stays ? { from: at.pos, to: at.end } : null
        if (seekField.text !== "") before = seekField.text
        if (lit && !open) lit.opened = false
        away()
        // Nothing was found, or wanted: the page stays as it is read.
        if (!keep) view.stayPut()
        if (!to) { view.picked.clear(); view.focusEditor(); return }
        if (open) open.open()
        if (m) { view.picked.carry = true; view.picked.set(m, to) }
        else { if (view.picked.active) view.picked.clear(); view.focusBlockAt(to.obj, to.pos) }
        // Found by ⌘F it is chosen, to be written over.
        var on = !m && word ? view.leafOf(to.obj) : null
        if (on && on.typeset) { on.pick(word.from, word.to); chosen = { obj: to.obj, from: word.from, to: word.to } }
        // (Not where a page only was as it sprang back.)
        var f = view.docScroll.contentItem
        if (!keep) f.contentY = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), scrolled))
    }
    Connections {
        target: view
        function onCurrentPageChanged() { seeker.away() }
        function onCanvasOpenChanged() { if (view.canvasOpen && seeker.visible) seeker.away() }
    }
    TextField {
        id: seekField
        objectName: "seekField"
        property int dir: 1
        property string was: ""
        anchors.fill: parent
        leftPadding: 12; rightPadding: count.width + 20; topPadding: 0; bottomPadding: 0
        verticalAlignment: TextInput.AlignVCenter
        background: null
        font.family: view.proseFont; font.pixelSize: 14
        color: seeker.missing ? view.th.red : view.th.text
        selectionColor: view.th.sel; selectedTextColor: view.th.text
        placeholderText: "search this page"
        placeholderTextColor: view.th.dimmer
        // More letters go on from the match there is; with fewer it starts over.
        onTextChanged: {
            var more = was !== "" && text.indexOf(was) === 0
            was = text
            if (seeker.visible) seeker.look(more && seeker.at || seeker.from, dir)
        }
        Keys.onPressed: function(event) {
            var shift = event.modifiers & Qt.ShiftModifier
            var again = event.key === Qt.Key_G && (event.modifiers & Qt.ControlModifier)
            var cmd = view.emacsKeys && !Emacs.isModifier(event.key) ? Emacs.command(event.key, event.modifiers, false) : ""
            if (event.key === Qt.Key_Escape || cmd === "cancel") seeker.done(seeker.stays)
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { if (seeker.stays) seeker.next(shift ? -1 : 1); else seeker.done(true) }
            else if (event.key === Qt.Key_Down || cmd === "search" || (again && !shift)) seeker.next(1)
            else if (event.key === Qt.Key_Up || cmd === "searchBack" || again) seeker.next(-1)
            else if (cmd === "yank") paste()
            else if (cmd !== "" && cmd !== "killWordBack") {
                // Any other command is for the page, from there.
                seeker.done(true)
                if (view.picked.active) view.picked.key(event)
                else if (view.caretBlock()) view.caretBlock().press(event)
            } else return
            event.accepted = true
        }
    }
    Text {
        id: count
        objectName: "seekCount"
        anchors.right: parent.right; anchors.rightMargin: 12; anchors.verticalCenter: parent.verticalCenter
        visible: seekField.text !== ""
        text: seeker.at ? (seeker.at.n + 1) + " of " + seeker.all.length + (seeker.inSource ? " in code" : seeker.inCode > 0 ? ", " + seeker.inCode + " in code" : "") : "none"
        font.family: view.proseFont; font.pixelSize: 12
        color: view.th.dimmer
    }
}
