import QtQuick
import QtQuick.Controls
import "FuzzyFind.js" as Fuzzy

// Finds a page by a few letters of its title, to go to or to link.
Popup {
    id: finder
    property var view
    objectName: "finder"
    // Picking a page to link to: where the link goes. Else null.
    property var link: null
    property var rows: []
    property var found: []
    property int active: 0
    property bool chose: false
    readonly property bool mac: Qt.platform.os === "osx" || Qt.platform.os === "macos"
    parent: view
    x: Math.round((view.width - width) / 2)
    y: Math.round(Math.max(12, Math.min(110, view.height * 0.13)))
    width: Math.min(560, view.width - 32)
    padding: 6
    modal: true
    focus: true
    background: Rectangle {
        color: view.th.bg; radius: 12; border.color: view.th.border
        Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                    radius: 13; z: -1; color: "#000000"; opacity: view.light ? 0.06 : 0.3 }
    }
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, view.light ? 0.08 : 0.35) }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 90 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 70 } }

    // Whether the pointer has moved, and not only what is under it.
    property var pointer: null
    function moved(p) {
        var was = pointer
        pointer = p
        return was !== null && (was.x !== p.x || was.y !== p.y)
    }
    function ask(linkTo) {
        pointer = null
        if (view.joinedSpace === "" || opened) return
        link = linkTo || null
        chose = false
        var all = view.findRows()
        // Lately opened first, the open one last of those; then the space's own order.
        var rank = {}
        for (var i = 0; i < view.lately.length; i++) rank[view.lately[i]] = i
        if (view.currentPage !== "") rank[view.currentPage] = view.lately.length
        var old = all.filter(function(r) { return rank[r.obj] !== undefined })
        old.sort(function(a, b) { return rank[a.obj] - rank[b.obj] })
        rows = old.concat(all.filter(function(r) { return rank[r.obj] === undefined }))
        findField.text = ""
        search()
        var leaf = link ? view.leafOf(link.object) : null
        if (leaf && leaf.typeset) view.hub.call("headings", {}, addHeadings)
        open()
        findField.forceActiveFocus()
    }
    // A link can go to a heading too: after the pages, each with the page it is on.
    function addHeadings(r) {
        if (!link || !r || !r.headings) return
        var pages = {}
        rows.forEach(function(p) { pages[p.obj] = p })
        rows = rows.concat(Array.prototype.filter.call(r.headings, function(h) { return pages[h.page] }).map(function(h) {
            return { obj: h.page, block: h.block, title: h.text, path: pages[h.page].title, parents: false }
        }))
        if (findField.text !== "") search()
    }
    function search() {
        found = Fuzzy.find(findField.text, rows, 60)
        active = 0
        foundList.positionViewAtBeginning()
    }
    function step(by) {
        if (found.length === 0) return
        active = Math.max(0, Math.min(found.length - 1, active + by))
        foundList.positionViewAtIndex(active, ListView.Contain)
    }
    function choose(i, onCanvas, beside) {
        var hit = found[i]
        if (!hit || !view.session.ready) return
        chose = true
        var to = link
        close()
        var leaf = to ? view.leafOf(to.object) : null
        if (leaf && leaf.typeset) leaf.linkTo(to.pos, hit.row.obj + (hit.row.block ? "/" + hit.row.block : ""), hit.row.title, to.end)
        else if (to) view.hub.insertPageLink(to, hit.row.obj)
        else if (beside) view.whole.onOther({ found: hit.row, onCanvas: onCanvas })
        else view.showFound(hit.row, onCanvas)
    }
    // Left without choosing: back to where the keys went before.
    onClosed: {
        if (chose) return
        if (view.canvasOpen) view.canvasView.forceActiveFocus()
        else if (before) before.forceActiveFocus()
        else view.focusEditor()
    }
    property Item before: null
    onAboutToShow: before = view.Window.window ? view.Window.window.activeFocusItem : null

    contentItem: Column {
        TextField {
            id: findField
            objectName: "findField"
            width: parent.width
            height: 40
            leftPadding: 10; rightPadding: 10
            placeholderText: finder.link ? "link to…" : "find a page or board by its name"
            placeholderTextColor: view.th.dimmer
            color: view.th.text
            selectionColor: view.th.sel
            selectedTextColor: view.th.text
            font.family: view.proseFont
            font.pixelSize: 16
            background: null
            onTextEdited: finder.search()
            Keys.onPressed: function(event) {
                var cmd = (event.modifiers & Qt.ControlModifier) !== 0
                var ctl = view.emacsKeys && event.modifiers === Qt.MetaModifier
                if (event.key === Qt.Key_Down || (ctl && (event.key === Qt.Key_N || event.key === Qt.Key_S))) finder.step(1)
                else if (event.key === Qt.Key_Up || (ctl && (event.key === Qt.Key_P || event.key === Qt.Key_R))) finder.step(-1)
                else if (event.key === Qt.Key_PageDown) finder.step(8)
                else if (event.key === Qt.Key_PageUp) finder.step(-8)
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) finder.choose(finder.active, cmd, (event.modifiers & Qt.ShiftModifier) !== 0)
                else if (event.key === Qt.Key_Escape || (cmd && event.key === Qt.Key_K)) finder.close()
                else if (view.fields.press(findField, event)) {}
                // With nothing chosen.
                else if (ctl && event.key === Qt.Key_G) finder.close()
                else return
                event.accepted = true
            }
        }
        Rectangle { width: parent.width; height: 1; color: view.th.border }
        Item { width: 1; height: 5 }
        ListView {
            id: foundList
            objectName: "foundList"
            width: parent.width
            height: Math.min(contentHeight, 9 * 44, view.height - finder.y - 110)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: finder.found
            delegate: Rectangle {
                id: foundRow
                required property var modelData
                required property int index
                readonly property bool board: !modelData.row.block && view.isBoard(modelData.row)
                width: ListView.view ? ListView.view.width : 0
                height: 44
                radius: 8
                color: index === finder.active ? view.th.hover : "transparent"
                // A board is a small folder wash, a document a small sheet.
                Rectangle {
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: foundRow.board ? 18 : 14; height: foundRow.board ? 14 : 18
                    radius: 3
                    color: foundRow.board ? view.th.handle : view.th.bg
                    border.width: foundRow.board ? 0 : 1
                    border.color: view.th.faint
                }
                // A heading is a line of one.
                Rectangle {
                    visible: foundRow.modelData.row.block !== undefined
                    x: 15; y: 18
                    width: 8; height: 2
                    color: view.th.dimmer
                }
                Column {
                    x: 42
                    width: parent.width - x - 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1
                    Label {
                        width: parent.width
                        textFormat: Text.StyledText
                        text: Fuzzy.marked(foundRow.modelData.row.title, foundRow.modelData.at)
                        color: view.th.text
                        elide: Text.ElideRight
                        font.family: view.proseFont; font.pixelSize: 14
                    }
                    Label {
                        width: parent.width
                        visible: text !== ""
                        textFormat: Text.PlainText
                        text: foundRow.modelData.row.path
                        color: view.th.dimmer
                        elide: Text.ElideLeft
                        font.family: view.proseFont; font.pixelSize: 11
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    // The list moving under a still pointer is no choice.
                    onPositionChanged: function(m) { if (finder.moved(mapToItem(null, m.x, m.y))) finder.active = foundRow.index }
                    onClicked: function(m) { finder.choose(foundRow.index, (m.modifiers & Qt.ControlModifier) !== 0, (m.modifiers & Qt.ShiftModifier) !== 0) }
                }
            }
        }
        Label {
            visible: finder.found.length === 0
            width: parent.width
            wrapMode: Text.Wrap
            leftPadding: 10; topPadding: 8; bottomPadding: 12
            text: finder.link ? "nothing by that name" : "nothing by that name. what pages say is not searched here: open one and press " + (finder.mac ? "⌘F" : "Ctrl F") + "."
            color: view.th.dimmer
            font.family: view.proseFont; font.pixelSize: 13
        }
        Label {
            textFormat: Text.PlainText
            visible: !finder.link && finder.found.length > 0
            width: parent.width
            leftPadding: 10; topPadding: 7; bottomPadding: 3
            text: (finder.mac ? "⌘" : "Ctrl ") + "↩ shows it on its board"
            color: view.th.dimmer
            font.family: view.proseFont; font.pixelSize: 11
        }
    }
}
