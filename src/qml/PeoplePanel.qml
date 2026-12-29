import QtQuick
import QtQuick.Controls.Basic

// Who may read and edit the space: one's own key, the people on its list, and for its admins the
// means to change that. An open space has no list, but others may have parted from it that do.
Panel {
    id: pp
    objectName: "peoplePanel"
    component Quiet: Panel.Quiet { panel: pp }
    component Act: Panel.Act { panel: pp }
    readonly property string monoFont: "Menlo"
    function copy(text) { view.putOnClipboard(text) }

    property string me: ""
    property bool guarded: false
    property string role: ""
    property var members: []
    readonly property bool admin: role === "admin"
    // The other half of one's key, and where the list stands, when it is on the chain.
    property string myChain: ""
    property var chain: null
    property var requests: []     // who asks, for an admin: { key, chain, name, asked_ms, reads }
    property var offers: []       // lists made for this space: { channel, by, at_ms, line }
    property bool locked: false   // without the space's key, which comes by itself when `onList`
    property bool onList: false
    property real requestedAt: 0  // when one asked oneself; 0: not
    property string secret: ""    // what its link has
    readonly property string name: view.spaceName(space)
    readonly property string origin: space.split("~")[1] || ""
    readonly property string invite: secret !== "" ? "nool:" + name + "~" + secret
        : chain && chain.settled ? "nool:" + name + "~" + origin + "#" + chain.channel : ""
    // The spaces here that this one parted from, or that did from it.
    readonly property var kin: (view.session.backend && view.session.backend.recentSpaces || []).filter(function(s) {
        return s !== pp.space && s.split("~").slice(0, 2).join("~") === pp.name + "~" + pp.origin
    })
    property string merged: ""    // what came of bringing one in
    property bool known: false
    property string problem: ""
    property int asked: 0
    // What the next click does, asked for once already: "attach", "merge" and a space, or "remove" or
    // "role" and a member's key. A double-click is one asking, not an answer.
    property string sure: ""
    property real askedAt: 0
    function wonder(what) { sure = what; askedAt = Date.now() }
    function confirm(what, method, args, then) {
        if (sure !== what) wonder(what)
        else answer(method, args, then)
    }
    // The next space is one gone to from here, and how it stands is to be seen.
    property bool following: false
    onSpaceChanged: if (following) Qt.callLater(ask)
    onClosed: following = false
    function answer(method, args, then) { if (Date.now() - askedAt > 400) act(method, args, then) }

    function ask() {
        known = false
        members = []
        requests = []
        offers = []
        merged = ""
        requestedAt = 0
        secret = ""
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
            pp.secret = r.secret || ""
            pp.guarded = r.guarded
            pp.role = r.role
            // The same list again leaves the rows, and what is being asked on one, alone.
            if (JSON.stringify(r.members || []) !== JSON.stringify(pp.members)) pp.members = r.members || []
            pp.myChain = r.my_chain || ""
            pp.chain = r.chain || null
            if (JSON.stringify(r.requests || []) !== JSON.stringify(pp.requests)) pp.requests = r.requests || []
            if (JSON.stringify(r.offers || []) !== JSON.stringify(pp.offers)) pp.offers = r.offers || []
            pp.locked = !!r.locked
            pp.onList = !!r.on_list
            pp.requestedAt = Number(r.asked_ms || 0)
            pp.known = true
        }, function(e) { if (mine === pp.asked) pp.problem = said(e) })
    }
    function act(method, args, then) {
        sure = ""
        problem = ""
        hub.direct(method, args, function(r) { if (then) then(r); pp.read() },
                   function(e) { pp.following = false; pp.problem = pp.said(e); pp.read() })
    }
    // The key someone pasted, or "" for anything else.
    function keyIn(text) {
        var k = text.replace(/\s/g, "").toLowerCase()
        return /^([0-9a-f]{64}){1,2}$/.test(k) ? k : ""
    }
    function add() {
        var both = keyIn(keyField.text), key = both.slice(0, 64), name = nameField.text.trim()
        if (key === "") { problem = "that is not a key. ask them to copy theirs from their own people page."; return }
        if (name === "") { problem = "give them a name, so the list can be read."; nameField.forceActiveFocus(); return }
        for (var i = 0; i < members.length; i++)
            if (members[i].key === key) { problem = "that key is on the list already, as " + (members[i].name || "someone without a name") + "."; return }
        var member = { key: key, name: name, role: "editor" }
        if (both.length > 64) member.chain = both.slice(64)
        act("set_member", { member: member },
            function() { keyField.text = ""; nameField.text = ""; keyField.forceActiveFocus() })
    }
    // What the chain has to say, in words: "" when all is as it should be.
    function chainNote() {
        if (!chain) return ""
        if (chain.refused !== "") return "the last change did not go through: " + chain.refused + "."
        if (!chain.settled && chain.problem !== "") return (admin ? "the list is not shared yet: " : "the list cannot be read yet: ") + chain.problem + "."
        var why = chain.problem !== "" ? " waiting: " + chain.problem + "." : ""
        if (!chain.settled && admin) return "the list is on its way to the blockchain, which takes some minutes. you can invite people once it is there."
        if (!chain.settled) return "reading the list from the blockchain."
        if (chain.waiting > 0) return (chain.waiting === 1 ? "one change is" : chain.waiting + " changes are") + " on the way to everyone else." + why
        return why.trim()
    }
    function letIn(asker, role) {
        act("set_member", { member: { key: asker.key, name: asker.name, role: role, chain: asker.chain } })
    }
    function changes(role) {
        return role === "admin" ? "can also change this list" : role === "editor" ? "reads and edits" : "reads, and cannot edit"
    }
    Timer { interval: 2000; repeat: true; running: pp.opened; onTriggered: pp.read() }
    function brief(key) { return key.slice(0, 8) + "…" + key.slice(-8) }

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
        Keys.onPressed: function(event) { event.accepted = pp.view.fields.press(f, event) }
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
                    text: !pp.known ? "people" : pp.locked ? "you are not in yet" : pp.guarded ? "only the people listed can open this" : "anyone with the link can edit"
                    color: pp.th.text
                    font.family: pp.proseFont; font.pixelSize: 17; font.weight: Font.DemiBold
                }
                Quiet {
                    width: parent.width
                    text: !pp.known ? "" : !pp.guarded ? "only people with the link can find " + pp.name + ", read it, and change it. the link cannot be taken back, so choose who gets it."
                        : pp.locked && pp.onList ? "you are on the list. the first person on it to be online hands you the key, which happens by itself."
                        : pp.locked ? "the people on its list have the key to this space. an admin can add you."
                        : (pp.admin ? "you are an admin." : pp.role === "editor" ? "you are an editor." : "you can read, not change it.")
                          + " the key changes when someone is removed, so they read nothing written after."
                }
            }

            // Who is here now, oneself first, by the name the others see.
            Column {
                objectName: "peopleHere"
                width: parent.width
                spacing: 6
                Row {
                    spacing: 10
                    Parts.PeerDot { view: pp.view; name: view.whole.handle || "?"; size: 20; border.width: 0; anchors.verticalCenter: parent.verticalCenter }
                    Field {
                        id: ownName
                        objectName: "ownName"
                        width: 200
                        maximumLength: 40
                        text: view.whole.handle
                        onTextEdited: if (text.trim() !== "") view.whole.handle = text.trim()
                        enter: function() { focus = false }
                    }
                    Quiet { text: "you"; anchors.verticalCenter: parent.verticalCenter }
                }
                Repeater {
                    model: view.presence
                    Row {
                        required property var modelData
                        spacing: 10
                        height: 24
                        Parts.PeerDot { view: pp.view; name: modelData.name || "peer"; size: 20; border.width: 0; anchors.verticalCenter: parent.verticalCenter }
                        Quiet {
                            textFormat: Text.PlainText
                            anchors.verticalCenter: parent.verticalCenter
                            text: (modelData.name || "peer") + (view.titleOf(modelData.page) ? "  on " + view.titleOf(modelData.page) : "")
                            color: over.hovered ? pp.th.text : pp.th.dim
                            HoverHandler { id: over; cursorShape: Qt.PointingHandCursor }
                            TapHandler { onTapped: { pp.close(); view.followPeer(modelData) } }
                        }
                    }
                }
            }

            Rectangle { width: parent.width; height: 1; color: pp.th.border }

            // One's own key: what an admin needs to add you.
            Item {
                visible: pp.known && (pp.guarded || pp.locked)
                width: parent.width; height: 36
                Column {
                    spacing: 3
                    Quiet { text: "your key" }
                    Text { objectName: "myKey"; text: pp.brief(pp.me); textFormat: Text.PlainText
                           color: pp.th.text; font.family: pp.monoFont; font.pixelSize: 12 }
                }
                Act {
                    objectName: "copyKey"
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    text: copied.running ? "copied" : "copy"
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
                    Quiet { text: "channel on Logos Blockchain" }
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
                    text: channelCopied.running ? "copied" : "copy"
                    onClicked: { pp.copy(pp.chain.channel); channelCopied.restart() }
                    Timer { id: channelCopied; interval: 1600 }
                }
            }
            // A reader asks; what comes of it shows by itself. Not before the list is read: one
            // may be on it.
            Row {
                visible: pp.known && pp.guarded && (!pp.chain || pp.chain.settled) && (pp.locked ? !pp.onList : pp.role === "reader")
                width: parent.width
                spacing: 12
                Act {
                    id: askButton
                    objectName: "askToEdit"
                    anchors.verticalCenter: parent.verticalCenter
                    strong: pp.requestedAt === 0
                    text: pp.requestedAt > 0 ? "ask again" : pp.locked ? "ask to join" : "ask to edit"
                    onClicked: pp.act("ask_to_edit", {})
                }
                Quiet {
                    objectName: "askNote"
                    width: parent.width - askButton.width - 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: pp.requestedAt === 0 ? "an admin sees your name and key, and decides."
                        : "you asked " + pp.when(pp.requestedAt) + ". an admin sees it when they next have this space open."
                }
            }

            Column {
                visible: pp.admin && pp.requests.length > 0
                width: parent.width
                spacing: 4
                Text { text: "asking to join"; color: pp.th.text; textFormat: Text.PlainText
                       font.family: pp.proseFont; font.pixelSize: 13; font.weight: Font.DemiBold }
                Quiet { width: parent.width; text: "people choose these names themselves. if in doubt, check the key with them." }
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
                            color: pp.view.peerTint(asker.modelData.name)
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
                                   text: pp.brief(asker.modelData.key) + "  " + pp.when(Number(asker.modelData.asked_ms))
                                   color: pp.th.dim; font.family: pp.monoFont; font.pixelSize: 11 }
                        }
                        Row {
                            id: answers
                            anchors.right: parent.right; anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            Act { objectName: "declineAsker"; quiet: true; anchors.verticalCenter: parent.verticalCenter
                                  text: "decline"; onClicked: pp.act("dismiss_asker", { key: asker.modelData.key }) }
                            Act { objectName: "acceptReader"; visible: !asker.modelData.reads; anchors.verticalCenter: parent.verticalCenter
                                  text: "let them read"; onClicked: pp.letIn(asker.modelData, "reader") }
                            Act { objectName: "acceptAsker"; anchors.verticalCenter: parent.verticalCenter
                                  text: "let them edit"; onClicked: pp.letIn(asker.modelData, "editor") }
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
                    readonly property bool choosing: pp.sure === "role" + modelData.key
                    width: list.width; height: 44; radius: 8
                    color: hover.hovered ? pp.th.card : "transparent"
                    HoverHandler { id: hover }
                    Rectangle {
                        id: face
                        x: 8; width: 24; height: 24; radius: 12
                        anchors.verticalCenter: parent.verticalCenter
                        color: pp.view.peerTint(row.modelData.name)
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
                            visible: pp.admin && !row.choosing && (hover.hovered || row.asking)
                            quiet: !row.asking
                            text: row.asking ? (row.mine ? "yes, remove me" : "yes, remove") : "remove"
                            onClicked: pp.confirm("remove" + row.modelData.key, "remove_member", { key: row.modelData.key })
                        }
                        // For an admin the role is a choice; for others, a word.
                        Act {
                            objectName: "memberRole"
                            anchors.verticalCenter: parent.verticalCenter
                            visible: pp.admin && !row.asking
                            quiet: true
                            text: row.modelData.role
                            onClicked: pp.wonder("role" + row.modelData.key)
                            HoverHandler { id: roleHover }
                            ToolTip.visible: roleHover.hovered
                            ToolTip.delay: 600
                            ToolTip.text: pp.changes(row.modelData.role)
                        }
                        Repeater {
                            model: row.choosing ? ["reader", "editor", "admin"] : []
                            Act {
                                required property string modelData
                                objectName: "role-" + modelData
                                anchors.verticalCenter: parent.verticalCenter
                                quiet: modelData !== row.modelData.role
                                text: modelData
                                onClicked: pp.answer("set_member", { member: { key: row.modelData.key, name: row.modelData.name, role: modelData } })
                                HoverHandler { id: choiceHover }
                                ToolTip.visible: choiceHover.hovered
                                ToolTip.delay: 600
                                ToolTip.text: pp.changes(modelData)
                            }
                        }
                        Act { visible: row.asking; quiet: true; anchors.verticalCenter: parent.verticalCenter; text: "cancel"; onClicked: pp.sure = "" }
                        Quiet { visible: !pp.admin; text: row.modelData.role; rightPadding: 8 }
                    }
                }
            }

            Row {
                visible: pp.guarded && pp.admin
                width: parent.width
                spacing: 8
                Field { id: keyField; objectName: "newKey"; placeholderText: "their key"
                        width: parent.width - nameField.width - addButton.width - 16; maximumLength: 200 }
                Field { id: nameField; objectName: "newName"; placeholderText: "name"; width: 140; maximumLength: 32 }
                Act { id: addButton; objectName: "addMember"; anchors.verticalCenter: parent.verticalCenter
                      text: "add"; strong: true; onClicked: pp.add() }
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

            // Lists that others made for this space: each is a space of its own.
            Column {
                visible: pp.known && !pp.guarded && pp.offers.length > 0
                width: parent.width
                spacing: 4
                Text { text: "with a list of people"; color: pp.th.text; textFormat: Text.PlainText
                       font.family: pp.proseFont; font.pixelSize: 13; font.weight: Font.DemiBold }
                Quiet { width: parent.width; text: "copies of this space that only the people on their lists can open. whoever made one decides who is on it." }
                Repeater {
                    model: pp.offers
                    Item {
                        id: offer
                        required property var modelData
                        width: parent.width; height: 40
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - take.width - 16
                            spacing: 1
                            Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                                   text: "by " + (offer.modelData.by || "someone without a name") + ", " + pp.when(Number(offer.modelData.at_ms))
                                   color: pp.th.text; font.family: pp.proseFont; font.pixelSize: 13; font.weight: Font.Medium }
                            Text { text: pp.brief(offer.modelData.channel); textFormat: Text.PlainText
                                   color: pp.th.dim; font.family: pp.monoFont; font.pixelSize: 11 }
                        }
                        Act {
                            id: take
                            objectName: "takeOffer"
                            anchors.right: parent.right; anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: offer.modelData.line ? "open" : "ask to join"
                            onClicked: {
                                pp.following = true
                                if (offer.modelData.line) pp.hub.joinSpace(offer.modelData.line)
                                else pp.hub.joinSpace(pp.name, { origin: pp.origin, channel: offer.modelData.channel })
                            }
                        }
                    }
                }
            }

            // What was written on the other side of a parting.
            Column {
                visible: pp.known && !pp.locked && !pp.view.readOnly && pp.kin.length > 0
                width: parent.width
                spacing: 8
                Repeater {
                    model: pp.kin
                    Item {
                        id: other
                        required property string modelData
                        readonly property string channel: modelData.split("~")[2] || ""
                        readonly property bool asked: pp.sure === "merge" + modelData
                        width: parent.width; height: 32
                        Quiet {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - mergeButtons.width - 16
                            text: other.asked ? "this cannot be taken back in one go."
                                : other.channel === "" ? "the open space this one parted from" : "the copy with the list " + other.channel.slice(0, 8) + "…"
                        }
                        Row {
                            id: mergeButtons
                            anchors.right: parent.right; anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            Act {
                                objectName: "mergeSpace"
                                strong: other.asked
                                text: other.asked ? "yes, bring it in" : "bring in its changes"
                                onClicked: { pp.merged = ""; pp.confirm("merge" + other.modelData, "merge_space", { from: other.modelData },
                                    function(r) { pp.merged = r.changed ? "its changes are in this space now." : "this space had all of it already." }) }
                            }
                            Act { visible: other.asked; quiet: true; anchors.verticalCenter: parent.verticalCenter; text: "cancel"; onClicked: pp.sure = "" }
                        }
                    }
                }
                Quiet { objectName: "mergedNote"; visible: text !== ""; width: parent.width; text: pp.merged }
            }

            Row {
                visible: pp.invite !== "" || attachButton.visible
                spacing: 8
                Act {
                    objectName: "copyInvite"
                    visible: pp.invite !== ""
                    strong: pp.sure !== "attach"
                    text: invited.running ? "copied" : "copy link"
                    onClicked: { pp.copy(pp.invite); invited.restart() }
                    Timer { id: invited; interval: 1600 }
                }
                Act {
                    id: attachButton
                    objectName: "attachButton"
                    visible: pp.known && !pp.guarded && pp.myChain !== ""
                    strong: pp.sure === "attach"
                    text: pp.sure === "attach" ? "yes, make the copy" : "choose who can open it"
                    onClicked: { pp.confirm("attach", "attach_list", {}); pp.following = pp.sure === "" }
                }
                Act { visible: pp.sure === "attach"; text: "cancel"; onClicked: pp.sure = "" }
            }
            Quiet {
                objectName: "listNote"
                visible: text !== ""
                width: parent.width
                text: pp.guarded || !pp.known ? ""
                    : pp.sure === "attach" ? "you get a copy of this space that only the people you list can open. the list is kept on the Logos blockchain; making it, and each change to it, costs a small fee from the wallet of the Logos node in Basecamp. this open space stays as it is, and tells the people in it about the copy."
                    : pp.myChain === "" ? "everyone with the link can write here. to choose who may, Nool needs the Logos blockchain module, which this Basecamp does not have." : ""
            }
        }
    }
}
