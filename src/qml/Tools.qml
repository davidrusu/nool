import QtQuick
import QtQuick.Controls
import QtQuick.Shapes

// The ways around from where one is: over the page or the canvas of a side.
Row {
    id: tools
    property var view
    spacing: 8

    Parts.KbTool {
        view: tools.view
        objectName: "findButton"
        text: "find"
        onClicked: view.finder.ask(null)
        ToolTip.visible: hovered
        ToolTip.delay: 600
        ToolTip.text: "a page or board, by a few letters of its name (" + (view.finder.mac ? "⌘K" : "Ctrl+K") + ")"
    }
    Parts.KbTool {
        view: tools.view
        text: "pages"
        visible: !view.canvasOpen
        active: view.sidebarOpen
        onClicked: view.whole.listed = view.sidebarOpen = !view.sidebarOpen
        ToolTip.visible: hovered
        ToolTip.delay: 600
        ToolTip.text: view.sidebarOpen ? "hide the page list" : "the page list"
    }
    // The canvas's history, in place of the DAG if that is open.
    Parts.KbTool {
        view: tools.view
        id: historyTool
        text: "history"
        visible: view.canvasOpen
        active: view.canvasView.historyOpen && !view.spaceDagOpen
        leftPadding: 11; rightPadding: 11
        readonly property color ink: active ? view.th.accent : hovered ? view.th.text : tint
        contentItem: Row {
            spacing: 6
            Shape {
                width: 13; height: 13
                anchors.verticalCenter: parent.verticalCenter
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: historyTool.ink; fillColor: "transparent"; strokeWidth: 1.4
                    capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                    PathSvg { path: "M11.7 6.5A5.2 5.2 0 1 1 1.3 6.5A5.2 5.2 0 1 1 11.7 6.5ZM6.5 3.6v3.1l2 1.3" }
                }
            }
            Label {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: historyTool.text
                color: historyTool.ink
                font.family: view.proseFont; font.pixelSize: 13; font.weight: Font.Medium
            }
        }
        onClicked: {
            view.canvasView.historyOpen = view.spaceDagOpen || !view.canvasView.historyOpen
            view.spaceDagOpen = false
        }
        ToolTip.visible: hovered
        ToolTip.delay: 600
        ToolTip.text: "every change to boards and their layout, across the space"
    }
    // Where it is, whatever is open: pressed again, it goes on out.
    Parts.KbTool {
        view: tools.view
        text: "zoom out"
        visible: !tools.view.whole || tools.view.whole.width >= 600  // Esc does it as well
        onClicked: {
            if (!view.canvasOpen) view.zoomOutToCanvas()
            else if (view.spaceDagOpen) view.spaceDagOpen = false
            else view.canvasView.stepOut()
        }
        ToolTip.visible: hovered
        ToolTip.delay: 600
        ToolTip.text: view.canvasOpen ? "out to the board around it (Esc)" : "out to the card, then its board (Esc)"
    }
    Parts.KbTool {
        view: tools.view
        objectName: "spaceDagTool"
        text: "DAG"
        visible: view.canvasOpen
        active: view.spaceDagOpen
        onClicked: view.spaceDagOpen = !view.spaceDagOpen
        ToolTip.visible: hovered
        ToolTip.delay: 600
        ToolTip.text: view.spaceDagOpen ? "back to the boards" : "every edit in the space, drawn as a graph"
    }
    Parts.KbTool {
        view: tools.view
        text: "DAG"
        visible: view.currentPage !== "" && !view.canvasOpen
        active: view.dagOpen
        onClicked: view.dagOpen = !view.dagOpen
        ToolTip.visible: hovered
        ToolTip.delay: 600
        ToolTip.text: view.dagOpen ? "back to the page" : "every edit on this page, drawn as a graph"
    }
}
