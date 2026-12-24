import QtQuick

// Three hopping beads: the only loader. Gives up after 12 hops (~11s).
Row {
    id: beads
    property var view
    property bool running: false
    spacing: 4
    Repeater {
        model: 3
        delegate: Item {
            id: beadSlot
            required property int index
            width: 5; height: 9
            Rectangle { id: beadDot; y: 4; width: 5; height: 5; radius: 2.5
                        color: [view.th.accent, view.th.accent2, view.th.accent3][beadSlot.index] }
            SequentialAnimation {
                running: beads.running && beads.visible
                loops: 12; alwaysRunToEnd: true
                PauseAnimation { duration: beadSlot.index * 110 }
                NumberAnimation { target: beadDot; property: "y"; to: 0; duration: 180; easing.type: Easing.OutQuad }
                NumberAnimation { target: beadDot; property: "y"; to: 4; duration: 220; easing.type: Easing.InQuad }
                PauseAnimation { duration: 520 - beadSlot.index * 110 }
            }
        }
    }
}
