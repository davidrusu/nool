import QtQuick
import QtQuick.Controls
import "Emacs.js" as Emacs

// Words that are in no dictionary are marked on the page. What they may be meant to be is a right
// click away, or M-$. The hub has the dictionary: nothing leaves the computer.
Item {
    id: spelling
    property var view
    readonly property bool on: view.whole.checksSpelling && view.typst.kind !== "formatting"  // that is code
    onOnChanged: again()
    // The blocks to look at, all at once when there is a moment.
    property var due: ({})
    function look(leaf) {
        due[leaf.object] = true
        soon.restart()
    }
    function again() { view.leaves().forEach(look) }
    Timer { id: soon; interval: 250; onTriggered: spelling.check() }
    function check() {
        var leaves = Object.keys(due).map(function(o) { return view.maps.leafRegistry[o] }).filter(function(l) { return !!l })
        due = ({})
        leaves.forEach(function(l) { if (!on || !l.isProse) l.spelt = null })
        leaves = leaves.filter(function(l) { return on && l.isProse })
        if (leaves.length === 0 || view.pageReadOnly) return
        var texts = leaves.map(function(l) { return l.plainText() }), objects = leaves.map(function(l) { return l.object })
        view.hub.direct("misspelt", { texts: texts, typst: view.typst.document }, function(r) {
            Array.prototype.slice.call(r.words).forEach(function(words, i) {
                var l = view.maps.leafRegistry[objects[i]], all = view.plainList(words)
                if (!l || !spelling.on || all.length === 0 && !l.spelt) return
                // (Who is here is called what they say.)
                l.spelt = { text: texts[i], words: all.filter(function(w) { return !view.whole.tintOf[texts[i].substring(w.start, w.end).replace(/['\u2019]s$/, "")] })
                                                      .map(function(w) { return { from: w.start, to: w.end } }) }
            })
        }, function() {})
    }

    // ── one of them ──
    property var word: null       // { leaf, from, to, text }
    property var offers: []
    property bool own: false
    readonly property bool asking: menu.visible
    readonly property var items: word === null ? [] : offers.concat([(own ? "take \u201c" : "add \u201c") + word.text + (own ? "\u201d out of my dictionary" : "\u201d to my dictionary")]).concat(cell ? ["rows and columns\u2026"] : [])
    property var cell: null      // what opens the menu of the table it is in
    // Whether there is one at `pos`, and then what to do about it.
    function askAt(leaf, pos, cell) {
        var w = leaf.misspelt.filter(function(w) { return w.from <= pos && pos <= w.to })[0]
        if (w) ask(leaf, w, cell)
        return !!w
    }
    // The one before the caret, or that it is in.
    function askHere(leaf) {
        var t = leaf.plainText(), p = leaf.caretPos()
        if (askAt(leaf, p)) return
        var to = Emacs.isWordAt(t, p) ? Emacs.wordRight(t, p) : p, from = Emacs.wordLeft(t, to)
        if (from < to) ask(leaf, { from: from, to: Emacs.wordRight(t, from) })
    }
    function ask(leaf, w, cell) {
        var text = leaf.plainText().substring(w.from, w.to)
        view.hub.direct("spelling", { word: text }, function(r) {
            if (r.known && !r.own) { if (cell) cell(); return }
            var g = leaf.ground, at = g.positionToRectangle(w.from)
            spelling.word = { leaf: leaf, from: w.from, to: w.to, text: text }
            spelling.offers = Array.prototype.slice.call(r.offers)
            spelling.own = r.own
            spelling.cell = cell || null
            menu.active = 0
            menu.parent = g
            menu.x = at.x - 14
            // Its height comes with what is in it.
            menu.y = Qt.binding(function() { return g.mapToItem(view, 0, at.y + at.height).y + menu.height + 13 > view.height ? at.y - menu.height - 4 : at.y + at.height + 5 })
            menu.open()
        })
    }
    function put(offer) {
        var w = word, l = w.leaf
        l.focusAt(w.from)
        // Someone else may have written there meanwhile.
        if (l.plainText().substring(w.from, w.to) === w.text)
            l.edit({ pos: w.from, removed: w.to - w.from, inserted: offer, caret: w.from + offer.length })
    }
    function keep() { view.hub.direct("spelling", { word: word.text, own: !own }, again) }
    function run(i) {
        menu.close()
        if (i < offers.length) put(offers[i]); else if (i === offers.length) keep(); else cell()
    }
    Popup {
        id: menu
        objectName: "spellingMenu"
        property int active: 0
        padding: 4
        focus: true
        background: Rectangle {
            color: view.th.bg; radius: 8; border.color: view.th.border
            Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                        radius: 9; z: -1; color: "#000000"; opacity: view.light ? 0.06 : 0.3 }
        }
        contentItem: Column {
            id: rows
            focus: true
            Keys.onPressed: function(event) {
                var ctl = view.emacsKeys && event.modifiers === Qt.MetaModifier, n = spelling.items.length
                if (event.key === Qt.Key_Down || ctl && event.key === Qt.Key_N) menu.active = (menu.active + 1) % n
                else if (event.key === Qt.Key_Up || ctl && event.key === Qt.Key_P) menu.active = (menu.active + n - 1) % n
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) spelling.run(menu.active)
                else if (ctl && event.key === Qt.Key_G) menu.close()
                else return
                event.accepted = true
            }
            Repeater {
                model: spelling.items
                Rectangle {
                    id: row
                    required property string modelData
                    required property int index
                    readonly property bool last: index >= spelling.offers.length
                    objectName: index === spelling.offers.length ? "keepWord" : last ? "cellsHere" : "offer"
                    width: Math.max(200, own.implicitWidth); height: 28; radius: 6
                    color: index === menu.active ? view.th.hover : "transparent"
                    Label {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        leftPadding: 10; rightPadding: 10
                        text: row.modelData
                        color: row.last ? view.th.dim : view.th.text
                        font.family: view.proseFont
                        font.pixelSize: 13
                    }
                    // As wide as the widest, which is what goes for the dictionary.
                    Label { id: own; visible: false; leftPadding: 10; rightPadding: 10; text: spelling.items[spelling.offers.length] || ""; font.family: view.proseFont; font.pixelSize: 13 }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: menu.active = row.index
                        onClicked: spelling.run(row.index)
                    }
                }
            }
        }
    }
}
