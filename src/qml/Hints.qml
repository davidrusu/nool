import QtQuick
import QtQuick.Controls

// What the hub knows of a place in Typst source: under the line what can be written there, over it
// the arguments of the call it is in, or what the pointer is on.
Item {
    id: hints
    objectName: "hints"
    z: 100
    property var view
    property var target: null    // the leaf that is written in
    property var offers: []
    property string of: ""       // the caret and the text they are for
    property int from: 0         // what is offered takes the place of the text from here to the caret
    property int active: -1      // with nothing typed yet none is: Enter is a new line then
    property var call: null
    property var about: null
    readonly property bool offering: list.visible
    readonly property var chosen: active >= 0 && active < offers.length ? offers[active] : null

    // One question at a time, and then the last.
    property bool asked: false
    property var next: null
    property int said: 0
    property int turn: 0         // an answer from before it is not heard
    function ask(leaf, what, done) {
        if (asked) { next = [leaf, what, done]; return }
        asked = true
        var of = turn
        var over = function() {
            hints.asked = false
            hints.said++
            var n = hints.next
            hints.next = null
            if (n) hints.ask(n[0], n[1], n[2])
        }
        view.hub.direct("look", Object.assign({ object: leaf.object, text: leaf.plainText(), is: false, asked: false }, what),
                        function(r) { if (of === hints.turn && !hints.next) done(r); over() }, over)
    }
    // Where source is written, and not in the words between.
    function minds(leaf) {
        if (!leaf.isSource || view.pageReadOnly || view.slashMenu.visible) return false
        var t = leaf.plainText(), p = leaf.caretPos()
        return !leaf.faceOnly || leaf.formula !== null || t.lastIndexOf("#", p) >= t.lastIndexOf("\n\n", p) && t.lastIndexOf("#", p) >= 0
    }
    // Something was written, or it is `wanted`.
    function look(leaf, wanted) {
        about = null
        if (!leaf.editorFocused || !minds(leaf)) { close(); return }
        ask(leaf, { at: leaf.caretPos(), asked: !!wanted }, function(r) {
            if (!leaf.editorFocused) return
            var t = leaf.plainText(), p = leaf.caretPos(), word = t.substring(r.from, p), all = view.plainList(r.offers)
            // All of it is written.
            if (!wanted && all.length > 0 && all[0].put === word) all = []
            // With nothing typed yet the parameters are over the line, all of them.
            if (!wanted && word === "" && all.every(function(o) { return o.kind === "param" })) all = []
            // It may be the end of a sentence.
            if (!wanted && word === "" && /#[\w.-]+\.$/.test(t.substring(0, p))) all = []
            hints.target = leaf
            hints.from = r.from
            hints.of = p + ":" + t
            hints.call = r.call || null
            hints.active = -1
            hints.offers = all
            // What is a name as it stands is not made another: Return is a new line after it, or its brackets.
            var whole = wanted ? -1 : all.findIndex(function(o) { return o.label === word })
            // (`#show heading: smallcaps`: the function itself.)
            var named = /#?show\b[^\n]*:\s*$/.test(t.substring(0, r.from))
            if (whole >= 0 && word !== "") hints.active = named || all[whole].put === word ? -1 : whole
            else if (all.length > 0 && (wanted || word !== "" && all[0].label.replace(/^"/, "").toLowerCase().indexOf(word.replace(/^"/, "").toLowerCase()) === 0)) hints.active = 0
            hints.place(leaf, r.from)
            rows.positionViewAtBeginning()
        })
    }
    // Beside this line, which may move with the page.
    property rect line: Qt.rect(0, 0, 0, 0)
    property var beside: null
    function place(leaf, pos) {
        var r = leaf.ground.positionToRectangle(pos), at = leaf.ground.mapToItem(hints, r.x, r.y)
        beside = { leaf: leaf, pos: pos }
        line = Qt.rect(at.x, at.y, 0, r.height)
    }
    function again() { if ((list.visible || tip.visible) && beside) place(beside.leaf, beside.pos) }
    Connections {
        target: hints.view.docScroll.contentItem
        function onContentYChanged() { hints.again() }
        function onContentHeightChanged() { Qt.callLater(hints.again) }
    }
    // The caret went on: what was offered is of another place.
    function moved(leaf) {
        if (leaf !== target || !list.visible && !call) return
        Qt.callLater(look, leaf)
    }
    function close() {
        turn++
        next = null
        offers = []
        call = null
        about = null
    }
    function leave(leaf) { if (leaf === target) { close(); stops = []; target = null } }

    // ── what is written ──
    // Where something is still to be filled in, by how far from the end of the text it is.
    property var stops: []
    property string opened: ""  // the "(" that was put there, by what is chosen behind it
    function put(offer) {
        var leaf = target, p = leaf.caretPos(), out = "", at = [], rest = offer.put.replace(/\t/g, "  "), m
        while ((m = rest.match(/\$\{((?:\([^{}]*\)|[^{}])*)\}/))) {
            out += rest.substring(0, m.index)
            var word = m[1].replace(/^\d+:/, "")
            at.push({ from: out.length, to: out.length + word.length })
            out += word
            rest = rest.substring(m.index + m[0].length)
        }
        out += rest
        // A text it begins is ended too.
        var line = leaf.plainText().substring(leaf.plainText().lastIndexOf("\n", from - 1) + 1, from) + out
        if (line.replace(/\\"/g, "").split('"').length % 2 === 0 && leaf.plainText()[p] !== '"') out += '"'
        // On lines of its own it goes as far in as the line it begins on.
        var before = leaf.plainText().substring(0, from), indent = before.substring(before.lastIndexOf("\n") + 1).match(/^\s*/)[0]
        if (indent !== "" && out.indexOf("\n") >= 0) {
            at.forEach(function(s) { var n = indent.length * (out.substring(0, s.from).split("\n").length - 1); s.from += n; s.to += n })
            out = out.replace(/\n/g, "\n" + indent)
        }
        if (at.length === 0 || at[at.length - 1].to < out.length) at.push({ from: out.length, to: out.length })
        var start = from, first = at.shift()
        close()
        leaf.apply({ pos: start, removed: p - start, inserted: out, from: start + first.from, to: start + first.to })
        opened = out[first.from - 1] === "(" ? leaf.object + ":" + (start + first.from) + ":" + (start + first.to) : ""
        var end = leaf.plainText().length
        stops = at.map(function(s) { return { from: end - start - s.from, to: end - start - s.to } }).concat(stops)
        look(leaf)
    }
    // On to the next place to fill in, if the caret is before it.
    function onward(leaf) {
        var end = leaf.plainText().length, p = leaf.caretPos()
        while (stops.length > 0) {
            var s = stops[0]
            stops = stops.slice(1)
            if (end - s.from < p || leaf.plainText().substring(p, end - s.from).indexOf("\n\n") >= 0) continue
            leaf.pick(end - s.from, end - s.to)
            look(leaf)
            return true
        }
        return false
    }

    // Whether a key was for this.
    function takes(leaf, event) {
        if (!leaf.isSource) return false
        var bare = (event.modifiers & ~Qt.KeypadModifier) === 0, ctl = view.emacsKeys && event.modifiers === Qt.MetaModifier
        if (event.modifiers === Qt.AltModifier && (event.key === Qt.Key_Slash || event.key === Qt.Key_Tab || event.text === "\u00f7")
            || !view.emacsKeys && event.modifiers === Qt.MetaModifier && event.key === Qt.Key_Space) {
            look(leaf, true)
            return true
        }
        about = null
        if (leaf !== target) return false
        if (list.visible) {
            var by = bare && event.key === Qt.Key_Down || ctl && event.key === Qt.Key_N ? 1 : bare && event.key === Qt.Key_Up || ctl && event.key === Qt.Key_P ? -1 : 0
            if (by !== 0) {
                active = active < 0 ? (by > 0 ? 0 : offers.length - 1) : (active + by + offers.length) % offers.length
                rows.positionViewAtIndex(active, ListView.Contain)
                return true
            }
            // The text went on meanwhile, and they are for what it was.
            if (bare && of !== leaf.caretPos() + ":" + leaf.plainText()) return false
            if (bare && (event.key === Qt.Key_Tab || (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && active >= 0)) {
                put(offers[Math.max(0, active)])
                return true
            }
        }
        if ((list.visible || tip.visible) && (event.key === Qt.Key_Escape || ctl && event.key === Qt.Key_G)) { close(); return true }
        if (bare && event.key === Qt.Key_Tab && stops.length > 0) return onward(leaf)
        return false
    }

    // ── the pointer ──
    function passed(leaf, pos) {
        if (about && (about.leaf !== leaf || pos < about.start || pos >= about.end)) about = null
    }
    function hover(leaf, pos) {
        if (list.visible || call || about) return
        ask(leaf, { at: pos, is: true }, function(r) {
            if (!r.about || list.visible || hints.call || leaf.restsOn < r.about.start || leaf.restsOn >= r.about.end) return
            hints.place(leaf, r.about.start)
            hints.about = { name: r.about.name, says: r.about.says, leaf: leaf, start: r.about.start, end: r.about.end }
        })
    }

    component Card: Rectangle {
        color: view.th.bg; radius: 8; border.color: view.th.border
        Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                    radius: 9; z: -1; color: "#000000"; opacity: view.light ? 0.06 : 0.3 }
    }
    readonly property bool below: line.y + line.height + 4 + list.height < height - 8
    Card {
        id: list
        objectName: "offers"
        visible: hints.offers.length > 0
        width: 400; height: listed.height + 8
        x: Math.max(8, Math.min(hints.width - width - 8, hints.line.x - 36))
        y: hints.below ? hints.line.y + hints.line.height + 4 : hints.line.y - height - 4
        Column {
            id: listed
            x: 4; y: 4; width: parent.width - 8
            ListView {
                id: rows
                width: parent.width
                height: Math.min(5, count) * 26
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: hints.offers
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool isActive: index === hints.active
                    readonly property var look: ({ func: ["\u0192", "accent"], type: ["T", "accent4"], param: ["", "amber"], value: ["=", "accent3"], file: ["\u25d0", "accent3"],
                                                   label: ["@", "accent4"], font: ["A", "accent4"], syntax: ["{}", "accent"] })[modelData.kind] || [modelData.kind, "text"]
                    width: rows.width; height: 26; radius: 6
                    color: isActive ? view.th.hover : "transparent"
                    Label {
                        textFormat: Text.PlainText
                        width: 32; horizontalAlignment: Text.AlignHCenter
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.look[0]
                        color: view.th[row.look[1]]
                        font.family: row.look[1] === "text" ? view.proseFont : "Menlo"
                        font.pixelSize: row.look[1] === "text" ? 15 : 11
                    }
                    Label {
                        id: label
                        textFormat: Text.PlainText
                        x: 32
                        width: Math.min(implicitWidth, row.width - 40)
                        elide: Text.ElideRight
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.label
                        color: view.th.text
                        font.family: "Menlo"
                        font.pixelSize: 12
                    }
                    Label {
                        textFormat: Text.PlainText
                        anchors { left: label.right; leftMargin: 14; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideRight
                        text: row.modelData.says
                        color: view.th.dimmer
                        font.family: view.proseFont
                        font.pixelSize: 11
                    }
                    MouseArea { anchors.fill: parent; onClicked: hints.put(row.modelData) }
                }
            }
            // All of what is said of the one that is chosen.
            Label {
                textFormat: Text.PlainText
                visible: !!hints.chosen && hints.chosen.says.length > 44
                width: parent.width
                leftPadding: 10; rightPadding: 10; topPadding: 6; bottomPadding: 4
                wrapMode: Text.Wrap; maximumLineCount: 3; elide: Text.ElideRight
                text: hints.chosen ? hints.chosen.says : ""
                color: view.th.dim
                font.family: view.proseFont
                font.pixelSize: 12
            }
        }
    }

    // Of a long list of parameters, those without a name, the one that is written, and how many more.
    function params(call) {
        var all = Array.prototype.slice.call(call.params), at = call.at === undefined ? -1 : call.at
        var some = all.filter(function(p, i) { return all.length <= 8 || i === at || p.indexOf(":") < 0 })
        var out = some.map(function(p) {
            var t = p.replace(/&/g, "&amp;").replace(/</g, "&lt;")
            return at >= 0 && p === all[at] ? "<font color=\"" + view.th.accent + "\"><b>" + t + "</b></font>" : t
        })
        if (some.length < all.length) out.push("\u2026")
        return call.name.replace(/&/g, "&amp;").replace(/</g, "&lt;") + "(" + out.join(", ") + ")"
    }
    Card {
        id: tip
        objectName: "tip"
        visible: (!!hints.call || !!hints.about) && !list.visible
        readonly property string says: hints.call ? hints.call.says : hints.about ? hints.about.says : ""
        width: Math.min(460, Math.max(name.implicitWidth, words.implicitWidth) + 22)
        height: told.height + 18
        x: Math.max(8, Math.min(hints.width - width - 8, hints.line.x - 12))
        y: hints.line.y - height - 5 > 44 ? hints.line.y - height - 5 : hints.line.y + hints.line.height + 5
        Column {
            id: told
            x: 11; y: 9; width: parent.width - 22
            spacing: 4
            Label {
                id: name
                objectName: "tipName"
                width: parent.width
                wrapMode: Text.Wrap
                textFormat: hints.call ? Text.StyledText : Text.PlainText
                text: hints.call ? hints.params(hints.call) : hints.about ? hints.about.name : ""
                color: view.th.text
                font.family: "Menlo"
                font.pixelSize: 12
            }
            Label {
                id: words
                visible: text !== ""
                width: parent.width
                wrapMode: Text.Wrap; maximumLineCount: 4; elide: Text.ElideRight
                textFormat: Text.PlainText
                text: tip.says
                color: view.th.dim
                font.family: view.proseFont
                font.pixelSize: 12
            }
        }
    }
}
