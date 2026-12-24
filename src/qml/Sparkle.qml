import QtQuick

// A burst of dots flying out and fading (450ms).
Item {
    id: sp
    property var view
    property int count: 6
    property real reach: 14
    property real t: 0
    width: 0; height: 0
    visible: sparkAnim.running
    function burst() { sparkAnim.restart() }
    NumberAnimation { id: sparkAnim; target: sp; property: "t"; from: 0; to: 1
                      duration: 450; easing.type: Easing.OutCubic }
    Repeater {
        model: sp.count
        delegate: Rectangle {
            required property int index
            readonly property real a: index / sp.count * 2 * Math.PI + 0.5
            readonly property real far: sp.reach * (index % 2 ? 1 : 0.7)
            width: index % 2 ? 3 : 4; height: width; radius: width / 2
            color: [view.th.accent, view.th.accent2, view.th.accent3, view.th.accent4][index % 4]
            x: Math.cos(a) * far * sp.t - width / 2
            y: Math.sin(a) * far * sp.t - height / 2
            opacity: 1 - sp.t * sp.t
        }
    }
}
