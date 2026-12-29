import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Nool: notes you write together (the kb.js editor, Qt-native), a Basecamp app
// over HashWeb.
// The window: what is the user's and the space's, and its sides (Side.qml), one or two. Each is a
// whole Nool: the same space, looked at and written in on its own.
Rectangle {
    id: whole
    color: th.bg

    // ── the sides ─────────────────────────────────────────────────────────
    // By their seats, 0 and 1; either can be on the left. One that is closed is still there until
    // the hub has all that was done in it.
    property int here: 0       // the seat of the one that keys go to
    property int onLeft: 0
    // What was copied last, if it was from a Typst page: { shown, typst }, the first of which is on the clipboard.
    property var copied: null
    readonly property var seats: [first, second]
    readonly property var side: seats[here].item
    readonly property bool two: first.shown && second.shown
    readonly property var other: two ? seats[1 - here].item : null
    readonly property bool canSplit: side !== null && side.session.bc04 && side.joinedSpace !== "" && !first.busy && !second.busy
    // Where the line between them is.
    property real share: 0.5
    readonly property bool stacked: halves.width < 840

    function placeOf(seat) {
        var w = halves.width, h = halves.height
        if (!two) return Qt.rect(0, 0, w, h)
        if (onLeft === seat) return stacked ? Qt.rect(0, 0, w, line.y) : Qt.rect(0, 0, line.x, h)
        return stacked ? Qt.rect(0, line.y + 1, w, h - line.y - 1) : Qt.rect(line.x + 1, 0, w - line.x - 1, h)
    }

    // The same thing twice; or `from` in the new one, on the right.
    function split(from) {
        if (two || !canSplit) return
        var seat = 1 - here
        side.titleField.commit()
        onLeft = here
        seats[seat].open(from || side.trail.whereabouts())
    }
    function close(seat) {
        if (!two) return
        shut(seat)
        keepBeside()
    }
    function shut(seat) {
        var it = seats[seat]
        here = 1 - seat
        onLeft = 1 - seat
        it.leave()
        takeKeys()
        side.goOn()
    }
    function across() { if (two) { here = 1 - here; takeKeys(); side.goOn() } }
    // What had the keys in it last has them again.
    function takeKeys() {
        if (!side || holds(side, Window.activeFocusItem)) return
        seats[here].forceActiveFocus()
        side.takeKeys()
    }
    // What the keys after C-x ask for.
    function command(cmd) {
        if (cmd === "twoSides") split()
        else if (cmd === "otherSide") across()
        else if (cmd === "closeSide") close(here)
        else if (cmd === "closeOther") close(1 - here)
        else return false
        return true
    }
    // `place` (Trail.show) on the other side, which opens for it if there is none.
    function onOther(place) {
        if (two) { across(); side.trail.show(place) }
        else { split(place); across() }
    }
    // Where one was in each space, as Trail has it, and when: a space opens there again.
    property string places: "{}"
    readonly property var kept: { try { return JSON.parse(places) } catch (e) { return {} } }
    function placeIn(space) { return (kept[space] || {}).here || null }
    function keep(what, of) {
        var all = Object.assign({}, kept), it = of || space
        all[it] = Object.assign({}, kept[it], what)
        places = JSON.stringify(all)
    }
    function keepPlace(here) { keep({ here: here, at: Date.now() }) }
    // And what was beside it: { at (Trail.whereabouts), left, share }.
    function keepBeside() { if (space !== "") keep({ beside: two ? { at: other.trail.whereabouts(), left: onLeft !== here, share: share } : null }) }
    // Once the first side is where it was.
    function putBeside() {
        var was = canSplit && !two && kept[space] ? kept[space].beside : null
        if (!was) return
        share = was.share
        split(was.at)
        if (was.left) onLeft = 1 - here
    }
    onTwoChanged: if (two) beside.restart()
    onHereChanged: beside.restart()
    Timer { id: beside; interval: 600; onTriggered: if (whole.two) whole.keepBeside() }
    Connections {
        target: whole.other
        function onCurrentPageChanged() { beside.restart() }
        function onCanvasOpenChanged() { beside.restart() }
    }
    Connections {
        target: whole.other ? whole.other.docScroll.contentItem : null
        function onContentYChanged() { beside.restart() }
    }
    function leaveSpace() {
        keepPlace(side.trail.here())
        keepBeside()
        lastSpace = ""
        if (two) shut(1 - here)
        side.hub.leaveSpace()
    }
    function holds(it, item) {
        for (; item; item = item.parent) if (item === it) return true
        return false
    }
    Window.onActiveFocusItemChanged: {
        var it = Window.activeFocusItem
        if (two && it && holds(other, it)) here = 1 - here
    }

    // ── theme ─────────────────────────────────────────────────────────────
    // Every color in the view routes through `th`, so the whole UI reskins
    // on this one bool. Neutrals plus one accent, a deep clay; accent2..4
    // (clay, straw, pale clay) are for the logo, threads and sparkles only. Values are plain strings:
    // rich-text <font> tags and Canvas fill styles consume them as-is.
    property bool light: true
    readonly property var th: withOverrides(light ? themeLight : themeDark, light ? paletteLight : paletteDark)
    // Token overrides on top of the built-in themes (design review renders the
    // view under candidate palettes; empty in the app).
    property var paletteLight: ({})
    property var paletteDark: ({})
    function withOverrides(base, over) {
        var keys = Object.keys(over || {})
        if (keys.length === 0) return base
        var out = Object.assign({}, base)
        for (var i = 0; i < keys.length; i++) out[keys[i]] = over[keys[i]]
        return out
    }
    // ── handle ────────────────────────────────────────────────────────────
    // The alias peers see in presence. Deliberately NEVER derived from the
    // OS account — presence broadcasts to the whole space, and joining a
    // space must not reveal who you are. Defaults to a rolled alias.
    property string handle: ""
    function rollHandle() {
        var adjectives = [
            "plucky", "velvet", "mossy", "amber", "quiet", "zesty", "dapper",
            "breezy", "cosmic", "dusty", "electric", "fuzzy", "gentle",
            "hasty", "ivory", "jolly", "keen", "lunar", "minty", "nimble",
            "opal", "prickly", "rusty", "silky", "tidal", "umber", "vivid",
            "wobbly", "young", "zigzag", "arctic", "bouncy", "crisp",
            "drowsy", "eager", "foggy", "glossy", "humble"]
        var animals = [
            "otter", "lynx", "heron", "badger", "quokka", "newt", "marmot",
            "puffin", "gecko", "wombat", "ibis", "jackal", "kiwi", "lemur",
            "mole", "narwhal", "ocelot", "pika", "raven", "seal", "tapir",
            "urchin", "vole", "walrus", "yak", "zebra", "axolotl", "bison",
            "crane", "dingo", "egret", "ferret", "gull", "hare"]
        return adjectives[Math.floor(Math.random() * adjectives.length)]
               + "-" + animals[Math.floor(Math.random() * animals.length)]
    }
    Component.onCompleted: {
        if (handle === "") handle = rollHandle()
        // What the pointer is told of things, everywhere: a soft label, as beside the blocks.
        var tip = ToolTip.toolTip
        if (tip) {
            tip.background = tipGround.createObject(tip)
            tip.contentItem = tipWords.createObject(tip, { tip: tip })
            tip.leftPadding = tip.rightPadding = 8
            tip.topPadding = tip.bottomPadding = 4
        }
        first.open(null)
    }

    Component { id: tipGround; Rectangle { color: whole.th.bg; radius: 6; border.color: whole.th.border } }
    Component {
        id: tipWords
        Text {
            property var tip
            textFormat: Text.PlainText
            text: tip ? tip.text : ""
            color: whole.th.textSoft
            font.family: whole.proseFont; font.pixelSize: 12
        }
    }
    Settings {
        category: "nool"
        property alias lightTheme: whole.light
        property alias handle: whole.handle
        property alias lastSpace: whole.lastSpace
        property alias lastPage: whole.lastPage
        property alias lastCaret: whole.lastCaret
        property alias places: whole.places
        property alias listed: whole.listed
        property alias pagesWithCode: whole.pagesWithCode
        property alias checksSpelling: whole.checksSpelling
        property alias commentsShut: whole.commentsShut
        property alias commentsWide: whole.commentsWide
    }
    // Where the user was: rejoined on launch, and a joined space opens its
    // last page (or its first) instead of an empty canvas.
    property string lastSpace: ""
    property string lastPage: ""
    property string lastCaret: ""      // "<block> <where in it>", on that page
    property string pagesWithCode: ""
    property bool listed: false        // the pages, in the list at the left
    property bool checksSpelling: true
    property bool commentsShut: false  // those beside the page
    property real commentsWide: 0      // as they were drawn out; 0: by the window
    readonly property var themeLight: ({
        bg: "#fffefc", panel: "#fbf9f5", header: "#fffefc", card: "#f6f3ee", hover: "#efebe4", border: "#e8e3da",
        sel: "#f8dccf", selDown: "#f0c3b0", off: "#ece8e1",
        text: "#1f1b17", textMid: "#3b3530", textSoft: "#544d46",
        dim: "#675f57", dimmer: "#786f66", faint: "#bbb3a8", handle: "#b5aca0",
        green: "#17773e", greenBg: "#e0f5e5",
        red: "#c93333", redBg: "#fde7e5", redText: "#a02626",
        amber: "#8a5808", amberBg: "#fff1cf", amberText: "#764a05",
        math: "#0b6a85", codeInk: "#2a2521", codeBlockInk: "#2a2521",
        kw: "#0a7265", str: "#b0432a", cmt: "#6b635b", num: "#855600",
        accent: "#a0422d", onAccent: "#ffffff", accentSoft: "#fbe9e3",
        accent2: "#cb5c46", accent3: "#e3a233", accent4: "#eba585"
    })
    readonly property var themeDark: ({
        bg: "#191715", panel: "#1e1b19", header: "#191715", card: "#262320", hover: "#2f2b27", border: "#37322d",
        sel: "#55301f", selDown: "#754430", off: "#2a2623",
        text: "#f2ede7", textMid: "#d8d1c8", textSoft: "#bdb5ab",
        dim: "#9e958b", dimmer: "#91887e", faint: "#514a43", handle: "#6b6259",
        green: "#56d98a", greenBg: "#1a3324",
        red: "#ff7468", redBg: "#45201e", redText: "#ffd5d1",
        amber: "#f2bb4d", amberBg: "#3a2e12", amberText: "#f6dfa6",
        math: "#6fcdea", codeInk: "#e4ddd4", codeBlockInk: "#e4ddd4",
        kw: "#55d8bd", str: "#ff9b80", cmt: "#b0a69b", num: "#f2bb4d",
        accent: "#ed8b75", onAccent: "#191715", accentSoft: "#3b241d",
        accent2: "#ed8b75", accent3: "#f0b75a", accent4: "#f8cfc2"
    })
    // Peers get a stable tint from their name, so a friend is the same colour
    // on every screen.
    // No orange, red, teal or purple: those mean the accent, a warning, or a flag.
    readonly property var peerTints: ["#3b82d6", "#5a9e3a", "#d9468f", "#66707f", "#2f63b0", "#7d8c2a", "#b3487f", "#4d6f8f"]
    // Which of them can be told apart at a glance: blue, green, pink, grey.
    readonly property var hues: [0, 1, 2, 3, 0, 1, 2, 0]
    // Of those who are here, by name: their own, unless one of that hue is before them in the
    // alphabet. So everybody has the same for the same.
    readonly property var tintOf: {
        var names = {}, out = {}, taken = []
        side.plainList(side.presence).forEach(function(p) { if (p.name) names[p.name] = true })
        if (handle !== "") names[handle] = true
        Object.keys(names).sort().forEach(function(name) {
            var own = peerTints.indexOf(tint(name)), at = own
            for (var i = 0; i < hues.length && taken.indexOf(hues[at]) >= 0; i++) at = (own + i + 1) % hues.length
            if (taken.indexOf(hues[at]) >= 0) at = own
            taken.push(hues[at])
            out[name] = peerTints[at]
        })
        return out
    }
    function peerTint(name) { return tintOf[name] || tint(name) }
    function tint(name) {
        var h = 0
        name = name || ""
        for (var i = 0; i < name.length; i++) h = (h * 31 + name.charCodeAt(i)) >>> 0
        return peerTints[h % peerTints.length]
    }
    function peerCaretTint(name) {
        var c = peerTint(name)
        return light ? c : Qt.lighter(c, 1.35)
    }
    // Prose reads in the platform's text face; monospace is reserved for
    // code (panels + inline `code` spans, applied by the highlighter).
    readonly property string proseFont: Qt.application.font.family

    // The pictures are one lot for the window.
    readonly property Pictures pictures: Pictures {
        makeRoom: function() { return whole.seats.some(function(s) { return s.item && s.item.forgetOne() }) }
    }

    // Peers seen this session: a newcomer gets a pop and a toast, once. Peers
    // already here when we join just appear.
    property bool justJoined: false
    property double joinedAt: 0
    property var seenPeers: ({})
    readonly property string space: side ? side.joinedSpace : ""
    onSpaceChanged: {
        seenPeers = ({}); joinedAt = Date.now()
        if (space !== "") keepPlace(placeIn(space))
    }
    function greetPeer(name) {
        if (seenPeers[name]) return false
        seenPeers[name] = true
        if (Date.now() - joinedAt < 3000) return false
        side.toast.show(name + " dropped in", peerTint(name))
        return true
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        TopBar { visible: !!view; view: whole.side }
        // Before a space is open: which one, and under what name.
        Landing { visible: !!view && view.joinedSpace === ""; view: whole.side }

        Item {
            id: halves
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: whole.space !== ""
            Seat { id: first; seat: 0; win: whole; at: whole.placeOf(0) }
            Seat { id: second; seat: 1; win: whole; at: whole.placeOf(1) }
            // From a third to two thirds.
            Rectangle {
                id: line
                visible: whole.two
                z: 1
                color: whole.th.border
                width: whole.stacked ? parent.width : 1
                height: whole.stacked ? 1 : parent.height
                x: whole.stacked ? 0 : Math.round(whole.share * parent.width)
                y: whole.stacked ? Math.round(whole.share * parent.height) : 0
                MouseArea {
                    objectName: "divider"
                    anchors.fill: parent
                    anchors.margins: -4
                    preventStealing: true
                    cursorShape: whole.stacked ? Qt.SplitVCursor : Qt.SplitHCursor
                    onPositionChanged: function(m) {
                        var p = mapToItem(halves, m.x, m.y)
                        whole.share = Math.max(1 / 3, Math.min(2 / 3, whole.stacked ? p.y / halves.height : p.x / halves.width))
                    }
                    onDoubleClicked: whole.share = 0.5
                    onReleased: beside.restart()
                }
            }
        }
    }
}
