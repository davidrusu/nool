import QtQuick
import QtQuick.Controls

// Where one was before, and on again.
Row {
    id: ways
    property var view
    Repeater {
        model: [{ name: "goBack", text: "‹", tip: "back", mac: " (⌘[)", keys: " (Alt+←)" },
                { name: "goForward", text: "›", tip: "forward", mac: " (⌘])", keys: " (Alt+→)" }]
        Parts.KbTool {
            required property var modelData
            readonly property bool on: modelData.name === "goBack" ? view.trail.back : view.trail.forward
            view: ways.view
            objectName: modelData.name
            text: modelData.text
            font.pixelSize: 18
            implicitWidth: 26
            leftPadding: 0; rightPadding: 0
            enabled: on
            opacity: on ? 1 : 0.35
            focusPolicy: Qt.NoFocus
            onClicked: view.trail[modelData.name]()
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: modelData.tip + (view.mac ? modelData.mac : modelData.keys)
        }
    }
}
