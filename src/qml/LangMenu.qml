import QtQuick
import QtQuick.Controls

// Which language a piece of code is in.
Popup {
    id: langMenu
    property var view
    property var target: null
    padding: 4
    background: Rectangle {
        color: view.th.bg; radius: 8; border.color: view.th.border
        Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                    radius: 9; z: -1; color: "#000000"; opacity: view.light ? 0.06 : 0.3 }
    }
    function openFor(leaf, anchor) {
        target = leaf
        parent = anchor
        x = anchor.width - 110
        y = anchor.height + 2
        open()
    }
    contentItem: Column {
        Repeater {
            model: ["plain", "python", "javascript", "rust", "c"]
            delegate: Rectangle {
                required property var modelData
                width: 120; height: 28; radius: 6
                color: langRowArea.containsMouse ? view.th.hover : "transparent"
                Label {
                    textFormat: Text.PlainText
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: parent.modelData
                    color: langMenu.target && (langMenu.target.language || "plain") === parent.modelData
                           ? view.th.accent : view.th.text
                    font.family: "Menlo"
                    font.pixelSize: 12
                }
                MouseArea {
                    id: langRowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: {
                        if (view.session.ready && langMenu.target)
                            view.setKind(
                                langMenu.target.object,
                                parent.modelData === "plain"
                                    ? "" : "lang:" + parent.modelData)
                        langMenu.close()
                    }
                }
            }
        }
    }
}
