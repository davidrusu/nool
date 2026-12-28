import QtQuick
import QtQuick.Controls
import QtQuick.Shapes

// Beside a block, while it is of use: a sign, which says what it is when the pointer rests on it.
// (A file of its own: Qt 6.9 crashes on a component within an inline one of another file.)
Item {
    id: sb
    property var view
    property string words
    property bool code: false   // `</>`, not a speech bubble
    property bool of: true      // the pointer or the caret is in the block
    readonly property alias hovered: sbArea.containsMouse
    readonly property color tint: hovered ? view.th.text : view.th.dim
    signal act()
    width: 20; height: 20
    opacity: of || hovered ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: 120 } }
    Parts.Bubble { visible: !sb.code; view: sb.view; anchors.centerIn: parent; tint: sb.tint }
    Shape {
        visible: sb.code
        anchors.centerIn: parent
        width: 16; height: 14
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: sb.tint; strokeWidth: 1.4; fillColor: "transparent"
            capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
            PathSvg { path: "M4.5 3.5 1 7l3.5 3.5M11.5 3.5 15 7l-3.5 3.5M9.3 2 6.7 12" }
        }
    }
    MouseArea {
        id: sbArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: sb.act()
    }
    // Over the block it is of, and never the line above or the one beside.
    Loader {
        active: sb.hovered
        sourceComponent: ToolTip {
            parent: sb
            visible: true
            delay: 500
            x: -width - 4; y: (sb.height - height) / 2
            height: 24
            leftPadding: 8; rightPadding: 8; topPadding: 0; bottomPadding: 0
            contentItem: Text {
                textFormat: Text.PlainText
                text: sb.words
                color: sb.view.th.textSoft
                font.family: sb.view.proseFont; font.pixelSize: 12
                verticalAlignment: Text.AlignVCenter
            }
            background: Rectangle { color: sb.view.th.bg; radius: 6; border.color: sb.view.th.border }
        }
    }
}
