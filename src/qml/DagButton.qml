import QtQuick
import QtQuick.Controls

// A quiet text button of the DAG views.
Rectangle {
    id: button
    property var th
    property string text: ""
    property string tip: ""
    signal clicked()
    implicitWidth: Math.max(28, label.implicitWidth + 16)
    implicitHeight: 28
    radius: 8
    color: area.containsMouse ? th.hover : "transparent"
    Label {
        id: label
        textFormat: Text.PlainText
        anchors.centerIn: parent
        text: button.text
        color: area.containsMouse ? th.text : th.textSoft
        font.family: Qt.application.font.family
        font.pixelSize: button.text.length === 1 ? 16 : 13
        font.weight: Font.Medium
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: button.clicked()
    }
    ToolTip.visible: area.containsMouse && tip !== ""
    ToolTip.delay: 600
    ToolTip.text: tip
}
