import QtQuick
import QtQuick.Controls.Basic

// The space's deleted pages and boards: to read, and to put back.
Panel {
    id: tp
    objectName: "trashPanel"
    component Quiet: Panel.Quiet { panel: tp }
    component Act: Panel.Act { panel: tp }

    property var pages: []
    property bool known: false
    property string problem: ""
    property int asked: 0

    function ask() {
        known = false
        pages = []
        problem = ""
        open()
        read()
    }
    function read() {
        var mine = ++asked
        hub.direct("trash", {}, function(r) {
            if (mine !== tp.asked) return
            // The same again leaves the rows alone.
            if (JSON.stringify(r.pages || []) !== JSON.stringify(tp.pages)) tp.pages = r.pages || []
            tp.known = true
        }, function(e) { if (mine === tp.asked) tp.problem = tp.said(e) })
    }
    function putBack(page) {
        problem = ""
        view.putBack(page.obj, page.title, function() { tp.read() }, function(e) { tp.problem = tp.said(e); tp.read() })
    }
    function about(page) {
        var on = view.titleOf(page.parent)
        return (page.author || "someone") + ", " + when(Number(page.at_ms)) + (on ? ", from " + on : "")
             + (page.edited ? " · edited since it was deleted" : "")
    }

    contentItem: Item {
        implicitHeight: body.implicitHeight + 40
        Column {
            id: body
            x: 24; y: 20
            width: parent.width - 48
            spacing: 14

            Column {
                width: parent.width
                spacing: 4
                Text {
                    text: "trash"
                    color: tp.th.text
                    font.family: tp.proseFont; font.pixelSize: 17; font.weight: Font.DemiBold
                }
                Quiet {
                    objectName: "trashNote"
                    width: parent.width
                    text: !tp.known ? "" : tp.pages.length === 0 ? "nothing here has been deleted."
                        : "what is deleted stays here until someone puts it back. the space's history keeps it, so the trash cannot be emptied."
                }
            }

            Rectangle { visible: list.visible; width: parent.width; height: 1; color: tp.th.border }

            ListView {
                id: list
                objectName: "trashList"
                width: parent.width
                height: Math.min(contentHeight, Math.max(88, tp.room - 140))
                visible: count > 0
                clip: true
                model: tp.pages
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    readonly property bool board: modelData.kind === "board"
                    width: list.width; height: 48; radius: 8
                    color: area.containsMouse ? tp.th.hover : "transparent"
                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        // A board with no text of its own has nothing to read.
                        enabled: row.modelData.body
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { tp.close(); tp.view.readPage(row.modelData.obj) }
                    }
                    Column {
                        x: 8; anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x - back.width - 18
                        spacing: 2
                        Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                               leftPadding: row.board ? 20 : 0
                               // A board: as in the list of pages.
                               Rectangle { visible: row.board; y: 3; width: 14; height: 11; radius: 2.5; color: tp.th.handle }
                               text: row.modelData.title || "untitled"
                               color: tp.th.text; font.family: tp.proseFont; font.pixelSize: 13; font.weight: Font.Medium }
                        Quiet { width: parent.width; wrapMode: Text.NoWrap; elide: Text.ElideRight; text: tp.about(row.modelData) }
                    }
                    Act {
                        id: back
                        objectName: "putBack"
                        visible: !tp.view.readOnly
                        anchors.right: parent.right; anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: "put back"
                        onClicked: tp.putBack(row.modelData)
                    }
                }
            }

            Quiet {
                objectName: "trashProblem"
                visible: text !== ""
                width: parent.width
                color: tp.th.text
                text: tp.problem
            }
        }
    }
}
