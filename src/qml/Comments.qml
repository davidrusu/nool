import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Markup.js" as Markup

// The comments on the page, beside it.
Rectangle {
    id: commentsRail
    property var view
    Layout.preferredWidth: view.workspace.narrow ? 200 : 260
    Layout.fillHeight: true
    visible: view.threads.length > 0 && !view.commentsShut
    color: view.th.panel

    // What is commented on, in a line: a figure by its caption, and not by its code.
    function brief(quote) {
        var caption = /^#figure\([^]*\bcaption:\s*\[([^\]]+)/.exec(quote)
        if (caption) return caption[1].replace(/\s+/g, " ").trim()
        if (/^\s*#(align|figure|image)\(/.test(quote) && /\bimage\(/.test(quote)) return "picture"
        if (/^\s*#(figure\(\s*)?(table|grid)\(/.test(quote)) return "table"
        if (/^\s*```/.test(quote)) return "code"
        if (!view.typst.document) return quote.replace(/\s+/g, " ").trim()
        return Markup.said(quote).text.replace(/\uFFFC/g, "\u2026").replace(/\s+/g, " ").trim() || quote.trim()
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        RowLayout {
            Layout.preferredHeight: 40
            Layout.leftMargin: 22
            spacing: 6
            Label {
                text: "comments"
                color: view.th.dim
                font.family: view.proseFont; font.pixelSize: 12
                font.weight: Font.Medium
            }
            Label {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                text: view.threads.filter(function(c) { return !c.resolved }).length || ""
                color: view.th.dimmer
                font.family: view.proseFont; font.pixelSize: 12
            }
            Parts.KbTool {
                view: commentsRail.view
                objectName: "commentsShut"
                text: "\u2715"
                Layout.rightMargin: 6
                onClicked: view.whole.commentsShut = true
                ToolTip.visible: hovered
                ToolTip.delay: 600
                ToolTip.text: "put them away: they are under \u22ef"
            }
        }

        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: view.threads
            clip: true
            spacing: 8
            leftMargin: 10
            rightMargin: 10

            delegate: Rectangle {
                id: commentCard
                required property var modelData
                width: ListView.view ? ListView.view.width - 20 : 0
                implicitHeight: cardCol.implicitHeight + 24
                radius: 8
                color: view.th.bg
                border.color: view.threadLit === modelData.tag ? view.th.accent2 : view.th.border
                clip: true
                readonly property bool gone: modelData.fragments.length === 0  // the words it is on
                readonly property bool settled: !!modelData.resolved && !resolving
                // The words it is about show which they are.
                HoverHandler { onHoveredChanged: view.threadLit = hovered ? commentCard.modelData.tag : view.threadLit === commentCard.modelData.tag ? "" : view.threadLit }
                TapHandler { onTapped: replyField.forceActiveFocus() }
                // Resolving is the win: the check draws itself, a
                // little burst, the card folds away — then it's sent.
                SequentialAnimation {
                    id: resolveAnim
                    ScriptAction { script: { resolveCheck.draw(); resolveSpark.burst() } }
                    PauseAnimation { duration: 380 }
                    ParallelAnimation {
                        NumberAnimation { target: commentCard; property: "opacity"; to: 0; duration: 180 }
                        NumberAnimation { target: commentCard; property: "implicitHeight"; to: 0
                                          duration: 200; easing.type: Easing.OutCubic }
                    }
                    ScriptAction { script: commentCard.send() }
                }
                // Once, and also when the rail rebuilds mid-animation.
                property bool resolving: false
                function send() {
                    if (resolving && view.session.ready) view.hub.resolveComment(modelData.tag)
                    resolving = false
                }
                Component.onDestruction: send()

                ColumnLayout {
                    id: cardCol
                    x: 12; y: 12
                    width: parent.width - 24
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        // The quoted text, as a highlighter stroke.
                        Label {
                            textFormat: Text.PlainText
                            id: quoteLabel
                            Layout.fillWidth: true
                            objectName: "commentQuote"
                            text: commentsRail.brief(commentCard.gone ? commentCard.modelData.was_on || ""
                                                                      : commentCard.modelData.fragments[0].quote)
                            font.strikeout: commentCard.gone
                            elide: Text.ElideRight
                            color: view.th.amberText
                            font.family: view.proseFont
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            leftPadding: 6; rightPadding: 6; topPadding: 1; bottomPadding: 1
                            background: Rectangle {
                                color: view.th.amberBg; radius: 3
                                width: Math.min(parent.width, quoteLabel.implicitWidth)
                                Rectangle { anchors.bottom: parent.bottom; width: parent.width
                                            height: 2; radius: 1; color: view.th.accent2 }
                            }
                            MouseArea {
                                anchors.fill: parent
                                enabled: !commentCard.gone
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    var f = commentCard.modelData.fragments[0]
                                    if (f) view.bring(f.obj)
                                }
                            }
                        }
                        Rectangle {
                            objectName: "resolveButton"
                            visible: !commentCard.settled
                            Layout.alignment: Qt.AlignTop
                            implicitWidth: 24; implicitHeight: 24; radius: 12
                            color: resolveArea.containsMouse ? view.th.greenBg : "transparent"
                            Behavior on color { ColorAnimation { duration: 120 } }
                            Parts.CheckMark {
                                view: commentsRail.view
                                id: resolveCheck
                                anchors.centerIn: parent
                                rest: resolveArea.containsMouse ? view.th.green : view.th.faint
                            }
                            Sparkle { view: commentsRail.view; id: resolveSpark; x: 12; y: 12 }
                            MouseArea {
                                id: resolveArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: if (!commentCard.resolving) { commentCard.resolving = true; resolveAnim.start() }
                            }
                            ToolTip.visible: resolveArea.containsMouse
                            ToolTip.delay: 600
                            ToolTip.text: "resolve"
                        }
                    }
                    Label {
                        objectName: "commentGone"
                        visible: commentCard.gone
                        text: "this text was removed"
                        color: view.th.dimmer; font.family: view.proseFont; font.pixelSize: 11
                    }
                    RowLayout {
                        visible: commentCard.settled
                        spacing: 8
                        Label { text: "resolved"; color: view.th.dimmer; font.family: view.proseFont; font.pixelSize: 11 }
                        Label {
                            objectName: "reopenButton"
                            text: "open again"
                            color: reopenArea.containsMouse ? view.th.text : view.th.dim
                            font.family: view.proseFont; font.pixelSize: 11; font.weight: Font.Medium
                            MouseArea { id: reopenArea; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: view.hub.reopenComment(commentCard.modelData.tag) }
                        }
                    }
                    Repeater {
                        model: commentCard.modelData.messages
                        ColumnLayout {
                            id: msg
                            required property var modelData
                            required property int index
                            // The name heads each run of one person's messages;
                            // unsigned messages (older threads) show bare.
                            readonly property string author: modelData.author || ""
                            readonly property bool heads: author !== "" && (index === 0
                                || (commentCard.modelData.messages[index - 1].author || "") !== author)
                            Layout.fillWidth: true
                            Layout.topMargin: heads && index > 0 ? 4 : 0
                            spacing: 1
                            Label {
                                textFormat: Text.PlainText
                                objectName: "commentAuthor"
                                visible: msg.heads
                                text: msg.author
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                color: view.th.dim
                                font.family: view.proseFont
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }
                            Label {
                                textFormat: Text.PlainText
                                Layout.fillWidth: true
                                text: msg.modelData.text
                                wrapMode: Text.Wrap
                                color: view.th.text
                                font.family: view.proseFont
                                font.pixelSize: 13
                                lineHeight: 1.25
                            }
                        }
                    }
                    // Grows with what is written in it.
                    TextArea {
                        id: replyField
                        wrapMode: TextEdit.Wrap
                        selectionColor: view.th.sel; selectedTextColor: view.th.text
                        Layout.fillWidth: true
                        Layout.topMargin: 2
                        placeholderText: commentCard.modelData.messages.length
                                         ? "reply…" : "comment…"
                        placeholderTextColor: view.th.dimmer
                        font.family: view.proseFont
                        font.pixelSize: 13
                        color: view.th.text
                        leftPadding: 8; rightPadding: 8; topPadding: 5; bottomPadding: 5
                        background: Rectangle {
                            radius: 6
                            color: replyField.activeFocus ? view.th.bg : view.th.card
                            border.color: replyField.activeFocus ? view.th.accent : "transparent"
                        }
                        function send() {
                            if (view.session.ready && text.trim() !== "") {
                                view.hub.replyComment(commentCard.modelData.tag, text)
                                if (commentCard.modelData.resolved) view.hub.reopenComment(commentCard.modelData.tag)
                                text = ""
                            }
                        }
                        onTextChanged: view.maps.replyDrafts[commentCard.modelData.tag] = text
                        objectName: "replyField"
                        onActiveFocusChanged: {
                            if (activeFocus) view.replyFocusTag = commentCard.modelData.tag
                            else Qt.callLater(view.dropReplyFocusIfGone)
                        }
                        Keys.onReturnPressed: send()
                        Keys.onEnterPressed: send()
                        // Back to the text it is about.
                        Keys.onEscapePressed: {
                            var f = commentCard.modelData.fragments[0]
                            view.replyFocusTag = ""
                            focus = false
                            if (f) view.focusBlockAt(f.obj, f.end)
                        }
                        Keys.onPressed: function(event) { event.accepted = view.fields.press(replyField, event) }
                        Component.onCompleted: {
                            var tag = commentCard.modelData.tag
                            text = view.maps.replyDrafts[tag] || ""
                            var take = false
                            if (view.newComment === tag && view.commentArmedAt > 0) {
                                view.commentArmedAt = 0
                                text = view.commentBuffer
                                view.commentBuffer = ""
                                take = true
                            } else if (view.replyFocusTag === tag) {
                                take = true
                            }
                            cursorPosition = text.length
                            // Later: the rail may only now be turning visible.
                            if (take) Qt.callLater(function() { replyField.forceActiveFocus() })
                        }
                    }
                }
            }
        }
    }
}
