import QtQuick
import "Blocks.js" as Blocks

// The open page's blocks as shown: what the hub last said, and on top the gestures made here that
// it has not answered yet. Enter and Backspace show at once this way; the hub's layouts say which
// gestures they include (`seq`), and the rest are made again on each.
QtObject {
    id: page
    // Which page. What was done to another is the hub's to finish.
    property string name: ""
    onNameChanged: takeBack()
    // The hub's { nodes, seq }.
    property var hub: null
    // While true, what the hub says waits (a block is being dragged).
    property bool held: false
    // [{ seq, do, ... }] (Blocks.make), oldest first.
    property var pending: []
    property var nodes: []
    // What the hub last said of each block, by origin (Blocks.plain).
    property var said: ({})

    onHubChanged: settle()
    onHeldChanged: settle()

    function settle() {
        if (held) return
        var seq = hub ? hub.seq || 0 : 0
        pending = pending.filter(function(op) { return op.seq > seq })
        var now = {}, theirs = Blocks.plain(hub && hub.nodes, said, now)
        said = now
        nodes = pending.reduce(function(nodes, op) { return Blocks.make(nodes, op) }, theirs)
    }
    function make(op) {
        pending = pending.concat([op])
        nodes = Blocks.make(nodes, op)
    }
    // As the hub has it: none of the gestures it has not taken.
    function takeBack() {
        pending = []
        settle()
    }
}
