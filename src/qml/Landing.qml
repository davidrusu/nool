import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Before a space is open: which one, and under what name.
Item {
    id: landingPage
    property var view
    Layout.fillWidth: true
    Layout.fillHeight: true
    visible: view.joinedSpace === ""

    readonly property var recentSpaces:
        (view.session.backend && view.session.backend.recentSpaces) || []
    // Online or offline the view.hub takes edits. While delivery is still
    // connecting, the slow-start line promises "you can start writing":
    // past that point joining opens too (the view.hub is offline-first).
    readonly property bool ready: view.hubStatus === "online"
                                  || view.hubStatus === "offline"
                                  || (wakeTimer.slow && view.session.ready
                                      && view.hubStatus === "initialising")
    // A link (People page) is a name with a private space's secret, the channel of its editor list,
    // or both.
    readonly property var link: {
        var m = /^nool:([A-Za-z0-9._-]{1,64})(?:~([0-9a-f]{64}))?(?:#([0-9a-f]{64}))?$/.exec(spaceField.text.trim())
        return m && (m[2] || m[3]) ? { name: m[1], secret: m[2] || "", channel: m[3] || "" } : null
    }
    readonly property string spaceText: link ? link.name : spaceField.text.trim()
    readonly property bool making: !link && priv.on
    readonly property bool spaceValid: /^[A-Za-z0-9_-][A-Za-z0-9._-]{0,63}$/.test(spaceText)
                                       && (spaceText.length <= 47 || !making && !(link && link.secret))
    function join(space, by) {
        if (!view.session.ready) return
        view.justJoined = true
        view.hub.joinSpace(space, by || {})
    }
    function go() {
        var by = {}
        if (making) by.private = true
        if (link && link.secret) by.secret = link.secret
        if (link && link.channel) by.channel = link.channel
        join(spaceText, by)
    }
    // The logo pops out of its knot each time the landing appears.
    onVisibleChanged: if (visible) landingWord.open(); else { spaceField.text = ""; priv.on = false }

    ColumnLayout {
        id: landing
        anchors.centerIn: parent
        width: Math.min(360, parent.width - 48)
        spacing: 0

        NoolWord {
            view: landingPage.view
            id: landingWord
            objectName: "landingWord"
            Layout.alignment: Qt.AlignHCenter
            Component.onCompleted: open()
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 14
            text: "notes you write together."
            color: view.th.dim
            font.family: view.proseFont
            font.pixelSize: 15
        }

        Label {
            Layout.topMargin: 32
            text: "space"
            color: view.th.dim
            font.family: view.proseFont
            font.pixelSize: 12
            font.weight: Font.Medium
        }
        Parts.NoolField {
            view: landingPage.view
            id: spaceField
            objectName: "spaceField"
            Layout.fillWidth: true
            Layout.topMargin: 6
            placeholderText: "a name, or a link you were given"
            enabled: landingPage.ready
            onAccepted: if (joinButton.enabled) joinButton.clicked()
        }
        Label {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            Layout.topMargin: 6
            text: landingPage.spaceText !== "" && !landingPage.spaceValid
                  ? (landingPage.spaceText.indexOf("nool:") === 0 ? "this link is not whole. copy it again."
                     : spaceField.text.length > 47 ? "a shorter name, please" : "letters, numbers, dots and dashes only")
                  : landingPage.link ? "a link to " + landingPage.spaceText
                      + (landingPage.link.channel ? ", whose admins choose who can edit." : ", a private space.")
                  : priv.on ? "a new space. only people you give its link to can read it."
                  : "anyone who knows the name can read and write here."
            color: landingPage.spaceText !== "" && !landingPage.spaceValid
                   ? view.th.amber : view.th.dim
            wrapMode: Text.Wrap
            font.family: view.proseFont
            font.pixelSize: 12
        }

        // Who it is for. A link says so itself.
        Row {
            id: priv
            property bool on: false
            Layout.topMargin: 10
            visible: !landingPage.link
            spacing: 4
            Repeater {
                model: [["public", false], ["private", true]]
                Rectangle {
                    id: kind
                    required property var modelData
                    readonly property bool chosen: priv.on === modelData[1]
                    objectName: "space " + modelData[0]
                    width: kindLabel.implicitWidth + 20; height: 26; radius: 7
                    color: chosen ? view.th.hover : "transparent"
                    Label {
                        id: kindLabel
                        anchors.centerIn: parent
                        text: kind.modelData[0]
                        color: kind.chosen ? view.th.text : view.th.dim
                        font.family: view.proseFont; font.pixelSize: 12
                        font.weight: kind.chosen ? Font.Medium : Font.Normal
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: priv.on = kind.modelData[1] }
                }
            }
        }

        Label {
            Layout.topMargin: 20
            text: "you'll appear as"
            color: view.th.dim
            font.family: view.proseFont
            font.pixelSize: 12
            font.weight: Font.Medium
        }
        Item {
            Layout.fillWidth: true
            Layout.topMargin: 6
            implicitHeight: handleField.implicitHeight
            Parts.NoolField {
                view: landingPage.view
                id: handleField
                width: parent.width
                text: view.handle
                leftPadding: 38
                rightPadding: 40
                Parts.PeerDot { view: landingPage.view; name: view.handle || "?"; size: 20; border.width: 0
                          x: 10; anchors.verticalCenter: parent.verticalCenter }
                onTextEdited: view.handle = text.trim()
                onAccepted: if (joinButton.enabled) joinButton.clicked()
                transform: Translate { id: handleShift }
                // Roll a new name: the die spins, the old name slips up
                // and the new one rises into place.
                Item {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 36; height: 28
                    Dice { view: landingPage.view; id: die; anchors.centerIn: parent }
                    MouseArea {
                        id: dieArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { die.roll(); handleRoll.restart() }
                    }
                    ToolTip.visible: dieArea.containsMouse
                    ToolTip.delay: 600
                    ToolTip.text: "roll a new name"
                }
                SequentialAnimation {
                    id: handleRoll
                    ParallelAnimation {
                        NumberAnimation { target: handleField; property: "opacity"; to: 0.2; duration: 90 }
                        NumberAnimation { target: handleShift; property: "y"; to: -6; duration: 90 }
                    }
                    ScriptAction { script: view.handle = view.rollHandle() }
                    PropertyAction { target: handleShift; property: "y"; value: 6 }
                    ParallelAnimation {
                        NumberAnimation { target: handleField; property: "opacity"; to: 1; duration: 140 }
                        NumberAnimation { target: handleShift; property: "y"; to: 0; duration: 140
                                          easing.type: Easing.OutBack }
                    }
                }
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.topMargin: 6
            text: "a random name. roll for another."
            color: view.th.dim
            wrapMode: Text.Wrap
            font.family: view.proseFont
            font.pixelSize: 12
        }

        Button {
            id: joinButton
            objectName: "joinButton"
            Layout.fillWidth: true
            Layout.topMargin: 24
            implicitHeight: 36
            text: landingPage.making ? "make it" : landingPage.link || landingPage.recentSpaces.indexOf(landingPage.spaceText) >= 0 ? "open" : "join"
            enabled: landingPage.ready && landingPage.spaceValid
            onClicked: landingPage.go()
            font.family: view.proseFont
            font.pixelSize: 14
            font.weight: Font.DemiBold
            opacity: enabled ? 1 : 0.4
            Behavior on opacity { NumberAnimation { duration: 120 } }
            background: Rectangle {
                radius: 8
                color: joinButton.down ? Qt.darker(view.th.accent, 1.15)
                     : joinButton.hovered ? Qt.lighter(view.th.accent, 1.08) : view.th.accent
                Behavior on color { ColorAnimation { duration: 120 } }
            }
            contentItem: Item {
                Label {
                    textFormat: Text.PlainText
                    id: joinLabel
                    anchors.centerIn: parent
                    text: joinButton.text
                    color: view.th.onAccent
                    font: joinButton.font
                }
                // On hover, an arrow slides in: off you go.
                Label {
                    text: "→"
                    color: view.th.onAccent
                    font.pixelSize: 14
                    anchors.verticalCenter: parent.verticalCenter
                    opacity: joinButton.hovered && joinButton.enabled ? 1 : 0
                    x: joinLabel.x + joinLabel.width + (opacity > 0.5 ? 8 : 4)
                    Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                }
            }
        }

        // recent spaces: one click opens
        Label {
            Layout.topMargin: 24
            visible: landingPage.recentSpaces.length > 0
            text: "recent"
            color: view.th.dim
            font.family: view.proseFont
            font.pixelSize: 12
            font.weight: Font.Medium
        }
        Flow {
            Layout.fillWidth: true
            Layout.topMargin: 6
            visible: landingPage.recentSpaces.length > 0
            spacing: 6
            Repeater {
                model: landingPage.recentSpaces
                Rectangle {
                    id: spaceChip
                    required property string modelData
                    width: chipLabel.implicitWidth + 36
                    height: 26
                    radius: 13
                    Parts.Wave { view: landingPage.view; x: 7
                                 anchors.verticalCenter: parent.verticalCenter
                                 tint: landingPage.view.peerTint(spaceChip.modelData) }
                    color: chipArea.containsMouse ? view.th.accentSoft : view.th.card
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Label {
                        textFormat: Text.PlainText
                        id: chipLabel
                        x: 24
                        anchors.verticalCenter: parent.verticalCenter
                        text: landingPage.view.spaceName(spaceChip.modelData, landingPage.recentSpaces)
                              + (landingPage.view.isPrivate(spaceChip.modelData) ? "  private" : "")
                        color: chipArea.containsMouse ? view.th.accent : view.th.textMid
                        font.family: view.proseFont
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: chipArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        enabled: landingPage.ready
                        onClicked: landingPage.join(spaceChip.modelData)
                    }
                }
            }
        }

        // Only while waking up: a waving thread and a word, nothing once ready.
        Row {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 28
            spacing: 8
            visible: !landingPage.ready
            Parts.Wave {
                view: landingPage.view
                running: !landingPage.ready
                loops: 10
                anchors.verticalCenter: parent.verticalCenter
            }
            Label {
                textFormat: Text.PlainText
                text: wakeTimer.slow ? "still connecting — you can start writing" : "waking up…"
                color: view.th.dim
                font.family: view.proseFont
                font.pixelSize: 12
                anchors.verticalCenter: parent.verticalCenter
            }
            Timer {
                id: wakeTimer
                property bool slow: false
                interval: 11000
                running: !landingPage.ready
                onRunningChanged: if (running) slow = false
                onTriggered: slow = true
            }
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: landingPage.ready ? 32 : 8
            text: "works offline. syncs peer to peer."
            color: view.th.dimmer
            font.family: view.proseFont
            font.pixelSize: 12
        }
    }
}
