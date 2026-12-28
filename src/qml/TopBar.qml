import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes

// The bar along the top: the space, who is here, and what the page can do.
Rectangle {
    id: topBar
    property var view
    Layout.fillWidth: true
    implicitHeight: 44
    color: view.th.header
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: view.th.border }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 10
        spacing: 8

        // The clay ring is grey until Nool is online: clay is the others.
        NoolWord {
            view: topBar.view
            id: headerLogo
            visible: view.joinedSpace !== ""
            xHeight: 12
            Layout.rightMargin: 4
            readonly property string st: view.hubStatus
            clay: st === "online" ? view.th.accent2 : view.th.faint
            Behavior on clay { ColorAnimation { duration: 240 } }
            HoverHandler { id: logoHover }
            ToolTip.visible: logoHover.hovered
            ToolTip.delay: 600
            ToolTip.text: headerLogo.st === "online" ? "online"
                        : headerLogo.st === "offline" ? "offline — edits are saved here and sync later"
                        : "connecting…"
        }
        // Where one was before, and on again.
        Row {
            visible: view.joinedSpace !== ""
            Repeater {
                model: [{ name: "goBack", text: "‹", tip: "back", mac: " (⌘[)", keys: " (Alt+←)" },
                        { name: "goForward", text: "›", tip: "forward", mac: " (⌘])", keys: " (Alt+→)" }]
                Parts.KbTool {
                    required property var modelData
                    readonly property bool on: modelData.name === "goBack" ? view.trail.back : view.trail.forward
                    view: topBar.view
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
        // The space chip doubles as "switch space".
        Rectangle {
            id: spaceChipHeader
            visible: view.joinedSpace !== ""
            Layout.leftMargin: 4
            implicitWidth: spaceChipLabel.implicitWidth + 32
            implicitHeight: 24
            // The space's thread: it waves while the space catches up.
            Parts.Wave { view: topBar.view; x: 5; anchors.verticalCenter: parent.verticalCenter
                         tint: view.peerTint(view.joinedSpace); running: view.catchingUp }
            radius: 12
            color: spaceChipArea.containsMouse ? view.th.hover : view.th.card
            Behavior on color { ColorAnimation { duration: 120 } }
            Label {
                textFormat: Text.PlainText
                id: spaceChipLabel
                x: 22
                anchors.verticalCenter: parent.verticalCenter
                text: view.spaceName(view.joinedSpace)
                color: view.th.textMid
                font.family: view.proseFont
                font.pixelSize: 12
            }
            MouseArea {
                id: spaceChipArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { view.lastSpace = ""; view.hub.leaveSpace() }
            }
            ToolTip.visible: spaceChipArea.containsMouse
            ToolTip.delay: 600
            ToolTip.text: view.catchingUp ? "catching up with others in this space…" : "switch space"
            // A space joined by hand gets a little burst.
            Sparkle { view: topBar.view; id: joinSpark; x: 8; y: parent.height / 2 }
            NumberAnimation { id: chipPop; target: spaceChipHeader; property: "scale"
                              from: 0.9; to: 1; duration: 220; easing.type: Easing.OutBack }
            Connections {
                target: view
                function onJoinedSpaceChanged() {
                    if (view.joinedSpace !== "" && view.justJoined) {
                        view.justJoined = false
                        chipPop.start()
                        joinSpark.burst()
                    }
                }
            }
        }
        Label {
            objectName: "readOnlyNote"
            visible: view.readOnly && view.joinedSpace !== ""
            Layout.leftMargin: 4
            text: view.locked ? "waiting to be let in" : "read only"
            color: readOnlyHover.hovered ? view.th.text : view.th.dim
            font.family: view.proseFont
            font.pixelSize: 12
            HoverHandler { id: readOnlyHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: view.peoplePanel.ask() }
            ToolTip.visible: readOnlyHover.hovered
            ToolTip.delay: 600
            ToolTip.text: view.locked ? "click to see how that stands" : "only this space's editors can change it; click to ask"
        }
        // Someone waits for an answer from this user, an admin.
        Label {
            objectName: "askingNote"
            visible: view.asking > 0 && view.joinedSpace !== ""
            Layout.leftMargin: 4
            text: view.asking === 1 ? "someone asks to join" : view.asking + " people ask to join"
            color: askingHover.hovered ? view.th.text : view.th.dim
            font.family: view.proseFont
            font.pixelSize: 12
            HoverHandler { id: askingHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: view.peoplePanel.ask() }
        }
        Item { Layout.fillWidth: true }
        Row {
            visible: view.uploading
            spacing: 6
            Parts.Wave { view: topBar.view; running: view.uploading; anchors.verticalCenter: parent.verticalCenter }
            Label { text: "uploading image…"; color: view.th.dim; font.pixelSize: 12
                    font.family: view.proseFont; anchors.verticalCenter: parent.verticalCenter }
        }
        // Who else is here: overlapping avatar dots; a newcomer pops in.
        Row {
            id: peerStack
            spacing: -5
            Layout.rightMargin: 4
            visible: view.presence.length > 0
            Repeater {
                model: view.presence
                delegate: Parts.PeerDot {
                    view: topBar.view
                    required property var modelData
                    size: 22
                    name: modelData.name || "peer"
                    fresh: view.greetPeer(name)
                    HoverHandler { id: peerHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: view.followPeer(parent.modelData) }
                    ToolTip.visible: peerHover.hovered
                    ToolTip.delay: 300
                    ToolTip.text: name
                }
            }
        }
        // Offline is a nap, not an alarm.
        Rectangle {
            visible: opacity > 0
            opacity: view.hubStatus === "offline" ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 200 } }
            implicitWidth: napRow.implicitWidth + 16
            implicitHeight: 24
            radius: 12
            color: view.th.card
            Row {
                id: napRow
                anchors.centerIn: parent
                spacing: 6
                Parts.Moon { view: topBar.view; sky: view.th.card; anchors.verticalCenter: parent.verticalCenter }
                Label { text: "offline"; color: view.th.dim; font.pixelSize: 12
                        font.family: view.proseFont }
            }
            HoverHandler { id: napHover }
            ToolTip.visible: napHover.hovered
            ToolTip.delay: 600
            ToolTip.text: "edits are saved here and sync when you're back"
        }
        Parts.KbTool {
            view: topBar.view
            objectName: "findButton"
            text: "Find"
            visible: view.joinedSpace !== ""
            onClicked: view.finder.ask(null)
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: "a document or board, by a few letters of its name (" + (view.finder.mac ? "⌘K" : "Ctrl+K") + ")"
        }
        Parts.KbTool {
            view: topBar.view
            text: "pages"
            visible: view.joinedSpace !== "" && !view.canvasOpen
            active: view.sidebarOpen
            onClicked: view.sidebarOpen = !view.sidebarOpen
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: view.sidebarOpen ? "hide the page list" : "the page list"
        }
        Parts.KbTool {
            view: topBar.view
            text: "zoom out"
            visible: view.joinedSpace !== "" && !view.canvasOpen
            onClicked: view.zoomOutToCanvas()
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: "out to the card, then its board (Esc)"
        }
        // The canvas's history: grey with a clock; open, a soft fill (never the accent).
        Parts.KbTool {
            view: topBar.view
            id: historyTool
            text: "History"
            visible: view.joinedSpace !== "" && view.canvasOpen
            active: view.canvasView.historyOpen
            leftPadding: 11; rightPadding: 11
            readonly property color ink: active || hovered ? view.canvasView.fg : view.canvasView.muted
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
            background: Rectangle {
                radius: 9
                color: historyTool.active || historyTool.hovered ? view.canvasView.soft : "transparent"
            }
            onClicked: view.canvasView.historyOpen = !view.canvasView.historyOpen
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: "every change to boards and their layout, across the space"
        }
        Parts.KbTool {
            view: topBar.view
            objectName: "spaceDagTool"
            text: "DAG"
            visible: view.joinedSpace !== "" && view.canvasOpen
            active: view.spaceDagOpen
            onClicked: view.spaceDagOpen = !view.spaceDagOpen
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: view.spaceDagOpen ? "back to the boards" : "every edit in the space, drawn as a graph"
        }
        Parts.KbTool {
            view: topBar.view
            text: "DAG"
            visible: view.joinedSpace !== "" && view.currentPage !== "" && !view.canvasOpen
            active: view.dagOpen
            onClicked: view.dagOpen = !view.dagOpen
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: view.dagOpen ? "back to the page" : "every edit on this page, drawn as a graph"
        }
        // Lights on / lights off.
        Parts.KbTool {
            view: topBar.view
            id: themeButton
            implicitWidth: 28
            leftPadding: 0; rightPadding: 0
            onClicked: { view.light = !view.light; themeTurn.restart() }
            contentItem: Item {
                Parts.Sun { view: topBar.view; anchors.centerIn: parent; visible: !view.light; rotation: themeButton.turn }
                Parts.Moon { view: topBar.view; anchors.centerIn: parent; visible: view.light; tint: view.th.dim
                       sky: themeButton.hovered ? view.th.hover : view.th.header
                       rotation: themeButton.turn }
            }
            property real turn: 0
            NumberAnimation { id: themeTurn; target: themeButton; property: "turn"
                              from: -90; to: 0; duration: 200; easing.type: Easing.OutCubic }
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: view.light ? "lights off" : "lights on"
        }
        Parts.KbTool {
            view: topBar.view
            id: moreButton
            objectName: "moreButton"
            text: "⋯"
            font.pixelSize: 16
            implicitWidth: 28
            leftPadding: 0; rightPadding: 0
            onClicked: moreMenu.open()
            Parts.NoolMenu {
                view: topBar.view
                id: moreMenu
                y: moreButton.height + 4
                x: moreButton.width - width
                Parts.NoolMenuItem {
                    view: topBar.view
                    objectName: "peopleItem"
                    text: "people"
                    enabled: view.joinedSpace !== ""
                    onTriggered: view.peoplePanel.ask()
                }
                Parts.NoolMenuItem {
                    view: topBar.view
                    objectName: "trashItem"
                    text: "trash"
                    enabled: view.joinedSpace !== ""
                    onTriggered: view.trashPanel.ask()
                }
                Parts.NoolMenuItem {
                    view: topBar.view
                    objectName: "agentsItem"
                    text: "agents"
                    onTriggered: view.agentsPanel.ask()
                }
                Parts.NoolMenuItem {
                    view: topBar.view
                    objectName: "networkToggle"
                    text: view.session.backend && view.session.backend.offline ? "go online" : "go offline"
                    enabled: view.session.ready && (view.hubStatus === "online" || view.hubStatus === "offline")
                    onTriggered: view.hub.setOffline(!(view.session.backend && view.session.backend.offline))
                }
                Parts.NoolMenuItem {
                    view: topBar.view
                    text: "switch space"
                    enabled: view.joinedSpace !== ""
                    onTriggered: { view.lastSpace = ""; view.hub.leaveSpace() }
                }
            }
        }
    }
}
