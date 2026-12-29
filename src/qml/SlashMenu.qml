import QtQuick
import QtQuick.Controls
import "Markup.js" as Markup

// What "/" offers, and in a Typst document "@": what there is to refer to.
Popup {
    id: slashMenu
    property var view
    objectName: "slashMenu"
    property var target: null   // the leaf that typed "/"
    property var editor: null
    property string query: ""
    property int active: 0
    // On the page of a Typst document it writes Typst: what a line starts with, or `text` with
    // `pick` of it chosen.
    readonly property bool typst: target !== null && target.typeset
    readonly property var typstItems: [
        { key: "H",  label: "heading",       hint: "=",  line: "=", also: "title h1" },
        { key: "•",  label: "bullet list",   hint: "-", line: "-" },
        { key: "1.", label: "numbered list", hint: "+", line: "+" },
        { key: "☐",  label: "to-do list",    hint: "[ ]", line: "- ☐", also: "todo task check box" },
        { key: "∑",  label: "equation",      hint: "$",   text: "$ a^2 + b^2 = c^2 $", pick: "a^2 + b^2 = c^2", code: true, also: "math formula" },
        { key: "{}", label: "code block",    hint: "```",text: "```\ncode\n```", pick: "code", code: true, also: "code block raw" },
        { key: "#",  label: "typst code",    hint: "#",  text: "#", code: true, also: "code function compute" },
        { key: "▦",  label: "table",         hint: "",  text: "#table(\n  columns: (auto, auto, auto),\n  [*One*], [*Two*], [*Three*],\n  [a], [b], [c],\n)", pick: "One" },
        { key: "❝",  label: "quote",         hint: "",    text: "#quote(block: true)[Quote]", pick: "Quote" },
        { key: "◐",  label: "picture or data", hint: "",act: "image", also: "image figure file csv json table" },
        { key: "→",  label: "page link",     hint: "",   act: "pagelink", also: "link" },
        { key: "¹",  label: "footnote",      hint: "",   text: "#footnote[Note]", pick: "Note", inline: true, also: "note reference" },
        { key: "x₂", label: "subscript",     hint: "",   text: "#sub[2]", pick: "2", inline: true, rare: true, also: "index low" },
        { key: "x²", label: "superscript",   hint: "",   text: "#super[2]", pick: "2", inline: true, rare: true, also: "power high exponent" },
        { key: "≡",  label: "contents",      hint: "",   text: "#outline()", also: "table of contents outline toc" },
        { key: "—",  label: "line",          hint: "",   text: "#line(length: 100%)", also: "rule divider separator" },
    ]
    property string mark: "/"
    property var refs: []
    function referable() {
        var leaves = view.leaves(), all = Markup.referable(leaves.map(function(l) { return l.plainText() }))
        var taken = all.map(function(it) { return it.label })
        return all.map(function(it) {
            return { key: { heading: "H", equation: "∑", figure: "◐" }[it.kind], label: it.title || it.kind, hint: it.label,
                     also: it.label + " " + it.kind,
                     name: it.label || Markup.newLabel(it, taken), leaf: it.label === "" ? leaves[it.block] : null, at: it.at }
        })
    }
    readonly property var allItems: mark === "@" ? refs : typst ? typstItems : [
        { key: "H",  label: "heading",       hint: "#",   act: "heading", also: "title h1" },
        { key: "{}", label: "code",          hint: "```", act: "codeblock", also: "code block" },
        { key: "∑",  label: "equation",      hint: "$$",   act: "eqblock", also: "math" },
        { key: "•",  label: "bullet list",   hint: "-",  act: "bullet" },
        { key: "1.", label: "numbered list", hint: "1.", act: "number" },
        { key: "▦",  label: "table",         hint: "",   act: "table" },
        { key: "◐",  label: "image",         hint: "",   act: "image" },
        { key: "→",  label: "page link",     hint: "",    act: "pagelink", also: "link" },
    ]
    // First what is called so.
    function begins(it) { return query !== "" && it.label.toLowerCase().indexOf(query.toLowerCase()) === 0 }
    readonly property var fitting: allItems.filter(function(it) {
        return (it.label + " " + (it.also || "")).toLowerCase().indexOf(query.toLowerCase()) !== -1 && !(it.rare && query === "")  // once asked for
    })
    // Else as they are listed. (To sort them would mix up equals here.)
    readonly property var filtered: fitting.filter(begins).concat(fitting.filter(function(it) { return !begins(it) })).slice(0, mark === "@" ? 9 : 99)
    onFilteredChanged: { active = 0; if (visible && filtered.length === 0 && !/^[a-z]{1,14}$/i.test(query)) close() }
    readonly property bool named: mark === "@" && filtered.length > 0 && filtered[active] && !filtered[active].leaf && filtered[active].name === query
    readonly property bool none: filtered.length === 0  // it says so, and only Esc is for it
    padding: 4
    background: Rectangle {
        color: view.th.bg; radius: 8; border.color: view.th.border
        Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                    radius: 9; z: -1; color: "#000000"; opacity: view.light ? 0.06 : 0.3 }
    }
    transformOrigin: Popup.TopLeft
    enter: Transition { ParallelAnimation {
        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 }
        NumberAnimation { property: "scale"; from: 0.96; to: 1; duration: 120; easing.type: Easing.OutCubic } } }

    // Where the "/" was typed: the query runs from here to the caret,
    // and inline commands insert at this offset.
    property int startPos: 0
    // Whether the pointer has moved, and not only what is under it.
    property var pointer: null
    function moved(p) {
        var was = pointer
        pointer = p
        // (As it opens it grows under a pointer that rests.)
        return opened && was !== null && (was.x !== p.x || was.y !== p.y)
    }
    function openFor(leaf, ed, at, by) {
        if (by === "@") cite(leaf, ed, at)
        refs = by === "@" ? referable() : []
        if (by === "@" && refs.length === 0) return
        show(leaf, ed, at, by)
    }
    // Behind an "@" at `at`: what the page cites from, which only Typst knows, too.
    function cite(leaf, ed, at) {
        var bib = view.leaves().some(function(l) { return l.plainText().indexOf("#bibliography(") >= 0 })
        if (bib) view.hub.direct("look", { object: leaf.object, text: leaf.plainText(), at: at + 1, is: false, asked: true }, function(r) {
            var had = refs.map(function(it) { return it.name })
            var keys = view.plainList(r.offers).filter(function(o) { return o.kind === "label" && had.indexOf(o.label) < 0 })
                .map(function(o) { return { key: "\u201c", label: o.says || o.label, hint: o.says ? o.label : "", also: o.label, name: o.label, leaf: null, at: 0 } })
            var there = leaf.plainText()
            if (keys.length === 0 || !leaf.editorFocused || there[at] !== "@") return
            if (visible ? target !== leaf || startPos !== at || mark !== "@" : refs.length > 0 || leaf.caretPos() <= at || /\s/.test(there.substring(at, leaf.caretPos()))) return
            var all = refs.concat(keys)
            if (!visible) show(leaf, ed, at, "@")
            refs = all
            query = there.substring(at + 1, leaf.caretPos())
        }, function() {})
    }
    function show(leaf, ed, at, by) {
        pointer = null
        mark = by || "/"
        target = leaf
        editor = ed
        startPos = at === undefined ? 0 : at
        query = ""
        active = 0
        var face = leaf.ground
        parent = face
        var cr = spot
        // Below the line if it fits in the window, else above it; the
        // tiles line up with the text edge.
        var below = face.mapToItem(view, 0, cr.y + cr.height).y + 4
        var h = implicitHeight > 0 ? implicitHeight : allItems.length * 32 + 8
        var over = below - cr.height - 8 - 52, under = view.height - 8 - below
        above = h > under && over > under
        room = Math.max(3 * 32 + 8, above ? over : under)
        open()
    }
    // Above the line, the menu's bottom edge stays on it as filtering
    // shrinks the list (it was placed once, for the full list's height).
    property bool above: false
    property real room: 1000
    height: Math.min(implicitHeight, room)
    onActiveChanged: Qt.callLater(rows.reveal)
    // Where the "/" is: known for sure only once the page is set with it.
    readonly property rect spot: {
        var f = target ? target.ground : null
        return f ? (f.lines, f.cursorRectangle, f.positionToRectangle(startPos)) : Qt.rect(0, 0, 0, 0)
    }
    x: spot.x - 9
    y: above ? spot.y - height - 4 : spot.y + spot.height + 4
    function runActive() { if (filtered.length > 0) run(filtered[active]) }
    function run(it) {
        var del = target
        var ed = editor
        var at = startPos, writes = typst
        close()
        if (!del || !view.session.ready)
            return
        if (mark === "@") { refer(del, at, query.length + 1, it); return }
        // Strip the typed "/query" (kb.js runSlash).
        var strip = query.length + 1
        var asks = it.act === "image" || it.act === "pagelink"
        view.hub.together(function() {
            view.hub.applyBlockEdit(del.object, at, strip, "")
            del.localRemove(at, strip)
            ed.cursorPosition = at
            if (writes && !asks) insert(del, at, it)
            else if (!asks) shape(del, it.act)
        }, !asks)
        if (it.act === "image") view.hub.insertImage(del.object)
        else if (asks) view.finder.ask(view.hub.based({ object: del.object, pos: at }))
    }
    // What has no label yet gets one.
    function refer(leaf, at, typed, it) {
        view.hub.together(function() {
            var put = "@" + it.name, tag = " <" + it.name + ">", end = at + put.length
            leaf.edit({ pos: at, removed: typed, inserted: put })
            if (!it.leaf) return
            var same = it.leaf === leaf, p = same && it.at > at ? it.at + put.length - typed : it.at
            it.leaf.edit({ pos: p, removed: 0, inserted: tag, caret: same ? (p <= at ? end + tag.length : end) : undefined })
        })
    }
    function insert(leaf, at, it) {
        var t = leaf.plainText()
        if (it.line) { leaf.apply(Markup.setLine(t, at, it.line)); return }
        // A thing of its own is on lines of its own.
        var before = Markup.lineStart(t, at) === at || it.text === "#" || it.inline ? "" : "\n", after = Markup.lineEnd(t, at) === at || it.text === "#" || it.inline ? "" : "\n"
        // A note stands right behind the word it is to.
        if (it.inline && t[at - 1] === " ") { leaf.apply({ pos: at - 1, removed: 1, inserted: it.text, from: at - 1 + it.text.indexOf(it.pick), to: at - 1 + it.text.indexOf(it.pick) + it.pick.length }); return }
        var from = at + before.length + (it.pick ? it.text.indexOf(it.pick) : it.text.length)
        leaf.apply({ pos: at, removed: 0, inserted: before + it.text + after, from: from, to: from + (it.pick || "").length })
        if (it.code) leaf.open()
    }
    // An empty block turns into it; from mid-text it is a fresh one below (inline commands
    // like the page link stay at the slash).
    function shape(del, act) {
        if (del.plainText().length > 0) view.hub.insertBlockAfter(del.object, act)
        else if (act === "heading") del.apply({ pos: 0, removed: 0, inserted: "# ", from: 2, to: 2 })
        else if (act === "table") view.hub.insertTable(del.object, 0)
        else if (act === "bullet" || act === "number") view.setKind(del.object, act)
        else view.hub.makeBlockRegion(del.object, act)
    }

    contentItem: Flickable {
        id: rows
        implicitWidth: list.implicitWidth
        implicitHeight: list.implicitHeight
        contentHeight: list.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: rows.interactive ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }
        function reveal() { contentY = Math.max(0, Math.min(contentY, slashMenu.active * 32), slashMenu.active * 32 + 32 - height) }
    Column {
        id: list
        spacing: 0
        Label {
            visible: slashMenu.none
            textFormat: Text.PlainText
            leftPadding: 10; rightPadding: 10; topPadding: 6; bottomPadding: 6
            text: "nothing called “" + slashMenu.query + "”"
            color: view.th.dim
            font.family: view.proseFont; font.pixelSize: 13
        }
        Repeater {
            model: slashMenu.filtered
            Rectangle {
                id: slashRow
                required property var modelData
                required property int index
                readonly property bool isActive: index === slashMenu.active
                readonly property int wide: slashMenu.mark === "@" ? 110 : 70  // of the hint
                width: slashMenu.mark === "@" ? 320 : 220; height: 32; radius: 6
                color: isActive ? view.th.hover : "transparent"
                Rectangle {
                    x: 5
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22; height: 22; radius: 6
                    color: slashRow.isActive ? view.th.accentSoft : view.th.panel
                    Label {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: slashRow.modelData.key
                        color: slashRow.isActive ? view.th.accent : view.th.textSoft
                        font.family: view.proseFont
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
                Label {
                    textFormat: Text.PlainText
                    x: 36
                    width: parent.width - 46 - (slashRow.modelData.hint ? slashRow.wide : 0)
                    elide: Text.ElideRight
                    anchors.verticalCenter: parent.verticalCenter
                    text: slashRow.modelData.label
                    color: view.th.text
                    font.family: view.proseFont
                    font.pixelSize: 13
                }
                Label {
                    textFormat: Text.PlainText
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    width: Math.min(implicitWidth, slashRow.wide)
                    elide: Text.ElideRight
                    anchors.verticalCenter: parent.verticalCenter
                    text: slashRow.modelData.hint
                    color: view.th.dimmer
                    font.family: "Menlo"
                    font.pixelSize: 11
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onPositionChanged: function(m) { if (slashMenu.moved(mapToItem(null, m.x, m.y))) slashMenu.active = slashRow.index }
                    onClicked: slashMenu.run(parent.modelData)
                }
            }
        }
    }
    }
}
