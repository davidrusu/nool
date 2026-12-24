import QtQuick

// A rolled die: three pips in the bright colours. roll() spins it once.
Rectangle {
    id: dice
    property var view
    width: 18; height: 18; radius: 5
    color: "transparent"; border.color: view.th.dim; border.width: 1.5
    function roll() { diceSpin.restart() }
    Repeater {
        model: [[3.5, 3.5], [7.5, 7.5], [11.5, 11.5]]
        delegate: Rectangle {
            required property var modelData
            required property int index
            x: modelData[0] - 1.5 + 1; y: modelData[1] - 1.5 + 1; width: 3; height: 3; radius: 1.5
            color: [view.th.accent, view.th.accent3, view.th.accent2][index]
        }
    }
    RotationAnimation { id: diceSpin; target: dice; from: 0; to: 180; duration: 320
                        easing.type: Easing.OutBack; direction: RotationAnimation.Clockwise }
}
