import QtQuick
import QtQuick.Controls
import QtQuick.Shapes

// The small drawn things, each in the page's colours: `Parts.Moon { view: ... }`.
// Those with a Repeater have files of their own: Qt 6.9 crashes on one in here.
QtObject {
    // Ghost button: transparent until hovered, lowercase system text.
    component KbTool: Button {
        id: kbTool
        property var view
        property color tint: view.th.textSoft
        property bool active: false
        flat: true
        font.family: view.proseFont
        font.pixelSize: 13
        font.weight: Font.Medium
        implicitHeight: 28
        leftPadding: 10; rightPadding: 10; topPadding: 0; bottomPadding: 0
        contentItem: Label {
            textFormat: Text.PlainText
            text: kbTool.text
            color: kbTool.active ? view.th.accent : kbTool.hovered ? view.th.text : kbTool.tint
            font: kbTool.font
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle {
            radius: 8
            color: kbTool.active ? view.th.accentSoft
                                 : kbTool.down ? view.th.selDown
                                 : kbTool.hovered ? view.th.hover : "transparent"
            Behavior on color { ColorAnimation { duration: 120 } }
        }
    }

    // In the margin beside a block, while it is of use: a word, or with little room a sign.
    component SideButton: Label {
        id: sb
        property var view
        property string words
        property string sign        // "" for a speech bubble
        property bool of: true      // the pointer or the caret is in the block
        property bool brief: false
        readonly property alias hovered: sbArea.containsMouse
        signal act()
        textFormat: Text.PlainText
        text: !brief ? words : sign !== "" ? sign : "  "
        color: hovered ? view.th.text : view.th.dim
        font.family: brief ? "Menlo" : view.proseFont
        font.pixelSize: brief ? 11 : 12
        height: 20
        verticalAlignment: Text.AlignVCenter
        opacity: of || hovered ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 120 } }
        ToolTip.visible: brief && hovered
        ToolTip.delay: 500
        ToolTip.text: words
        Bubble { view: sb.view; visible: sb.brief && sb.sign === ""; anchors.centerIn: parent; tint: sb.color }
        MouseArea {
            id: sbArea
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: sb.act()
        }
    }
    // Shows the code of a block of Typst, or puts it away.
    component CodeButton: SideButton {
        property var leaf
        words: leaf.opened ? "hide code" : "code"
        sign: "</>"
        onAct: leaf.turnCode()
    }

    // Text input: page-coloured with a hairline, accent ring on focus.
    component NoolField: TextField {
        id: nf
        property var view
        Keys.onPressed: function(event) { event.accepted = view.fields.press(nf, event) }
        // A disabled field must look it: a click there goes nowhere.
        opacity: enabled ? 1 : 0.5
        implicitHeight: 36
        leftPadding: 12; rightPadding: 12; topPadding: 0; bottomPadding: 0
        verticalAlignment: TextInput.AlignVCenter
        font.family: view.proseFont
        font.pixelSize: 14
        color: view.th.text
        placeholderTextColor: view.th.dimmer
        selectionColor: view.th.sel
        selectedTextColor: view.th.text
        background: Rectangle {
            color: nf.enabled ? view.th.bg : view.th.card
            radius: 8
            border.color: nf.activeFocus ? view.th.accent : view.th.border
            border.width: nf.activeFocus ? 1.5 : 1
        }
    }

    // Menus: a soft card, rounded rows, lowercase.
    component NoolMenu: Menu {
        property var view
        padding: 4
        background: Rectangle {
            implicitWidth: 180
            color: view.th.bg; radius: 8; border.color: view.th.border
            Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                        radius: 9; z: -1; color: "#000000"; opacity: view.light ? 0.06 : 0.3 }
        }
    }
    component NoolMenuItem: MenuItem {
        id: nmi
        property var view
        property color tint: view.th.text
        implicitHeight: 30
        leftPadding: 10; rightPadding: 10
        contentItem: Label {
            textFormat: Text.PlainText
            text: nmi.text
            color: !nmi.enabled ? view.th.faint : nmi.tint
            font.family: view.proseFont
            font.pixelSize: 13
            verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle {
            radius: 6
            color: nmi.highlighted ? view.th.hover : "transparent"
        }
    }

    // ── small joys ─────────────────────────────────────────────────────────
    // Every flourish is a one-shot on an event: when it ends nothing animates
    // and nothing repaints, so an idle app costs nothing.

    // One expanding ring (500ms), centred on its parent.
    component Ripple: Rectangle {
        id: rp
        property var view
        property color tint: view.th.accent
        property real from: 8
        property real to: 24
        anchors.centerIn: parent
        width: from; height: width; radius: width / 2
        color: "transparent"; border.color: tint; border.width: 1.5
        opacity: 0
        visible: rippleAnim.running
        function ping() { rippleAnim.restart() }
        ParallelAnimation {
            id: rippleAnim
            NumberAnimation { target: rp; property: "width"; from: rp.from; to: rp.to
                              duration: 500; easing.type: Easing.OutCubic }
            NumberAnimation { target: rp; property: "opacity"; from: 0.6; to: 0; duration: 500 }
        }
    }

    // A wavy thread, for empty places.
    component Squiggle: Canvas {
        property var view
        property color thread: view.th.faint
        width: 56; height: 12
        onThreadChanged: requestPaint()
        onPaint: {
            var c = getContext("2d"); c.reset()
            c.lineWidth = 1.5; c.lineCap = "round"; c.strokeStyle = thread
            c.beginPath(); c.moveTo(2, 6)
            for (var x = 2; x <= 54; x++) c.lineTo(x, 6 + 3 * Math.sin((x - 2) / 52 * 4 * Math.PI))
            c.stroke()
        }
    }

    // Stands for what is hidden here: what that is, when pointed at or when it is wrong.
    component Strand: Item {
        id: strand
        property var view
        property string text: ""
        property bool wrong: false
        signal clicked()
        width: parent.width; height: 24
        Squiggle { id: line; view: strand.view; y: 6; thread: strand.wrong ? view.th.amber : view.th.faint }
        Label {
            visible: hidden.containsMouse || strand.wrong
            anchors { left: line.right; leftMargin: 10; right: parent.right; verticalCenter: line.verticalCenter }
            textFormat: Text.PlainText
            text: strand.text
            elide: Text.ElideRight
            color: strand.wrong ? strand.view.th.amber : strand.view.th.dimmer
            font.family: "Menlo"; font.pixelSize: 11
        }
        MouseArea {
            id: hidden
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: strand.clicked()
        }
    }

    // A short thread that waves while `running`, and lies flat and still when not.
    component Wave: Shape {
        id: wave
        property var view
        property bool running: false
        property color tint: view.th.accent3
        property real phase: 0
        property int loops: Animation.Infinite
        property real amp: running ? 2.2 : 0
        Behavior on amp { NumberAnimation { duration: 400; easing.type: Easing.InOutQuad } }
        width: 14; height: 8
        preferredRendererType: Shape.CurveRenderer
        NumberAnimation on phase {
            running: wave.running && wave.visible
            from: 0; to: 2 * Math.PI; duration: 1100; loops: wave.loops
        }
        ShapePath {
            strokeColor: wave.tint
            strokeWidth: 1.6
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathPolyline {
                path: {
                    var pts = [], n = 16
                    for (var i = 0; i <= n; i++) {
                        var x = 1 + i * (wave.width - 2) / n
                        pts.push(Qt.point(x, wave.height / 2
                                 + wave.amp * Math.sin(wave.phase + i / n * 2 * Math.PI * 1.25)))
                    }
                    return pts
                }
            }
        }
    }

    // A live peer's caret in `editor`, with their name popping up as they move it. `rev`
    // changes whenever the editor's text may have reflowed. The hub says where it is in the
    // text it has; what is typed here moves it at once, as the letter it stands at moves.
    component RemoteCaret: Item {
        id: pc
        objectName: "remoteCaret"
        property var view
        property var peer
        property string text: ""
        property int at: 0
        property var was: null  // the text `at` counts in
        property string standing: ""
        // Once the text that came with it is here too.
        onPeerChanged: Qt.callLater(take)
        function take() {
            if (!peer) return
            var stands = (peer.at || peer.caret || 0) + ""
            // It has not heard of the last letters typed here.
            if (stands === standing && (view.hub.inflight || view.hub.queue.length > 0)) return
            at = peer.caret || 0
            if (stands !== standing) { standing = stands; wake() }
        }
        onTextChanged: {
            var now = text, from = 0
            if (was !== null) {
                var old = was.length, end = now.length
                while (from < old && from < end && was[from] === now[from]) from++
                while (old > from && end > from && was[old - 1] === now[end - 1]) { old--; end-- }
                if (at >= old && at > from) at += end - old
                else if (at > from) at = from
            }
            was = now
        }
        property Item editor
        property int rev: 0
        // Where the editor's own coordinates start in this caret's parent.
        property real ox: editor ? editor.x : 0
        property real oy: editor ? editor.y : 0
        readonly property var r:
            (pc.rev, pc.editor.width,
             pc.editor.positionToRectangle(
                 Math.min(pc.at, pc.editor.length)))
        readonly property string who: (peer && peer.name) || "peer"
        readonly property color tint: view.peerCaretTint(who)
        x: pc.ox + r.x - 1
        y: pc.oy + r.y
        width: 2; height: r.height
        z: 6
        Component.onCompleted: take()
        function wake() { tagAnim.restart() }
        Rectangle { width: 2; height: parent.height; radius: 1; color: pc.tint }
        Rectangle {
            id: tag
            readonly property bool flip: pc.x + width > pc.ox + pc.editor.width
            x: flip ? -width + 4 : -2
            y: -height - 3
            width: tagText.implicitWidth + 10; height: 16; radius: 4
            color: view.peerTint(pc.who)
            opacity: 0; visible: opacity > 0
            transformOrigin: flip ? Item.BottomRight : Item.BottomLeft
            Text { textFormat: Text.PlainText; id: tagText; anchors.centerIn: parent; text: pc.who
                   color: "#ffffff"; font.pixelSize: 10; font.weight: Font.Medium }
        }
        SequentialAnimation {
            id: tagAnim
            ParallelAnimation {
                NumberAnimation { target: tag; property: "opacity"; to: 1; duration: 100 }
                NumberAnimation { target: tag; property: "scale"; from: 0.8; to: 1
                                  duration: 180; easing.type: Easing.OutBack }
            }
            PauseAnimation { duration: 1600 }
            NumberAnimation { target: tag; property: "opacity"; to: 0; duration: 300 }
        }
        HoverHandler { margin: 4; onHoveredChanged: if (hovered) pc.wake() }
    }

    // A peer: a round avatar in their tint, initial in white. `fresh` pops it in.
    component PeerDot: Rectangle {
        id: pd
        property var view
        property string name: "peer"
        property color tint: view.peerTint(name)
        property bool fresh: false
        property real size: 20
        width: size; height: size; radius: size / 2
        color: tint
        border.width: 2; border.color: view.th.header
        Text { textFormat: Text.PlainText; anchors.centerIn: parent; text: pd.name.charAt(0).toUpperCase()
               color: "#ffffff"; font.pixelSize: Math.round(pd.size / 2); font.weight: Font.DemiBold }
        Ripple { view: pd.view; id: hello; tint: pd.tint; from: pd.size - 2; to: pd.size + 14 }
        NumberAnimation { id: pop; target: pd; property: "scale"; from: 0; to: 1
                          duration: 280; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
        Component.onCompleted: if (fresh) { pop.start(); hello.ping() }
    }

    // A crescent moon, cut from whatever colour sits behind it.
    component Moon: Item {
        id: moon
        property var view
        property color tint: view.th.dimmer
        property color sky: view.th.header
        width: 12; height: 12
        clip: true
        Rectangle { anchors.fill: parent; radius: 6; color: moon.tint }
        Rectangle { x: 4; y: -2; width: 10; height: 10; radius: 5; color: moon.sky }
    }

    // A small sun: a bead with eight short rays.
    component Sun: Canvas {
        property var view
        property color tint: view.th.accent2
        width: 14; height: 14
        onTintChanged: requestPaint()
        onPaint: {
            var c = getContext("2d"); c.reset()
            c.fillStyle = tint; c.strokeStyle = tint; c.lineWidth = 1.4; c.lineCap = "round"
            c.beginPath(); c.arc(7, 7, 3, 0, 2 * Math.PI); c.fill()
            for (var i = 0; i < 8; i++) {
                var a = i * Math.PI / 4
                c.beginPath(); c.moveTo(7 + Math.cos(a) * 5, 7 + Math.sin(a) * 5)
                c.lineTo(7 + Math.cos(a) * 6.5, 7 + Math.sin(a) * 6.5); c.stroke()
            }
        }
    }

    // A check that draws itself.
    component CheckMark: Canvas {
        id: ck
        property var view
        property real t: 0
        property color tint: view.th.accent4
        property color rest: "transparent"
        width: 16; height: 16
        onTChanged: requestPaint()
        onRestChanged: requestPaint()
        function draw() { ckAnim.restart() }
        NumberAnimation { id: ckAnim; target: ck; property: "t"; from: 0; to: 1
                          duration: 240; easing.type: Easing.OutCubic }
        onPaint: {
            var c = getContext("2d"); c.reset()
            c.lineWidth = 2; c.lineCap = "round"; c.lineJoin = "round"
            if (t <= 0) {
                if (rest == "transparent") return
                c.strokeStyle = rest
                c.beginPath(); c.moveTo(3.5, 8.5); c.lineTo(6.5, 11.5); c.lineTo(12.5, 4.5); c.stroke()
                return
            }
            c.strokeStyle = tint
            var a = Math.min(1, t / 0.4), b = Math.max(0, (t - 0.4) / 0.6)
            c.beginPath(); c.moveTo(3.5, 8.5); c.lineTo(3.5 + 3 * a, 8.5 + 3 * a)
            if (b > 0) c.lineTo(6.5 + 6 * b, 11.5 - 7 * b)
            c.stroke()
        }
    }

    // A speech bubble, for comments.
    component Bubble: Canvas {
        property var view
        property color tint: view.th.textMid
        width: 14; height: 14
        onTintChanged: requestPaint()
        onPaint: {
            var c = getContext("2d"); c.reset()
            c.strokeStyle = tint; c.lineWidth = 1.4; c.lineJoin = "round"
            c.beginPath()
            c.moveTo(4, 2); c.lineTo(10, 2); c.quadraticCurveTo(13, 2, 13, 5)
            c.lineTo(13, 7.5); c.quadraticCurveTo(13, 10.5, 10, 10.5)
            c.lineTo(6.5, 10.5); c.lineTo(3.5, 13); c.lineTo(4, 10.5)
            c.quadraticCurveTo(1, 10.5, 1, 7.5); c.lineTo(1, 5); c.quadraticCurveTo(1, 2, 4, 2)
            c.stroke()
        }
    }
}
