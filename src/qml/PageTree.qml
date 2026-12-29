import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// The pages of the space as a tree.
Rectangle {
    id: pageTree
    property var view
    readonly property alias count: pageList.count
    // The rows, the page that says how the others are typeset last. A new lot leaves the list
    // where it was scrolled to.
    property var rows: []
    readonly property var given: view.session.pagesView
    onGivenChanged: {
        var y = pageList.contentY, all = given && given.filter ? Array.from(given) : given
        var late = Array.isArray(all) ? all.findIndex(function(r, i) { return r.kind === "formatting" && r.depth === 0 && !(all[i + 1] && all[i + 1].depth) }) : -1
        if (late >= 0) all.push(all.splice(late, 1)[0])
        rows = all
        pageList.forceLayout()
        pageList.contentY = Math.max(0, Math.min(y, pageList.contentHeight - pageList.height))
    }
    // The open page in sight, once its row is there.
    function toOpen() {
        for (var i = 0; rows && i < rows.length; i++)
            if (rows[i].obj === view.currentPage && !away(rows[i].obj)) pageList.positionViewAtIndex(i, ListView.Contain)
    }
    onVisibleChanged: if (visible) Qt.callLater(toOpen)
    // The boards folded up here, by object; and each page's parent, for what is in them.
    property var folded: ({})
    property var parents: ({})
    property var kinds: ({})
    property var order: []
    Instantiator {
        id: every
        model: pageTree.rows
        delegate: QtObject { required property var modelData }
        onObjectAdded: Qt.callLater(pageTree.learn)
        onObjectRemoved: Qt.callLater(pageTree.learn)
    }
    function learn() {
        var of = {}, trail = [], what = {}, all = []
        for (var i = 0; i < every.count; i++) {
            var m = every.objectAt(i).modelData
            trail = trail.slice(0, m.depth)
            of[m.obj] = trail[m.depth - 1] || ""
            trail.push(m.obj)
            what[m.obj] = m.kind
            all.push(m.obj)
        }
        kinds = what
        order = all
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

    property string renaming: ""  // the page whose name is a field now
    // Makes a page, or one on `parent`, and opens it to be written.
    property string made: ""
    function make(parent, plain) {
        view.trail.leave()
        view.titleField.commit()
        create(plain ? { parent: parent } : { parent: parent, typst: true })
    }
    function create(what) {
        view.hub.call("canvas_create_doc", what, function(r) {
            if (!r || !r.node) return
            view.listChanged()
            pageTree.made = what.like ? "" : r.node
            view.readPage(r.node)
        })
    }
    function isBoard(obj) { return holders[obj] === true || kinds[obj] === "board" }
    // Said when a page becomes a board by what is put on it.
    function nowBoard(obj) {
        fold(obj, false)
        if (!isBoard(obj)) view.toast.show("“" + view.titleOf(obj) + "” is a board now: its own text is the first page on it", view.th.accent)
    }
    // A board opens as one, a page to be read; or on the other side.
    function show(obj, beside) {
        var board = { obj: obj, parents: true }
        if (beside) view.whole.onOther(isBoard(obj) ? { found: board } : { page: obj })
        else if (isBoard(obj)) view.showFound(board)
        else view.hub.openPage(obj)
    }

    // Where a page dropped at `at` in `row` goes: { target, zone } for the hub, and { obj, depth },
    // the row and how far in the line for it is drawn. Under an open board's name is the first
    // place on it. Under the last page on a board, further left is after that board.
    function dropAt(row, at) {
        var obj = row.pageObj, to = { kind: "page", obj: obj, target: obj, depth: row.pageDepth }
        if (obj === view.pageDragObj) return null
        to.zone = at.y < row.height * 0.3 ? "above" : at.y > row.height * 0.7 ? "below" : "into"
        if (to.zone !== "below") return to
        var kids = childrenOf(obj)
        if (kids.length > 0 && !folded[obj]) return Object.assign(to, { target: kids[0], zone: "above", line: "below", depth: to.depth + 1 })
        while (to.depth > 0 && at.x < 20 + to.depth * 16 && childrenOf(parents[to.target]).pop() === to.target)
            to = Object.assign(to, { target: parents[to.target], depth: to.depth - 1 })
        return to
    }
    function childrenOf(obj) { return order.filter(function(o) { return parents[o] === obj }) }
    Connections {
        target: pageTree.view
        function onCurrentPageChanged() {
            Qt.callLater(pageTree.toOpen)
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
            model: pageTree.rows
            clip: true
            property Item selectedRow: null
            // The open page can be seen in it, wherever it was opened from.
            function showOpen() { var i = pageTree.rows.findIndex(function(r) { return r.obj === view.currentPage }); if (i >= 0) positionViewAtIndex(i, ListView.Contain) }
            Connections { target: pageTree.view; function onCurrentPageChanged() { Qt.callLater(pageList.showOpen) } }
            onVisibleChanged: if (visible) Qt.callLater(showOpen)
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
                readonly property bool board: pageTree.isBoard(pageObj)
                readonly property bool formatting: modelData.kind === "formatting"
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
                    Loader {
                        active: pageTree.renaming === pageRow.pageObj
                        visible: active
                        Layout.fillWidth: true
                        sourceComponent: Parts.NoolField {
                            view: pageTree.view
                            implicitHeight: 24; leftPadding: 6; rightPadding: 6
                            font.pixelSize: 13
                            text: pageRow.modelData.title
                            Component.onCompleted: { forceActiveFocus(); selectAll() }
                            function done(save) {
                                if (pageTree.renaming !== pageRow.pageObj) return
                                pageTree.renaming = ""
                                var t = text.trim()
                                if (save && t !== pageRow.modelData.title) view.hub.call("canvas_rename", { node: pageRow.pageObj, title: t }, view.listChanged)
                                view.takeKeys()
                            }
                            onAccepted: done(true)
                            onActiveFocusChanged: if (!activeFocus) done(true)
                            Keys.onEscapePressed: done(false)
                        }
                    }
                    Label {
                        textFormat: Text.PlainText
                        visible: pageTree.renaming !== pageRow.pageObj
                        Layout.fillWidth: true
                        text: pageRow.modelData.title || "untitled"
                        elide: Text.ElideRight
                        color: pageRow.isCurrent ? view.th.text
                             : pageRow.modelData.title && !pageRow.formatting ? view.th.textMid : view.th.dimmer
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
                                    pageTree.nowBoard(pageRow.pageObj)
                                    pageTree.make(pageRow.pageObj, false)
                                }
                            }
                            Parts.NoolMenuItem {
                                view: pageTree.view
                                text: "rename…"
                                onTriggered: pageTree.renaming = pageRow.pageObj
                            }
                            Parts.NoolMenuItem {
                                view: pageTree.view
                                text: "duplicate"
                                visible: !pageRow.board && !pageRow.formatting
                                height: visible ? implicitHeight : 0
                                onTriggered: pageTree.create({ parent: pageTree.parents[pageRow.pageObj] || "", like: pageRow.pageObj })
                            }
                            Parts.NoolMenuItem {
                                view: pageTree.view
                                text: "delete"
                                tint: view.th.red
                                onTriggered: {
                                    // Never named: no question, as it can be brought back.
                                    if (pageRow.modelData.title || pageRow.board) view.deleteConfirm.ask(pageRow.pageObj, pageRow.pageTitle)
                                    else view.hub.deletePage(pageRow.pageObj)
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
                        if (!(mouse.buttons & Qt.LeftButton))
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
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: function(mouse) {
                        if (mouse.button === Qt.RightButton) { rowMenu.open(); return }
                        if (wasDrag || !view.session.ready) return
                        pageTree.show(pageRow.pageObj, mouse.modifiers & Qt.ShiftModifier)
                    }
                }

                // Three drop zones (kb.js renderTree): top third
                // = before, bottom third = after, middle = INTO.
                readonly property bool dropHovered:
                    view.hoverDrop && view.hoverDrop.kind === "page"
                    && view.hoverDrop.obj === pageObj
                Rectangle {
                    // As far in as what it stands between: on the board, or beside it.
                    visible: pageRow.dropHovered && view.hoverDrop.zone !== "into"
                    x: 20 + (visible ? view.hoverDrop.depth : 0) * 16
                    y: visible && (view.hoverDrop.line || view.hoverDrop.zone) === "above" ? 0 : parent.height - height
                    width: parent.width - x - 12; height: 2; radius: 1; color: view.th.green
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
