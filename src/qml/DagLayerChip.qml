import QtQuick
import QtQuick.Controls
import "DagPaint.js" as Paint

// A layer in a DAG view's legend: its colour, name and op count. A click fades it.
Row {
    id: chip
    required property string modelData
    property var th
    property bool light: true
    property int count: 0
    property bool off: false
    signal toggled()
    spacing: 6
    height: 20
    opacity: off ? 0.35 : 1
    Rectangle {
        width: 8; height: 8; radius: 4
        anchors.verticalCenter: parent.verticalCenter
        color: Paint.colorOf(chip.modelData, chip.light)
    }
    Label {
        textFormat: Text.PlainText
        anchors.verticalCenter: parent.verticalCenter
        text: chip.modelData
        color: th.textMid
        font.family: Qt.application.font.family; font.pixelSize: 12
    }
    Label {
        textFormat: Text.PlainText
        anchors.verticalCenter: parent.verticalCenter
        text: chip.count.toLocaleString(Qt.locale(), "f", 0)
        color: th.dimmer
        font.family: Qt.application.font.family; font.pixelSize: 12
    }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: chip.toggled() }
    ToolTip.visible: hover.hovered
    ToolTip.delay: 600
    ToolTip.text: (Paint.layers[chip.modelData] || {}).what || chip.modelData
}
