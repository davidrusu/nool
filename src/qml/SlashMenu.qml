import QtQuick
import QtQuick.Controls

// What "/" offers.
Popup {
    id: slashMenu
    property var view
    objectName: "slashMenu"
    property var target: null   // the leaf that typed "/"
    property var editor: null
    property string query: ""
    property int active: 0
    readonly property var allItems: [
        { key: "H",  label: "heading",       hint: "#",   tint: "accent",  act: "heading", also: "title h1" },
        { key: "{}", label: "code",          hint: "```", tint: "accent",  act: "codeblock", also: "code block" },
        { key: "∑",  label: "equation",      hint: "$$",  tint: "amber",   act: "eqblock", also: "math" },
        { key: "•",  label: "bullet list",   hint: "-",   tint: "accent3", act: "bullet" },
        { key: "1.", label: "numbered list", hint: "1.",  tint: "accent4", act: "number" },
        { key: "▦",  label: "table",         hint: "",    tint: "accent4", act: "table" },
        { key: "◐",  label: "image",         hint: "",    tint: "accent3", act: "image" },
        { key: "→",  label: "page link",     hint: "",    tint: "accent",  act: "pagelink", also: "link" },
    ]
    readonly property var filtered: allItems.filter(function(it) {
        return (it.label + " " + (it.also || "")).toLowerCase().indexOf(query.toLowerCase()) !== -1
    })
    onFilteredChanged: { active = 0; if (visible && filtered.length === 0) close() }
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
    function openFor(leaf, ed, at) {
        target = leaf
        editor = ed
        startPos = at === undefined ? 0 : at
        query = ""
        active = 0
        parent = ed
        var cr = ed.cursorRectangle
        // Below the line if it fits in the window, else above it; the
        // tiles line up with the text edge.
        var below = ed.mapToItem(view, 0, cr.y + cr.height).y + 4
        var h = implicitHeight > 0 ? implicitHeight : allItems.length * 32 + 8
        caretTop = cr.y
        caretBottom = cr.y + cr.height
        above = below + h > view.height - 8
        x = cr.x - 9
        open()
    }
    // Above the line, the menu's bottom edge stays on it as filtering
    // shrinks the list (it was placed once, for the full list's height).
    property bool above: false
    property real caretTop: 0
    property real caretBottom: 0
    y: above ? caretTop - height - 4 : caretBottom + 4
    function runActive() { if (filtered.length > 0) run(filtered[active]) }
    function run(it) {
        var del = target
        var ed = editor
        var at = startPos
        close()
        if (!del || !view.session.ready)
            return
        // Strip the typed "/query" (kb.js runSlash).
        var strip = query.length + 1
        var asks = it.act === "image" || it.act === "pagelink"
        view.hub.together(function() {
            view.hub.applyBlockEdit(del.object, at, strip, "")
            del.localRemove(at, strip)
            ed.cursorPosition = at
            if (!asks) shape(del, it.act)
        }, !asks)
        if (it.act === "image") view.hub.insertImage(del.object)
        else if (asks) view.finder.ask(view.hub.based({ object: del.object, pos: at }))
    }
    // An empty block turns into it; from mid-text it is a fresh one below (inline commands
    // like the page link stay at the slash).
    function shape(del, act) {
        if (del.plainText().length > 0) view.hub.insertBlockAfter(del.object, act)
        else if (act === "heading") view.hub.makeHeading(del.object)
        else if (act === "table") view.hub.insertTable(del.object, 0)
        else if (act === "bullet" || act === "number") view.setKind(del.object, act)
        else view.hub.makeBlockRegion(del.object, act)
    }

    contentItem: Column {
        spacing: 0
        Repeater {
            model: slashMenu.filtered
            // Each kind gets a little colour tile; the active one fills in.
            Rectangle {
                id: slashRow
                required property var modelData
                required property int index
                readonly property bool isActive: index === slashMenu.active
                readonly property color tint: view.th[modelData.tint]
                width: 220; height: 32; radius: 6
                color: isActive ? view.th.hover : "transparent"
                Rectangle {
                    x: 5
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22; height: 22; radius: 6
                    color: slashRow.isActive ? slashRow.tint
                                             : Qt.rgba(slashRow.tint.r, slashRow.tint.g, slashRow.tint.b, 0.14)
                    scale: slashRow.isActive ? 1.08 : 1
                    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutBack } }
                    Label {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: slashRow.modelData.key
                        color: slashRow.isActive ? view.th.onAccent : slashRow.tint
                        font.family: view.proseFont
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
                Label {
                    textFormat: Text.PlainText
                    x: 36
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
                    anchors.verticalCenter: parent.verticalCenter
                    text: slashRow.modelData.hint
                    color: view.th.dimmer
                    font.family: "Menlo"
                    font.pixelSize: 11
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onEntered: slashMenu.active = slashRow.index
                    onClicked: slashMenu.run(parent.modelData)
                }
            }
        }
    }
}
