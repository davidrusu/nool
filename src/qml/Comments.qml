import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Markup.js" as Markup
import "KbText.js" as KbText

// The comments on the page, beside it.
Rectangle {
    id: commentsRail
    property var view
    // By its edge it is drawn out, to half of the window: the page is what one came for.
    readonly property real most: Math.max(least, view.workspace.width / 2)
    readonly property real least: 180
    Layout.preferredWidth: view.whole.commentsWide > 0 ? Math.max(least, Math.min(most, view.whole.commentsWide)) : view.workspace.narrow ? 200 : 260
    Layout.fillHeight: true
    visible: view.threads.length > 0 && !view.commentsShut
    color: view.th.panel
    property string rewording: ""  // the message of one's own that is written again: its thread and lead

    property Item read: null       // the message that words are chosen in

    // The cards stay when something is said in one: who writes there goes on.
    property var tags: []
    readonly property string all: view.threads.map(function(c) { return c.tag }).join(" ")
    // Nor does one move from under the pointer: a new one is below them till that is gone.
    onAllChanged: order()
    HoverHandler { id: over; onHoveredChanged: commentsRail.order() }
    function order() {
        var now = all === "" ? [] : all.split(" ")
        if (over.hovered) {
            var were = tags.filter(function(t) { return now.indexOf(t) >= 0 })
            now = were.concat(now.filter(function(t) { return were.indexOf(t) < 0 }))
        }
        if (now.join(" ") !== tags.join(" ")) tags = now
    }

    // Return says what is written in `field`; with shift it is a new line.
    function enter(field, event, say) {
        if (!(event.modifiers & Qt.ShiftModifier)) { say(); return }
        field.remove(field.selectionStart, field.selectionEnd)
        field.insert(field.cursorPosition, "\n")
    }

    MouseArea {
        id: edge
        objectName: "commentsEdge"
        property real held: 0
        z: 1
        width: 9; height: parent.height
        hoverEnabled: true
        preventStealing: true
        cursorShape: Qt.SplitHCursor
        onPressed: function(m) { held = m.x }
        onPositionChanged: function(m) {
            if (pressed) view.whole.commentsWide = Math.max(commentsRail.least, Math.min(commentsRail.most, commentsRail.width - m.x + held))
        }
        onDoubleClicked: view.whole.commentsWide = 0
        Rectangle { x: -1; width: 1; height: parent.height; visible: edge.containsMouse || edge.pressed; color: view.th.faint }
    }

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
            Label {
                objectName: "resolvedToo"
                visible: view.resolvedCount > 0
                text: view.showResolved ? "hide resolved" : view.resolvedCount + " resolved"
                color: resolvedArea.containsMouse ? view.th.text : view.th.dimmer
                font.family: view.proseFont; font.pixelSize: 12
                MouseArea {
                    id: resolvedArea
                    anchors.fill: parent; anchors.margins: -6
                    hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: view.showResolved = !view.showResolved
                }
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
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: commentsRail.tags
            // What was asked for on the page is in view.
            function goThere() {
                var i = commentsRail.tags.indexOf(view.threadAsked)
                if (i >= 0 && commentsRail.visible) { forceLayout(); positionViewAtIndex(i, ListView.Contain) }
            }
            readonly property var asked: [view.threadAsked, commentsRail.visible]
            onAskedChanged: Qt.callLater(goThere)
            clip: true
            spacing: 8
            leftMargin: 10
            rightMargin: 10

            delegate: Rectangle {
                id: commentCard
                required property string modelData  // its tag
                // As it is now; and as it was, while it goes.
                property var thread: ({ tag: modelData, fragments: [], messages: [], resolved: false })
                readonly property var now: view.threads.filter(function(c) { return c.tag === modelData })[0] || null
                onNowChanged: {
                    if (!now) return
                    thread = now
                    // It is settled, and still to be seen.
                    if (opacity < 1 && !resolving) { opacity = 1; implicitHeight = Qt.binding(function() { return cardCol.implicitHeight + 24 }) }
                }
                // Where one writes stays in view, however long it grows.
                function keepIn() {
                    var list = ListView.view
                    if (list && replyField.activeFocus && y + height + 8 > list.contentY + list.height) list.contentY = y + height + 8 - list.height
                }
                onHeightChanged: Qt.callLater(keepIn)
                width: ListView.view ? ListView.view.width - 20 : 0
                implicitHeight: cardCol.implicitHeight + 24
                radius: 8
                color: view.th.bg
                border.color: view.threadLit === modelData ? view.th.accent2 : view.th.border
                clip: true
                readonly property bool gone: thread.fragments.length === 0  // the words it is on
                readonly property bool settled: !!thread.resolved && !resolving
                // The words it is about show which they are.
                HoverHandler { onHoveredChanged: view.threadLit = hovered ? commentCard.thread.tag : view.threadLit === commentCard.thread.tag ? "" : view.threadLit }
                TapHandler { onTapped: if (!commentsRail.read || commentsRail.read.selectedText === "") replyField.forceActiveFocus() }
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
                    if (resolving && view.session.ready) view.hub.resolveComment(modelData)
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
                            text: commentsRail.brief(commentCard.gone ? commentCard.thread.was_on || ""
                                                                      : commentCard.thread.fragments[0].quote)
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
                                    var f = commentCard.thread.fragments[0]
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
                        text: "what this was about is gone"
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
                                        onClicked: view.hub.reopenComment(commentCard.thread.tag) }
                        }
                    }
                    Repeater {
                        model: commentCard.thread.messages
                        ColumnLayout {
                            id: msg
                            required property var modelData
                            required property int index
                            // The name heads each run of one person's messages;
                            // unsigned messages (older threads) show bare.
                            readonly property string author: modelData.author || ""
                            readonly property bool heads: author !== "" && (index === 0
                                || (commentCard.thread.messages[index - 1].author || "") !== author)
                            Layout.fillWidth: true
                            Layout.topMargin: heads && index > 0 ? 4 : 0
                            spacing: 1
                            // One's own can be written again, or taken back.
                            readonly property string key: commentCard.thread.tag + " " + (modelData.lead || "")
                            readonly property bool own: !!modelData.lead && author !== "" && author === view.whole.handle && !view.readOnly
                            readonly property bool open: own && commentsRail.rewording === key
                            function reword() {
                                view.maps.replyDrafts[key] = modelData.text
                                commentsRail.rewording = key
                            }
                            function finish(text) {
                                var tag = commentCard.thread.tag, last = commentCard.thread.messages.length === 1
                                commentsRail.rewording = ""
                                if (text === null || text.trim() === modelData.text) return
                                view.hub.rewordComment(tag, modelData.lead, text.trim())
                                // As a reply does: it is there to be read again.
                                if (commentCard.thread.resolved && text.trim() !== "") view.hub.reopenComment(tag)
                                if (text.trim() === "" && last) view.hub.resolveComment(tag)
                            }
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
                            Loader {
                                Layout.fillWidth: true
                                active: msg.open
                                visible: active
                                sourceComponent: TextArea {
                                    id: rewordField
                                    objectName: "rewordField"
                                    wrapMode: TextEdit.Wrap
                                    selectionColor: view.th.sel; selectedTextColor: view.th.text
                                    placeholderText: "Return takes it back"
                                    placeholderTextColor: view.th.dimmer
                                    font.family: view.proseFont
                                    font.pixelSize: 13
                                    color: view.th.text
                                    leftPadding: 8; rightPadding: 8; topPadding: 5; bottomPadding: 5
                                    background: Rectangle { radius: 6; color: view.th.bg; border.color: view.th.accent }
                                    onTextChanged: view.maps.replyDrafts[msg.key] = text
                                    Keys.onReturnPressed: function(event) { commentsRail.enter(rewordField, event, function() { msg.finish(text) }) }
                                    Keys.onEnterPressed: function(event) { commentsRail.enter(rewordField, event, function() { msg.finish(text) }) }
                                    Keys.onEscapePressed: msg.finish(null)
                                    Keys.onPressed: function(event) { event.accepted = view.fields.press(rewordField, event) }
                                    Component.onCompleted: {
                                        text = view.maps.replyDrafts[msg.key] || ""
                                        cursorPosition = text.length
                                        forceActiveFocus()
                                    }
                                }
                            }
                            // Its words can be chosen, and copied. (Only rich text has room between its lines.)
                            TextEdit {
                                id: words
                                objectName: "commentText"
                                visible: !msg.open
                                readOnly: true
                                selectByMouse: true
                                selectionColor: view.th.sel; selectedTextColor: view.th.text
                                textFormat: TextEdit.RichText
                                text: "<p style=\"line-height:125%; white-space:pre-wrap\">" + KbText.esc(msg.modelData.text).replace(/\n/g, "<br>") + "</p>"
                                onSelectedTextChanged: if (selectedText !== "") commentsRail.read = words
                                Keys.onEscapePressed: view.leaveWriting()
                                Keys.onPressed: function(event) { event.accepted = view.fields.press(words, event) }
                                Layout.fillWidth: true
                                rightPadding: msg.own ? 28 : 0
                                HoverHandler { id: over }
                                Label {
                                    objectName: "rewordButton"
                                    visible: msg.own && (over.hovered || rewordArea.containsMouse)
                                    anchors.right: parent.right
                                    text: "edit"
                                    color: rewordArea.containsMouse ? view.th.text : view.th.dim
                                    font.family: view.proseFont; font.pixelSize: 11
                                    MouseArea { id: rewordArea; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                onClicked: msg.reword() }
                                }
                                wrapMode: Text.Wrap
                                color: view.th.text
                                font.family: view.proseFont
                                font.pixelSize: 13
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
                        placeholderText: commentCard.thread.messages.length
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
                                view.hub.replyComment(commentCard.thread.tag, text.trim())
                                if (commentCard.thread.resolved) view.hub.reopenComment(commentCard.thread.tag)
                                text = ""
                            }
                        }
                        onTextChanged: view.maps.replyDrafts[commentCard.thread.tag] = text
                        objectName: "replyField"
                        onActiveFocusChanged: {
                            if (activeFocus) { view.replyFocusTag = commentCard.thread.tag; Qt.callLater(commentCard.keepIn) }
                            else Qt.callLater(view.dropReplyFocusIfGone)
                        }
                        Keys.onReturnPressed: function(event) { commentsRail.enter(replyField, event, send) }
                        Keys.onEnterPressed: function(event) { commentsRail.enter(replyField, event, send) }
                        readonly property bool wanted: view.replyFocusTag === commentCard.thread.tag
                        onWantedChanged: if (wanted && !activeFocus) Qt.callLater(function() { if (replyField.wanted) replyField.forceActiveFocus() })
                        // Back to the text it is about.
                        Keys.onEscapePressed: {
                            var f = commentCard.thread.fragments[0]
                            view.replyFocusTag = ""
                            focus = false
                            if (f) view.focusBlockAt(f.obj, f.end)
                        }
                        Keys.onPressed: function(event) { event.accepted = view.fields.press(replyField, event) }
                        Component.onCompleted: {
                            var tag = commentCard.thread.tag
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
