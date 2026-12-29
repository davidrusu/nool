import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Before a space is open: which one, and under what name.
Item {
    id: landingPage
    property var view
    Layout.fillWidth: true
    Layout.fillHeight: true

    // The one used last first.
    readonly property var recentSpaces: {
        var all = Array.from((view.session.backend && view.session.backend.recentSpaces) || []), kept = view.whole.kept
        function at(s) { return kept[s] ? kept[s].at : 0 }
        return all.sort(function(a, b) { return at(b) - at(a) })
    }
    // The one that has the name written.
    readonly property string known: link ? "" : recentSpaces.find(function(s) { return s === spaceField.text.trim() || s.split("~")[0] === landingPage.spaceText }) || ""
    // Online or offline the view.hub takes edits. While delivery is still
    // connecting, the slow-start line promises "you can start writing":
    // past that point joining opens too (the view.hub is offline-first).
    readonly property bool ready: view.hubStatus === "online"
                                  || view.hubStatus === "offline"
                                  || (wakeTimer.slow && view.session.ready
                                      && view.hubStatus === "initialising")
    // A link (People page) is a name with the space's secret; or, for one that goes by a list on the
    // chain, with the id of the space it comes from and the list's channel.
    readonly property var link: {
        // Wherever it is in what was pasted, a mail or two of it, and broken over two lines.
        var one = /nool:([A-Za-z0-9._-]{1,64})~(?:([0-9a-f]{64})(?![0-9a-f#])|([0-9a-f]{16})#([0-9a-f]{64})(?![0-9a-f]))/i
        var m = one.exec(spaceField.text) || one.exec(spaceField.text.replace(/\s+/g, ""))
        return !m ? null : m[2] ? { name: m[1], by: { secret: m[2] } } : { name: m[1], by: { origin: m[3], channel: m[4] } }
    }
    // Blanks in a name become dashes.
    readonly property string spaceText: link ? link.name : spaceField.text.trim().replace(/\s+/g, "-")
    readonly property bool spaceValid: /^[A-Za-z0-9_-][A-Za-z0-9._-]{0,46}$/.test(spaceText)
    // Why the last one did not open: the bar for errors is with the pages, not to be seen from here.
    property string refused: ""
    function join(space, by) {
        if (!view.session.ready) return
        view.whole.justJoined = true
        refused = ""
        view.hub.joinSpace(space, by || {}, function(e) { landingPage.refused = view.errText(e) })
    }
    function go() {
        join(known || spaceText, link ? link.by : {})
    }
    // The logo pops out of its knot each time the landing appears.
    onVisibleChanged: if (visible) { landingWord.open(); start() } else { spaceField.text = ""; refused = "" }
    onReadyChanged: start()
    function start() { if (visible && ready && !handleField.activeFocus) spaceField.forceActiveFocus() }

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
            text: "working it out together"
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
            placeholderText: "a link, or a name for a new one"
            enabled: landingPage.ready
            onTextEdited: {
                landingPage.refused = ""
                if (!/\S\s/.test(text) || /nool:/i.test(text)) return
                var at = cursorPosition
                text = text.replace(/^\s+/, "").replace(/\s/g, "-")
                cursorPosition = Math.min(at, text.length)
            }
            onAccepted: if (joinButton.enabled) joinButton.clicked()
        }
        Label {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            Layout.topMargin: 6
            text: landingPage.refused !== "" ? landingPage.refused
                  : landingPage.spaceText !== "" && !landingPage.spaceValid
                  ? (/nool:/i.test(spaceField.text) || /[0-9a-f]{24}$/.test(landingPage.spaceText) ? "this link is not whole. copy it again."
                     : spaceField.text.length > 47 ? "a shorter name, please" : "letters, numbers, dots and dashes only")
                  : landingPage.link ? "a link to " + landingPage.spaceText
                      + (landingPage.link.by.channel ? ". its admins see that you ask, and let you in." : ".")
                  : landingPage.known !== "" ? "you have a space of this name: this opens it."
                  : landingPage.spaceText !== "" ? "a new space. only people with its link can find it."
                  : "paste the link you were given, or name a space to start one."
            objectName: "spaceHint"
            color: landingPage.refused !== "" || landingPage.spaceText !== "" && !landingPage.spaceValid
                   ? view.th.amber : view.th.dim
            wrapMode: Text.Wrap
            font.family: view.proseFont
            font.pixelSize: 12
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
                maximumLength: 40
                width: parent.width
                text: view.whole.handle
                leftPadding: 38
                rightPadding: 40
                Parts.PeerDot { view: landingPage.view; name: view.whole.handle || "?"; size: 20; border.width: 0
                          x: 10; anchors.verticalCenter: parent.verticalCenter }
                property bool own: false  // typed, not rolled
                onTextEdited: { own = true; view.whole.handle = text.trim() }
                // Come to by Tab, a rolled name is typed over.
                onActiveFocusChanged: if (activeFocus && !own && focusReason !== Qt.MouseFocusReason) selectAll()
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
                        onClicked: { handleField.own = false; die.roll(); handleRoll.restart() }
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
                    ScriptAction { script: view.whole.handle = view.whole.rollHandle() }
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
            text: "the name others see. type your own, or roll for another."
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
            text: landingPage.link || landingPage.known !== "" || landingPage.spaceText === "" ? "open" : "start it"
            enabled: landingPage.ready && landingPage.spaceValid
            onClicked: landingPage.go()
            font.family: view.proseFont
            font.pixelSize: 14
            font.weight: Font.DemiBold
            readonly property color primary: view.light ? view.th.accent : "#b0523c"
            background: Rectangle {
                radius: 8
                color: !joinButton.enabled ? view.th.hover : joinButton.down ? Qt.darker(joinButton.primary, 1.15)
                     : joinButton.hovered ? Qt.darker(joinButton.primary, 1.08) : joinButton.primary
                Behavior on color { ColorAnimation { duration: 120 } }
            }
            contentItem: Item {
                Label {
                    textFormat: Text.PlainText
                    id: joinLabel
                    anchors.centerIn: parent
                    text: joinButton.text
                    color: joinButton.enabled ? "#ffffff" : view.th.dim
                    font: joinButton.font
                }
                // On hover, an arrow slides in: off you go.
                Label {
                    text: "→"
                    color: "#ffffff"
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
                                 tint: landingPage.view.whole.tint(spaceChip.modelData) }
                    color: chipArea.containsMouse ? view.th.accentSoft : view.th.card
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Label {
                        textFormat: Text.PlainText
                        id: chipLabel
                        x: 24
                        anchors.verticalCenter: parent.verticalCenter
                        text: landingPage.view.spaceName(spaceChip.modelData, landingPage.recentSpaces)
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
                    ToolTip.visible: chipArea.containsMouse && ToolTip.text !== ""
                    ToolTip.delay: 600
                    ToolTip.text: {
                        var k = landingPage.view.whole.kept[spaceChip.modelData]
                        return k ? "last open " + Qt.formatDateTime(new Date(k.at), "d MMM, hh:mm") : ""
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
            horizontalAlignment: Text.AlignHCenter
            lineHeight: 1.4
            text: "works offline. syncs peer to peer.\npowered by λ"
            color: view.th.dimmer
            font.family: view.proseFont
            font.pixelSize: 12
        }
    }
}
