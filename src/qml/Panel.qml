import QtQuick
import QtQuick.Controls.Basic

// A panel over the space: who may edit it, where a document stands, the trash, agents.
Popup {
    id: panel
    property var view
    readonly property var hub: view.hub
    readonly property var th: view.th
    readonly property bool light: view.light
    readonly property string proseFont: view.proseFont
    readonly property string space: view.joinedSpace
    property real wide: 560
    readonly property real room: parent ? parent.height - y - 24 : 600  // the tallest it may be
    onSpaceChanged: close()
    onAboutToHide: view.stayPut()
    onClosed: view.takeKeys()

    parent: view
    x: Math.round((view.width - width) / 2)
    y: Math.round(Math.max(12, Math.min(90, view.height * 0.1)))
    width: Math.min(wide, view.width - 32)
    height: Math.min(implicitHeight, room)
    modal: true
    focus: true
    padding: 0
    background: Rectangle {
        color: panel.th.bg; radius: 12; border.color: panel.th.border
        Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                    radius: 13; z: -1; color: "#000000"; opacity: panel.light ? 0.06 : 0.3 }
    }
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, panel.light ? 0.08 : 0.35) }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 90 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 70 } }

    // When, as one would say it.
    function when(ms) {
        var min = Math.floor((Date.now() - ms) / 60000)
        if (min < 1) return "just now"
        if (min < 60) return min + " min ago"
        if (min < 24 * 60) return Math.floor(min / 60) + " h ago"
        if (min < 7 * 24 * 60) return Math.floor(min / 1440) + " d ago"
        return "on " + new Date(ms).toLocaleDateString(Qt.locale("en_US"), "d MMM yyyy")
    }
    function said(e) { return e && (e.message || e.detail) || "that did not work" }

    component Quiet: Text {
        property var panel
        textFormat: Text.PlainText
        color: panel.th.dim
        font.family: panel.proseFont
        font.pixelSize: 12
        wrapMode: Text.Wrap
    }
    component Act: Rectangle {
        id: a
        property var panel
        property string text: ""
        property bool strong: false
        property bool quiet: false
        property color tint: panel.th.text
        signal clicked()
        implicitWidth: width; implicitHeight: height
        width: label.implicitWidth + (quiet ? 16 : 24); height: quiet ? 24 : 30; radius: quiet ? 6 : 8
        // Clay, in the dark too: there the theme's is as light as words are.
        readonly property color primary: panel.light ? panel.th.accent : "#b0523c"
        color: strong ? (area.containsMouse ? Qt.darker(primary, 1.08) : primary) : area.containsMouse ? panel.th.hover : "transparent"
        border.color: strong || quiet ? "transparent" : panel.th.border
        Text { id: label; anchors.centerIn: parent; text: a.text; textFormat: Text.PlainText
               color: a.strong ? "#ffffff" : a.quiet && !area.containsMouse ? a.panel.th.dim : a.tint
               font.family: a.panel.proseFont; font.pixelSize: a.quiet ? 12 : 13; font.weight: Font.Medium }
        MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: a.clicked() }
    }
}
