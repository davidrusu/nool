import QtQuick
import QtQuick.Controls.Basic

// Where a document stands: what differs from its committed version, the steps that commit it, and
// the commits before.
Panel {
    id: rp
    objectName: "reviewPanel"
    wide: 620
    component Quiet: Panel.Quiet { panel: rp; wrapMode: Text.NoWrap }
    component Act: Panel.Act { panel: rp }
    readonly property var review: view.review
    readonly property bool canEdit: !view.readOnly
    readonly property string shown: view.shownVersion
    readonly property string page: view.currentPage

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
    // The draft is written in while the panel is open: the list follows.
    Connections {
        target: rp.opened && !rp.ready ? rp.view.pageState : null
        function onHubChanged() { follow.restart() }
    }
    Timer { id: follow; interval: 300; onTriggered: if (rp.opened) rp.read() }
    // The list moved what is under it: a click meant for what was there is not taken.
    property double movedAt: 0
    property bool known: false
    function moved() { return Date.now() - movedAt < 400 }
    function take(changes) {
        if (JSON.stringify(changes) === JSON.stringify(rp.changes)) return false
        rp.changes = changes
        if (known) movedAt = Date.now()
        known = true
        return true
    }

    function ask() {
        note.text = ready && ready.note || ""
        changes = []
        told = false
        known = false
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
            rp.take(r.changes || [])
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
        hub.call(method, args, function() { rp.view.toast.show(what, rp.th.accent); rp.close() },
                 function(e) { rp.problem = rp.said(e) })
    }
    property bool told: false
    // What is committed is what the list shows: written in since it was read, it is shown first.
    function commit() {
        // (Of a first commit there is no list: it is all new.)
        if (ready || !committed) { act("commit_page", ready ? { version: ready.version } : {}, "committed"); return }
        var args = { from: committed.version }
        asked++
        reading = false
        hub.direct("page_changes", args, function(r) {
            if (!rp.opened) return
            // Once it was said, what is there now is what is meant: they may never stop.
            if (rp.take(r.changes || []) && !told) { rp.told = true; rp.problem = "somebody wrote in it just now. look again: Return commits what is there then." }
            else rp.act("commit_page", {}, "committed")
        }, function(e) { rp.problem = rp.said(e) })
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
            var p = Object.assign({}, c.parts[i])
            // The words of a link to a page.
            p.text = p.text.replace(/#link\("nool:[^"]*"\)(?=\[)/g, "")
            // A numbered item, not something that was added.
            p.text = p.text.replace(i === 0 ? /(^|\n)(\s*)\+ /g : /(\n)(\s*)\+ /g, "$1$2\u2022 ")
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
                    text: rp.ready ? "ready to commit" : !rp.committed ? "not committed yet"
                        : rp.review.draft ? "changed since the last commit" : "committed"
                    color: rp.th.text
                    font.family: rp.proseFont; font.pixelSize: 17; font.weight: Font.DemiBold
                }
                Quiet {
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: rp.ready ? rp.by(rp.ready) + (rp.ready.note ? " — " + rp.ready.note : "")
                                     + "\nas the document was then: anything typed since is not in it."
                        : rp.committed ? "last: " + rp.by(rp.committed) + (rp.committed.note ? " — " + rp.committed.note : "")
                        : "everyone sees this draft. a commit is the version readers are shown."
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
                    : !rp.committed ? "the whole document is new." : "nothing has changed."
            }

            TextField {
                id: note
                objectName: "reviewNote"
                // Kept in place when there is nothing to commit, so that nothing moves once there is.
                visible: rp.canEdit
                enabled: rp.ready !== null || rp.review.draft
                opacity: enabled ? 1 : 0.4
                width: parent.width
                height: 34
                maximumLength: 250
                Keys.onPressed: function(event) { event.accepted = rp.view.fields.press(note, event) }
                onAccepted: rp.commit()
                placeholderText: "what changed, in a few words"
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
                enabled: note.enabled
                opacity: note.opacity
                spacing: 8
                Act { objectName: "commitButton"; text: "commit"; strong: true; onClicked: if (!rp.moved()) rp.commit() }
                Act { objectName: "readyButton"; visible: rp.ready === null; text: "mark ready"
                      onClicked: if (!rp.moved()) rp.act("mark_ready", {}, "ready to commit") }
                Act { objectName: "withdrawButton"; visible: rp.ready !== null; text: "take back"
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
                            onClicked: if (!rp.moved()) { rp.view.shownCommit = past.modelData; rp.hub.showVersion(past.modelData.version); rp.close() }
                        }
                    }
                }
            }
        }
    }
}
