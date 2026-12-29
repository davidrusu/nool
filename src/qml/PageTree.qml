import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// The pages of the space as a tree.
Rectangle {
    id: pageTree
    property var view
    readonly property alias count: pageList.count
    // The boards folded up here, by object; and each page's parent, for what is in them.
    property var folded: ({})
    property var parents: ({})
    Instantiator {
        id: every
        model: view.session.pagesView
        delegate: QtObject { required property var modelData }
        onObjectAdded: Qt.callLater(pageTree.learn)
        onObjectRemoved: Qt.callLater(pageTree.learn)
    }
    function learn() {
        var of = {}, trail = []
        for (var i = 0; i < every.count; i++) {
            var m = every.objectAt(i).modelData
            trail = trail.slice(0, m.depth)
            of[m.obj] = trail[m.depth - 1] || ""
            trail.push(m.obj)
        }
        parents = of
    }
    readonly property var holders: {
        var has = {}
        for (var o in parents) if (parents[o] !== "") has[parents[o]] = true
        return has
    }
    function away(obj) {
        for (var p = parents[obj]; p; p = parents[p]) if (folded[p]) return true
        return false
    }
    function fold(obj, on) {
        var f = Object.assign({}, folded)
        f[obj] = on
        folded = f
    }

    // Makes a page, or one on `parent`, and opens it to be written.
    property string made: ""
    function make(parent, plain) {
        view.trail.leave()
        view.titleField.commit()
        view.hub.call("canvas_create_doc", plain ? { parent: parent } : { parent: parent, typst: true }, function(r) {
            if (!r || !r.node) return
            pageTree.made = r.node
            view.readPage(r.node)
        })
    }
    Connections {
        target: pageTree.view
        function onCurrentPageChanged() {
            if (pageTree.made === "" || pageTree.view.currentPage !== pageTree.made) return
            pageTree.made = ""
            Qt.callLater(pageTree.view.enterPage)
        }
    }
    visible: view.sidebarOpen
    Layout.preferredWidth: view.workspace.narrow ? 170 : 220
    Layout.fillHeight: true
    color: view.th.panel

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 40
            Layout.leftMargin: 20
            Layout.rightMargin: 8
            Label {
                text: "pages"
                color: view.th.dim
                font.family: view.proseFont
                font.pixelSize: 12
                font.weight: Font.Medium
            }
            Item { Layout.fillWidth: true }
            Parts.KbTool {
                view: pageTree.view
                objectName: "newPageButton"
                text: "+"
                font.pixelSize: 17
                font.weight: Font.Normal
                implicitWidth: 24; implicitHeight: 24
                leftPadding: 0; rightPadding: 0
                onClicked: pageTree.make("", false)
                ToolTip.visible: hovered
                ToolTip.delay: 600
                ToolTip.text: "new page (right-click for a plain one)"
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: pageTree.make("", true) }
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 16
            visible: pageList.count === 0
            text: "no pages yet"
            wrapMode: Text.Wrap
            color: view.th.dim
            font.family: view.proseFont
            font.pixelSize: 12
        }

        ListView {
            id: pageList
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: view.session.pagesView
            clip: true
            property Item selectedRow: null
            // The thread follows you: an accent pill slides to the open page.
            Rectangle {
                id: threadPill
                parent: pageList.contentItem
                readonly property Item row: pageList.selectedRow
                visible: row !== null && row.isCurrent === true
                x: 10
                y: row ? row.y + (row.height - height) / 2 : 0
                width: 3; height: 14; radius: 1.5; z: 2
                color: view.th.accent
                Behavior on y { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            }

            delegate: Rectangle {
                id: pageRow
                // Roles are the page row's fields; `modelData`
                // carries them all (a `parent` role would shadow
                // Item.parent).
                required property var modelData
                readonly property string pageObj: modelData.obj
                readonly property string pageTitle: modelData.title || "untitled"
                readonly property int pageDepth: modelData.depth
                readonly property bool pageOrphan: modelData.orphan
                readonly property bool pageConflicted: modelData.conflicted

                readonly property bool isCurrent: pageObj === view.currentPage
                onIsCurrentChanged: if (isCurrent) pageList.selectedRow = pageRow
                width: ListView.view ? ListView.view.width : 0
                readonly property bool board: pageTree.holders[pageObj] === true || modelData.kind === "board"
                visible: !pageTree.away(pageObj)
                height: visible ? 30 : 0
                color: "transparent"
                // The selection: a soft rounded rect, inset from the edges.
                Rectangle {
                    anchors.fill: parent
                    anchors.leftMargin: 8; anchors.rightMargin: 8
                    anchors.topMargin: 1; anchors.bottomMargin: 1
                    radius: 8
                    color: pageRow.isCurrent ? view.th.hover
                         : pageRowArea.containsMouse ? Qt.rgba(0, 0, 0, view.light ? 0.025 : 0) : "transparent"
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 20 + pageRow.pageDepth * 16
                    anchors.rightMargin: 12
                    spacing: 6
                    Label {
                        visible: pageRow.pageOrphan
                        text: "⚑"
                        color: view.th.amber
                        font.pixelSize: 11
                        ToolTip.visible: orphanHover.hovered
                        ToolTip.delay: 600
                        ToolTip.text: "its parent page was deleted"
                        HoverHandler { id: orphanHover }
                    }
                    // A board: a small folder's wash, as in find. A click folds it up.
                    Rectangle {
                        visible: pageRow.board
                        Layout.preferredWidth: 14; Layout.preferredHeight: 11
                        radius: 2.5
                        color: folds.containsMouse ? view.th.dimmer : pageTree.folded[pageRow.pageObj] ? view.th.dimmer : view.th.handle
                        MouseArea {
                            id: folds
                            anchors.fill: parent; anchors.margins: -6
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: pageTree.fold(pageRow.pageObj, !pageTree.folded[pageRow.pageObj])
                        }
                        ToolTip.visible: folds.containsMouse
                        ToolTip.delay: 600
                        ToolTip.text: pageTree.folded[pageRow.pageObj] ? "show what is on it" : "fold it up"
                    }
                    Label {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: pageRow.modelData.title || "untitled"
                        elide: Text.ElideRight
                        color: pageRow.isCurrent ? view.th.text
                             : pageRow.modelData.title ? view.th.textMid : view.th.dimmer
                        font.family: view.proseFont
                        font.pixelSize: 13
                        font.weight: pageRow.isCurrent ? Font.Medium : Font.Normal
                    }
                    Parts.KbTool {
                        view: pageTree.view
                        text: "⋯"
                        visible: pageRowArea.containsMouse || hovered || rowMenu.visible
                        implicitWidth: 22; implicitHeight: 22
                        leftPadding: 0; rightPadding: 0
                        font.pixelSize: 14
                        onClicked: rowMenu.open()
                        Parts.NoolMenu {
                            view: pageTree.view
                            id: rowMenu
                            y: parent.height + 2
                            Parts.NoolMenuItem {
                                view: pageTree.view
                                text: "add sub-page"
                                onTriggered: {
                                    if (!pageRow.board) view.toast.show("“" + pageRow.pageTitle + "” is a board now: its own text is the first page on it", view.th.accent)
                                    pageTree.fold(pageRow.pageObj, false)
                                    pageTree.make(pageRow.pageObj, false)
                                }
                            }
                            Parts.NoolMenuItem {
                                view: pageTree.view
                                text: "delete"
                                tint: view.th.red
                                onTriggered: {
                                    // Never named: no question, as it can be brought back.
                                    if (pageRow.modelData.title || pageRow.board) { view.deleteConfirm.ask(pageRow.pageObj, pageRow.pageTitle); return }
                                    view.hub.openPage(pageRow.pageObj)
                                    view.hub.deletePage()
                                }
                            }
                        }
                    }
                }
                // A page born while you watch ties a little knot.
                Item {
                    x: 11; width: 1; height: parent.height
                    Parts.Ripple { view: pageTree.view; id: knot; tint: view.th.accent2; from: 6; to: 18 }
                }
                // Registered just after creation, not during it: writing these
                // tables from onCompleted, while the list rebuilds its rows on a
                // page change, crashed Qt 6.9's JS engine (a freed object in
                // QV4::Object::insertMember) when many pages changed at once.
                function register() {
                    if (!view || !pageObj) return // gone again before its turn came
                    view.maps.pageRowRegistry.set(pageObj, pageRow)
                    if (!view.maps.knownPages[pageObj]) {
                        view.maps.knownPages[pageObj] = true
                        if (Date.now() - view.joinedAt > 3000) knot.ping()
                    }
                }
                Component.onCompleted: Qt.callLater(register)
                Component.onDestruction: {
                    if (view.maps.pageRowRegistry.get(pageObj) === pageRow)
                        view.maps.pageRowRegistry.delete(pageObj)
                }

                MouseArea {
                    id: pageRowArea
                    anchors.fill: parent
                    z: -1
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    preventStealing: true
                    property point pressPos
                    property bool wasDrag: false
                    function track(mouse) {
                        var p = pageRowArea.mapToItem(view, mouse.x, mouse.y)
                        view.dragGhost.x = p.x
                        view.dragGhost.y = p.y
                        return p
                    }
                    onPressed: function(mouse) {
                        pressPos = Qt.point(mouse.x, mouse.y)
                        wasDrag = false
                    }
                    onPositionChanged: function(mouse) {
                        if (!pressed)
                            return
                        if (!wasDrag
                                && Math.abs(mouse.x - pressPos.x)
                                   + Math.abs(mouse.y - pressPos.y) > 8) {
                            wasDrag = true
                            view.pageDragObj = pageRow.pageObj
                        }
                        if (wasDrag) {
                            var p = track(mouse)
                            view.updatePageDragHover(p.x, p.y)
                        }
                    }
                    onReleased: function(mouse) {
                        if (view.pageDragObj !== "") {
                            var p = pageRowArea.mapToItem(view, mouse.x, mouse.y)
                            view.finishPageDrag(p.x, p.y)
                        }
                    }
                    onCanceled: {
                        view.pageDragObj = ""
                        view.hoverDrop = null
                    }
                    onClicked: function(mouse) {
                        if (wasDrag || !view.session.ready) return
                        if (mouse.modifiers & Qt.ShiftModifier) view.whole.onOther({ page: pageRow.pageObj })
                        else view.hub.openPage(pageRow.pageObj)
                    }
                }

                // Three drop zones (kb.js renderTree): top third
                // = before, bottom third = after, middle = INTO.
                readonly property bool dropHovered:
                    view.hoverDrop && view.hoverDrop.kind === "page"
                    && view.hoverDrop.obj === pageObj
                Rectangle {
                    visible: pageRow.dropHovered && view.hoverDrop.zone === "above"
                    anchors.top: parent.top
                    width: parent.width; height: 2; color: view.th.green
                }
                Rectangle {
                    visible: pageRow.dropHovered && view.hoverDrop.zone === "below"
                    anchors.bottom: parent.bottom
                    width: parent.width; height: 2; color: view.th.green
                }
                Rectangle {
                    visible: pageRow.dropHovered && view.hoverDrop.zone === "into"
                    anchors.fill: parent
                    color: "transparent"
                    border.color: view.th.amber
                    border.width: 1
                    radius: 4
                }
            }
        }

    }
}
