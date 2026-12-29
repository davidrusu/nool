import QtQuick
import QtQuick.Controls
import "Markup.js" as Markup

// In the margin of a Typst block: what it defines, and what it changes of the blocks before it
// (nool_module kb_def). A press on a line goes to it in the source; the arrow opens a value that
// does not fit. Under it, how long it runs and may run, which is the block's to keep: its kind is
// "typst:<seconds>".
Column {
    id: defs
    property var view
    property var leaf
    property var made: null
    property Item writer: null
    property Item from: null    // the block the caret was in
    property bool aside: false  // the caret came here from the block, and goes back
    readonly property int usual: 3
    readonly property bool hidden: leaf.hidden
    readonly property string mistake: {
        if (!made || leaf.written && leaf.busy || view.typst.code || !(hidden || leaf.faceOnly)) return ""
        var m = view.typst.tells(leaf)
        return m ? leaf.placeOf(m) + m.what : ""
    }
    // Of many functions the first few, those meant for other blocks before their helpers.
    property bool all: false
    readonly property int few: 3
    readonly property var rows: {
        // (What was half typed as it last ran is no name any more.)
        var rows = !made ? [] : made.old && mistake === "" ? leaf.defined.filter(function(r) { return new RegExp("(^|[^\\w-])" + r.path.split("/")[0].replace(/[^\w-]/g, "\\$&") + "($|[^\\w-])").test(leaf.textNow) }) : mistake === "" ? leaf.defined : leaf.defined.filter(function(r) { return r.depth === 0 && Markup.settingOf(leaf.textNow, r.path) })
        var isFn = function(r) { return r.depth === 0 && r.name !== r.path }
        var fns = rows.filter(isFn)
        if (all || fns.length <= few + 1) return rows
        var shown = fns.filter(function(r) { return r.path[0] !== "_" }).concat(fns.filter(function(r) { return r.path[0] === "_" })).slice(0, few)
        var out = rows.filter(function(r) { return !isFn(r) || shown.indexOf(r) >= 0 })
        var last = 0
        out.forEach(function(r, i) { if (isFn(r)) last = i })
        out.splice(last + 1, 0, { path: "", depth: 0, name: (fns.length - few) + " more", value: "", count: 0, open: false })
        return out
    }
    // A hidden block that defines nothing, by its first words. Not before it has run.
    readonly property string gist: {
        if (!hidden || !made || !made.known || rows.length > 0 || mistake !== "") return ""
        var lines = leaf.authText.split("\n").map(function(l) { return l.trim() }).filter(function(l) { return l !== "" })
        return lines.filter(function(l) { return l.indexOf("//") !== 0 })[0] || lines[0] || ""
    }
    function names() {
        if (mistake !== "") return [mistake]
        var top = rows.filter(function(r) { return r.depth === 0 })
        return top.length > 0 ? top.map(function(r) { return r.name }) : gist !== "" ? [gist] : []
    }
    readonly property color dim: leaf.chosen && hidden ? view.th.text : view.th.dim  // in a selection
    onRowsChanged: view.typst.tidy()

    // A value that is written plainly (Markup.setting) is set here. A click makes a field of it, where
    // the arrows go up and down; a number is also turned by dragging it, up for more. Shift is ten
    // times as fast. All of it is one step to undo. The page is given a value once it is done with
    // the last one: what was passed over meanwhile is left out.
    property string held: ""      // the name of the value that is pressed
    property var turning: null    // the one that is being set, as it was: { name, text, raw, unit }
    property string turned: ""
    property bool shown: true     // the last one that was given
    Connections {
        target: defs.turning ? defs.view.typst : null
        function onCaughtUp() { defs.shown = true; defs.turn() }
    }
    // As it is written, if it can be set.
    function settable(def) {
        if (def.depth > 0 || view.pageReadOnly) return null
        var n = Markup.settingOf(leaf.textNow, def.path), value = def.value.replace("\u2212", "-")
        // A length is told in points, whatever it is written in.
        return n && (n.unit !== "" ? /^-?\d/.test(value) : n.raw !== "" ? parseFloat(n.raw) === parseFloat(value) : n.text === value) ? n : null
    }
    function begin(name) {
        var n = Markup.settingOf(leaf.textNow, name)
        if (!n) return false
        shown = true
        turned = n.text
        turning = { name: name, text: n.text, raw: n.raw, unit: n.unit }
        view.hub.call("undo_group", { on: true })
        return true
    }
    function turn() {
        var n = turning ? Markup.settingOf(leaf.textNow, turning.name) : null
        if (!n || n.text === turned) return
        shown = false
        var caret = writer.cursorPosition, by = turned.length - n.text.length
        leaf.edit({ pos: n.from, removed: n.text.length, inserted: turned, caret: caret > n.from ? Math.max(n.from, caret + by) : caret })
    }
    function turnTo(text) {
        turned = text
        if (shown) turn()
    }
    function turnEnd() {
        if (!turning) return
        turn()
        view.hub.call("undo_group", { on: false })
        turning = null
    }
    Component.onDestruction: turnEnd()
    // Not on a line: those are made anew as the page follows.
    DragHandler {
        id: turner
        target: null
        dragThreshold: 2
        cursorShape: defs.turning && !field.visible ? Qt.SizeVerCursor : Qt.PointingHandCursor
        onActiveChanged: {
            if (!active) { defs.turnEnd(); defs.held = ""; return }
            var n = defs.held !== "" ? Markup.settingOf(defs.leaf.textNow, defs.held) : null
            if (!n || n.raw === "") return
            if (field.visible) field.leave()
            defs.begin(defs.held)
        }
        onCentroidChanged: {
            if (!active || !defs.turning || field.visible) return
            var up = centroid.scenePressPosition.y - centroid.scenePosition.y
            defs.turnTo(Markup.turned(defs.turning.raw, Math.trunc(up / 4) * (centroid.modifiers & Qt.ShiftModifier ? 10 : 1)) + defs.turning.unit)
        }
    }

    // The field, over the value it sets: not in its line, which is made anew as the page follows.
    function write(name) {
        aside = leaf.written
        from = view.caretBlock() || view.caretIn
        if (!begin(name)) { aside = false; return }
        field.text = turned
        field.good = true
        field.visible = true
        field.forceActiveFocus()
        field.select(0, turning.raw !== "" ? turning.raw.length : turned.length)
    }
    TextInput {
        id: field
        parent: defs.leaf
        objectName: "valueField"
        visible: false
        z: 3
        readonly property int row: {
            for (var i = 0; defs.turning && i < defs.rows.length; i++) if (defs.rows[i].path === defs.turning.name) return i
            return -1
        }
        property real at: 0
        property bool good: true
        onRowChanged: if (row >= 0) at = row * 17
        x: defs.x + Math.min(12 + letters.advanceWidth(defs.turning ? defs.turning.name + "  " : ""), defs.width - 40)
        y: defs.y + at
        width: Math.max(30, defs.x + defs.width - x)
        height: 17
        clip: true
        color: good ? defs.view.th.text : defs.view.th.amber
        selectionColor: defs.view.th.sel; selectedTextColor: defs.view.th.text
        selectByMouse: true
        font.family: "Menlo"; font.pixelSize: 11
        FontMetrics { id: letters; font: field.font }
        Rectangle { z: -1; anchors.fill: parent; color: defs.view.th.bg }
        Rectangle { width: Math.min(parent.width, Math.max(24, parent.contentWidth)); height: 1; y: parent.height - 2; color: parent.good ? defs.view.th.dimmer : defs.view.th.amber }
        onTextEdited: good = true
        function step(by) {
            var n = Markup.setting(text)
            if (!n || n.raw === "") return
            text = Markup.turned(n.raw, by) + n.unit
            select(0, text.length - n.unit.length)
            good = true
            defs.turnTo(text)
        }
        // What is no plain value could not be set here again, so it stays until it is one.
        function take() {
            var n = Markup.setting(text)
            good = !!n
            if (good) defs.turned = n.text
            return good
        }
        // By a key: back to the block, or to the page.
        function leave() {
            if (defs.aside) defs.writer.forceActiveFocus()
            else if (defs.from && defs.from.object && defs.view.leafOf(defs.from.object) === defs.from && !defs.from.hidden) defs.view.focusBlockAt(defs.from.object, defs.from.caretPos())
            else defs.view.leaveWriting()
        }
        Keys.onPressed: function(event) {
            var up = event.key === Qt.Key_Up
            if (up || event.key === Qt.Key_Down) step((up ? 1 : -1) * (event.modifiers & Qt.ShiftModifier ? 10 : 1))
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Tab) { if (take()) leave() }
            else if (event.key === Qt.Key_Escape) { text = defs.turning.text; leave() }
            else if (!defs.view.fields.press(field, event)) return
            event.accepted = true
        }
        onActiveFocusChanged: {
            if (activeFocus || !visible) return
            take()
            visible = false
            defs.turnEnd()
            defs.aside = false
            defs.leaf.settle()
        }
    }

    // One that shows nothing on the page has its button here.
    HoverHandler { id: over }
    CodeButton {
        parent: defs.leaf
        objectName: "defsCode"
        view: defs.view
        leaf: defs.leaf
        visible: opacity > 0 && defs.visible && defs.hidden
        of: over.hovered && !defs.turning
        x: defs.x + defs.width - width
        y: defs.y - 2
        z: 2
        Rectangle { z: -1; anchors.fill: parent; color: defs.view.th.bg }
    }

    // What it is at, when it runs: a wave at that line, or at the last, which then says it too.
    readonly property int doing: {
        if (!made || !made.running) return -1
        var names = made.doing.split(", ")
        for (var i = 0; i < rows.length; i++) if (names.indexOf(rows[i].path) >= 0) return i
        return -1
    }
    readonly property real doingY: doing >= 0 ? doing * 17 : time.y
    Parts.Wave {
        parent: defs.leaf
        view: defs.view
        x: defs.x - 4
        y: defs.y + defs.doingY + 4
        running: defs.visible && !!defs.made && defs.made.running
        visible: running
    }

    Repeater {
        model: defs.rows
        Item {
            id: line
            required property var modelData
            required property int index
            readonly property var def: modelData
            readonly property bool now: index === defs.doing
            width: defs.width
            height: 17
            opacity: defs.made && defs.made.old ? 0.45 : 1
            Row {
                id: words
                objectName: "def:" + line.def.path
                readonly property real room: defs.width - line.def.depth * 12 - arrow.width - (defs.hidden && line.index === 0 ? 24 : 0)  // beside its button
                Item { width: line.def.depth * 12; height: 1 }
                Label {
                    id: arrow
                    width: 12
                    text: line.def.count === 0 || line.now ? "" : "›"
                    rotation: line.def.open ? 90 : 0
                    color: area.containsMouse ? defs.view.th.text : defs.dim
                    font.family: defs.view.proseFont; font.pixelSize: 14
                    horizontalAlignment: Text.AlignHCenter
                    height: name.height; verticalAlignment: Text.AlignVCenter
                }
                Label {
                    id: name
                    textFormat: Text.PlainText
                    text: line.def.name
                    width: Math.min(implicitWidth, words.room - many.implicitWidth)
                    elide: Text.ElideRight
                    color: area.containsMouse || line.now ? defs.view.th.text : defs.dim
                    font.family: "Menlo"; font.pixelSize: 11
                }
                Label {
                    id: value
                    textFormat: Text.PlainText
                    // A length as it is written, and not in points.
                    readonly property string asWritten: { var n = line.def.depth === 0 && /\dpt$/.test(line.def.value) ? Markup.settingOf(defs.leaf.textNow, line.def.path) : null; return n && n.unit !== "" ? n.text : "" }
                    readonly property bool turns: defs.turning !== null && defs.turning.name === line.def.path
                    text: turns ? "  " + defs.turned : asWritten !== "" ? "  " + asWritten : line.def.value !== "" ? "  " + line.def.value : ""
                    width: Math.max(0, Math.min(implicitWidth, words.room - name.width - many.implicitWidth))
                    elide: Text.ElideRight
                    color: turns || area.plain ? defs.view.th.text : defs.view.th.dimmer
                    font: name.font
                }
                Label {
                    id: many
                    text: line.def.count > 0 ? "  " + line.def.count : ""
                    color: defs.view.th.faint
                    font: name.font
                }
            }
            // It shares the press with the drag of the number.
            Item {
                id: area
                anchors.fill: words
                readonly property alias containsMouse: hover.hovered
                readonly property var plain: hover.hovered && hover.point.position.x >= value.x ? defs.settable(line.def) : null
                readonly property bool number: !!plain && plain.raw !== ""
                ToolTip.visible: !!plain && !tap.pressed && !defs.turning
                ToolTip.delay: 800
                ToolTip.text: number ? "click to set it, drag up or down to change it" : "click to set it"
                HoverHandler { id: hover; cursorShape: area.number ? Qt.SizeVerCursor : area.plain ? Qt.IBeamCursor : Qt.PointingHandCursor }
                TapHandler {
                    id: tap
                    onPressedChanged: if (pressed) defs.held = area.number ? line.def.path : ""
                    onTapped: function(point) {
                        defs.held = ""
                        if (line.def.path === "") defs.all = true
                        else if (line.def.count > 0 && (point.position.x < name.x || line.def.depth > 0)) defs.view.typst.toggle(defs.leaf.object, line.def.path)
                        else if (area.plain) defs.write(line.def.path)
                        else defs.leaf.goTo(line.def.path.split("/")[0])
                    }
                }
            }
        }
    }
    Label {
        visible: text !== ""
        x: 12; width: defs.width - 12
        textFormat: Text.PlainText
        text: defs.mistake || defs.gist
        wrapMode: defs.mistake !== "" ? Text.Wrap : Text.NoWrap
        maximumLineCount: defs.mistake !== "" ? 4 : 1
        elide: Text.ElideRight
        color: defs.mistake !== "" ? defs.view.th.amber : toSource.containsMouse ? defs.view.th.text : defs.view.th.dimmer
        font.family: "Menlo"; font.pixelSize: 11
        MouseArea {
            id: toSource
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: defs.leaf.focusAt(defs.mistake !== "" ? defs.made.mistakes[0].start : 0)
        }
    }
    Item {
        id: time
        property bool writing: false
        width: defs.width; height: 17
        // Worth telling unasked, or asked for by writing in the block.
        visible: !!defs.made && (defs.made.running || defs.made.limit !== defs.usual || defs.made.took >= 0.5 || writing || defs.leaf.written && Markup.computes(defs.leaf.textNow) && (over.hovered || defs.made.took >= 0.1))
        function brief(t) { return t.length > 26 ? t.substring(0, 25) + "\u2026" : t }
        function set(n) {
            if (!writing) return
            writing = false
            if (n >= 1 && defs.made && n !== defs.made.limit)
                defs.view.setKind(defs.leaf.object, n === defs.usual ? "" : "typst:" + Math.min(60, n))
        }
        // By a key: back to the block, or to the page.
        function leave() {
            if (defs.aside) defs.writer.forceActiveFocus()
            else defs.view.leaveWriting()
        }
        Row {
            id: said
            x: 12
            Label {
                text: !defs.made ? "" : time.writing ? "stops after " : defs.made.running ? (defs.doing < 0 && defs.made.doing !== "" ? time.brief(defs.made.doing) + "  " : "") + defs.view.typst.secs(defs.made.took) + " of "
                      : defs.made.took >= 0.5 ? defs.view.typst.secs(defs.made.took) + " of " : "stops after "
                color: seconds.color; font: seconds.font
            }
            TextInput {
                id: seconds
                objectName: "limit"
                enabled: time.writing
                text: defs.made ? defs.made.limit : ""
                validator: IntValidator { bottom: 1; top: 999 }
                color: press.containsMouse || time.writing ? defs.view.th.text : defs.view.th.dimmer
                selectionColor: defs.view.th.sel; selectedTextColor: defs.view.th.text
                font.family: "Menlo"; font.pixelSize: 11
                onAccepted: time.leave()
                onTextEdited: if (Number(text) > 60) text = "60"
                onActiveFocusChanged: if (!activeFocus) { time.set(Number(text)); text = Qt.binding(function() { return defs.made ? defs.made.limit : "" }); defs.aside = false; defs.leaf.settle() }
                Keys.onEscapePressed: { text = defs.made.limit; time.leave() }
                Keys.onPressed: function(event) { event.accepted = defs.view.fields.press(seconds, event) }
                Rectangle { visible: time.writing; width: parent.width; height: 1; y: parent.height; color: defs.view.th.dimmer }
            }
            Label { text: " s"; color: seconds.color; font: seconds.font }
        }
        MouseArea {
            id: press
            anchors.fill: said
            enabled: !time.writing && !defs.view.pageReadOnly
            hoverEnabled: enabled
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                seconds.text = defs.made.limit
                time.writing = true
                defs.aside = defs.leaf.written
                seconds.forceActiveFocus()
                seconds.selectAll()
            }
        }
    }
}
