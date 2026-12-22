import QtQuick
import QtQuick.Controls.Basic

// Who may edit the space: one's own key, the people on its list, and for its admins the means to
// change that.
Popup {
    id: pp
    objectName: "peoplePanel"
    property var hub
    property var th
    property bool light: true
    property string proseFont
    readonly property string monoFont: "Menlo"
    property string space: ""
    property var tintFor: function(name) { return "#888888" }
    property real room: 600  // the tallest it may be
    signal copy(string text)

    property string me: ""
    property bool guarded: false
    property string role: ""
    property var members: []
    readonly property bool admin: role === "admin"
    property bool known: false
    property string problem: ""
    property int asked: 0
    // What the next click does, asked for once already: "open", or "remove" or "admin" and a
    // member's key. A double-click is one asking, not an answer.
    property string sure: ""
    property real askedAt: 0
    function confirm(what, method, args) {
        if (sure !== what) { sure = what; askedAt = Date.now() }
        else if (Date.now() - askedAt > 400) act(method, args)
    }

    modal: true
    focus: true
    padding: 0
    background: Rectangle {
        color: pp.th.bg; radius: 12; border.color: pp.th.border
        Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                    radius: 13; z: -1; color: "#000000"; opacity: pp.light ? 0.06 : 0.3 }
    }
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, pp.light ? 0.08 : 0.35) }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 90 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 70 } }
    onSpaceChanged: close()

    function ask() {
        known = false
        members = []
        problem = ""
        sure = ""
        keyField.text = ""
        nameField.text = ""
        copied.stop()
        open()
        read()
    }
    function read() {
        var mine = ++asked
        hub.direct("people", {}, function(r) {
            if (mine !== pp.asked) return
            pp.me = r.me
            pp.guarded = r.guarded
            pp.role = r.role
            pp.members = r.members || []
            pp.known = true
        }, function(e) { if (mine === pp.asked) pp.problem = said(e) })
    }
    function said(e) { return e && (e.message || e.detail) || "that did not work" }
    function act(method, args, then) {
        sure = ""
        problem = ""
        hub.direct(method, args, function() { if (then) then(); pp.read() },
                   function(e) { pp.problem = pp.said(e); pp.read() })
    }
    // The key someone pasted, or "" for anything else.
    function keyIn(text) {
        var k = text.replace(/\s/g, "").toLowerCase()
        return /^[0-9a-f]{64}$/.test(k) ? k : ""
    }
    function add() {
        var key = keyIn(keyField.text), name = nameField.text.trim()
        if (key === "") { problem = "That is not a key. Ask them to copy theirs from their own People page."; return }
        if (name === "") { problem = "Give them a name, so the list can be read."; nameField.forceActiveFocus(); return }
        for (var i = 0; i < members.length; i++)
            if (members[i].key === key) { problem = "That key is on the list already, as " + (members[i].name || "someone without a name") + "."; return }
        act("set_member", { member: { key: key, name: name, role: "editor" } },
            function() { keyField.text = ""; nameField.text = ""; keyField.forceActiveFocus() })
    }
    function brief(key) { return key.slice(0, 8) + "…" + key.slice(-8) }

    component Quiet: Text {
        textFormat: Text.PlainText
        color: pp.th.dim
        font.family: pp.proseFont
        font.pixelSize: 12
        wrapMode: Text.Wrap
    }
    component Act: Rectangle {
        id: a
        property string text: ""
        property bool strong: false
        property bool quiet: false
        signal clicked()
        width: label.implicitWidth + (quiet ? 16 : 24); height: quiet ? 24 : 30; radius: quiet ? 6 : 8
        color: strong ? (area.containsMouse ? pp.th.text : pp.th.textMid) : area.containsMouse ? pp.th.hover : "transparent"
        border.color: strong || quiet ? "transparent" : pp.th.border
        Text { id: label; anchors.centerIn: parent; text: a.text; textFormat: Text.PlainText
               color: a.strong ? pp.th.bg : a.quiet && !area.containsMouse ? pp.th.dim : pp.th.text
               font.family: pp.proseFont; font.pixelSize: a.quiet ? 12 : 13; font.weight: Font.Medium }
        MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: a.clicked() }
    }
    component Field: TextField {
        id: f
        height: 34
        placeholderTextColor: pp.th.dimmer
        color: pp.th.text
        selectionColor: pp.th.sel
        selectedTextColor: pp.th.text
        font.family: pp.proseFont; font.pixelSize: 13
        leftPadding: 10
        background: Rectangle { color: "transparent"; radius: 8; border.color: f.activeFocus ? pp.th.dim : pp.th.border }
        onAccepted: pp.add()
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
                    objectName: "peopleTitle"
                    text: !pp.known ? "People" : pp.guarded ? "Only the people listed can edit" : "Anyone can edit"
                    color: pp.th.text
                    font.family: pp.proseFont; font.pixelSize: 17; font.weight: Font.DemiBold
                }
                Quiet {
                    width: parent.width
                    text: !pp.known ? "" : !pp.guarded ? "Whoever joins " + pp.space + " can change it."
                        : (pp.admin ? "You are an admin." : pp.role === "editor" ? "You are an editor." : "You can read, not change it.")
                          + " Anyone who knows the space's name can still read it."
                }
            }

            Rectangle { width: parent.width; height: 1; color: pp.th.border }

            // One's own key: what an admin needs to add you.
            Item {
                visible: pp.known
                width: parent.width; height: 36
                Column {
                    spacing: 3
                    Quiet { text: "Your key" }
                    Text { objectName: "myKey"; text: pp.brief(pp.me); textFormat: Text.PlainText
                           color: pp.th.text; font.family: pp.monoFont; font.pixelSize: 12 }
                }
                Act {
                    objectName: "copyKey"
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    text: copied.running ? "Copied" : "Copy"
                    onClicked: { pp.copy(pp.me); copied.restart() }
                    Timer { id: copied; interval: 1600 }
                }
            }
            Quiet {
                visible: pp.known && pp.guarded && pp.role === ""
                width: parent.width
                text: "To edit, send your key to an admin."
            }

            ListView {
                id: list
                objectName: "peopleList"
                width: parent.width
                height: Math.min(contentHeight, Math.max(88, pp.room - 400))
                visible: pp.guarded && count > 0
                clip: true
                model: pp.members
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    readonly property bool mine: modelData.key === pp.me
                    readonly property bool asking: pp.sure.endsWith(modelData.key)
                    readonly property bool promoting: pp.sure === "admin" + modelData.key
                    width: list.width; height: 44; radius: 8
                    color: hover.hovered ? pp.th.card : "transparent"
                    HoverHandler { id: hover }
                    Rectangle {
                        id: face
                        x: 8; width: 24; height: 24; radius: 12
                        anchors.verticalCenter: parent.verticalCenter
                        color: pp.tintFor(row.modelData.name)
                        Text { anchors.centerIn: parent; text: (row.modelData.name || "?").charAt(0).toUpperCase()
                               textFormat: Text.PlainText; color: "#ffffff"
                               font.family: pp.proseFont; font.pixelSize: 11; font.weight: Font.DemiBold }
                    }
                    Column {
                        x: 42; anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x - doing.width - 16
                        spacing: 1
                        Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                               text: (row.modelData.name || "no name") + (row.mine ? "  (you)" : "")
                               color: pp.th.text; font.family: pp.proseFont; font.pixelSize: 13; font.weight: Font.Medium }
                        Text { text: pp.brief(row.modelData.key); textFormat: Text.PlainText
                               color: pp.th.dim; font.family: pp.monoFont; font.pixelSize: 11 }
                    }
                    Row {
                        id: doing
                        anchors.right: parent.right; anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Act {
                            objectName: "removeMember"
                            anchors.verticalCenter: parent.verticalCenter
                            visible: pp.admin && !row.promoting && (hover.hovered || row.asking)
                            quiet: !row.asking
                            text: row.asking ? (row.mine ? "Yes, remove me" : "Yes, remove") : "Remove"
                            onClicked: pp.confirm("remove" + row.modelData.key, "remove_member", { key: row.modelData.key })
                        }
                        // For an admin the role is a switch; for others, a word.
                        Act {
                            objectName: "memberRole"
                            anchors.verticalCenter: parent.verticalCenter
                            visible: pp.admin && (!row.asking || row.promoting)
                            quiet: !row.promoting
                            text: row.promoting ? "Yes, make an admin" : row.modelData.role
                            onClicked: {
                                var up = row.modelData.role !== "admin"
                                var args = { member: { key: row.modelData.key, name: row.modelData.name, role: up ? "admin" : "editor" } }
                                if (up) pp.confirm("admin" + row.modelData.key, "set_member", args)
                                else pp.act("set_member", args)
                            }
                            HoverHandler { id: roleHover }
                            ToolTip.visible: roleHover.hovered && !row.promoting
                            ToolTip.delay: 600
                            ToolTip.text: row.modelData.role === "admin" ? "make an editor: edits, but cannot change this list"
                                                                          : "make an admin: can also change this list"
                        }
                        Act { visible: row.asking; quiet: true; anchors.verticalCenter: parent.verticalCenter; text: "Cancel"; onClicked: pp.sure = "" }
                        Quiet { visible: !pp.admin; text: row.modelData.role; rightPadding: 8 }
                    }
                }
            }

            Row {
                visible: pp.guarded && pp.admin
                width: parent.width
                spacing: 8
                Field { id: keyField; objectName: "newKey"; placeholderText: "Their key"
                        width: parent.width - nameField.width - addButton.width - 16; maximumLength: 200 }
                Field { id: nameField; objectName: "newName"; placeholderText: "Name"; width: 140; maximumLength: 32 }
                Act { id: addButton; objectName: "addMember"; anchors.verticalCenter: parent.verticalCenter
                      text: "Add"; strong: true; onClicked: pp.add() }
            }

            Quiet {
                objectName: "peopleProblem"
                visible: text !== ""
                width: parent.width
                color: pp.th.text
                text: pp.problem
            }

            Row {
                visible: pp.known && (!pp.guarded || pp.admin)
                spacing: 8
                Act {
                    objectName: "guardButton"
                    strong: !pp.guarded || pp.sure === "open"
                    text: !pp.guarded ? "Choose who can edit" : pp.sure === "open" ? "Yes, let anyone edit" : "Let anyone edit"
                    onClicked: !pp.guarded ? pp.act("guard_space", { guarded: true })
                                           : pp.confirm("open", "guard_space", { guarded: false })
                }
                Act { visible: pp.sure === "open"; text: "Cancel"; onClicked: pp.sure = "" }
            }
            Quiet {
                visible: pp.known && pp.guarded
                width: parent.width
                text: "For now this list is kept on this computer only. Everyone else in the space needs the same one on theirs."
            }
        }
    }
}
