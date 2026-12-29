import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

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
        Ways { visible: !view.whole.two && view.joinedSpace !== ""; view: topBar.view }
        // The space, by name: a click shows all of it.
        Rectangle {
            id: spaceChipHeader
            visible: view.joinedSpace !== ""
            Layout.leftMargin: 4
            // In a narrow window its name gives way.
            Layout.fillWidth: true
            Layout.minimumWidth: 64
            Layout.maximumWidth: implicitWidth
            implicitWidth: Math.ceil(spaceChipLabel.implicitWidth) + 32
            implicitHeight: 24
            // The space's thread: it waves while the space catches up.
            Parts.Wave { view: topBar.view; x: 5; anchors.verticalCenter: parent.verticalCenter
                         tint: view.whole.tint(view.joinedSpace); running: view.catchingUp }
            radius: 12
            color: spaceChipArea.containsMouse ? view.th.hover : view.th.card
            Behavior on color { ColorAnimation { duration: 120 } }
            Label {
                textFormat: Text.PlainText
                id: spaceChipLabel
                x: 22
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 32
                elide: Text.ElideRight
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
                onClicked: view.goHome()
            }
            ToolTip.visible: spaceChipArea.containsMouse
            ToolTip.delay: 600
            ToolTip.text: view.catchingUp ? "catching up with others in this space…" : "the whole space"
            // A space joined by hand gets a little burst.
            Sparkle { view: topBar.view; id: joinSpark; x: 8; y: parent.height / 2 }
            NumberAnimation { id: chipPop; target: spaceChipHeader; property: "scale"
                              from: 0.9; to: 1; duration: 220; easing.type: Easing.OutBack }
            Connections {
                target: view
                function onJoinedSpaceChanged() {
                    if (view.joinedSpace !== "" && view.whole.justJoined) {
                        view.whole.justJoined = false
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
                    fresh: view.whole.greetPeer(name)
                    HoverHandler { id: peerHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: view.followPeer(parent.modelData) }
                    ToolTip.visible: peerHover.hovered
                    ToolTip.delay: 300
                    ToolTip.text: name + (modelData.page === view.currentPage && !view.canvasOpen ? ", on this page" : view.titleOf(modelData.page) ? ", on " + view.titleOf(modelData.page) : "")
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
            Label { id: napRow; anchors.centerIn: parent; text: "offline"; color: view.th.dim; font.pixelSize: 12
                    font.family: view.proseFont }
            HoverHandler { id: napHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: if (view.session.backend && view.session.backend.offline) view.hub.setOffline(false) }
            ToolTip.visible: napHover.hovered
            ToolTip.delay: 600
            ToolTip.text: "edits are saved here and sync when you're back" + (view.session.backend && view.session.backend.offline ? ": click to go online" : "")
        }
        Tools { visible: !view.whole.two && view.joinedSpace !== ""; view: topBar.view }
        // Lights on / lights off.
        Parts.KbTool {
            view: topBar.view
            id: themeButton
            implicitWidth: 28
            leftPadding: 0; rightPadding: 0
            onClicked: { view.whole.light = !view.light; themeTurn.restart() }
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
                width: 200
                Parts.NoolMenuItem {
                    view: topBar.view
                    objectName: "peopleItem"
                    text: "people"
                    enabled: view.joinedSpace !== ""
                    onTriggered: view.peoplePanel.ask()
                }
                Parts.NoolMenuItem {
                    view: topBar.view
                    objectName: "sidesItem"
                    text: view.whole.two ? "one side" : "two sides"
                    enabled: view.whole.two || view.whole.canSplit
                    onTriggered: view.whole.two ? view.whole.close(1 - view.whole.here) : view.whole.split()
                }
                Parts.NoolMenuItem {
                    view: topBar.view
                    objectName: "commentsItem"
                    visible: !view.canvasOpen && view.comments.length > 0
                    height: visible ? implicitHeight : 0
                    text: view.commentsShut || view.threads.length === 0 ? "comments" : view.showResolved ? "hide resolved comments" : "resolved comments"
                    onTriggered: view.askComments()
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
                    objectName: "spellingToggle"
                    text: view.whole.checksSpelling ? "stop checking spelling" : "check spelling"
                    onTriggered: view.whole.checksSpelling = !view.whole.checksSpelling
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
                    objectName: "keysItem"
                    text: "keys"
                    onTriggered: view.keysPanel.open()
                }
                Parts.NoolMenuItem {
                    view: topBar.view
                    text: "switch space"
                    enabled: view.joinedSpace !== ""
                    onTriggered: { view.whole.leaveSpace() }
                }
            }
        }
    }
}
