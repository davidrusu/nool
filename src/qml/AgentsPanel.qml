import QtQuick
import QtQuick.Controls.Basic

// Whether AI agents on this computer may work in the open spaces, how to connect one, and what
// each is doing.
Panel {
    id: ap
    objectName: "agentsPanel"
    component Quiet: Panel.Quiet { panel: ap }
    component Act: Panel.Act { panel: ap }

    property bool on: false
    property string program: ""
    property var agents: []
    property var spaces: []  // { space, may }, those that are open
    property bool known: false
    property string problem: ""
    property int asked: 0
    readonly property string quoted: "'" + program.replace(/'/g, "'\\''") + "'"
    readonly property var ways: [
        { name: "Claude Code", what: "run this in a terminal", text: "claude mcp add --scope user nool -- " + quoted },
        { name: "Codex", what: "run this in a terminal", text: "codex mcp add nool -- " + quoted },
        { name: "other agents", what: "add this to the agent's MCP servers", text: JSON.stringify({ mcpServers: { nool: { command: program } } }) }
    ]

    function ask() {
        known = false
        problem = ""
        open()
        read()
    }
    function read() {
        var mine = ++asked
        hub.direct("agents", {}, function(r) {
            if (mine !== ap.asked) return
            ap.on = r.on
            ap.program = r.program
            // The same again leaves the rows alone.
            if (JSON.stringify(r.agents || []) !== JSON.stringify(ap.agents)) ap.agents = r.agents || []
            if (JSON.stringify(r.spaces || []) !== JSON.stringify(ap.spaces)) ap.spaces = r.spaces || []
            ap.known = true
        }, function(e) { if (mine === ap.asked) ap.problem = ap.said(e) })
    }
    function tell(what, args, then) {
        problem = ""
        hub.direct(what, args, then || function() { ap.read() }, function(e) { ap.problem = ap.said(e); ap.read() })
    }
    // Whoever lets them in means the space they are in: with what they were let do there last, if anything was said of it.
    function letIn(on) {
        var here = spaces.find(function(s) { return s.space === ap.space })
        tell("agents_set", { on: on }, on && here && here.may === "nothing" ? function() { ap.letDo(ap.space, (ap.view.whole.kept[ap.space] || {}).agents || "edit") } : undefined)
    }
    function letDo(space, may) { view.whole.keep({ agents: may }, space); tell("agents_let", { space: space, may: may }) }
    Timer { interval: 2000; repeat: true; running: ap.opened && ap.on; onTriggered: ap.read() }

    contentItem: Item {
        implicitHeight: body.implicitHeight + 40
        Column {
            id: body
            x: 24; y: 20
            width: parent.width - 48
            spacing: 14

            Item {
                width: parent.width
                height: words.height
                Column {
                    id: words
                    width: parent.width - toggle.width - 20
                    spacing: 4
                    Text {
                        text: "agents"
                        color: ap.th.text
                        font.family: ap.proseFont; font.pixelSize: 17; font.weight: Font.DemiBold
                    }
                    Quiet {
                        objectName: "agentsNote"
                        width: parent.width
                        text: ap.on ? "AI agents on this computer can work in the spaces you open to them below. what they write goes to everyone in the space, and carries their name. what they read goes to the company that runs them."
                            : "let AI agents on this computer, like Claude Code, work in this space with you. you see them on the page as you see people."
                    }
                }
                Act {
                    id: toggle
                    objectName: "agentsToggle"
                    visible: ap.known
                    anchors.right: parent.right; anchors.top: parent.top
                    strong: !ap.on
                    text: ap.on ? "turn off" : "let them in"
                    onClicked: ap.letIn(!ap.on)
                }
            }

            Rectangle { visible: ap.on; width: parent.width; height: 1; color: ap.th.border }

            // What they may do in each space that is open.
            Repeater {
                model: ap.known && ap.on ? ap.spaces : []
                Item {
                    id: open
                    required property var modelData
                    width: body.width; height: 28
                    Text {
                        width: parent.width - choice.width - 16
                        anchors.verticalCenter: parent.verticalCenter
                        text: ap.view.spaceName(open.modelData.space, ap.spaces.map(function(s) { return s.space })); textFormat: Text.PlainText; elide: Text.ElideRight
                        color: ap.th.text; font.family: ap.proseFont; font.pixelSize: 13; font.weight: Font.Medium
                    }
                    Row {
                        id: choice
                        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Repeater {
                            model: [["nothing", "no access"], ["read", "read"], ["comment", "comment"], ["edit", "write"]]
                            Rectangle {
                                id: may
                                required property var modelData
                                readonly property bool chosen: open.modelData.may === modelData[0]
                                objectName: "may " + modelData[0]
                                width: name.implicitWidth + 18; height: 24; radius: 6
                                color: chosen || over.containsMouse ? ap.th.hover : "transparent"
                                Text { id: name; anchors.centerIn: parent; text: may.modelData[1]
                                       color: may.chosen ? ap.th.text : ap.th.dim
                                       font.family: ap.proseFont; font.pixelSize: 12; font.weight: may.chosen ? Font.DemiBold : Font.Normal }
                                MouseArea { id: over; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: if (!may.chosen) ap.letDo(open.modelData.space, may.modelData[0]) }
                            }
                        }
                    }
                }
            }

            Rectangle { visible: ap.on && ap.spaces.length > 0; width: parent.width; height: 1; color: ap.th.border }

            Repeater {
                model: ap.known && ap.on ? ap.ways : []
                Item {
                    id: way
                    required property var modelData
                    width: body.width; height: 40
                    Column {
                        width: parent.width - copy.width - 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3
                        Row {
                            spacing: 8
                            Text { id: name; text: way.modelData.name; textFormat: Text.PlainText; color: ap.th.text
                                   font.family: ap.proseFont; font.pixelSize: 13; font.weight: Font.Medium }
                            Quiet { anchors.baseline: name.baseline; text: way.modelData.what }
                        }
                        Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                               text: way.modelData.text
                               color: ap.th.dim; font.family: "Menlo"; font.pixelSize: 11 }
                    }
                    Act {
                        id: copy
                        objectName: "copyWay"
                        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                        text: copied.running ? "copied" : "copy"
                        onClicked: { ap.view.putOnClipboard(way.modelData.text); copied.restart() }
                        Timer { id: copied; interval: 1600 }
                    }
                }
            }

            Rectangle { visible: ap.on && ap.agents.length > 0; width: parent.width; height: 1; color: ap.th.border }

            ListView {
                objectName: "agentsList"
                visible: ap.on && count > 0
                width: parent.width
                height: Math.min(contentHeight, 180)
                clip: true
                model: ap.agents
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                delegate: Column {
                    id: agent
                    required property var modelData
                    width: ListView.view.width; height: 42
                    spacing: 2
                    Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                           text: agent.modelData.name
                           color: ap.th.text; font.family: ap.proseFont; font.pixelSize: 13; font.weight: Font.Medium }
                    Quiet { width: parent.width; wrapMode: Text.NoWrap; elide: Text.ElideRight
                            text: agent.modelData.did + ", " + ap.when(Number(agent.modelData.at_ms)) }
                }
            }

            Quiet {
                objectName: "agentsProblem"
                visible: text !== ""
                width: parent.width
                color: ap.th.text
                text: ap.problem
            }
        }
    }
}
