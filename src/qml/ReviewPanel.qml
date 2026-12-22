import QtQuick
import QtQuick.Controls.Basic

// Where a document stands: what differs from its committed version, the steps that commit it, and
// the commits before.
Popup {
    id: rp
    objectName: "reviewPanel"
    property var hub
    property var th
    property bool light: true
    property string proseFont
    property var review: ({ draft: true, commits: 0 })
    property bool canEdit: true
    property string shown: ""
    property string page: ""
    property real room: 600  // the tallest it may be
    signal done(string what)

    readonly property var ready: review && review.ready ? review.ready : null
    readonly property var committed: review && review.committed ? review.committed : null
    property var changes: []
    property var commits: []
    property string problem: ""
    property bool reading: false
    property int asked: 0
    // What is compared, as one string: a peer's commit changes it under an open panel.
    readonly property string subject: page + (committed ? committed.version : "") + (ready ? ready.version : "")
    onSubjectChanged: if (opened) read()

    modal: true
    focus: true
    padding: 0
    background: Rectangle {
        color: rp.th.bg; radius: 12; border.color: rp.th.border
        Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                    radius: 13; z: -1; color: "#000000"; opacity: rp.light ? 0.06 : 0.3 }
    }
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, rp.light ? 0.08 : 0.35) }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 90 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 70 } }

    function ask() {
        note.text = ""
        changes = []
        commits = []
        open()
        read()
        if (canEdit) note.forceActiveFocus()
    }
    function read() {
        var mine = ++asked, args = {}
        if (committed) args.from = committed.version
        if (ready) args.to = ready.version
        reading = true
        problem = ""
        hub.direct("page_changes", args, function(r) {
            if (mine !== rp.asked) return
            rp.reading = false
            rp.changes = r.changes || []
        }, function(e) {
            if (mine !== rp.asked) return
            rp.reading = false
            rp.changes = []
            rp.problem = e && (e.message || e.detail) || "the changes could not be read"
        })
        hub.direct("page_commits", {}, function(r) { if (mine === rp.asked) rp.commits = r.commits || [] }, function() {})
    }
    function act(method, args, what) {
        if (note.text.trim() !== "" && method !== "withdraw_ready") args.note = note.text.trim()
        hub.call(method, args, function() { rp.done(what); rp.close() },
                 function(e) { rp.problem = e && (e.message || e.detail) || "that did not work" })
    }
    function commit() { act("commit_page", ready ? { version: ready.version } : {}, "committed") }

    function when(ms) {
        var s = Math.max(0, (Date.now() - ms) / 1000)
        if (s < 60) return "just now"
        if (s < 3600) return Math.floor(s / 60) + " min ago"
        if (s < 86400) return Math.floor(s / 3600) + " h ago"
        if (s < 7 * 86400) return Math.floor(s / 86400) + " d ago"
        return Qt.formatDate(new Date(ms), "d MMM yyyy")
    }
    function by(c) { return (c.author ? c.author + ", " : "") + when(c.at_ms) }

    function escaped(t) {
        return t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\n/g, "<br>")
    }
    // A long stretch that is in both says where it is by its ends.
    function shortened(t, first, last) {
        if (t.length <= 160) return t
        return (first ? "" : t.slice(0, 60)) + " … " + (last ? "" : t.slice(-60))
    }
    function html(c) {
        var out = ""
        for (var i = 0; i < c.parts.length; i++) {
            var p = c.parts[i]
            if (p.op === "added")
                out += "<span style=\"background-color:" + th.greenBg + "\">" + escaped(p.text) + "</span>"
            else if (p.op === "removed")
                out += "<span style=\"color:" + th.redText + ";background-color:" + th.redBg + ";text-decoration:line-through\">" + escaped(p.text) + "</span>"
            else
                out += escaped(c.parts.length === 1 ? (p.text.length > 160 ? p.text.slice(0, 160) + " …" : p.text)
                                                   : shortened(p.text, i === 0, i === c.parts.length - 1))
        }
        return "<div style=\"white-space:pre-wrap\">" + out + "</div>"
    }
    component Quiet: Text {
        textFormat: Text.PlainText
        color: rp.th.dim
        font.family: rp.proseFont
        font.pixelSize: 12
    }
    component Act: Rectangle {
        id: a
        property string text: ""
        property bool strong: false
        signal clicked()
        width: label.implicitWidth + 24; height: 30; radius: 8
        color: strong ? (area.containsMouse ? rp.th.text : rp.th.textMid) : area.containsMouse ? rp.th.hover : "transparent"
        border.color: strong ? "transparent" : rp.th.border
        Text { id: label; anchors.centerIn: parent; text: a.text; textFormat: Text.PlainText
               color: a.strong ? rp.th.bg : rp.th.text
               font.family: rp.proseFont; font.pixelSize: 13; font.weight: Font.Medium }
        MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: a.clicked() }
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
                    objectName: "reviewTitle"
                    text: rp.ready ? "Ready to commit" : !rp.committed ? "Not committed yet"
                        : rp.review.draft ? "Changed since the last commit" : "Committed"
                    color: rp.th.text
                    font.family: rp.proseFont; font.pixelSize: 17; font.weight: Font.DemiBold
                }
                Quiet {
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: rp.ready ? rp.by(rp.ready) + (rp.ready.note ? " — " + rp.ready.note : "")
                                     + "\nAs the document was then: anything typed since is not in it."
                        : rp.committed ? "Last: " + rp.by(rp.committed) + (rp.committed.note ? " — " + rp.committed.note : "")
                        : "Everyone sees this draft. A commit is the version readers are shown."
                }
            }

            Rectangle { width: parent.width; height: 1; color: rp.th.border }

            ListView {
                id: list
                objectName: "reviewChanges"
                width: parent.width
                height: Math.min(contentHeight, Math.max(120, rp.room - 330))
                visible: count > 0
                clip: true
                spacing: 10
                // A first commit is all new: there is nothing to compare it with.
                model: rp.committed ? rp.changes : []
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                delegate: Column {
                    id: row
                    required property var modelData
                    width: list.width - 12
                    spacing: 6
                    Quiet {
                        visible: row.modelData.gap > 0
                        text: row.modelData.gap === 1 ? "· 1 block the same" : "· " + row.modelData.gap + " blocks the same"
                        font.pixelSize: 11
                    }
                    Item {
                        width: parent.width
                        height: Math.max(words.implicitHeight, 18)
                        Rectangle {
                            width: 2; radius: 1; height: parent.height
                            color: row.modelData.change === "added" ? rp.th.green
                                 : row.modelData.change === "removed" ? rp.th.red : rp.th.faint
                        }
                        Text {
                            id: words
                            x: 12
                            width: parent.width - 12 - (what.visible ? what.implicitWidth + 12 : 0)
                            textFormat: Text.RichText
                            wrapMode: Text.Wrap
                            text: rp.html(row.modelData)
                            color: rp.th.text
                            font.family: rp.proseFont
                            font.pixelSize: row.modelData.kind === "title" ? 16 : 13
                            font.weight: row.modelData.kind === "title" ? Font.DemiBold : Font.Normal
                        }
                        Quiet {
                            id: what
                            anchors.right: parent.right
                            y: 1
                            visible: text !== ""
                            text: row.modelData.change === "moved" ? "moved" : row.modelData.change === "format" ? "formatting" : ""
                            font.pixelSize: 11
                        }
                    }
                }
            }
            Quiet {
                objectName: "reviewProblem"
                width: parent.width
                visible: text !== ""
                wrapMode: Text.Wrap
                color: rp.problem !== "" ? rp.th.text : rp.th.dim
                text: rp.problem !== "" ? rp.problem : list.count > 0 ? "" : rp.reading ? "reading…"
                    : !rp.committed ? "The whole document is new." : "Nothing has changed."
            }

            TextField {
                id: note
                objectName: "reviewNote"
                visible: rp.canEdit && (rp.ready !== null || rp.review.draft)
                width: parent.width
                height: 34
                maximumLength: 250
                placeholderText: "What changed, in a few words"
                placeholderTextColor: rp.th.dimmer
                color: rp.th.text
                selectionColor: rp.th.sel
                selectedTextColor: rp.th.text
                font.family: rp.proseFont; font.pixelSize: 13
                leftPadding: 10
                background: Rectangle { color: "transparent"; radius: 8; border.color: note.activeFocus ? rp.th.dim : rp.th.border }
            }
            Row {
                visible: note.visible
                spacing: 8
                Act { objectName: "commitButton"; text: "Commit"; strong: true; onClicked: rp.commit() }
                Act { objectName: "readyButton"; visible: rp.ready === null; text: "Mark ready"
                      onClicked: rp.act("mark_ready", {}, "ready to commit") }
                Act { objectName: "withdrawButton"; visible: rp.ready !== null; text: "Take back"
                      onClicked: rp.act("withdraw_ready", {}, "back to a draft") }
            }

            Column {
                visible: rp.commits.length > 0
                width: parent.width
                spacing: 4
                Quiet { text: rp.commits.length === 1 ? "1 commit" : rp.commits.length + " commits" }
                ListView {
                    objectName: "reviewCommits"
                    width: parent.width
                    height: Math.min(contentHeight, 112)
                    clip: true
                    model: rp.commits
                    boundsBehavior: Flickable.StopAtBounds
                    delegate: Rectangle {
                        id: past
                        required property var modelData
                        width: ListView.view.width; height: 28; radius: 6
                        color: pastArea.containsMouse ? rp.th.hover : "transparent"
                        Text {
                            x: 8; width: parent.width - 16 - pastWhen.implicitWidth - 12
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            text: past.modelData.note || "no note"
                            color: past.modelData.note ? rp.th.text : rp.th.dim
                            font.family: rp.proseFont; font.pixelSize: 13
                            font.weight: past.modelData.version === rp.shown ? Font.DemiBold : Font.Normal
                        }
                        Quiet { id: pastWhen; anchors.right: parent.right; anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter; text: rp.by(past.modelData) }
                        MouseArea {
                            id: pastArea
                            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: { rp.hub.showVersion(past.modelData.version); rp.close() }
                        }
                    }
                }
            }
        }
    }
}
