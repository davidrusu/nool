import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Along the top of a side, where there are two: where it is, and the ways around from there.
Rectangle {
    id: sideBar
    property var view
    readonly property color ink: view.active ? view.th.text : view.th.dim
    implicitHeight: 36
    color: view.th.header
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: view.th.border }
    // Keys go to this side.
    Rectangle { objectName: "activeLine"; visible: view.active; width: parent.width; height: 2; color: view.th.accent4 }

    // The boards it is in, from the space on: { title, go }.
    readonly property var path: view.canvasOpen
        ? view.canvasView.crumbs.map(function(c) { return { title: c.title, go: function() { view.canvasView.goCrumb(c) } } })
        : [{ title: view.spaceName(view.joinedSpace), go: function() { view.showFound({ obj: view.canvasView.rootId, parents: true }) } }]
            .concat(view.parentTrail.map(function(p) { return { title: p.title || "untitled", go: function() { view.showFound({ obj: p.obj, parents: true }) } } }),
                    view.currentPage === "" ? [] : [{ title: view.pageName || "untitled", go: function() {} }])
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 6
        spacing: 6
        Ways { view: sideBar.view }
        // Too long for its room, it loses its middle first.
        Row {
            id: crumbs
            objectName: "sidePath"
            Layout.fillWidth: true
            Layout.leftMargin: 4
            clip: true
            // (With little of it the bar above has the space's name.)
            readonly property var shown: width < 260 ? sideBar.path.slice(-1) : sideBar.path.length > 3 ? [sideBar.path[0], null].concat(sideBar.path.slice(-1)) : sideBar.path
            Repeater {
                model: crumbs.shown.length
                Row {
                    id: crumb
                    required property int index
                    readonly property var at: crumbs.shown[index] || null
                    readonly property bool last: index === crumbs.shown.length - 1
                    Label {
                        visible: crumb.index > 0
                        text: "  ›  "
                        color: view.th.faint
                        font.family: view.proseFont; font.pixelSize: 13
                    }
                    Label {
                        textFormat: Text.PlainText
                        text: crumb.at ? crumb.at.title : "…"
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, crumb.last ? Math.max(60, crumbs.width - crumb.x - 24) : 140)
                        color: crumb.last ? sideBar.ink : over.hovered && crumb.at ? view.th.text : view.th.dim
                        font.family: view.proseFont; font.pixelSize: 13
                        font.weight: crumb.last ? Font.DemiBold : Font.Normal
                        HoverHandler { id: over; enabled: !crumb.last && crumb.at !== null; cursorShape: Qt.PointingHandCursor }
                        TapHandler { enabled: over.enabled; onTapped: crumb.at.go() }
                    }
                }
            }
        }
        Tools { view: sideBar.view; spacing: 0 }
        Parts.KbTool {
            view: sideBar.view
            objectName: "closeSide"
            text: "×"
            font.pixelSize: 16
            implicitWidth: 26
            leftPadding: 0; rightPadding: 0
            focusPolicy: Qt.NoFocus
            onClicked: view.whole.close(view.seat)
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: "close this side" + (view.emacsKeys ? " (C-x 0)" : "")
        }
    }
}
