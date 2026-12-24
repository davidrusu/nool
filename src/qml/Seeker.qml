import QtQuick
import QtQuick.Controls
import "Emacs.js" as Emacs
import "Maps.js" as Maps

// Finds words in the open page.
Rectangle {
    id: seeker
    property var view
    objectName: "seeker"
    property var from: null      // {i, pos}: where the caret was
    property var at: null        // the match shown
    property var texts: []
    property string before: ""   // the last search
    property bool missing: false
    visible: false
    z: 5
    anchors.right: parent.right; anchors.top: parent.top
    anchors.rightMargin: 20; anchors.topMargin: 10
    width: 270; height: 34; radius: 9
    color: view.th.bg; border.color: view.th.border
    function read() {
        texts = view.flatLeaves.map(function(n) {
            var l = Maps.m.leafRegistry[n.obj], au = Maps.m.blockAuthority[n.obj]
            return l && l.seeded ? l.plainText() : au ? au.text : n.text || ""
        })
    }
    function ask(dir) {
        if (visible) { seekField.forceActiveFocus(); seekField.selectAll(); return }
        from = { i: 0, pos: 0 }
        for (var i = 0; i < view.flatLeaves.length; i++) {
            var l = Maps.m.leafRegistry[view.flatLeaves[i].obj]
            if (l && l.activeFocus) from = { i: i, pos: l.caretPos() }
        }
        read()
        at = null; missing = false
        visible = true
        seekField.dir = dir
        seekField.text = ""
        seekField.forceActiveFocus()
    }
    function look(begin, dir) {
        if (at) unshow()
        var hit = Emacs.find(texts, seekField.text, begin, dir)
        missing = seekField.text !== "" && !hit
        if (!hit) return
        at = hit
        var obj = view.flatLeaves[hit.i] ? view.flatLeaves[hit.i].obj : ""
        if (view.unbuilt && !Maps.m.leafRegistry[obj]) view.build(0)
        var l = Maps.m.leafRegistry[obj]
        if (l) l.showMatch(hit.pos, seekField.text.length)
    }
    function unshow() {
        var n = at ? view.flatLeaves[at.i] : null, l = n ? Maps.m.leafRegistry[n.obj] : null
        if (l) l.showMatch(-1, 0)
    }
    function next(dir) {
        if (seekField.text === "") { seekField.dir = dir; seekField.text = before; return }
        seekField.dir = dir
        read()
        look(at ? { i: at.i, pos: at.pos + dir } : from, dir)
    }
    // Leaves the caret at the match, or where it was.
    function done(keep) {
        var to = keep && at ? { i: at.i, pos: at.pos + (seekField.dir > 0 ? seekField.text.length : 0) } : from
        if (seekField.text !== "") before = seekField.text
        unshow()
        visible = false
        at = null
        var n = view.flatLeaves[to.i]
        if (n) view.focusBlockAt(n.obj, to.pos); else view.focusEditor()
    }
    Connections {
        target: view
        function onCurrentPageChanged() { seeker.visible = false; seeker.at = null }
        function onCanvasOpenChanged() { if (view.canvasOpen && seeker.visible) { seeker.unshow(); seeker.visible = false; seeker.at = null } }
    }
    TextField {
        id: seekField
        objectName: "seekField"
        property int dir: 1
        anchors.fill: parent
        leftPadding: 12; rightPadding: 12; topPadding: 0; bottomPadding: 0
        verticalAlignment: TextInput.AlignVCenter
        background: null
        font.family: view.proseFont; font.pixelSize: 14
        color: seeker.missing ? view.th.red : view.th.text
        selectionColor: view.th.sel; selectedTextColor: view.th.text
        placeholderText: "search this page"
        placeholderTextColor: view.th.dimmer
        onTextChanged: if (seeker.visible) seeker.look(seeker.at || seeker.from, dir)
        Keys.onPressed: function(event) {
            var ctl = view.emacsKeys && event.modifiers === Qt.MetaModifier, shift = event.modifiers & Qt.ShiftModifier
            var again = event.key === Qt.Key_G && (event.modifiers & Qt.ControlModifier)
            if (event.key === Qt.Key_Escape || (ctl && event.key === Qt.Key_G)) seeker.done(false)
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) seeker.done(true)
            else if (event.key === Qt.Key_Down || (ctl && event.key === Qt.Key_S) || (again && !shift)) seeker.next(1)
            else if (event.key === Qt.Key_Up || (ctl && event.key === Qt.Key_R) || again) seeker.next(-1)
            else return
            event.accepted = true
        }
    }
}
