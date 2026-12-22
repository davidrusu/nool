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
    // The other half of one's key, and where the list stands, when it is on the chain.
    property string myChain: ""
    property var chain: null
    property var requests: []     // who asks to edit, for an admin: { key, chain, name, asked_ms }
    property real requestedAt: 0  // when one asked oneself; 0: not
    readonly property string invite: chain && chain.settled ? "nool:" + space + "#" + chain.channel : ""
    property bool known: false
    property string problem: ""
    property int asked: 0
    // What the next click does, asked for once already: "open", "share", or "remove" or "admin" and a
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
        requests = []
        requestedAt = 0
        problem = ""
        sure = ""
        keyField.text = ""
        nameField.text = ""
        copied.stop()
        channelCopied.stop()
        invited.stop()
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
            // The same list again leaves the rows, and what is being asked on one, alone.
            if (JSON.stringify(r.members || []) !== JSON.stringify(pp.members)) pp.members = r.members || []
            pp.myChain = r.my_chain || ""
            pp.chain = r.chain || null
            if (JSON.stringify(r.requests || []) !== JSON.stringify(pp.requests)) pp.requests = r.requests || []
            pp.requestedAt = Number(r.asked_ms || 0)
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
        return /^([0-9a-f]{64}){1,2}$/.test(k) ? k : ""
    }
    function add() {
        var both = keyIn(keyField.text), key = both.slice(0, 64), name = nameField.text.trim()
        if (key === "") { problem = "That is not a key. Ask them to copy theirs from their own People page."; return }
        if (name === "") { problem = "Give them a name, so the list can be read."; nameField.forceActiveFocus(); return }
        for (var i = 0; i < members.length; i++)
            if (members[i].key === key) { problem = "That key is on the list already, as " + (members[i].name || "someone without a name") + "."; return }
        var member = { key: key, name: name, role: "editor" }
        if (both.length > 64) member.chain = both.slice(64)
        act("set_member", { member: member },
            function() { keyField.text = ""; nameField.text = ""; keyField.forceActiveFocus() })
    }
    // What the chain has to say, in words: "" when all is as it should be.
    function chainNote() {
        if (!chain) return ""
        if (chain.refused !== "") return "The last change did not go through: " + chain.refused + "."
        if (!chain.settled && chain.problem !== "") return (admin ? "The list is not shared yet: " : "The list cannot be read yet: ") + chain.problem + "."
        var why = chain.problem !== "" ? " Waiting: " + chain.problem + "." : ""
        if (!chain.settled && admin) return "The list is on its way to the blockchain, which takes some minutes. You can invite people once it is there."
        if (!chain.settled) return "Reading the list from the blockchain."
        if (chain.waiting > 0) return (chain.waiting === 1 ? "One change is" : chain.waiting + " changes are") + " on the way to everyone else." + why
        return why.trim()
    }
    Timer { interval: 2000; repeat: true; running: pp.opened && pp.guarded; onTriggered: pp.read() }
    // When, as one would say it.
    function since(ms) {
        var min = Math.floor((Date.now() - ms) / 60000)
        if (min < 1) return "just now"
        if (min < 60) return min + " min ago"
        if (min < 24 * 60) return Math.floor(min / 60) + " h ago"
        return "on " + new Date(ms).toLocaleDateString(Qt.locale("en_US"), "d MMM")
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
        property var enter: pp.add
        onAccepted: enter()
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
                    onClicked: { pp.copy(pp.me + pp.myChain); copied.restart() }
                    Timer { id: copied; interval: 1600 }
                }
            }
            // Where on Logos Blockchain the list is. To copy once it is the space's for good: until
            // then someone else could still get it.
            Item {
                visible: pp.known && pp.chain !== null
                width: parent.width; height: 36
                Column {
                    width: parent.width - copyChannel.width - 12
                    spacing: 3
                    Quiet { text: "Channel on Logos Blockchain" }
                    // The whole of it, a little smaller if need be.
                    Text { objectName: "channelId"; width: parent.width; elide: Text.ElideMiddle
                           text: pp.chain ? pp.chain.channel : ""; textFormat: Text.PlainText
                           fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
                           color: pp.th.text; font.family: pp.monoFont; font.pixelSize: 12 }
                }
                Act {
                    id: copyChannel
                    objectName: "copyChannel"
                    visible: pp.chain !== null && pp.chain.settled
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    text: channelCopied.running ? "Copied" : "Copy"
                    onClicked: { pp.copy(pp.chain.channel); channelCopied.restart() }
                    Timer { id: channelCopied; interval: 1600 }
                }
            }
            // A reader asks; what comes of it shows by itself. Not before the list is read: one
            // may be on it.
            Row {
                visible: pp.known && pp.guarded && pp.role === "" && (!pp.chain || pp.chain.settled)
                width: parent.width
                spacing: 12
                Act {
                    id: askButton
                    objectName: "askToEdit"
                    anchors.verticalCenter: parent.verticalCenter
                    strong: pp.requestedAt === 0
                    text: pp.requestedAt === 0 ? "Ask to edit" : "Ask again"
                    onClicked: pp.act("ask_to_edit", {})
                }
                Quiet {
                    objectName: "askNote"
                    width: parent.width - askButton.width - 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: pp.requestedAt === 0 ? "An admin sees your name and key, and can let you edit."
                        : "You asked " + pp.since(pp.requestedAt) + ". An admin sees it when they next have this space open."
                }
            }

            Column {
                visible: pp.admin && pp.requests.length > 0
                width: parent.width
                spacing: 4
                Text { text: "Asking to edit"; color: pp.th.text; textFormat: Text.PlainText
                       font.family: pp.proseFont; font.pixelSize: 13; font.weight: Font.DemiBold }
                Quiet { width: parent.width; text: "People choose these names themselves. If in doubt, check the key with them." }
                ListView {
                    objectName: "askers"
                    width: parent.width
                    height: Math.min(contentHeight, 132)
                    clip: true
                    model: pp.requests
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                    delegate: Item {
                        id: asker
                        required property var modelData
                        width: ListView.view.width; height: 44
                        Rectangle {
                            x: 8; width: 24; height: 24; radius: 12
                            anchors.verticalCenter: parent.verticalCenter
                            color: pp.tintFor(asker.modelData.name)
                            Text { anchors.centerIn: parent; text: (asker.modelData.name || "?").charAt(0).toUpperCase()
                                   textFormat: Text.PlainText; color: "#ffffff"
                                   font.family: pp.proseFont; font.pixelSize: 11; font.weight: Font.DemiBold }
                        }
                        Column {
                            x: 42; anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - x - answers.width - 16
                            spacing: 1
                            Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                                   text: asker.modelData.name || "no name"
                                   color: pp.th.text; font.family: pp.proseFont; font.pixelSize: 13; font.weight: Font.Medium }
                            Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                                   text: pp.brief(asker.modelData.key) + "  " + pp.since(Number(asker.modelData.asked_ms))
                                   color: pp.th.dim; font.family: pp.monoFont; font.pixelSize: 11 }
                        }
                        Row {
                            id: answers
                            anchors.right: parent.right; anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            Act { objectName: "declineAsker"; quiet: true; anchors.verticalCenter: parent.verticalCenter
                                  text: "Decline"; onClicked: pp.act("dismiss_asker", { key: asker.modelData.key }) }
                            Act { objectName: "acceptAsker"; anchors.verticalCenter: parent.verticalCenter
                                  text: "Let them edit"
                                  onClicked: pp.act("set_member", { member: { key: asker.modelData.key, name: asker.modelData.name,
                                                                              role: "editor", chain: asker.modelData.chain } }) }
                        }
                    }
                }
            }

            ListView {
                id: list
                objectName: "peopleList"
                width: parent.width
                height: Math.min(contentHeight, Math.max(88, pp.room - (pp.requests.length > 0 ? 580 : 400)))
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

            Quiet {
                objectName: "chainNote"
                visible: text !== ""
                width: parent.width
                text: pp.chainNote()
            }

            Row {
                visible: pp.invite !== "" || pp.known && (!pp.guarded || pp.admin) && !pp.chain
                spacing: 8
                Act {
                    objectName: "copyInvite"
                    visible: pp.invite !== ""
                    strong: true
                    text: invited.running ? "Copied" : "Copy invite"
                    onClicked: { pp.copy(pp.invite); invited.restart() }
                    Timer { id: invited; interval: 1600 }
                }
                Act {
                    objectName: "toChain"
                    visible: pp.guarded && pp.admin && !pp.chain && pp.myChain !== "" && pp.sure !== "open"
                    strong: pp.sure === "share"
                    text: pp.sure === "share" ? "Yes, share it" : "Share this list"
                    onClicked: pp.confirm("share", "guard_space", { guarded: true, shared: true })
                }
                Act {
                    objectName: "guardButton"
                    visible: !pp.chain && pp.sure !== "share"
                    strong: !pp.guarded || pp.sure === "open"
                    text: !pp.guarded ? "Choose who can edit" : pp.sure === "open" ? "Yes, let anyone edit" : "Let anyone edit"
                    onClicked: !pp.guarded ? pp.act("guard_space", { guarded: true })
                                           : pp.confirm("open", "guard_space", { guarded: false })
                }
                Act { visible: pp.sure === "open" || pp.sure === "share"; text: "Cancel"; onClicked: pp.sure = "" }
            }
            Quiet {
                visible: pp.known && pp.guarded && !pp.chain
                objectName: "listNote"
                width: parent.width
                text: pp.sure === "share" ? "It goes on the Logos blockchain, where everyone you invite reads the same list. Sharing it, and each change after, costs a small fee from the wallet of the Logos node in Basecamp."
                    : pp.admin && pp.myChain !== "" ? "This list is kept on this computer only. Share it, and everyone you invite goes by it."
                    : "This list is kept on this computer only."
            }
        }
    }
}
